/// Parses the portal's login public key and encrypts credentials the way the
/// portal's JSEncrypt does: RSA with PKCS#1 v1.5 padding.
///
/// The portal publishes a fresh key on every render of the login page, so the
/// key is read from the same response as the viewstate and never cached. This
/// file is pure Dart: no `dart:io`, so it works on every platform the app
/// targets, including the web.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:asn1lib/asn1lib.dart';
import 'package:pointycastle/export.dart';

/// The portal's login key, parsed from the `publicKeytxt` textarea.
class PortalRsaKey {
  PortalRsaKey._(this._publicKey, this._modulus, this._exponent);

  /// Parses a PEM public key in either shape the portal may serve:
  /// SPKI (`BEGIN PUBLIC KEY`) or PKCS#1 (`BEGIN RSA PUBLIC KEY`).
  ///
  /// Throws [FormatException] for anything that is not a usable RSA key.
  factory PortalRsaKey.fromPem(String pem) {
    try {
      final der = _pemBytes(pem);
      final isPkcs1 = pem.contains('BEGIN RSA PUBLIC KEY');

      final top = ASN1Parser(der).nextObject() as ASN1Sequence;
      final rsaSequence = isPkcs1
          ? top
          : ASN1Parser((top.elements[1] as ASN1BitString).contentBytes())
                    .nextObject()
                as ASN1Sequence;

      final modulus =
          (rsaSequence.elements[0] as ASN1Integer).valueAsBigInteger;
      final exponent =
          (rsaSequence.elements[1] as ASN1Integer).valueAsBigInteger;

      if (modulus <= BigInt.zero || exponent <= BigInt.zero) {
        throw const FormatException('invalid RSA public key');
      }

      return PortalRsaKey._(RSAPublicKey(modulus, exponent), modulus, exponent);
    } on FormatException {
      rethrow;
    } catch (_) {
      // A truncated PEM can fail as ASN1Exception, RangeError or TypeError;
      // the caller wants one clear "invalid key" outcome, not a parser crash.
      throw const FormatException('invalid RSA public key');
    }
  }

  final RSAPublicKey _publicKey;
  final BigInt _modulus;
  final BigInt _exponent;

  BigInt get modulus => _modulus;
  BigInt get exponent => _exponent;

  /// The key's modulus size in bytes, which is also the ciphertext size.
  int get modulusBytes => (_modulus.bitLength + 7) ~/ 8;

  /// The largest UTF-8 plaintext this key can encrypt with PKCS#1 v1.5.
  ///
  /// The encoded block needs 11 bytes of overhead: a type byte, at least eight
  /// non-zero padding bytes, and a zero separator.
  int get maxPlaintextBytes => modulusBytes - 11;

  /// Whether [value] fits in one PKCS#1 v1.5 block for this key.
  bool canEncrypt(String value) =>
      utf8.encode(value).length <= maxPlaintextBytes;

  /// Encrypts [value] the way the portal's JSEncrypt does: PKCS#1 v1.5.
  ///
  /// Returns standard base64. The transport form-encodes it, so `+`, `/` and
  /// `=` survive the POST body.
  ///
  /// Throws [ArgumentError] when [value] does not fit the key. Callers that
  /// show a user-facing message should check [canEncrypt] first; the error
  /// deliberately does not include the value.
  String encrypt(String value) {
    if (!canEncrypt(value)) {
      throw ArgumentError('the value does not fit in one RSA block');
    }
    final engine = PKCS1Encoding(RSAEngine())
      ..init(true, PublicKeyParameter<RSAPublicKey>(_publicKey));
    final cipher = engine.process(Uint8List.fromList(utf8.encode(value)));
    return base64.encode(cipher);
  }

  /// Decodes the base64 body of a PEM, ignoring header, footer and whitespace.
  static Uint8List _pemBytes(String pem) {
    final body = pem
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty && !line.startsWith('-----'))
        .join()
        .replaceAll(RegExp(r'\s'), '');
    return Uint8List.fromList(base64.decode(body));
  }
}
