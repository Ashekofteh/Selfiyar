/// AES-256-GCM encryption, OS-backed master key protection, and crash-safe
/// atomic file I/O for desktop secure and plain stores.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Version prefix for AES-256-GCM encrypted store envelopes on disk.
const String kEncryptedEnvelopePrefix = 'v1:';

/// Expected AES-256 master key length in bytes.
const int kAes256KeyLength = 32;

/// Expected GCM nonce (IV) length in bytes.
const int kGcmNonceLength = 12;

/// GCM authentication tag size in bits.
const int kGcmMacBits = 128;

int _atomicWriteSeq = 0;

/// Ensures [directory] exists and restricts POSIX permissions to `0700` when
/// [restrictPermissions] is true.
Future<void> ensureStorageDirectory(
  Directory directory, {
  bool restrictPermissions = false,
}) async {
  if (!await directory.exists()) {
    await directory.create(recursive: true);
  }
  if (restrictPermissions && !Platform.isWindows) {
    try {
      await Process.run('chmod', ['700', directory.path]);
    } catch (_) {
      // Best-effort hardening on POSIX environments without chmod.
    }
  }
}

/// Restricts [file] permissions to owner read/write (`0600`) on POSIX hosts.
Future<void> restrictPosixFilePermissions(File file) async {
  if (Platform.isWindows) return;
  try {
    await Process.run('chmod', ['600', file.path]);
  } catch (_) {
    // Best-effort hardening.
  }
}

/// Writes [content] atomically to [file] via a unique temporary file, retaining
/// a transient `.bak` fallback during Windows replacement for crash recovery.
Future<void> atomicWriteString(
  File file,
  String content, {
  bool restrictPermissions = false,
}) async {
  await ensureStorageDirectory(
    file.parent,
    restrictPermissions: restrictPermissions,
  );
  final tempFile = File('${file.path}.${++_atomicWriteSeq}.tmp');
  final backupFile = File('${file.path}.bak');

  try {
    await tempFile.writeAsString(content, flush: true);
    if (restrictPermissions && !Platform.isWindows) {
      await restrictPosixFilePermissions(tempFile);
    }

    if (Platform.isWindows) {
      if (await file.exists()) {
        try {
          await file.copy(backupFile.path);
        } catch (_) {
          // Best-effort backup before replace.
        }
      }
      try {
        await tempFile.rename(file.path);
      } catch (_) {
        if (await file.exists()) {
          await file.delete();
        }
        await tempFile.rename(file.path);
      }
      if (await backupFile.exists()) {
        try {
          await backupFile.delete();
        } catch (_) {
          // Non-fatal cleanup failure.
        }
      }
    } else {
      await tempFile.rename(file.path);
      if (await backupFile.exists()) {
        try {
          await backupFile.delete();
        } catch (_) {}
      }
    }
  } catch (_) {
    if (await tempFile.exists()) {
      try {
        await tempFile.delete();
      } catch (_) {}
    }
    rethrow;
  }
}

/// Reads [file] using [parse], falling back to `${file.path}.bak` and
/// restoring the primary file if the primary is missing or unreadable.
Future<T?> readWithBackupRecovery<T>(
  File file,
  Future<T?> Function(String raw) parse, {
  bool restrictPermissions = false,
}) async {
  final backupFile = File('${file.path}.bak');

  if (await file.exists()) {
    try {
      final raw = await file.readAsString();
      final parsed = await parse(raw);
      if (parsed != null) {
        if (await backupFile.exists()) {
          try {
            await backupFile.delete();
          } catch (_) {}
        }
        return parsed;
      }
    } catch (_) {
      // Fall through to backup recovery.
    }
  }

  if (await backupFile.exists()) {
    try {
      final bakRaw = await backupFile.readAsString();
      final recovered = await parse(bakRaw);
      if (recovered != null) {
        await atomicWriteString(
          file,
          bakRaw,
          restrictPermissions: restrictPermissions,
        );
        return recovered;
      }
    } catch (_) {
      // Both primary and backup are unreadable.
    }
  }

  return null;
}

