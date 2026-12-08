import 'package:bahonar_nut/core/auth/account_store.dart';
import 'package:bahonar_nut/core/meal/local_meal_store.dart';
import 'package:bahonar_nut/core/meal/meal_invariant.dart';
import 'package:bahonar_nut/core/meal/models.dart';
import 'package:bahonar_nut/core/shared/persian.dart';
import 'package:bahonar_nut/core/shared/time.dart';
import 'package:bahonar_nut/ui/app_state.dart';
import 'package:bahonar_nut/ui/features/reservations/batch_booking_sheet.dart';
import 'package:bahonar_nut/ui/features/reservations/reservation_table_model.dart';
import 'package:bahonar_nut/ui/features/reservations/reservations_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Sunday, 2026-10-18 12:00 UTC (15:30 portal-local).
  // Monday (2026-10-19) cutoff is Saturday 17:00 -> locked.
  // Tuesday (2026-10-20) cutoff is Sunday 17:00 -> reservable.
  // Wednesday (2026-10-21) cutoff is Monday 17:00 -> reservable.
  // Next Tuesday (2026-10-27) -> next week -> excluded from current week batch.
  final clock = FixedServerClock.now(DateTime.utc(2026, 10, 18, 12));

  Future<AppState> buildState({int initialBalance = 150000}) async {
    final state = AppState(
      accountStore: InMemoryAccountStore(),
      reminderConfigStore: InMemoryReminderConfigStore(),
      mealStore: LocalMealStore(),
    );
    await state.load();
    await state.upsertAccount(studentId: '400123456', alias: 'آرمین');
    final accountId = state.accounts.first.id;
    state.setBalance(accountId, initialBalance); // 15,000 Toman
    return state;
  }

  Widget wrap(Widget child) {
    return MaterialApp(
      locale: const Locale('fa', 'IR'),
      supportedLocales: const [Locale('fa', 'IR')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Directionality(textDirection: TextDirection.rtl, child: child),
    );
  }

  final monday = DateTime.utc(2026, 10, 19);
  final tuesday = DateTime.utc(2026, 10, 20);
  final wednesday = DateTime.utc(2026, 10, 21);
  final thursday = DateTime.utc(2026, 10, 22);
  final nextTuesday = DateTime.utc(2026, 10, 27);

  final testMenus = [
    MealMenu(
      date: monday,
      slot: MealSlot.lunch,
      halls: const [Hall(id: '1', name: 'سلف مرکزی')],
      dishes: const [
        MenuOption(id: '100', name: 'کباب کوبیده', priceRial: 300000),
      ],
      reservable: true,
    ),
    MealMenu(
      date: tuesday,
      slot: MealSlot.lunch,
      halls: const [Hall(id: '1', name: 'سلف مرکزی')],
      dishes: const [
        MenuOption(
          id: '101',
          name: 'چلو قورمه سبزی',
          priceRial: 200000,
        ), // 20,000 Toman
      ],
      reservable: true,
    ),
    MealMenu(
      date: wednesday,
      slot: MealSlot.lunch,
      halls: const [Hall(id: '1', name: 'سلف مرکزی')],
      dishes: const [
        MenuOption(
          id: '102',
          name: 'زرشک پلو با مرغ',
          priceRial: 250000,
        ), // 25,000 Toman
      ],
      reservable: true,
    ),
    MealMenu(
      date: thursday,
      slot: MealSlot.lunch,
      halls: const [Hall(id: '1', name: 'سلف مرکزی')],
      dishes: const [
        MenuOption(id: '103', name: 'ماکارونی', priceRial: 180000),
      ],
      reservable: true,
    ),
    MealMenu(
      date: nextTuesday,
      slot: MealSlot.lunch,
      halls: const [Hall(id: '1', name: 'سلف مرکزی')],
      dishes: const [
        MenuOption(id: '104', name: 'چلو جوجه کباب', priceRial: 350000),
      ],
      reservable: true,
    ),
  ];

  testWidgets(
    'Tapping batch button opens BatchBookingSheet directly with only current week bookable meals and updates deficit on removal',
    (tester) async {
      final state = await buildState(initialBalance: 150000); // 15,000 Toman
      final accountId = state.accounts.first.id;
      // Thursday is already held, so it must NOT appear in batch bookable list.
      state.mealStore.put(
        StoredMeal(
          accountId: accountId,
          date: thursday,
          slot: MealSlot.lunch,
          source: MealSource.weeklyReservation,
          capturedAt: DateTime.utc(2026, 10, 18),
          optionId: '103',
          dishName: 'ماکارونی',
          hallName: 'سلف مرکزی',
          priceRial: 180000,
        ),
      );

      int? capturedDeficit;
      List<MealRow>? capturedPendingRows;

      await tester.pumpWidget(
        wrap(
          ReservationsScreen(
            state: state,
            clock: clock,
            menus: testMenus,
            onTopUp: (deficit, {pendingRows}) {
              capturedDeficit = deficit;
              capturedPendingRows = pendingRows;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap batch reserve icon -> opens BatchBookingSheet directly
      final batchBtn = find.byTooltip('رزرو گروهی');
      expect(batchBtn, findsOneWidget);
      await tester.tap(batchBtn);
      await tester.pumpAndSettle();

      expect(find.byType(BatchBookingSheet), findsOneWidget);
      // Only Tuesday (200k) and Wednesday (250k) are bookable in the current week.
      // Monday is locked, Thursday is held, and nextTuesday is in next week.
      expect(find.text('رزرو دسته‌ای ۲ وعده'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(BatchBookingSheet),
          matching: find.text('کباب کوبیده'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(BatchBookingSheet),
          matching: find.text('ماکارونی'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(BatchBookingSheet),
          matching: find.text('چلو جوجه کباب'),
        ),
        findsNothing,
      );

      // Total 450,000 Rial - 150,000 Rial balance = 300,000 Rial deficit
      expect(
        find.text('کسری موجودی: ${formatTomanPersian(300000)}'),
        findsOneWidget,
      );
      expect(
        find.text('شارژ حساب (${formatTomanPersian(300000)}) و رزرو خودکار'),
        findsOneWidget,
      );

      // Remove Wednesday (250,000 Rial) from batch list -> remaining Tuesday (200,000 Rial) -> deficit 50,000 Rial
      await tester.tap(find.byTooltip('حذف از لیست رزرو گروهی').last);
      await tester.pumpAndSettle();

      expect(find.text('رزرو دسته‌ای ۱ وعده'), findsOneWidget);
      expect(
        find.text('کسری موجودی: ${formatTomanPersian(50000)}'),
        findsOneWidget,
      );
      expect(
        find.text('شارژ حساب (${formatTomanPersian(50000)}) و رزرو خودکار'),
        findsOneWidget,
      );

      // Tap top-up button and verify updated deficit and remaining row
      await tester.tap(
        find.text('شارژ حساب (${formatTomanPersian(50000)}) و رزرو خودکار'),
      );
      await tester.pumpAndSettle();

      expect(capturedDeficit, 50000);
      expect(capturedPendingRows, hasLength(1));
      expect(capturedPendingRows!.single.date, tuesday);
    },
  );
}
