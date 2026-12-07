import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bahonar_nut/core/auth/session.dart';
import 'package:bahonar_nut/platform/desktop_bridge.dart';
import 'package:bahonar_nut/platform/desktop_crypto.dart';
import 'package:bahonar_nut/platform/desktop_stores.dart';
import 'package:bahonar_nut/platform/platform_bridge.dart';
import 'package:bahonar_nut/platform/platform_services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('bahonar_sec_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('DesktopVaultCipher', () {
    test('encrypts with fresh IVs and verifies key, ciphertext, and AAD', () {
      final key = Uint8List.fromList(List.generate(32, (i) => i + 1));
      final wrongKey = Uint8List.fromList(List.generate(32, (i) => 255 - i));
      const aad = 'bahonar_nut:credentials:v1';

      final enc1 = DesktopVaultCipher.encryptString(
        'secret-payload',
        key: key,
        associatedData: aad,
      );
      final enc2 = DesktopVaultCipher.encryptString(
        'secret-payload',
        key: key,
        associatedData: aad,
      );

      expect(DesktopVaultCipher.isEncryptedEnvelope(enc1), isTrue);
      expect(enc1, isNot(equals(enc2)));
      expect(
        DesktopVaultCipher.decryptString(enc1, key: key, associatedData: aad),
        'secret-payload',
      );

      expect(
        () => DesktopVaultCipher.decryptString(
          enc1,
          key: wrongKey,
          associatedData: aad,
        ),
        throwsException,
      );

      expect(
        () => DesktopVaultCipher.decryptString(
          enc1,
          key: key,
          associatedData: 'bahonar_nut:vault:v1',
        ),
        throwsException,
      );

      final parts = enc1.split(':');
      final ctBytes = base64.decode(parts[2]);
      ctBytes[0] ^= 0xFF;
      final tampered = '${parts[0]}:${parts[1]}:${base64.encode(ctBytes)}';
      expect(
        () => DesktopVaultCipher.decryptString(
          tampered,
          key: key,
          associatedData: aad,
        ),
        throwsException,
      );
    });
  });

  group('OsDesktopKeyProvider & FileSecureStore encryption', () {
    test('stores encrypted envelopes on disk with no plaintext or raw Base64 leakage', () async {
      final store1 = FileSecureStore(directory: tempDir);
      const creds = Credentials(
        studentId: '400123456',
        password: 'UltraSecretPassword!',
      );
      const cardJson = '{"pan":"6219861012343769","cvv2":"987"}';

      await store1.write('acc1', creds);
      await store1.writeString('bank_cards', cardJson);

      final credFile = File('${tempDir.path}${Platform.pathSeparator}credentials.dat');
      final vaultFile = File('${tempDir.path}${Platform.pathSeparator}vault.dat');
      final rawCred = await credFile.readAsString();
      final rawVault = await vaultFile.readAsString();

      expect(rawCred, startsWith(kEncryptedEnvelopePrefix));
      expect(rawVault, startsWith(kEncryptedEnvelopePrefix));
      expect(rawCred, isNot(contains('400123456')));
      expect(rawCred, isNot(contains('UltraSecretPassword!')));
      expect(rawVault, isNot(contains('6219861012343769')));
      expect(rawVault, isNot(contains('987')));

      if (Platform.isWindows) {
        final masterKeyFile = File(
          '${tempDir.path}${Platform.pathSeparator}master.key',
        );
        expect(await masterKeyFile.exists(), isTrue);
        expect(await masterKeyFile.readAsString(), startsWith('dpapi:'));
      }

      final store2 = FileSecureStore(directory: tempDir);
      final readCreds = await store2.read('acc1');
      expect(readCreds?.studentId, '400123456');
      expect(readCreds?.password, 'UltraSecretPassword!');
      expect(await store2.readString('bank_cards'), cardJson);
    });
  });

  group('Legacy Base64 migration', () {
    test('transparently upgrades legacy Base64 credentials.dat and vault.dat to v1 AES-GCM', () async {
      final credFile = File('${tempDir.path}${Platform.pathSeparator}credentials.dat');
      final vaultFile = File('${tempDir.path}${Platform.pathSeparator}vault.dat');

      final legacyCredJson = jsonEncode({
        'acc1': {'studentId': '400111222', 'password': 'LegacyPass#1'},
        'acc2': {'studentId': '400333444', 'password': 'LegacyPass#2'},
      });
      final legacyVaultJson = jsonEncode({
        'bank_cards': '[{"id":"c1","pan":"6219861012343769","cvv2":"321"}]',
      });

      await credFile.writeAsString(base64.encode(utf8.encode(legacyCredJson)));
      await vaultFile.writeAsString(base64.encode(utf8.encode(legacyVaultJson)));

      final keyProvider = InMemoryDesktopKeyProvider();
      final store1 = FileSecureStore(
        directory: tempDir,
        keyProvider: keyProvider,
      );

      final c1 = await store1.read('acc1');
      final c2 = await store1.read('acc2');
      final cards = await store1.readString('bank_cards');

      expect(c1?.studentId, '400111222');
      expect(c1?.password, 'LegacyPass#1');
      expect(c2?.studentId, '400333444');
      expect(c2?.password, 'LegacyPass#2');
      expect(cards, '[{"id":"c1","pan":"6219861012343769","cvv2":"321"}]');

      final migratedCredRaw = await credFile.readAsString();
      final migratedVaultRaw = await vaultFile.readAsString();
      expect(migratedCredRaw, startsWith(kEncryptedEnvelopePrefix));
      expect(migratedVaultRaw, startsWith(kEncryptedEnvelopePrefix));

      final store2 = FileSecureStore(
        directory: tempDir,
        keyProvider: keyProvider,
      );
      expect((await store2.read('acc1'))?.password, 'LegacyPass#1');
      expect((await store2.read('acc2'))?.password, 'LegacyPass#2');
      expect(
        await store2.readString('bank_cards'),
        '[{"id":"c1","pan":"6219861012343769","cvv2":"321"}]',
      );
    });
  });

  group('Serialised write queue & backup recovery', () {
    test('handles 50 concurrent writes on FilePlainStore and FileSecureStore cleanly', () async {
      final keyProvider = InMemoryDesktopKeyProvider();
      final plain = FilePlainStore(directory: tempDir);
      final secure = FileSecureStore(
        directory: tempDir,
        keyProvider: keyProvider,
      );

      await Future.wait([
        for (var i = 0; i < 50; i++) plain.writeString('k$i', 'v$i'),
        for (var i = 0; i < 50; i++)
          secure.write(
            'acc$i',
            Credentials(studentId: 'sid$i', password: 'pw$i'),
          ),
        for (var i = 0; i < 50; i++) secure.writeString('vault$i', 'val$i'),
      ]);

      final plainReloaded = FilePlainStore(directory: tempDir);
      expect((await plainReloaded.keys()).length, 50);
      for (var i = 0; i < 50; i++) {
        expect(await plainReloaded.readString('k$i'), 'v$i');
      }

      final secureReloaded = FileSecureStore(
        directory: tempDir,
        keyProvider: keyProvider,
      );
      expect((await secureReloaded.listAccountIds()).length, 50);
      for (var i = 0; i < 50; i++) {
        final cred = await secureReloaded.read('acc$i');
        expect(cred?.studentId, 'sid$i');
        expect(cred?.password, 'pw$i');
        expect(await secureReloaded.readString('vault$i'), 'val$i');
      }
    });

    test('recovers FilePlainStore and FileSecureStore from .bak after corruption or deletion', () async {
      final keyProvider = InMemoryDesktopKeyProvider();
      final plain1 = FilePlainStore(directory: tempDir);
      final secure1 = FileSecureStore(
        directory: tempDir,
        keyProvider: keyProvider,
      );

      await plain1.writeString('theme', 'dark');
      await secure1.write(
        'acc_bak',
        const Credentials(studentId: '400999888', password: 'BakPassword!'),
      );

      final plainFile = File('${tempDir.path}${Platform.pathSeparator}preferences.json');
      final credFile = File('${tempDir.path}${Platform.pathSeparator}credentials.dat');

      await plainFile.copy('${plainFile.path}.bak');
      await credFile.copy('${credFile.path}.bak');

      // Simulate crash leaving corrupt primary JSON and deleted credentials.dat.
      await plainFile.writeAsString('{corrupt_json');
      await credFile.delete();

      final plain2 = FilePlainStore(directory: tempDir);
      final secure2 = FileSecureStore(
        directory: tempDir,
        keyProvider: keyProvider,
      );

      expect(await plain2.readString('theme'), 'dark');
      final recoveredCreds = await secure2.read('acc_bak');
      expect(recoveredCreds?.studentId, '400999888');
      expect(recoveredCreds?.password, 'BakPassword!');

      expect(await plainFile.exists(), isTrue);
      expect(await credFile.exists(), isTrue);
      expect(await credFile.readAsString(), startsWith(kEncryptedEnvelopePrefix));
    });
  });

  group('AppServices.forIos', () {
    test('wires native PlatformBridge rather than DesktopPlatformBridge', () {
      final services = AppServices.forIos();
      expect(services.bridge, isNot(isA<DesktopPlatformBridge>()));
      expect(services.bridge, isA<PlatformBridge>());
      expect(services.credentialStore, isNotNull);
      expect(services.plainStore, isNotNull);
      expect(services.bankCardStore, isNotNull);
      expect(services.accountStore, isNotNull);
      services.dispose();
    });
  });
}