/// Authenticated AES-256-GCM cipher for desktop vault files.
abstract final class DesktopVaultCipher {
  /// Generates [length] cryptographically secure random bytes.
  static Uint8List generateRandomBytes(int length, [Random? random]) {
    final rng = random ?? Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => rng.nextInt(256)),
    );
  }

  /// Returns `true` when [raw] begins with the versioned `v1:` envelope prefix.
  static bool isEncryptedEnvelope(String raw) =>
      raw.trimLeft().startsWith(kEncryptedEnvelopePrefix);

  /// Encrypts [plaintext] using AES-256-GCM with [key] and [associatedData].
  static String encryptString(
    String plaintext, {
    required Uint8List key,
    required String associatedData,
    Random? random,
  }) {
    if (key.length != kAes256KeyLength) {
      throw ArgumentError.value(
        key.length,
        'key.length',
        'AES-256 key must be $kAes256KeyLength bytes',
      );
    }

    final iv = generateRandomBytes(kGcmNonceLength, random);
    final aad = Uint8List.fromList(utf8.encode(associatedData));
    final plainBytes = Uint8List.fromList(utf8.encode(plaintext));

    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        true,
        AEADParameters(KeyParameter(key), kGcmMacBits, iv, aad),
      );
    final cipherBytes = cipher.process(plainBytes);
    return '$kEncryptedEnvelopePrefix${base64.encode(iv)}:${base64.encode(cipherBytes)}';
  }

  /// Decrypts and verifies [envelope] using AES-256-GCM with [key] and [associatedData].
  static String decryptString(
    String envelope, {
    required Uint8List key,
    required String associatedData,
  }) {
    if (key.length != kAes256KeyLength) {
      throw ArgumentError.value(
        key.length,
        'key.length',
        'AES-256 key must be $kAes256KeyLength bytes',
      );
    }

    final parts = envelope.trim().split(':');
    if (parts.length != 3 || parts[0] != 'v1') {
      throw const FormatException('Invalid encrypted vault envelope format');
    }

    final iv = base64.decode(parts[1]);
    final cipherBytes = base64.decode(parts[2]);
    if (iv.length != kGcmNonceLength) {
      throw const FormatException('Invalid GCM IV length');
    }
    if (cipherBytes.length < (kGcmMacBits ~/ 8)) {
      throw const FormatException('Ciphertext shorter than GCM tag');
    }

    final aad = Uint8List.fromList(utf8.encode(associatedData));
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        false,
        AEADParameters(KeyParameter(key), kGcmMacBits, iv, aad),
      );
    final plainBytes = cipher.process(cipherBytes);
    return utf8.decode(plainBytes);
  }
}

final class _DataBlob extends Struct {
  @Uint32()
  external int cbData;

  external Pointer<Uint8> pbData;
}

typedef _LocalAllocNative = Pointer<Void> Function(Uint32 uFlags, IntPtr uBytes);
typedef _LocalAllocDart = Pointer<Void> Function(int uFlags, int uBytes);
typedef _LocalFreeNative = Pointer<Void> Function(Pointer<Void> hMem);
typedef _LocalFreeDart = Pointer<Void> Function(Pointer<Void> hMem);

typedef _CryptProtectNative = Int32 Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Void> szDataDescr,
  Pointer<_DataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  Uint32 dwFlags,
  Pointer<_DataBlob> pDataOut,
);
typedef _CryptProtectDart = int Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Void> szDataDescr,
  Pointer<_DataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  int dwFlags,
  Pointer<_DataBlob> pDataOut,
);

typedef _CryptUnprotectNative = Int32 Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Pointer<Void>> ppszDataDescr,
  Pointer<_DataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  Uint32 dwFlags,
  Pointer<_DataBlob> pDataOut,
);
typedef _CryptUnprotectDart = int Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Pointer<Void>> ppszDataDescr,
  Pointer<_DataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  int dwFlags,
  Pointer<_DataBlob> pDataOut,
);

