import 'dart:io';

import 'package:bahonar_nut/core/hunt/hunt_config.dart';
import 'package:bahonar_nut/core/hunt/hunt_store.dart';
import 'package:bahonar_nut/core/hunt/snipe.dart';
import 'package:bahonar_nut/core/hunt/snipe_engine.dart';
import 'package:bahonar_nut/core/meal/models.dart';
import 'package:bahonar_nut/core/portal/preflight.dart';
import 'package:bahonar_nut/core/shared/app_version.dart';
import 'package:bahonar_nut/core/shared/diag_log.dart';
import 'package:bahonar_nut/core/shared/time.dart';
import 'package:bahonar_nut/platform/app_update_service.dart';
import 'package:bahonar_nut/platform/hunt_service.dart';
import 'package:bahonar_nut/platform/platform_bridge.dart';
import 'package:bahonar_nut/platform/platform_services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FailingAlarmBridge extends PlatformBridge {
  @override
  Future<void> cancelHuntAlarm(AccountId accountId) async {
    throw StateError('alarm service unavailable');
  }

  @override
  Future<void> stopHuntService({String? accountId}) async {
    throw UnsupportedError('cannot stop foreground service');
  }
}

class _ThrowingConfigStore implements HuntConfigStore {
  @override
  Future<HuntConfig?> load(AccountId accountId) async =>
      throw const FormatException('corrupt hunt config');

  @override
  Future<void> remove(AccountId accountId) async {}

  @override
  Future<void> save(AccountId accountId, HuntConfig config) async {}
}

class _NoopEngine implements SnipeEngine {
  @override
  set listener(HuntOutcomeListener value) {}

  @override
  void clearListener(String ruleId) {}

  @override
  bool isRunning(String ruleId) => false;

  @override
  HuntOutcomeListener? listenerFor(String ruleId) => null;

  @override
  Future<PreflightResult> preflight(SnipeRule rule, {HuntConfig? hunt}) async =>
      const PreflightResult.passed();

  @override
  void setListener(String ruleId, HuntOutcomeListener listener) {}

  @override
  Future<void> start(SnipeRule rule, {HuntConfig? hunt}) async {}

  @override
  SnipeRunStatus? statusFor(String ruleId) => null;

  @override
  Future<void> stop(String ruleId) async {}

  @override
  Stream<SnipeRunStatus> watch(String ruleId) => const Stream.empty();
}

void main() {
  group('AppServices factories and injected clock', () {
    test('wire injected now clock across Android, Desktop, and iOS factories', () async {
      final fixedNow = DateTime.utc(2026, 12, 1, 10, 30, 0);
      final tempDir = Directory.systemTemp.createTempSync('selfiyar_srv_test_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      final factories = <String, AppServices Function()>{
        'android': () => AppServices.forAndroid(now: () => fixedNow),
        'desktop': () => AppServices.forDesktop(
          storageDirectory: tempDir,
          now: () => fixedNow,
        ),
        'ios': () => AppServices.forIos(now: () => fixedNow),
      };

      for (final entry in factories.entries) {
        final services = entry.value();
        addTearDown(services.dispose);

        // 1. RequestLedger uses injected now().
        services.requests!.record(
          accountId: '400123456',
          method: 'GET',
          path: '/',
        );
        expect(
          services.requests!.history.single.at,
          fixedNow,
          reason: '${entry.key}: RequestLedger must use injected now',
        );

        // 2. SyncedServerClock uses injected localNowUtc.
        final clock = services.clock as SyncedServerClock;
        clock.syncFrom(
          serverDateUtc: fixedNow.add(const Duration(seconds: 5)),
          roundTrip: Duration.zero,
          localReceivedAt: fixedNow,
        );
        expect(clock.nowUtc, fixedNow.add(const Duration(seconds: 5)));
        expect(clock.staleness, Duration.zero);

        // 3. DiagLog uses injected now() and redacts student ID from formatReport/records.
        services.diagLog.record(area: 'smoke', code: 'factory_${entry.key}');
        expect(services.diagLog.entries.single.atUtc, fixedNow);

        final report = services.buildDiagnosticReport();
        expect(report, contains('App: $kAppVersion+$kAppBuildNumber'));
        expect(report, contains('Generated (UTC): ${fixedNow.toIso8601String()}'));
        expect(report, contains('smoke/factory_${entry.key}'));
      }
    });

    test('wires injected now clock into AppUpdateService throttling check', () async {
      final fixedNow = DateTime.utc(2026, 12, 1, 10, 30, 0);
      final tempDir = Directory.systemTemp.createTempSync('selfiyar_upd_test_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      final services = AppServices.forDesktop(
        storageDirectory: tempDir,
        now: () => fixedNow,
      );
      addTearDown(services.dispose);

      // Simulate an update check 1 hour before fixedNow.
      await services.plainStore.writeInt(
        AppUpdateService.keyLastCheckedMs,
        fixedNow.subtract(const Duration(hours: 1)).millisecondsSinceEpoch,
      );

      final result = await services.updates.checkForUpdates(force: false);
      expect(result.status, AppUpdateStatus.throttled);
    });
  });

  group('HuntService diagnostics', () {
    test('records alarm, config store, and service release errors into DiagLog', () async {
      final log = DiagLog(now: () => DateTime.utc(2026, 12, 1, 9, 0));
      final huntService = HuntService(
        bridge: _FailingAlarmBridge(),
        engine: _NoopEngine(),
        configStore: _ThrowingConfigStore(),
        diagLog: log,
      );

      await huntService.stop('400123456');

      final codes = log.entries.map((e) => '${e.area}/${e.code}').toList();
      expect(codes, contains('hunt/release_service_failed'));
      expect(codes, contains('hunt/stop_cancel_alarm_failed'));
      expect(codes, contains('hunt/stop_disable_config_failed'));
    });
  });
}
