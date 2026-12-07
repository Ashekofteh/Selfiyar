/// Desktop implementations of [PlainStore] and [SecureCredentialStore].
///
/// Backed by persistent files stored in the OS-appropriate user application
/// data directory (AppData on Windows, Application Support on macOS, XDG on Linux),
/// with serialised atomic writes, backup recovery, and AES-256-GCM encryption
/// protected by OS-backed master keys.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/auth/session.dart';
import '../core/meal/models.dart';
import '../core/shared/platform_stores.dart';
import 'desktop_crypto.dart';

/// Returns the OS-appropriate storage directory for desktop platforms.
Directory defaultDesktopStorageDirectory() {
  if (Platform.isWindows) {
    final appData =
        Platform.environment['APPDATA'] ?? Platform.environment['LOCALAPPDATA'];
    if (appData != null && appData.isNotEmpty) {
      return Directory('$appData${Platform.pathSeparator}BahonarNut');
    }
  } else if (Platform.isMacOS) {
    final home = Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) {
      return Directory(
        '$home${Platform.pathSeparator}Library${Platform.pathSeparator}Application Support${Platform.pathSeparator}BahonarNut',
      );
    }
  } else if (Platform.isLinux) {
    final xdg = Platform.environment['XDG_DATA_HOME'];
    final home = Platform.environment['HOME'];
    final base = xdg ?? (home != null ? '$home/.local/share' : null);
    if (base != null && base.isNotEmpty) {
      return Directory('$base${Platform.pathSeparator}bahonar_nut');
    }
  } else if (Platform.isIOS) {
    final home = Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) {
      return Directory(
        '$home${Platform.pathSeparator}Library${Platform.pathSeparator}Application Support${Platform.pathSeparator}BahonarNut',
      );
    }
  }

  // Fallback for tests or sandbox environments
  return Directory('.bahonar_nut');
}

class _SerialQueue {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _tail = _tail.whenComplete(() async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }
}

/// A [PlainStore] backed by a JSON file on desktop systems.
class FilePlainStore implements PlainStore {
  FilePlainStore({Directory? directory})
    : _dir = directory ?? defaultDesktopStorageDirectory();

  final Directory _dir;
  final _SerialQueue _queue = _SerialQueue();
  Map<String, dynamic>? _cache;
  File? _file;

  File get _storeFile =>
      _file ??= File('${_dir.path}${Platform.pathSeparator}preferences.json');

  Future<Map<String, dynamic>> _ensureLoaded() async {
    if (_cache != null) return _cache!;

    await ensureStorageDirectory(_dir);
    final loaded = await readWithBackupRecovery<Map<String, dynamic>>(
      _storeFile,
      (content) async {
        final decoded = jsonDecode(content);
        if (decoded is Map<String, dynamic>) {
          return Map<String, dynamic>.from(decoded);
        }
        return null;
      },
    );
    _cache = loaded ?? <String, dynamic>{};
    return _cache!;
  }

  Future<void> _persist() async {
    final map = await _ensureLoaded();
    await atomicWriteString(_storeFile, jsonEncode(map));
  }

  @override
  Future<String?> readString(String key) => _queue.run(() async {
    final map = await _ensureLoaded();
    final val = map[key];
    return val is String ? val : null;
  });

  @override
  Future<void> writeString(String key, String? value) => _queue.run(() async {
    final map = await _ensureLoaded();
    if (value == null) {
      map.remove(key);
    } else {
      map[key] = value;
    }
    await _persist();
  });

  @override
  Future<int?> readInt(String key) => _queue.run(() async {
    final map = await _ensureLoaded();
    final val = map[key];
    return val is int ? val : null;
  });

  @override
  Future<void> writeInt(String key, int value) => _queue.run(() async {
    final map = await _ensureLoaded();
    map[key] = value;
    await _persist();
  });

  @override
  Future<bool?> readBool(String key) => _queue.run(() async {
    final map = await _ensureLoaded();
    final val = map[key];
    return val is bool ? val : null;
  });

  @override
  Future<void> writeBool(String key, bool value) => _queue.run(() async {
    final map = await _ensureLoaded();
    map[key] = value;
    await _persist();
  });

  @override
  Future<void> remove(String key) => _queue.run(() async {
    final map = await _ensureLoaded();
    map.remove(key);
    await _persist();
  });

  @override
  Future<Set<String>> keys() => _queue.run(() async {
    final map = await _ensureLoaded();
    return map.keys.toSet();
  });
}

/// A [SecureCredentialStore] backed by AES-256-GCM encrypted vault files
/// protected by an OS-backed master key (`Windows DPAPI`, `macOS Keychain`,
/// or `Linux Secret Service` with `0600` file fallback).
class FileSecureStore implements SecureCredentialStore {
  FileSecureStore({Directory? directory, DesktopKeyProvider? keyProvider})
    : _dir = directory ?? defaultDesktopStorageDirectory(),
      _keyProvider = keyProvider ?? OsDesktopKeyProvider();

  static const String _credentialsAad = 'bahonar_nut:credentials:v1';
  static const String _vaultAad = 'bahonar_nut:vault:v1';

