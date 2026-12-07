import 'package:bahonar_nut/core/auth/account_store.dart';
import 'package:bahonar_nut/core/auth/session.dart';
import 'package:bahonar_nut/core/auth/session_manager.dart';
import 'package:bahonar_nut/core/meal/models.dart';
import 'package:bahonar_nut/core/portal/portal.dart';
import 'package:bahonar_nut/core/shared/time.dart';
import 'package:bahonar_nut/platform/platform_bridge.dart';
import 'package:bahonar_nut/platform/platform_services.dart';
import 'package:bahonar_nut/ui/app_state.dart';
import 'package:bahonar_nut/ui/features/reservations/booking_sheet.dart';
import 'package:bahonar_nut/ui/shell/home_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/memory_stores.dart';
import '../../helpers/portal_stubs.dart';

class _PerAccountSessionStore implements SessionStore {
  final Map<AccountId, StoredSession> _sessions = {};

  @override
  Future<Credentials?> readCredentials(AccountId accountId) async =>
      Credentials(studentId: accountId, password: 'not-a-real-password');

  @override
  Future<void> writeCredentials(
    AccountId accountId,
    Credentials credentials,
  ) async {}

  @override
  Future<StoredSession?> readSession(AccountId accountId) async =>
      _sessions[accountId];

  @override
  Future<void> writeSession(StoredSession session) async =>
      _sessions[session.accountId] = session;

  @override
  Future<void> deleteSession(AccountId accountId) async =>
      _sessions.remove(accountId);

  @override
  Future<void> purge(AccountId accountId) async => _sessions.remove(accountId);
}

class _TariffIsolatingPortalClient extends FakePortalClient {
  final Map<AccountId, List<MealMenu>> menusByAccount = {};
  final Map<AccountId, int> bookableReadsByAccount = {};