/// Windows DPAPI (`CryptProtectData` / `CryptUnprotectData`) bindings via FFI.
abstract final class WindowsDpapi {
  static const int _lptr = 0x0040;
  static const int _cryptProtectUiForbidden = 0x01;

  static DynamicLibrary? _kernel32;
  static DynamicLibrary? _crypt32;
  static _LocalAllocDart? _localAlloc;
  static _LocalFreeDart? _localFree;
  static _CryptProtectDart? _cryptProtectData;
  static _CryptUnprotectDart? _cryptUnprotectData;

  static void _ensureLoaded() {
    if (_cryptProtectData != null) return;
    _kernel32 = DynamicLibrary.open('kernel32.dll');
    _crypt32 = DynamicLibrary.open('crypt32.dll');
    _localAlloc = _kernel32!.lookupFunction<_LocalAllocNative, _LocalAllocDart>(
      'LocalAlloc',
    );
    _localFree = _kernel32!.lookupFunction<_LocalFreeNative, _LocalFreeDart>(
      'LocalFree',
    );
    _cryptProtectData = _crypt32!
        .lookupFunction<_CryptProtectNative, _CryptProtectDart>(
          'CryptProtectData',
        );
    _cryptUnprotectData = _crypt32!
        .lookupFunction<_CryptUnprotectNative, _CryptUnprotectDart>(
          'CryptUnprotectData',
        );
  }

  /// Protects [plaintext] under the current Windows user's DPAPI credentials.
  static Uint8List protect(Uint8List plaintext) => _transform(
    plaintext,
    isProtect: true,
  );

  /// Unprotects [protectedBlob] using the current Windows user's DPAPI credentials.
  static Uint8List unprotect(Uint8List protectedBlob) => _transform(
    protectedBlob,
    isProtect: false,
  );

  static Uint8List _transform(Uint8List input, {required bool isProtect}) {
    if (!Platform.isWindows) {
      throw UnsupportedError('Windows DPAPI is only available on Windows');
    }
    _ensureLoaded();
    final alloc = _localAlloc!;
    final free = _localFree!;

    final inBuf = alloc(_lptr, max(1, input.length)).cast<Uint8>();
    final inBlob = alloc(_lptr, sizeOf<_DataBlob>()).cast<_DataBlob>();
    final outBlob = alloc(_lptr, sizeOf<_DataBlob>()).cast<_DataBlob>();
    if (inBuf == nullptr || inBlob == nullptr || outBlob == nullptr) {
      if (inBuf != nullptr) free(inBuf.cast());
      if (inBlob != nullptr) free(inBlob.cast());
      if (outBlob != nullptr) free(outBlob.cast());
      throw StateError('LocalAlloc failed for Windows DPAPI');
    }

    try {
      if (input.isNotEmpty) {
        inBuf.asTypedList(input.length).setAll(0, input);
      }
      inBlob.ref.cbData = input.length;
      inBlob.ref.pbData = inBuf;

      final ok = isProtect
          ? _cryptProtectData!(
              inBlob,
              nullptr,
              nullptr,
              nullptr,
              nullptr,
              _cryptProtectUiForbidden,
              outBlob,
            )
          : _cryptUnprotectData!(
              inBlob,
              nullptr,
              nullptr,
              nullptr,
              nullptr,
              _cryptProtectUiForbidden,
              outBlob,
            );
      if (ok == 0 || outBlob.ref.pbData == nullptr) {
        throw StateError(
          isProtect
              ? 'Windows DPAPI CryptProtectData failed'
              : 'Windows DPAPI CryptUnprotectData failed',
        );
      }

      final outLen = outBlob.ref.cbData;
      final outView = outBlob.ref.pbData.asTypedList(outLen);
      return Uint8List.fromList(outView);
    } finally {
      if (input.isNotEmpty) {
        inBuf.asTypedList(input.length).fillRange(0, input.length, 0);
      }
      if (outBlob.ref.pbData != nullptr) {
        final outLen = outBlob.ref.cbData;
        if (outLen > 0) {
          outBlob.ref.pbData.asTypedList(outLen).fillRange(0, outLen, 0);
        }
        free(outBlob.ref.pbData.cast());
      }
      free(inBuf.cast());
      free(inBlob.cast());
      free(outBlob.cast());
    }
  }
}

