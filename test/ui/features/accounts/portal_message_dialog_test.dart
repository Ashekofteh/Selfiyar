import 'package:bahonar_nut/core/auth/account_store.dart';
import 'package:bahonar_nut/core/auth/session_manager.dart';
import 'package:bahonar_nut/core/portal/portal.dart';
import 'package:bahonar_nut/core/shared/time.dart';
import 'package:bahonar_nut/platform/platform_bridge.dart';
import 'package:bahonar_nut/platform/platform_services.dart';
import 'package:bahonar_nut/ui/app_state.dart';
import 'package:bahonar_nut/ui/features/accounts/portal_message_dialog.dart';
import 'package:bahonar_nut/ui/shell/home_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/memory_stores.dart';
import '../../../helpers/portal_stubs.dart' show FakePortalClient;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('ir.ac.uk.bahonar_nut/platform');

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);
  });

  group('PortalMessageDialog', () {
    test('groupMessages deduplicates identical announcements across accounts', () {
      const messages = [
        PortalMessage(
          accountId: 'acc1',
          title: 'اتصال به سامانه سکاد',
          body: 'متن کوتاه',
          sentDate: '1405/09/04',
          sentTime: '12:04:35',
        ),
        PortalMessage(
          accountId: 'acc2',
          title: 'اتصال به سامانه سکاد',
          body: 'متن کامل‌تر اطلاعیه سکاد',
          sentDate: '1405/09/04',
          sentTime: '12:04:35',
        ),
        PortalMessage(
          accountId: 'acc1',
          title: 'اطلاعیه دوم',
          body: 'فقط برای حساب اول',
          sentDate: '1405/09/09',
          sentTime: '08:00:00',
        ),
      ];

      final labels = <String, String>{
        'acc1': 'رضا شریفی',
        'acc2': 'ابوالفضل شکفته',
      };

      final entries = PortalMessageDialog.groupMessages(
        messages,
        (id) => labels[id] ?? id,
      );

      expect(entries, hasLength(2));
      expect(entries[0].title, 'اتصال به سامانه سکاد');
      expect(entries[0].body, 'متن کامل‌تر اطلاعیه سکاد');
      expect(entries[0].accountLabels, ['رضا شریفی', 'ابوالفضل شکفته']);
      expect(entries[1].title, 'اطلاعیه دوم');
      expect(entries[1].accountLabels, ['رضا شریفی']);
    });

    testWidgets('show renders metadata, multiline body, and dismisses cleanly', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => PortalMessageDialog.show(
                context,
                entries: const [
                  PortalMessageEntry(
                    title: 'اتصال به سامانه سکاد',
                    body: 'خط اول اطلاعیه\nخط دوم اطلاعیه',
                    sentDate: '1405/09/04',
                    sentTime: '12:04:35',
                    accountLabels: ['رضا شریفی'],
                  ),
                ],
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('اطلاعیه جدید سامانه تغذیه'), findsOneWidget);
      expect(find.text('اتصال به سامانه سکاد'), findsOneWidget);
      expect(find.text('حساب: رضا شریفی'), findsOneWidget);
      expect(find.text('ارسال: ۱۴۰۵/۰۹/۰۴ • ۱۲:۰۴:۳۵'), findsOneWidget);
      expect(
        find.text('خط اول اطلاعیه\nخط دوم اطلاعیه'),
        findsOneWidget,
      );

      await tester.tap(find.text('متوجه شدم'));
      await tester.pumpAndSettle();

      expect(find.byType(PortalMessageDialog), findsNothing);
    });

    testWidgets('HomeShell displays deduplicated PortalMessageDialog on event', (
      tester,
    ) async {
      final portal = FakePortalClient(balanceRial: 650000);
      final clock = FixedServerClock.now(DateTime.utc(2026, 12, 1, 12));
      final services = AppServices(
        bridge: PlatformBridge(channel: channel),
        client: portal,
        sessions: SessionManager(
          client: portal,
          store: MemorySessionStore(),
          solver: NoSolver(),
          clock: clock,
        ),
        credentialStore: MemorySecureStore(),
        plainStore: MemoryPlainStore(),
        clock: clock,
      );
      addTearDown(services.dispose);

      final state = AppState(
        accountStore: InMemoryAccountStore(),
        reminderConfigStore: InMemoryReminderConfigStore(),
        huntConfigStore: InMemoryHuntConfigStore(),
        mealStore: services.mealStore.store,
      );
      await state.upsertAccount(studentId: '401157013', profileName: 'رضا شریفی');
      await state.load();

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fa', 'IR'),
          supportedLocales: const [Locale('fa', 'IR')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: HomeShell(state: state, services: services),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final accId = state.accounts.single.id;
      services.reportPortalMessages([
        PortalMessage(
          accountId: accId,
          title: 'اطلاعیه همگام‌سازی',
          body: 'دسترسی حساب بازیابی شد.',
          sentDate: '1405/09/09',
          sentTime: '15:00:00',
        ),
      ]);

      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.byType(PortalMessageDialog), findsOneWidget);
      expect(find.text('اطلاعیه همگام‌سازی'), findsOneWidget);
      expect(find.text('حساب: رضا شریفی'), findsOneWidget);

      await tester.tap(find.text('متوجه شدم'));
      await tester.pumpAndSettle();

      expect(find.byType(PortalMessageDialog), findsNothing);
    });
  });
}