  @override
  Future<BookableMenus> fetchBookableMenus(
    Session session, {
    int days = 7,
  }) async {
    bookableReadsByAccount[session.account] =
        (bookableReadsByAccount[session.account] ?? 0) + 1;
    final list = menusByAccount[session.account] ?? const [];
    return BookableMenus(
      dates: list.map((m) => m.date).toSet().toList()..sort(),
      menus: list,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Tuesday 2026-10-20 12:00 UTC; Thursday 2026-10-22 is open for lunch.
  final clock = FixedServerClock.now(DateTime.utc(2026, 10, 20, 12));
  final targetDate = DateTime.utc(2026, 10, 22);

  testWidgets(
    'multi-account menus stay isolated by tariff across table, BookingSheet, and chip switches',
    (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final portal = _TariffIsolatingPortalClient();
      final services = AppServices(
        bridge: PlatformBridge(),
        client: portal,
        sessions: SessionManager(
          client: portal,
          store: _PerAccountSessionStore(),
          solver: NoSolver(),
          clock: clock,
        ),
        credentialStore: MemorySecureStore(),
        plainStore: MemoryPlainStore(),
        clock: clock,
      );
      addTearDown(() => services.dispose());

      final state = AppState(
        accountStore: InMemoryAccountStore(),
        reminderConfigStore: InMemoryReminderConfigStore(),
        huntConfigStore: InMemoryHuntConfigStore(),
        mealStore: services.mealStore.store,
        menuStore: services.menuStore.store,
        clock: clock,
      );
      await state.upsertAccount(
        studentId: '400111111',
        alias: 'ابوالفضل شکفته',
      );
      await state.upsertAccount(
        studentId: '400222222',
        alias: 'پوریا مقسمی',
      );
      await state.load();

      final acc1 = state.accounts[0];
      final acc2 = state.accounts[1];
      state.selectReservationsAccount(acc1.id);

      portal.menusByAccount[acc1.id] = [
        MealMenu(
          date: targetDate,
          slot: MealSlot.lunch,
          halls: const [
            Hall(id: '1', name: 'مرکزی برادران'),
            Hall(id: '2', name: 'فنی برادران'),
          ],
          dishes: const [
            MenuOption(
              id: '64574',
              name: 'چلو مرغ زرندی,ماست',
              priceRial: 500000,
            ),
            MenuOption(
              id: '64576',
              name: 'شوید پلو با ماهی فیله,لیمو ترش, دلستر',
              priceRial: 350000,
            ),
          ],
          optionsByHall: const {
            '1': [
              MenuOption(
                id: '64574',
                name: 'چلو مرغ زرندی,ماست',
                priceRial: 500000,
              ),
              MenuOption(
                id: '64576',
                name: 'شوید پلو با ماهی فیله,لیمو ترش, دلستر',
                priceRial: 350000,
              ),
            ],
          },
          reservable: true,
        ),
      ];
      portal.menusByAccount[acc2.id] = [
        MealMenu(
          date: targetDate,
          slot: MealSlot.lunch,
          halls: const [
            Hall(id: '1', name: 'مرکزی برادران'),
            Hall(id: '2', name: 'فنی برادران'),
          ],
          dishes: const [
            MenuOption(
              id: '64574',
              name: 'چلو مرغ زرندی,ماست',
              priceRial: 350000,
            ),
            MenuOption(
              id: '64576',
              name: 'شوید پلو با ماهی فیله,لیمو ترش, دلستر',
              priceRial: 350000,
            ),
          ],
          optionsByHall: const {
            '1': [
              MenuOption(
                id: '64574',
                name: 'چلو مرغ زرندی,ماست',
                priceRial: 350000,
              ),
              MenuOption(
                id: '64576',
                name: 'شوید پلو با ماهی فیله,لیمو ترش, دلستر',
                priceRial: 350000,
              ),
            ],
          },
          reservable: true,
        ),
      ];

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

      // Multi-account startup auto-refresh must hydrate both accounts' menus.
      expect(portal.bookableReadsByAccount[acc1.id], greaterThanOrEqualTo(1));
      expect(portal.bookableReadsByAccount[acc2.id], greaterThanOrEqualTo(1));

      // Navigate to Reservations tab (acc1 is selected).
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('رزروها'),
        ),
      );
      await tester.pumpAndSettle();

      // Account 1 displays price range (۳۵٬۰۰۰ to ۵۰٬۰۰۰ Toman) in table.
      expect(find.text('از ۳۵٬۰۰۰ تومان'), findsOneWidget);
      expect(find.text('تا ۵۰٬۰۰۰ تومان'), findsOneWidget);

      // Open BookingSheet for Account 1 and verify both option prices.
      await tester.tap(find.byTooltip('رزرو این وعده'));
      await tester.pumpAndSettle();
      expect(find.byType(BookingSheet), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(BookingSheet),
          matching: find.text('۵۰٬۰۰۰ تومان'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(BookingSheet),
          matching: find.text('۳۵٬۰۰۰ تومان'),
        ),
        findsOneWidget,
      );

      // Close BookingSheet.
      Navigator.of(tester.element(find.byType(BookingSheet))).pop();
      await tester.pumpAndSettle();

      final readsAfterStartup = Map<AccountId, int>.from(
        portal.bookableReadsByAccount,
      );

      // Switch to Account 2 (پوریا مقسمی).
      await tester.tap(find.textContaining('پوریا مقسمی'));
      await tester.pumpAndSettle();

      // Account 2 shows single 35,000 Toman price (no 50,000 leak).
      expect(find.text('۳۵٬۰۰۰ تومان'), findsOneWidget);
      expect(find.text('از ۳۵٬۰۰۰ تومان'), findsNothing);
      expect(find.text('تا ۵۰٬۰۰۰ تومان'), findsNothing);

      // Open BookingSheet for Account 2: both dishes must be 35,000 Toman.
      await tester.tap(find.byTooltip('رزرو این وعده'));
      await tester.pumpAndSettle();
      expect(find.byType(BookingSheet), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(BookingSheet),
          matching: find.text('۳۵٬۰۰۰ تومان'),
        ),
        findsNWidgets(2),
      );
      expect(
        find.descendant(
          of: find.byType(BookingSheet),
          matching: find.text('۵۰٬۰۰۰ تومان'),
        ),
        findsNothing,
      );

      Navigator.of(tester.element(find.byType(BookingSheet))).pop();
      await tester.pumpAndSettle();

      // Switch back to Account 1: must restore 50,000 Toman from cache with zero new reads.
      await tester.tap(find.textContaining('ابوالفضل شکفته'));
      await tester.pumpAndSettle();

      expect(find.text('از ۳۵٬۰۰۰ تومان'), findsOneWidget);
      expect(find.text('تا ۵۰٬۰۰۰ تومان'), findsOneWidget);
      expect(portal.bookableReadsByAccount, readsAfterStartup);
    },
  );
}
