import 'dart:async';

import 'package:bahonar_nut/core/auth/session_manager.dart';
import 'package:bahonar_nut/core/shared/diag_log.dart';
import 'package:bahonar_nut/core/shared/platform_stores.dart';
import 'package:bahonar_nut/core/shared/time.dart';
import 'package:bahonar_nut/main.dart';
import 'package:bahonar_nut/platform/connectivity_service.dart';
import 'package:bahonar_nut/platform/platform_bridge.dart';
import 'package:bahonar_nut/platform/platform_services.dart';
import 'package:bahonar_nut/ui/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/memory_stores.dart';
import '../../helpers/portal_stubs.dart';

class _DelayedTrackingPlainStore extends MemoryPlainStore {
  final Map<String, int> readCounts = {};
  final Map<String, Completer<String?>> blockedReads = {};

  @override
  Future<String?> readString(String key) {
    readCounts[key] = (readCounts[key] ?? 0) + 1;
    final blocker = blockedReads[key];
    if (blocker != null) {
      return blocker.future;
    }
    return super.readString(key);
  }
}

class _ThrowingAccountReadStore extends MemoryPlainStore {
  @override
  Future<Set<String>> keys() async {
    throw const FormatException('corrupt accounts store');
  }
}

AppServices _buildTestServices({
  required PlainStore plainStore,
  DiagLog? diagLog,
}) {
  final portal = FakePortalClient();
  final clock = FixedServerClock.now(DateTime.utc(2026, 12, 1, 10));
  return AppServices(
    bridge: PlatformBridge(),
    client: portal,
    sessions: SessionManager(
      client: portal,
      store: MemorySessionStore(),
      solver: NoSolver(),
      clock: clock,
    ),
    credentialStore: MemorySecureStore(),
    plainStore: plainStore,
    clock: clock,
    connectivity: ConnectivityService(checkHost: () async => true),
    diagLog: diagLog,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const platformChannel = MethodChannel('ir.ac.uk.bahonar_nut/platform');

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platformChannel, (call) async {
          switch (call.method) {
            case 'pendingRequests':
            case 'pendingDeliveries':
              return <String>[];
            case 'notificationPermission':
            case 'canScheduleExactAlarms':
              return true;
            default:
              return null;
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platformChannel, null);
  });

  group('AppState theme isolation and lifecycle', () {
    test('themeModeListenable ignores balance, meals, offline, and update changes', () async {
      final plain = MemoryPlainStore();
      final state = AppState(
        accountStore: PreferencesAccountStore(plain),
        reminderConfigStore: PreferencesReminderConfigStore(plain),
        plainStore: plain,
      );
      addTearDown(state.dispose);

      var appNotifications = 0;
      var themeNotifications = 0;
      state.addListener(() => appNotifications++);
      state.themeModeListenable.addListener(() => themeNotifications++);

      state.setBalance('400123456', 150000);
      state.setOffline(true);
      state.mealsChanged();
      state.setHasAvailableUpdate(true);
      state.setSyncing(true);

      expect(appNotifications, greaterThanOrEqualTo(5));
      expect(themeNotifications, 0);

      await state.setThemeMode(ThemeMode.dark);
      expect(themeNotifications, 1);
      expect(state.themeMode, ThemeMode.dark);

      // Idempotent change does not notify again.
      await state.setThemeMode(ThemeMode.dark);
      expect(themeNotifications, 1);
    });

    test('AppState.load updates themeModeListenable and records errors to DiagLog', () async {
      final plain = MemoryPlainStore();
      await plain.writeString(StoreKeys.themeMode, 'dark');
      final log = DiagLog();
      final state = AppState(
        accountStore: PreferencesAccountStore(plain),
        reminderConfigStore: PreferencesReminderConfigStore(plain),
        plainStore: plain,
        diagLog: log,
      );
      addTearDown(state.dispose);

      var themeNotifications = 0;
      state.themeModeListenable.addListener(() => themeNotifications++);

      await state.load();
      expect(state.themeMode, ThemeMode.dark);
      expect(themeNotifications, 1);

      final brokenStore = _ThrowingAccountReadStore();
      final brokenState = AppState(
        accountStore: PreferencesAccountStore(brokenStore),
        reminderConfigStore: PreferencesReminderConfigStore(brokenStore),
        plainStore: brokenStore,
        diagLog: log,
      );
      addTearDown(brokenState.dispose);

      await brokenState.load();
      expect(
        log.entries.any(
          (e) => e.area == 'startup' && e.code == 'load_accounts_failed',
        ),
        isTrue,
      );
    });

    test('disposing AppState before delayed load completes does not throw', () async {
      final plain = _DelayedTrackingPlainStore();
      final themeBlocker = Completer<String?>();
      plain.blockedReads[StoreKeys.themeMode] = themeBlocker;

      final state = AppState(
        accountStore: PreferencesAccountStore(plain),
        reminderConfigStore: PreferencesReminderConfigStore(plain),
        plainStore: plain,
      );

      final loadFuture = state.load();
      await Future<void>.delayed(Duration.zero);
      state.dispose();

      themeBlocker.complete('dark');
      await expectLater(loadFuture, completes);
    });
  });

  group('SelfiyarApp rebuild isolation & startup deduplication', () {
    testWidgets('ValueListenableBuilder does not rebuild MaterialApp on balance/meals changes', (
      tester,
    ) async {
      final plain = _DelayedTrackingPlainStore();
      final state = AppState(
        accountStore: PreferencesAccountStore(plain),
        reminderConfigStore: PreferencesReminderConfigStore(plain),
        plainStore: plain,
      );
      addTearDown(state.dispose);

      var builderCalls = 0;
      await tester.pumpWidget(
        ValueListenableBuilder<ThemeMode>(
          valueListenable: state.themeModeListenable,
          builder: (context, mode, _) {
            builderCalls++;
            return MaterialApp(
              themeMode: mode,
              home: const SizedBox.shrink(),
            );
          },
        ),
      );
      expect(builderCalls, 1);

      state.setBalance('400123456', 99000);
      state.setOffline(true);
      state.mealsChanged();
      state.setHasAvailableUpdate(true);
      await tester.pump();
      expect(builderCalls, 1);

      await state.setThemeMode(ThemeMode.light);
      await tester.pump();
      expect(builderCalls, 2);
    });

    testWidgets('loads persisted themeMode and reads menuStore once without duplicate restore', (
      tester,
    ) async {
      final plain = _DelayedTrackingPlainStore();
      await plain.writeString(StoreKeys.themeMode, 'dark');
      final services = _buildTestServices(plainStore: plain);

      await tester.pumpWidget(SelfiyarApp(services: services));
      await tester.pumpAndSettle();

      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.themeMode, ThemeMode.dark);
      expect(plain.readCounts[LocalMenuStoreHolder.byAccountKey], 1);
    });

    testWidgets('disposing SelfiyarApp before pending mealStore.restore and state.load does not throw', (
      tester,
    ) async {
      final plain = _DelayedTrackingPlainStore();
      final mealsBlocker = Completer<String?>();
      final themeBlocker = Completer<String?>();
      plain.blockedReads['meals.held'] = mealsBlocker;
      plain.blockedReads[StoreKeys.themeMode] = themeBlocker;

      final services = _buildTestServices(plainStore: plain);

      await tester.pumpWidget(SelfiyarApp(services: services));
      await tester.pump();

      // Dispose the whole app before delayed reads settle.
      await tester.pumpWidget(const SizedBox.shrink());

      mealsBlocker.complete(null);
      themeBlocker.complete('light');
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}
