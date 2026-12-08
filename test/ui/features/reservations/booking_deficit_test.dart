import 'package:bahonar_nut/core/meal/models.dart';
import 'package:bahonar_nut/core/shared/persian.dart';
import 'package:bahonar_nut/ui/features/reservations/booking_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final date = DateTime(2026, 10, 25);
  const hall = Hall(id: '1', name: 'سلف مرکزی');
  final menu = MealMenu(
    date: date,
    slot: MealSlot.lunch,
    halls: const [hall],
    dishes: const [
      MenuOption(id: '101', name: 'چلو جوجه کباب', priceRial: 250000),
      MenuOption(id: '102', name: 'چلو قورمه سبزی', priceRial: 180000),
    ],
    reservable: true,
  );

  testWidgets(
    'BookingSheet renders deficit notice when balance is insufficient',
    (tester) async {
      int? requestedDeficit;
      MealOffering? requestedOffering;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BookingSheet(
              menu: menu,
              currentBalanceRial: 100000, // 10,000 Toman, meal is 25,000 Toman -> 15,000 Toman deficit
              onTopUp: (deficit, offering) {
                requestedDeficit = deficit;
                requestedOffering = offering;
              },
              onBook: (_) async => null,
            ),
          ),
        ),
      );

      // Tap first dish (250,000 Rial)
      await tester.tap(find.text('چلو جوجه کباب'));
      await tester.pumpAndSettle();

      // Deficit is 250,000 - 100,000 = 150,000 Rial (15,000 Toman).
      expect(
        find.text('کسری موجودی: ${formatTomanPersian(150000)}'),
        findsOneWidget,
      );
      expect(find.text('افزایش موجودی'), findsOneWidget);

      // Tap on top up
      await tester.tap(find.text('افزایش موجودی'));
      await tester.pumpAndSettle();

      expect(requestedDeficit, 150000);
      expect(requestedOffering, isNotNull);
      expect(requestedOffering?.option.id, '101');
      expect(requestedOffering?.option.name, 'چلو جوجه کباب');
    },
  );

  testWidgets(
    'BookingSheet deficit updates when choosing different priced dish',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BookingSheet(
              menu: menu,
              currentBalanceRial: 150000, // 15,000 Toman
              onBook: (_) async => null,
            ),
          ),
        ),
      );

      // Tap first dish 250,000 -> deficit 100,000
      await tester.tap(find.text('چلو جوجه کباب'));
      await tester.pumpAndSettle();
      expect(
        find.text('کسری موجودی: ${formatTomanPersian(100000)}'),
        findsOneWidget,
      );

      // Switch to second option 180,000 -> deficit 30,000
      await tester.tap(find.text('چلو قورمه سبزی'));
      await tester.pumpAndSettle();

      expect(
        find.text('کسری موجودی: ${formatTomanPersian(30000)}'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'BookingSheet does not show deficit notice when balance is sufficient',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BookingSheet(
              menu: menu,
              currentBalanceRial: 500000, // 50,000 Toman > 25,000 Toman
              onBook: (_) async => null,
            ),
          ),
        ),
      );

      await tester.tap(find.text('چلو جوجه کباب'));
      await tester.pumpAndSettle();

      expect(find.textContaining('کسری موجودی'), findsNothing);
      expect(find.text('افزایش موجودی'), findsNothing);
    },
  );

  testWidgets(
    'BookingSheet loads hall 2 dishes on demand, preserves dish choice by name, and submits hall 2 option id',
    (tester) async {
      const hallCentral = Hall(id: '1', name: 'مرکزی برادران');
      const hallTech = Hall(id: '2', name: 'فنی برادران');
      const hall1Dishes = [
        MenuOption(id: '64574', name: 'چلو اکبرجوجه', priceRial: 500000),
        MenuOption(id: '64576', name: 'شوید پلو', priceRial: 350000),
      ];
      const hall2Dishes = [
        MenuOption(id: '64639', name: 'چلو اکبرجوجه', priceRial: 500000),
        MenuOption(id: '64641', name: 'شوید پلو', priceRial: 350000),
      ];

      final hallMenu = MealMenu(
        date: date,
        slot: MealSlot.lunch,
        halls: const [hallCentral, hallTech],
        dishes: hall1Dishes,
        optionsByHall: const {'1': hall1Dishes},
        reservable: true,
      );

      MealOffering? bookedOffering;
      var loadCalls = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BookingSheet(
              menu: hallMenu,
              currentBalanceRial: 1000000,
              onLoadHallOptions: (hallId) async {
                loadCalls++;
                if (hallId == '2') return hall2Dishes;
                return null;
              },
              onBook: (offering) async {
                bookedOffering = offering;
                return null;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Choose شوید پلو in hall 1
      await tester.tap(find.text('شوید پلو'));
      await tester.pumpAndSettle();

      // Switch to فنی برادران
      await tester.tap(find.text('فنی برادران'));
      await tester.pumpAndSettle();

      expect(loadCalls, 1);
      expect(find.text('شوید پلو'), findsOneWidget);

      await tester.tap(find.text('ثبت رزرو'));
      await tester.pumpAndSettle();

      expect(bookedOffering, isNotNull);
      expect(bookedOffering!.hall.id, '2');
      expect(bookedOffering!.option.id, '64641');
      expect(bookedOffering!.option.name, 'شوید پلو');
    },
  );

  testWidgets(
    'BookingSheet shows error and recovers on retry when hall load fails',
    (tester) async {
      const hallCentral = Hall(id: '1', name: 'مرکزی برادران');
      const hallTech = Hall(id: '2', name: 'فنی برادران');
      const hall1Dishes = [
        MenuOption(id: '64574', name: 'چلو اکبرجوجه', priceRial: 500000),
      ];
      const hall2Dishes = [
        MenuOption(id: '64639', name: 'چلو اکبرجوجه', priceRial: 500000),
      ];

      final hallMenu = MealMenu(
        date: date,
        slot: MealSlot.lunch,
        halls: const [hallCentral, hallTech],
        dishes: hall1Dishes,
        optionsByHall: const {'1': hall1Dishes},
        reservable: true,
      );

      var attempts = 0;
      MealOffering? bookedOffering;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BookingSheet(
              menu: hallMenu,
              currentBalanceRial: 1000000,
              onLoadHallOptions: (hallId) async {
                attempts++;
                if (attempts == 1) {
                  throw Exception('network error');
                }
                return hall2Dishes;
              },
              onBook: (offering) async {
                bookedOffering = offering;
                return null;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('فنی برادران'));
      await tester.pumpAndSettle();

      expect(
        find.text('خطا در دریافت لیست غذای این سلف. اتصال را بررسی کنید.'),
        findsOneWidget,
      );
      expect(find.text('تلاش مجدد'), findsOneWidget);

      await tester.tap(find.text('تلاش مجدد'));
      await tester.pumpAndSettle();

      expect(find.text('چلو اکبرجوجه'), findsOneWidget);
      await tester.tap(find.text('ثبت رزرو'));
      await tester.pumpAndSettle();

      expect(bookedOffering, isNotNull);
      expect(bookedOffering!.hall.id, '2');
      expect(bookedOffering!.option.id, '64639');
    },
  );
}
