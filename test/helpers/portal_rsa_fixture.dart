/// Test-only helpers for the portal RSA login tests.
///
/// The app publishes only a public key, so these helpers read the checked-in
/// test key pair and decrypt PKCS#1 v1.5 ciphertext. Nothing here is used by
/// `lib/`; the app never needs a private key.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:asn1lib/asn1lib.dart';
import 'package:pointycastle/export.dart';

/// Reads a PEM fixture from `test/fixtures`.
String fixturePem(String name) =>
    File('test/fixtures/$name').readAsStringSync();

/// Decodes the base64 body of a PEM, ignoring header, footer and whitespace.
Uint8List pemBytes(String pem) {
  final body = pem
      .split(RegExp(r'\r?\n'))
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty && !line.startsWith('-----'))
      .join()
      .replaceAll(RegExp(r'\s'), '');
  return Uint8List.fromList(base64.decode(body));
}

/// Parses a PKCS#1 (`BEGIN RSA PRIVATE KEY`) test fixture.
///
/// Only the fields PointyCastle needs for decryption are read. The fixture is
/// test-only; no real portal private key exists in this repository.
///
/// Note: PointyCastle's `RSAPrivateKey.publicExponent` is an inverse modulo
/// phi, which may be a different representative than the fixture's 65537, so
/// tests that need the public exponent should assert 65537 explicitly.
RSAPrivateKey privateKeyFromPkcs1Pem(String pem) {
  final der = pemBytes(pem);
  final seq = ASN1Parser(der).nextObject() as ASN1Sequence;
  if (seq.elements.length < 9) {
    throw const FormatException('not a PKCS#1 RSA private key');
  }

  BigInt integer(int index) =>
      (seq.elements[index] as ASN1Integer).valueAsBigInteger;

  return RSAPrivateKey(integer(1), integer(3), integer(4), integer(5));
}

/// Decrypts a base64 PKCS#1 v1.5 ciphertext with [key].
String decryptPkcs1(String base64Cipher, RSAPrivateKey key) {
  final engine = PKCS1Encoding(RSAEngine())
    ..init(false, PrivateKeyParameter<RSAPrivateKey>(key));
  final clear = engine.process(base64.decode(base64Cipher));
  return utf8.decode(clear);
}
