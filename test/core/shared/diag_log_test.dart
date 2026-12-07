import 'package:test/test.dart';

import 'package:bahonar_nut/core/shared/diag_log.dart';

void main() {
  group('DiagLog ring buffer', () {
    test('retains up to default 200 entries and evicts oldest', () {
      var tick = 0;
      final log = DiagLog(
        now: () => DateTime.utc(2026, 12, 1, 10, 0).add(Duration(seconds: tick++)),
      );

      for (var i = 0; i < 205; i++) {
        log.record(area: 'net', code: 'err_$i');
      }

      expect(log.length, 200);
      expect(log.entries.first.code, 'err_5');
      expect(log.entries.last.code, 'err_204');
    });

    test('evicts oldest with custom capacity and supports clear', () {
      final log = DiagLog(
        maxEntries: 3,
        now: () => DateTime.utc(2026, 12, 1, 12, 0),
      );

      log.record(area: ' ', code: '', detail: '  SocketException  ');
      log.record(area: 'tls', code: 'cert_rejected');
      log.record(area: 'hunt', code: 'timeout');
      log.record(area: 'storage', code: 'corrupt');

      expect(log.length, 3);
      expect(log.entries.map((e) => e.code).toList(), [
        'cert_rejected',
        'timeout',
        'corrupt',
      ]);

      log.clear();
      expect(log.isEmpty, isTrue);
      expect(log.length, 0);

      log.record(area: ' ', code: '');
      expect(log.entries.single.area, 'unknown');
      expect(log.entries.single.code, 'unknown');
    });
  });

  group('DiagLog.sanitizeDetail', () {
    test('redacts auth headers, ASP.NET tokens, credentials, PANs, and IDs', () {
      final sanitized = DiagLog.sanitizeDetail(
        'Cookie: ASP.NET_SessionId=xyz987; '
        'Set-Cookie: foo=bar; '
        'Authorization: Bearer eyJhbGciOiJIUzI1NiJ9; '
        '__VIEWSTATE=/wEPDwUKMTIz '
        '__AntiXsrfToken=deadbeef99 '
        'password=mySecret! cvv2=789 pin=4321 otp=554433 studentId=401123456 '
        'pan=6037991122334455 dashed=6037-9911-2233-4455 '
        'spaced=6037 9911 2233 4455 '
        'phone 09123456789 stu 99123456',
      );

      expect(sanitized, isNot(contains('xyz987')));
      expect(sanitized, isNot(contains('foo=bar')));
      expect(sanitized, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
      expect(sanitized, isNot(contains('/wEPDwUKMTIz')));
      expect(sanitized, isNot(contains('deadbeef99')));
      expect(sanitized, isNot(contains('mySecret!')));
      expect(sanitized, isNot(contains('789')));
      expect(sanitized, isNot(contains('4321')));
      expect(sanitized, isNot(contains('554433')));
      expect(sanitized, isNot(contains('401123456')));
      expect(sanitized, isNot(contains('6037991122334455')));
      expect(sanitized, isNot(contains('6037-9911-2233-4455')));
      expect(sanitized, isNot(contains('6037 9911 2233 4455')));
      expect(sanitized, isNot(contains('09123456789')));
      expect(sanitized, isNot(contains('99123456')));

      expect(sanitized, contains('[REDACTED_AUTH]'));
      expect(sanitized, contains('[REDACTED_TOKEN]'));
      expect(sanitized, contains('[REDACTED_SECRET]'));
      expect(sanitized, contains('[REDACTED_PAN]'));
      expect(sanitized, contains('[REDACTED_ID]'));
    });

    test('preserves full TLS failure summary without false redaction', () {
      const tlsSummary =
          'TLS_REJECTED host=nut.uk.ac.ir:443 '
          'sha256=83:C0:A5:A7:68:44:C8:40:DF:AF:82:0F:FD:02:AD:F6:57:3A:26:82:3E:F6:AF:75:8A:33:84:A0:AC:04:40:83 '
          'subject="CN=nut.uk.ac.ir" issuer="CN=Certum DV TLS G2 R39 CA" '
          'valid=2024-06-18T07:41:22.000Z..2039-06-05T07:41:22.000Z';

      expect(DiagLog.sanitizeDetail(tlsSummary), tlsSummary);

      final log = DiagLog(now: () => DateTime.utc(2026, 12, 1, 10, 0));
      log.record(area: 'tls', code: 'cert_rejected', detail: tlsSummary);
      expect(log.entries.single.detail, tlsSummary);
    });

    test('caps overly long detail with ellipsis', () {
      final cleaned = DiagLog.sanitizeDetail('A' * 40, maxLength: 20);
      expect(cleaned.length, 20);
      expect(cleaned.endsWith('…'), isTrue);
    });
  });

  group('DiagLog.formatReport', () {
    test('formats report with and without events and TLS summary', () {
      final log = DiagLog(
        maxEntries: 50,
        now: () => DateTime.utc(2026, 12, 1, 8, 30, 0),
      );

      final emptyReport = log.formatReport(
        appVersion: '3.0.5',
        buildNumber: 38,
        platform: 'windows',
      );
      expect(emptyReport, contains('Selfiyar Diagnostic Report (No PII)'));
      expect(emptyReport, contains('App: 3.0.5+38'));
      expect(emptyReport, contains('Platform: windows'));
      expect(emptyReport, contains('TLS: none'));
      expect(emptyReport, contains('Events (0/50):'));
      expect(emptyReport, contains('- (no diagnostic events recorded)'));

      const tlsSummary =
          'TLS_REJECTED host=nut.uk.ac.ir:443 sha256=AA:BB:CC:DD '
          'subject="CN=nut.uk.ac.ir" issuer="CN=Fake" '
          'valid=2026-01-01T00:00:00.000Z..2027-01-01T00:00:00.000Z';
      log.record(area: 'tls', code: 'cert_rejected', detail: tlsSummary);

      final reportWithEvents = log.formatReport(
        appVersion: '3.0.5',
        buildNumber: 38,
        platform: 'android',
        tlsSummary: tlsSummary,
      );
      expect(reportWithEvents, contains('TLS: $tlsSummary'));
      expect(reportWithEvents, contains('Events (1/50):'));
      expect(
        reportWithEvents,
        contains('[2026-12-01T08:30:00.000Z] tls/cert_rejected ($tlsSummary)'),
      );
    });
  });
}