/// Supplies the 256-bit master encryption key for a desktop vault directory.
abstract class DesktopKeyProvider {
  /// Returns the existing master key for [directory], or creates and persists
  /// a fresh one if absent.
  Future<Uint8List> getOrCreateKey(Directory directory);
}

/// Deterministic in-memory key provider for unit testing.
class InMemoryDesktopKeyProvider implements DesktopKeyProvider {
  InMemoryDesktopKeyProvider({Uint8List? key})
    : _key = key != null
          ? Uint8List.fromList(key)
          : DesktopVaultCipher.generateRandomBytes(kAes256KeyLength);

  final Uint8List _key;

  @override
  Future<Uint8List> getOrCreateKey(Directory directory) async =>
      Uint8List.fromList(_key);
}

/// OS-backed master key provider:
/// - Windows: DPAPI (`CryptProtectData`) stored in `master.key`
/// - macOS: Keychain (`security`) with `0600` file fallback
/// - Linux: Secret Service (`secret-tool`) with `0600` file fallback
class OsDesktopKeyProvider implements DesktopKeyProvider {
  static const String _serviceName = 'ir.ac.uk.bahonar_nut';
  static const String _dpapiPrefix = 'dpapi:';
  static const String _filePrefix = 'file:';

  final Map<String, Uint8List> _cache = {};
  final Map<String, Future<Uint8List>> _inflight = {};

  @override
  Future<Uint8List> getOrCreateKey(Directory directory) {
    final canonical = directory.absolute.path;
    final cached = _cache[canonical];
    if (cached != null) {
      return Future<Uint8List>.value(Uint8List.fromList(cached));
    }
    return _inflight.putIfAbsent(canonical, () async {
      try {
        final resolved = await _loadOrCreate(directory);
        _cache[canonical] = Uint8List.fromList(resolved);
        return Uint8List.fromList(resolved);
      } finally {
        unawaited(_inflight.remove(canonical));
      }
    });
  }

  Future<Uint8List> _loadOrCreate(Directory directory) async {
    await ensureStorageDirectory(directory, restrictPermissions: true);
    final keyFile = File(
      '${directory.path}${Platform.pathSeparator}master.key',
    );
    final account = 'master_key_${_shortDirHash(directory.absolute.path)}';

    if (Platform.isWindows) {
      final existing = await _readKeyFile(keyFile, expectDpapi: true);
      if (existing != null) return existing;

      final key = DesktopVaultCipher.generateRandomBytes(kAes256KeyLength);
      final protected = WindowsDpapi.protect(key);
      await atomicWriteString(
        keyFile,
        '$_dpapiPrefix${base64.encode(protected)}',
        restrictPermissions: true,
      );
      return key;
    }

    if (Platform.isMacOS) {
      final fromKeychain = await _readMacOsKeychain(account);
      if (fromKeychain != null) return fromKeychain;

      final fromFile = await _readKeyFile(keyFile, expectDpapi: false);
      if (fromFile != null) return fromFile;

      final key = DesktopVaultCipher.generateRandomBytes(kAes256KeyLength);
      final saved = await _writeMacOsKeychain(account, key);
      if (!saved) {
        await atomicWriteString(
          keyFile,
          '$_filePrefix${base64.encode(key)}',
          restrictPermissions: true,
        );
      }
      return key;
    }

    if (Platform.isLinux) {
      final fromSecretService = await _readLinuxSecretTool(account);
      if (fromSecretService != null) return fromSecretService;

      final fromFile = await _readKeyFile(keyFile, expectDpapi: false);
      if (fromFile != null) return fromFile;

      final key = DesktopVaultCipher.generateRandomBytes(kAes256KeyLength);
      final saved = await _writeLinuxSecretTool(account, key);
      if (!saved) {
        await atomicWriteString(
          keyFile,
          '$_filePrefix${base64.encode(key)}',
          restrictPermissions: true,
        );
      }
      return key;
    }

    final fallback = await _readKeyFile(keyFile, expectDpapi: false);
    if (fallback != null) return fallback;
    final key = DesktopVaultCipher.generateRandomBytes(kAes256KeyLength);
    await atomicWriteString(
      keyFile,
      '$_filePrefix${base64.encode(key)}',
      restrictPermissions: true,
    );
    return key;
  }