  final Directory _dir;
  final DesktopKeyProvider _keyProvider;
  final _SerialQueue _queue = _SerialQueue();

  Map<AccountId, Credentials>? _cache;
  File? _file;

  Map<String, String>? _stringCache;
  File? _vaultFile;

  File get _storeFile =>
      _file ??= File('${_dir.path}${Platform.pathSeparator}credentials.dat');

  File get _vaultStoreFile =>
      _vaultFile ??= File('${_dir.path}${Platform.pathSeparator}vault.dat');

  Future<Map<String, dynamic>?> _loadEncryptedJsonMap(
    File file, {
    required String associatedData,
  }) async {
    await ensureStorageDirectory(_dir, restrictPermissions: true);
    var migrated = false;

    final loaded = await readWithBackupRecovery<Map<String, dynamic>>(
      file,
      (raw) async {
        final trimmed = raw.trim();
        if (trimmed.isEmpty) return null;

        final String jsonStr;
        if (DesktopVaultCipher.isEncryptedEnvelope(trimmed)) {
          final key = await _keyProvider.getOrCreateKey(_dir);
          jsonStr = DesktopVaultCipher.decryptString(
            trimmed,
            key: key,
            associatedData: associatedData,
          );
        } else {
          // Legacy Base64 format: decode and upgrade transparently to AES-256-GCM.
          jsonStr = utf8.decode(base64.decode(trimmed));
          migrated = true;
        }

        final decoded = jsonDecode(jsonStr);
        if (decoded is Map<String, dynamic>) {
          return decoded;
        }
        return null;
      },
      restrictPermissions: true,
    );

    if (loaded != null && migrated) {
      await _persistEncryptedJsonMap(
        file,
        loaded,
        associatedData: associatedData,
      );
    }
    return loaded;
  }

  Future<void> _persistEncryptedJsonMap(
    File file,
    Map<String, dynamic> data, {
    required String associatedData,
  }) async {
    final key = await _keyProvider.getOrCreateKey(_dir);
    final envelope = DesktopVaultCipher.encryptString(
      jsonEncode(data),
      key: key,
      associatedData: associatedData,
    );
    await atomicWriteString(file, envelope, restrictPermissions: true);
  }

  Future<Map<AccountId, Credentials>> _ensureLoaded() async {
    if (_cache != null) return _cache!;

    final decoded = await _loadEncryptedJsonMap(
      _storeFile,
      associatedData: _credentialsAad,
    );
    final result = <AccountId, Credentials>{};
    if (decoded != null) {
      for (final entry in decoded.entries) {
        final val = entry.value;
        if (val is Map<String, dynamic>) {
          final studentId = val['studentId'];
          final password = val['password'];
          if (studentId is String && password is String) {
            result[entry.key] = Credentials(
              studentId: studentId,
              password: password,
            );
          }
        }
      }
    }
    _cache = result;
    return _cache!;
  }

  Future<void> _persist() async {
    final map = await _ensureLoaded();
    final jsonMap = <String, dynamic>{};
    for (final entry in map.entries) {
      jsonMap[entry.key] = {
        'studentId': entry.value.studentId,
        'password': entry.value.password,
      };
    }
    await _persistEncryptedJsonMap(
      _storeFile,
      jsonMap,
      associatedData: _credentialsAad,
    );
  }

  @override
  Future<Credentials?> read(AccountId accountId) => _queue.run(() async {
    final map = await _ensureLoaded();
    return map[accountId];
  });

  @override
  Future<void> write(AccountId accountId, Credentials credentials) =>
      _queue.run(() async {
        final map = await _ensureLoaded();
        map[accountId] = credentials;
        await _persist();
      });

  @override
  Future<void> delete(AccountId accountId) => _queue.run(() async {
    final map = await _ensureLoaded();
    map.remove(accountId);
    await _persist();
  });

  @override
  Future<List<AccountId>> listAccountIds() => _queue.run(() async {
    final map = await _ensureLoaded();
    return map.keys.toList();
  });

  Future<Map<String, String>> _ensureVaultLoaded() async {
    if (_stringCache != null) return _stringCache!;

    final decoded = await _loadEncryptedJsonMap(
      _vaultStoreFile,
      associatedData: _vaultAad,
    );
    if (decoded != null) {
      _stringCache = decoded.map((k, v) => MapEntry(k, v.toString()));
    } else {
      _stringCache = <String, String>{};
    }
    return _stringCache!;
  }

  Future<void> _persistVault() async {
    final map = await _ensureVaultLoaded();
    await _persistEncryptedJsonMap(
      _vaultStoreFile,
      map,
      associatedData: _vaultAad,
    );
  }

  Future<String?> readString(String key) => _queue.run(() async {
    final map = await _ensureVaultLoaded();
    return map[key];
  });

  Future<void> writeString(String key, String value) => _queue.run(() async {
    final map = await _ensureVaultLoaded();
    map[key] = value;
    await _persistVault();
  });

  Future<void> deleteString(String key) => _queue.run(() async {
    final map = await _ensureVaultLoaded();
    map.remove(key);
    await _persistVault();
  });
}
