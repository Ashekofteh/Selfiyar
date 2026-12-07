import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bahonar_nut/transport/http_transport.dart';
import 'package:bahonar_nut/transport/portal_tls.dart';
import 'package:test/test.dart';

Uint8List _decodePemDer(String pem) {
  final body = pem
      .split('\n')
      .where(
        (line) =>
            !line.startsWith('-----BEGIN ') && !line.startsWith('-----END '),
      )
      .join()
      .trim();
  return Uint8List.fromList(base64Decode(body));
}

class _FakeX509Certificate implements X509Certificate {
  _FakeX509Certificate({
    required this.der,
    required this.subject,
    required this.issuer,
    required this.startValidity,
    required this.endValidity,
  });

  @override
  final Uint8List der;

  @override
  String get pem => '';

  @override
  Uint8List get sha1 => Uint8List(20);

  @override
  final String subject;

  @override
  final String issuer;

  @override
  final DateTime startValidity;

  @override
  final DateTime endValidity;
}

void main() {
  group('portal_tls', () {
    test('sha256CertFingerprint formats empty and known inputs', () {
      expect(sha256CertFingerprint(Uint8List(0)), 'unavailable');
      expect(
        sha256CertFingerprint(Uint8List.fromList(utf8.encode('abc'))),
        'BA:78:16:BF:8F:01:CF:EA:41:41:40:DE:5D:AE:22:23:'
        'B0:03:61:A3:96:17:7A:9C:B4:10:FF:61:F2:00:15:AD',
      );
    });

    test('bundled Certum PEM constants match expected SHA-256 thumbprints', () {
      expect(
        sha256CertFingerprint(_decodePemDer(kCertumIntermediateG2R39Pem)),
        '83:C0:A5:A7:68:44:C8:40:DF:AF:82:0F:FD:02:AD:F6:'
        '57:3A:26:82:3E:F6:AF:75:8A:33:84:A0:AC:04:40:83',
      );
      expect(
        sha256CertFingerprint(_decodePemDer(kCertumTrustedRootPem)),
        'FE:76:96:57:38:55:77:3E:37:A9:5E:7A:D4:D9:CC:96:'
        'C3:01:57:C1:5D:31:76:5B:A9:B1:57:04:E1:AE:78:FD',
      );
    });

    test('buildPortalSecurityContext succeeds with Certum chain', () {
      final context = buildPortalSecurityContext();
      expect(context, isA<SecurityContext>());
    });

    test(
      'handlePortalBadCertificate fails closed even for nut.uk.ac.ir and emits diagnostic',
      () {
        final fakeCert = _FakeX509Certificate(
          der: Uint8List.fromList(utf8.encode('rogue-cert-bytes')),
          subject: '/CN=nut.uk.ac.ir',
          issuer: '/CN=Rogue MITM CA',
          startValidity: DateTime.utc(2026, 1, 1),
          endValidity: DateTime.utc(2028, 1, 1),
        );

        TlsFailureDiagnostic? captured;
        final accepted = handlePortalBadCertificate(
          fakeCert,
          'nut.uk.ac.ir',
          443,
          onTlsFailure: (diag) => captured = diag,
          now: () => DateTime.utc(2026, 12, 7, 16, 0),
        );

        expect(accepted, isFalse);
        expect(captured, isNotNull);
        expect(captured!.host, 'nut.uk.ac.ir');
        expect(captured!.port, 443);
        expect(captured!.subject, '/CN=nut.uk.ac.ir');
        expect(captured!.issuer, '/CN=Rogue MITM CA');
        expect(
          captured!.sha256Fingerprint,
          sha256CertFingerprint(fakeCert.der),
        );
        expect(
          captured!.toDiagnosticSummary(),
          allOf(
            contains('TLS_REJECTED'),
            contains('nut.uk.ac.ir:443'),
            contains(captured!.sha256Fingerprint),
            contains('Rogue MITM CA'),
          ),
        );
      },
    );

    test('TransportException retains optional tlsDiagnostic', () {
      final diag = TlsFailureDiagnostic(
        host: 'nut.uk.ac.ir',
        port: 443,
        subject: '/CN=nut.uk.ac.ir',
        issuer: '/CN=Rogue',
        sha256Fingerprint: 'AA:BB',
        startValidity: DateTime.utc(2026, 1, 1),
        endValidity: DateTime.utc(2027, 1, 1),
        observedAtUtc: DateTime.utc(2026, 12, 7),
      );
      final err = TransportException('failed', tlsDiagnostic: diag);
      expect(err.tlsDiagnostic, same(diag));
    });
  });
}