  Future<Uint8List?> _readKeyFile(
    File keyFile, {
    required bool expectDpapi,
  }) async {
    return readWithBackupRecovery<Uint8List>(
      keyFile,
      (raw) async {
        final trimmed = raw.trim();
        if (expectDpapi && trimmed.startsWith(_dpapiPrefix)) {
          final blob = base64.decode(trimmed.substring(_dpapiPrefix.length));
          final key = WindowsDpapi.unprotect(Uint8List.fromList(blob));
          return key.length == kAes256KeyLength ? key : null;
        }
        if (!expectDpapi && trimmed.startsWith(_filePrefix)) {
          final key = Uint8List.fromList(
            base64.decode(trimmed.substring(_filePrefix.length)),
          );
          return key.length == kAes256KeyLength ? key : null;
        }
        return null;
      },
      restrictPermissions: true,
    );
  }

  Future<Uint8List?> _readMacOsKeychain(String account) async {
    try {
      final res = await Process.run('/usr/bin/security', [
        'find-generic-password',
        '-s',
        _serviceName,
        '-a',
        account,
        '-w',
      ]).timeout(const Duration(seconds: 5));
      if (res.exitCode != 0) return null;
      final bytes = base64.decode((res.stdout as String).trim());
      if (bytes.length != kAes256KeyLength) return null;
      return Uint8List.fromList(bytes);
    } catch (_) {
      return null;
    }
  }

  Future<bool> _writeMacOsKeychain(String account, Uint8List key) async {
    try {
      final res = await Process.run('/usr/bin/security', [
        'add-generic-password',
        '-U',
        '-s',
        _serviceName,
        '-a',
        account,
        '-w',
        base64.encode(key),
      ]).timeout(const Duration(seconds: 5));
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<Uint8List?> _readLinuxSecretTool(String account) async {
    try {
      final res = await Process.run('secret-tool', [
        'lookup',
        'service',
        _serviceName,
        'account',
        account,
      ]).timeout(const Duration(seconds: 2));
      if (res.exitCode != 0) return null;
      final bytes = base64.decode((res.stdout as String).trim());
      if (bytes.length != kAes256KeyLength) return null;
      return Uint8List.fromList(bytes);
    } catch (_) {
      return null;
    }
  }

  Future<bool> _writeLinuxSecretTool(String account, Uint8List key) async {
    try {
      final process = await Process.start('secret-tool', [
        'store',
        '--label=Selfiyar Vault Key',
        'service',
        _serviceName,
        'account',
        account,
      ]).timeout(const Duration(seconds: 2));
      process.stdin.writeln(base64.encode(key));
      await process.stdin.close();
      final exitCode = await process.exitCode.timeout(
        const Duration(seconds: 2),
      );
      return exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  static String _shortDirHash(String path) {
    final digest = SHA256Digest().process(Uint8List.fromList(utf8.encode(path)));
    final buf = StringBuffer();
    for (var i = 0; i < 8; i++) {
      buf.write(digest[i].toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }
}
