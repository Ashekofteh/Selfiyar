import 'dart:io';

import 'package:bahonar_nut/platform/desktop_bridge.dart';
import 'package:bahonar_nut/platform/url_launcher.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('validateExternalUrl', () {
    test('accepts safe http and https URLs including query ampersands', () {
      expect(
        validateExternalUrl('https://nut.uk.ac.ir/')?.toString(),
        'https://nut.uk.ac.ir/',
      );
      expect(
        validateExternalUrl(
          'https://sep.shaparak.ir/OnlinePayment?Token=abc&Amount=50000',
        )?.toString(),
        'https://sep.shaparak.ir/OnlinePayment?Token=abc&Amount=50000',
      );
      expect(
        validateExternalUrl('http://example.com/a')?.toString(),
        'http://example.com/a',
      );
    });

    test('rejects dangerous schemes, userinfo, whitespace, and shell characters', () {
      const rejected = [
        '',
        '   ',
        'file:///etc/passwd',
        'javascript:alert(1)',
        'intent://scan/#Intent;scheme=zxing;end',
        'https://evil.com & calc',
        'https://evil.com"calc',
        "https://evil.com'calc",
        'https://evil.com`calc`',
        'https://evil.com|calc',
        'https://evil.com^calc',
        'https://evil.com\ncalc',
        'https://evil.com\rcalc',
        'https://bank.ir@evil.com/pay',
        'https:///no-host',
      ];
      for (final raw in rejected) {
        expect(validateExternalUrl(raw), isNull, reason: 'Should reject: $raw');
      }
    });
  });

  group('buildExternalUrlCommand', () {
    final uri = Uri.parse('https://nut.uk.ac.ir/release');

    test('never uses cmd.exe on Windows', () {
      final cmd = buildExternalUrlCommand(uri, operatingSystem: 'windows');
      expect(cmd, isNotNull);
      expect(cmd!.executable, 'rundll32.exe');
      expect(cmd.executable, isNot('cmd'));
      expect(cmd.arguments, [
        'url.dll,FileProtocolHandler',
        'https://nut.uk.ac.ir/release',
      ]);
    });

    test('builds expected commands on macOS, Linux, and returns null elsewhere', () {
      final mac = buildExternalUrlCommand(uri, operatingSystem: 'macos');
      expect(mac!.executable, 'open');
      expect(mac.arguments, ['https://nut.uk.ac.ir/release']);

      final linux = buildExternalUrlCommand(uri, operatingSystem: 'linux');
      expect(linux!.executable, 'xdg-open');
      expect(linux.arguments, ['https://nut.uk.ac.ir/release']);

      expect(buildExternalUrlCommand(uri, operatingSystem: 'ios'), isNull);
    });
  });

  group('DesktopPlatformBridge.openUrl', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('bahonar_url_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('invokes processRunner for safe URL and blocks unsafe payloads', () async {
      final invoked = <(String, List<String>)>[];
      final bridge = DesktopPlatformBridge(
        storageDirectory: tempDir,
        processRunner: (exe, args) async {
          invoked.add((exe, args));
        },
      );

      await bridge.openUrl('https://github.com/Ashekofteh/Selfiyar');
      if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
        expect(invoked, hasLength(1));
        expect(invoked.first.$1, isNot('cmd'));
      }

      invoked.clear();
      await bridge.openUrl('https://evil.com & calc');
      await bridge.openUrl('file:///C:/Windows/System32/calc.exe');
      await bridge.openUrl('javascript:alert(1)');
      expect(invoked, isEmpty);

      bridge.dispose();
    });
  });
}
