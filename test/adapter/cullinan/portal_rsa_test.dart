import 'dart:convert';

import 'package:asn1lib/asn1lib.dart';
import 'package:bahonar_nut/adapter/cullinan/portal_rsa.dart';
import 'package:pointycastle/export.dart';
import 'package:test/test.dart';

import '../../helpers/portal_rsa_fixture.dart';

/// Builds a PKCS#1 (`BEGIN RSA PUBLIC KEY`) PEM from a parsed private key.
///
/// The checked-in public fixture is SPKI, which is the shape the portal
/// publishes. The PKCS#1 branch is exercised by deriving its public half from
/// the same test key pair rather than checking in a second format of it.
String _pkcs1PublicPem(RSAPrivateKey key) {
  final sequence = ASN1Sequence()
    ..add(ASN1Integer(key.modulus!))
    // The fixture was generated with 65537. PointyCastle's
    // RSAPrivateKey.publicExponent is an inverse modulo phi, which can be a
    // different representative than the portal's exponent, so it is not used
    // here.
    ..add(ASN1Integer(BigInt.from(65537)));
  final body = base64.encode(sequence.encodedBytes);
  final lines = <String>[];
  for (var i = 0; i < body.length; i += 64) {
    final end = i + 64 < body.length ? i + 64 : body.length;
    lines.add(body.substring(i, end));
  }
  return '-----BEGIN RSA PUBLIC KEY-----\n${lines.join('\n')}\n'
      '-----END RSA PUBLIC KEY-----';
}

String _pemWithBody(String header, String footer, String body) =>
    '$header\n$body\n$footer';

void main() {
  final publicPem = fixturePem('portal_rsa_test_public.pem');
  final privatePem = fixturePem('portal_rsa_test_private.pem');
  final privateKey = privateKeyFromPkcs1Pem(privatePem);

  group('PortalRsaKey.fromPem', () {
    test('parses the SPKI public key the portal publishes', () {
      final key = PortalRsaKey.fromPem(publicPem);

      expect(key.modulus, privateKey.modulus);
      expect(key.exponent, BigInt.from(65537));
      expect(key.modulus.bitLength, 2048);
      expect(key.modulusBytes, 256);
    });

    test('parses a PKCS#1 public key', () {
      final key = PortalRsaKey.fromPem(_pkcs1PublicPem(privateKey));

      expect(key.modulus, privateKey.modulus);
      expect(key.exponent, BigInt.from(65537));
    });

    test('throws FormatException for an empty PEM', () {
      expect(() => PortalRsaKey.fromPem(''), throwsFormatException);
    });

    test('throws FormatException for malformed base64', () {
      final pem = _pemWithBody(
        '-----BEGIN PUBLIC KEY-----',
        '-----END PUBLIC KEY-----',
        'not base64!',
      );
      expect(() => PortalRsaKey.fromPem(pem), throwsFormatException);
    });

    test('throws FormatException for valid base64 that is not a key', () {
      final pem = _pemWithBody(
        '-----BEGIN PUBLIC KEY-----',
        '-----END PUBLIC KEY-----',
        'AAAA',
      );
      expect(() => PortalRsaKey.fromPem(pem), throwsFormatException);
    });

    test('rejects a zero modulus', () {
      final sequence = ASN1Sequence()
        ..add(ASN1Integer(BigInt.zero))
        ..add(ASN1Integer(BigInt.from(65537)));
      final pem = _pemWithBody(
        '-----BEGIN RSA PUBLIC KEY-----',
        '-----END RSA PUBLIC KEY-----',
        base64.encode(sequence.encodedBytes),
      );

      expect(() => PortalRsaKey.fromPem(pem), throwsFormatException);
    });
  });

  group('PortalRsaKey.encrypt', () {
    test('PKCS#1 v1.5 round-trip with the fixture private key', () {
      final key = PortalRsaKey.fromPem(publicPem);
      const sample = 'student-401234567';
      final cipher = key.encrypt(sample);

      expect(base64.decode(cipher).length, 256);
      expect(cipher, isNot(sample));
      expect(cipher, isNot(base64.encode(utf8.encode(sample))));
      expect(decryptPkcs1(cipher, privateKey), sample);
    });

    test('the block is type 2 (PKCS#1 v1.5), not OAEP or raw RSA', () {
      final key = PortalRsaKey.fromPem(publicPem);
      const sample = 'phase1-padding-check';
      final raw =
          (RSAEngine()
                ..init(false, PrivateKeyParameter<RSAPrivateKey>(privateKey)))
              .process(base64.decode(key.encrypt(sample)));

      var start = 0;
      if (raw[0] == 0) start = 1;
      expect(raw[start], 0x02, reason: 'PKCS#1 v1.5 encryption block type 2');

      final separator = raw.indexOf(0, start + 1);
      expect(
        separator,
        greaterThan(start + 8),
        reason: 'at least 8 non-zero padding bytes before the separator',
      );
      expect(utf8.decode(raw.sublist(separator + 1)), sample);
    });
  });

  group('PortalRsaKey block limits', () {
    test('reports the PKCS#1 v1.5 plaintext capacity', () {
      final key = PortalRsaKey.fromPem(publicPem);
      final max = List.filled(key.maxPlaintextBytes, 'a').join();

      expect(key.modulusBytes, 256);
      expect(key.maxPlaintextBytes, 245);
      expect(key.canEncrypt(max), isTrue);
      expect(key.canEncrypt('${max}a'), isFalse);
    });

    test('encrypts the maximum block and rejects one more byte', () {
      final key = PortalRsaKey.fromPem(publicPem);
      final max = List.filled(key.maxPlaintextBytes, 'a').join();

      expect(decryptPkcs1(key.encrypt(max), privateKey), max);
      expect(() => key.encrypt('${max}a'), throwsArgumentError);
    });

    test('counts UTF-8 bytes, not characters', () {
      final key = PortalRsaKey.fromPem(publicPem);
      // U+067E is two bytes in UTF-8.
      final fits = List.filled(122, 'پ').join();
      final tooLong = List.filled(123, 'پ').join();

      expect(utf8.encode(fits).length, 244);
      expect(utf8.encode(tooLong).length, 246);
      expect(key.canEncrypt(fits), isTrue);
      expect(key.canEncrypt(tooLong), isFalse);
      expect(() => key.encrypt(tooLong), throwsArgumentError);
    });
  });
}
