import 'dart:async';

import 'package:bahonar_nut/core/meal/models.dart';
import 'package:bahonar_nut/core/shared/persian.dart';
import 'package:bahonar_nut/ui/features/reservations/reservation_table_model.dart';
import 'package:bahonar_nut/ui/features/reservations/batch_booking_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final saturday = DateTime.utc(2026, 10, 24);
  final sunday = DateTime.utc(2026, 10, 25);

  final hallCentral = const Hall(id: '1', name: 'سلف مرکزی برادران');
  final hallEng = const Hall(id: '2', name: 'سلف مهندسی');

  final optQormeh = const MenuOption(
    id: '101',
    name: 'چلوخورشت سبزی',
    priceRial: 350000,
  ); // 35,000 Toman
  final optJoojeh = const MenuOption(
    id: '102',
    name: 'چلو جوجه کباب',
    priceRial: 500000,
  ); // 50,000 Toman
  final optFish = const MenuOption(
    id: '201',
    name: 'شوید پلو با تن ماهی',
    priceRial: 400000,
  ); // 40,000 Toman

  final testMenus = [
    MealMenu(
      date: saturday,
      slot: MealSlot.lunch,
      halls: [hallCentral, hallEng],
      dishes: [optQormeh, optJoojeh],
      reservable: true,
    ),
    MealMenu(
      date: sunday,
      slot: MealSlot.lunch,
      halls: [hallCentral, hallEng],
      dishes: [optFish],
      reservable: true,
    ),
  ];

  final rowSaturday = MealRow(
    date: saturday,
    slot: MealSlot.lunch,
    dishName: optQormeh.name,
    hallName: hallCentral.name,
    priceRial: optQormeh.priceRial,
    status: MealRowStatus.bookable,
  );

  final rowSunday = MealRow(
    date: sunday,
    slot: MealSlot.lunch,
    dishName: optFish.name,
    hallName: hallCentral.name,
    priceRial: optFish.priceRial,
    status: MealRowStatus.bookable,
  );

  Widget wrap(Widget child) {
    return MaterialApp(
      locale: const Locale('fa', 'IR'),
      supportedLocales: const [Locale('fa', 'IR')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(body: child),
      ),
    );
  }

  testWidgets(
    'BatchBookingSheet allows choosing dish and hall and confirms exact offerings',
    (tester) async {
      List<MealOffering>? confirmedOfferings;

      await tester.pumpWidget(
        wrap(
          BatchBookingSheet(
            menus: testMenus,
            selectedRows: [rowSaturday, rowSunday],
            currentBalanceRial: 1000000, // 100,000 Toman - plenty
            onConfirm: (offerings) async {
              confirmedOfferings = offerings;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify header and selected dishes are shown
      expect(find.text('رزرو دسته‌ای ۲ وعده'), findsOneWidget);
      expect(find.text('چلوخورشت سبزی'), findsOneWidget);
      expect(find.text('چلو جوجه کباب'), findsOneWidget);
      expect(find.text('شوید پلو با تن ماهی'), findsOneWidget);

      // Initial total is 35,000 + 40,000 = 75,000 Toman (750,000 Rial)
      expect(find.text(formatTomanPersian(750000)), findsWidgets);

      // Switch Saturday dish from Qormeh (35k) to Joojeh (50k)
      await tester.tap(find.text('چلو جوجه کباب'));
      await tester.pumpAndSettle();

      // Total should now be 50,000 + 40,000 = 90,000 Toman (900,000 Rial)
      expect(find.text(formatTomanPersian(900000)), findsWidgets);

      // Switch global hall to "سلف مهندسی"
      await tester.tap(find.widgetWithText(ChoiceChip, 'سلف مهندسی'));
      await tester.pumpAndSettle();

      // Confirm booking
      await tester.tap(find.text('تایید و ثبت رزرو (۲ وعده)'));
      await tester.pumpAndSettle();

      expect(confirmedOfferings, isNotNull);
      expect(confirmedOfferings!.length, 2);

      // Saturday offering must have Joojeh and Engineering hall
      final satOffering = confirmedOfferings!.firstWhere(
        (o) => o.date == saturday,
      );
      expect(satOffering.option.name, 'چلو جوجه کباب');
      expect(satOffering.option.priceRial, 500000);
      expect(satOffering.hall.name, 'سلف مهندسی');

      // Sunday offering must have Fish and Engineering hall
      final sunOffering = confirmedOfferings!.firstWhere(
        (o) => o.date == sunday,
      );
      expect(sunOffering.option.name, 'شوید پلو با تن ماهی');
      expect(sunOffering.hall.name, 'سلف مهندسی');
    },
  );

  testWidgets(
    'BatchBookingSheet handles deficit and directs to top up with pending offerings',
    (tester) async {
      int? capturedDeficit;
      List<MealOffering>? capturedOfferings;

      await tester.pumpWidget(
        wrap(
          BatchBookingSheet(
            menus: testMenus,
            selectedRows: [rowSaturday],
            currentBalanceRial:
                200000, // 20,000 Toman - deficit of 15,000 Toman (150,000 Rial)
            onConfirm: (_) async {},
            onTopUp: (deficit, offerings) {
              capturedDeficit = deficit;
              capturedOfferings = offerings;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('کسری موجودی: ${formatTomanPersian(150000)}'),
        findsOneWidget,
      );
      expect(
        find.text('شارژ حساب (${formatTomanPersian(150000)}) و رزرو خودکار'),
        findsOneWidget,
      );

      await tester.tap(
        find.text('شارژ حساب (${formatTomanPersian(150000)}) و رزرو خودکار'),
      );
      await tester.pumpAndSettle();

      expect(capturedDeficit, 150000);
      expect(capturedOfferings, isNotNull);
      expect(capturedOfferings!.single.option.name, 'چلوخورشت سبزی');
    },
  );

  testWidgets(
    'BatchBookingSheet sorts items chronologically ascending by date and slot',
    (tester) async {
      final rowSatBreakfast = MealRow(
        date: saturday,
        slot: MealSlot.breakfast,
        dishName: 'نیمرو',
        hallName: hallCentral.name,
        priceRial: 100000,
        status: MealRowStatus.bookable,
      );
      final rowSatLunch = MealRow(
        date: saturday,
        slot: MealSlot.lunch,
        dishName: optQormeh.name,
        hallName: hallCentral.name,
        priceRial: optQormeh.priceRial,
        status: MealRowStatus.bookable,
      );
      final rowSatDinner = MealRow(
        date: saturday,
        slot: MealSlot.dinner,
        dishName: 'ماکارونی',
        hallName: hallCentral.name,
        priceRial: 200000,
        status: MealRowStatus.bookable,
      );
      final rowSunLunch = MealRow(
        date: sunday,
        slot: MealSlot.lunch,
        dishName: optFish.name,
        hallName: hallCentral.name,
        priceRial: optFish.priceRial,
        status: MealRowStatus.bookable,
      );

      final menus = [
        MealMenu(
          date: saturday,
          slot: MealSlot.breakfast,
          halls: [hallCentral],
          dishes: const [
            MenuOption(id: '99', name: 'نیمرو', priceRial: 100000),
          ],
          reservable: true,
        ),
        MealMenu(
          date: saturday,
          slot: MealSlot.lunch,
          halls: [hallCentral],
          dishes: [optQormeh],
          reservable: true,
        ),
        MealMenu(
          date: saturday,
          slot: MealSlot.dinner,
          halls: [hallCentral],
          dishes: const [
            MenuOption(id: '88', name: 'ماکارونی', priceRial: 200000),
          ],
          reservable: true,
        ),
        MealMenu(
          date: sunday,
          slot: MealSlot.lunch,
          halls: [hallCentral],
          dishes: [optFish],
          reservable: true,
        ),
      ];

      List<MealOffering>? confirmedOfferings;

      // Pass them intentionally out-of-order: Sunday lunch, Saturday dinner, Saturday lunch, Saturday breakfast
      await tester.pumpWidget(
        wrap(
          BatchBookingSheet(
            menus: menus,
            selectedRows: [
              rowSunLunch,
              rowSatDinner,
              rowSatLunch,
              rowSatBreakfast,
            ],
            currentBalanceRial: 10000000,
            onConfirm: (offerings) async {
              confirmedOfferings = offerings;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Confirm booking
      await tester.tap(find.text('تایید و ثبت رزرو (۴ وعده)'));
      await tester.pumpAndSettle();

      expect(confirmedOfferings, isNotNull);
      expect(confirmedOfferings!.length, 4);

      // Verify strict chronological order
      expect(confirmedOfferings![0].date, saturday);
      expect(confirmedOfferings![0].slot, MealSlot.breakfast);

      expect(confirmedOfferings![1].date, saturday);
      expect(confirmedOfferings![1].slot, MealSlot.lunch);

      expect(confirmedOfferings![2].date, saturday);
      expect(confirmedOfferings![2].slot, MealSlot.dinner);

      expect(confirmedOfferings![3].date, sunday);
      expect(confirmedOfferings![3].slot, MealSlot.lunch);
    },
  );

  group('on-demand hall loading with realistic optionsByHall', () {
    const hall1SatDishes = [
      MenuOption(id: '64574', name: 'چلو اکبرجوجه', priceRial: 500000),
      MenuOption(id: '64576', name: 'شوید پلو', priceRial: 350000),
    ];
    const hall2SatDishes = [
      MenuOption(id: '64639', name: 'چلو اکبرجوجه', priceRial: 500000),
      MenuOption(id: '64641', name: 'شوید پلو', priceRial: 350000),
    ];
    const hall1SunDishes = [
      MenuOption(id: '64590', name: 'قیمه نثار', priceRial: 400000),
      MenuOption(id: '64592', name: 'عدس پلو', priceRial: 250000),
    ];
    const hall2SunDishes = [
      MenuOption(id: '64690', name: 'قیمه نثار', priceRial: 400000),
      MenuOption(id: '64692', name: 'عدس پلو', priceRial: 250000),
    ];

    final hall1OnlyMenus = [
      MealMenu(
        date: saturday,
        slot: MealSlot.lunch,
        halls: [hallCentral, hallEng],
        dishes: hall1SatDishes,
        optionsByHall: const {'1': hall1SatDishes},
        reservable: true,
      ),
      MealMenu(
        date: sunday,
        slot: MealSlot.lunch,
        halls: [hallCentral, hallEng],
        dishes: hall1SunDishes,
        optionsByHall: const {'1': hall1SunDishes},
        reservable: true,
      ),
    ];

    final realisticSatRow = MealRow(
      date: saturday,
      slot: MealSlot.lunch,
      dishName: hall1SatDishes.first.name,
      hallName: hallCentral.name,
      priceRial: hall1SatDishes.first.priceRial,
      status: MealRowStatus.bookable,
    );
    final realisticSunRow = MealRow(
      date: sunday,
      slot: MealSlot.lunch,
      dishName: hall1SunDishes.first.name,
      hallName: hallCentral.name,
      priceRial: hall1SunDishes.first.priceRial,
      status: MealRowStatus.bookable,
    );

    testWidgets(
      'switching single meal dropdown loads hall 2 dishes, preserves dish choice by name, updates price/deficit, and confirms hall 2 ID',
      (tester) async {
        final completer = Completer<Map<MealRef, List<MenuOption>>>();
        final requestedCalls = <(List<MealRef>, HallId)>[];
        List<MealOffering>? confirmedOfferings;

        await tester.pumpWidget(
          wrap(
            BatchBookingSheet(
              menus: hall1OnlyMenus,
              selectedRows: [realisticSatRow],
              currentBalanceRial: 300000, // 30k Toman
              onConfirm: (offerings) async {
                confirmedOfferings = offerings;
              },
              onLoadHallOptions: (meals, hallId) {
                requestedCalls.add((meals, hallId));
                return completer.future;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Pick second dish in hall 1 (شوید پلو, 35,000 Toman -> 5,000 Toman deficit)
        await tester.tap(find.text('شوید پلو'));
        await tester.pumpAndSettle();
        expect(
          find.text('کسری موجودی: ${formatTomanPersian(50000)}'),
          findsOneWidget,
        );

        // Switch per-meal dropdown from مرکزی to سلف مهندسی (id '2')
        await tester.tap(find.byType(DropdownButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('سلف مهندسی').last);
        await tester.pump();

        expect(
          find.text('در حال دریافت لیست غذای این سلف...'),
          findsOneWidget,
        );
        expect(requestedCalls, hasLength(1));
        expect(requestedCalls.single.$2, '2');
        expect(
          requestedCalls.single.$1,
          [MealRef(date: saturday, slot: MealSlot.lunch)],
        );

        // While loading, action button is disabled
        final loadingButton = tester.widget<FilledButton>(
          find.byType(FilledButton),
        );
        expect(loadingButton.onPressed, isNull);

        completer.complete({
          MealRef(date: saturday, slot: MealSlot.lunch): hall2SatDishes,
        });
        await tester.pumpAndSettle();

        // Loading finished, dishes visible, شوید پلو preserved by normalized name
        expect(find.text('در حال دریافت لیست غذای این سلف...'), findsNothing);
        expect(find.text('شوید پلو'), findsOneWidget);
        expect(find.text('چلو اکبرجوجه'), findsOneWidget);
        expect(
          find.text('کسری موجودی: ${formatTomanPersian(50000)}'),
          findsOneWidget,
        );

        // Switching balance up via fresh widget with plenty of balance or confirm with deficit/enough balance
        // Let's pump a fresh test with enough balance? Actually let's check via onTopUp or switch back?
        // Instead let's test confirm with sufficient balance in the global chip test, or here let's switch to چلو اکبرجوجه then confirm? Wait balance is 300k < 350k, so button is TopUp! Let's verify TopUp passes hall 2's real option ID 64641.
        await tester.pumpWidget(
          wrap(
            BatchBookingSheet(
              menus: hall1OnlyMenus,
              selectedRows: [realisticSatRow],
              currentBalanceRial: 1000000,
              onConfirm: (offerings) async {
                confirmedOfferings = offerings;
              },
              onLoadHallOptions: (meals, hallId) async => {
                MealRef(date: saturday, slot: MealSlot.lunch): hall2SatDishes,
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('شوید پلو'));
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('سلف مهندسی').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('تایید و ثبت رزرو (۱ وعده)'));
        await tester.pumpAndSettle();

        expect(confirmedOfferings, hasLength(1));
        expect(confirmedOfferings!.single.hall.id, '2');
        expect(confirmedOfferings!.single.option.id, '64641');
        expect(confirmedOfferings!.single.option.name, 'شوید پلو');
      },
    );

    testWidgets(
      'global hall chip batches all missing rows into one request and caches across switches',
      (tester) async {
        final calls = <(List<MealRef>, HallId)>[];
        List<MealOffering>? confirmedOfferings;

        await tester.pumpWidget(
          wrap(
            BatchBookingSheet(
              menus: hall1OnlyMenus,
              selectedRows: [realisticSatRow, realisticSunRow],
              currentBalanceRial: 5000000,
              onConfirm: (offerings) async {
                confirmedOfferings = offerings;
              },
              onLoadHallOptions: (meals, hallId) async {
                calls.add((meals, hallId));
                return {
                  MealRef(date: saturday, slot: MealSlot.lunch): hall2SatDishes,
                  MealRef(date: sunday, slot: MealSlot.lunch): hall2SunDishes,
                };
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Pick second dish on Sunday (عدس پلو) before switching hall
        await tester.ensureVisible(find.text('عدس پلو'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('عدس پلو'));
        await tester.pumpAndSettle();

        // Tap global ChoiceChip for سلف مهندسی
        await tester.tap(find.widgetWithText(ChoiceChip, 'سلف مهندسی'));
        await tester.pumpAndSettle();

        expect(calls, hasLength(1));
        expect(calls.single.$2, '2');
        expect(calls.single.$1, [
          MealRef(date: saturday, slot: MealSlot.lunch),
          MealRef(date: sunday, slot: MealSlot.lunch),
        ]);

        // Switch back to central and then back to engineering: 0 extra calls!
        await tester.tap(find.widgetWithText(ChoiceChip, 'سلف مرکزی برادران'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ChoiceChip, 'سلف مهندسی'));
        await tester.pumpAndSettle();

        expect(calls, hasLength(1));

        await tester.tap(find.text('تایید و ثبت رزرو (۲ وعده)'));
        await tester.pumpAndSettle();

        expect(confirmedOfferings, hasLength(2));
        expect(confirmedOfferings![0].hall.id, '2');
        expect(confirmedOfferings![0].option.id, '64639');
        expect(confirmedOfferings![1].hall.id, '2');
        expect(confirmedOfferings![1].option.id, '64692');
      },
    );

    testWidgets(
      'failed hall load shows error and retry recovers cleanly',
      (tester) async {
        var attempt = 0;
        List<MealOffering>? confirmedOfferings;

        await tester.pumpWidget(
          wrap(
            BatchBookingSheet(
              menus: hall1OnlyMenus,
              selectedRows: [realisticSatRow],
              currentBalanceRial: 1000000,
              onConfirm: (offerings) async {
                confirmedOfferings = offerings;
              },
              onLoadHallOptions: (meals, hallId) async {
                attempt++;
                if (attempt == 1) {
                  throw Exception('network failed');
                }
                return {
                  MealRef(date: saturday, slot: MealSlot.lunch): hall2SatDishes,
                };
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(ChoiceChip, 'سلف مهندسی'));
        await tester.pumpAndSettle();

        expect(
          find.text('خطا در دریافت لیست غذای این سلف. اتصال را بررسی کنید.'),
          findsOneWidget,
        );
        expect(find.text('تلاش مجدد'), findsOneWidget);

        // Confirm disabled while error exists
        final errButton = tester.widget<FilledButton>(
          find.byType(FilledButton),
        );
        expect(errButton.onPressed, isNull);

        await tester.tap(find.text('تلاش مجدد'));
        await tester.pumpAndSettle();

        expect(find.text('چلو اکبرجوجه'), findsOneWidget);
        expect(find.text('شوید پلو'), findsOneWidget);

        await tester.tap(find.text('تایید و ثبت رزرو (۱ وعده)'));
        await tester.pumpAndSettle();

        expect(confirmedOfferings, hasLength(1));
        expect(confirmedOfferings!.single.hall.id, '2');
        expect(confirmedOfferings!.single.option.id, '64639');
      },
    );

    testWidgets(
      'stale hall fetch response does not overwrite user switching back to hall 1',
      (tester) async {
        final hall2Completer = Completer<Map<MealRef, List<MenuOption>>>();
        var loadCount = 0;
        List<MealOffering>? confirmedOfferings;

        await tester.pumpWidget(
          wrap(
            BatchBookingSheet(
              menus: hall1OnlyMenus,
              selectedRows: [realisticSatRow],
              currentBalanceRial: 1000000,
              onConfirm: (offerings) async {
                confirmedOfferings = offerings;
              },
              onLoadHallOptions: (meals, hallId) {
                loadCount++;
                return hall2Completer.future;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Pick شوید پلو in Hall 1, switch to Hall 2 (starts async load), then immediately back to Hall 1
        await tester.tap(find.text('شوید پلو'));
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(ChoiceChip, 'سلف مهندسی'));
        await tester.pump();
        expect(find.text('در حال دریافت لیست غذای این سلف...'), findsOneWidget);

        await tester.tap(find.widgetWithText(ChoiceChip, 'سلف مرکزی برادران'));
        await tester.pumpAndSettle();

        // Now resolve the stale Hall 2 request
        hall2Completer.complete({
          MealRef(date: saturday, slot: MealSlot.lunch): hall2SatDishes,
        });
        await tester.pumpAndSettle();

        // Hall 1 must remain selected (choicechip & option id 64576)
        await tester.tap(find.text('تایید و ثبت رزرو (۱ وعده)'));
        await tester.pumpAndSettle();

        expect(confirmedOfferings, hasLength(1));
        expect(confirmedOfferings!.single.hall.id, '1');
        expect(confirmedOfferings!.single.option.id, '64576');
        expect(loadCount, 1);
      },
    );

    testWidgets(
      'when onLoadHallOptions is null and hall is unread, shows unread notice and keeps confirm disabled',
      (tester) async {
        await tester.pumpWidget(
          wrap(
            BatchBookingSheet(
              menus: hall1OnlyMenus,
              selectedRows: [realisticSatRow],
              currentBalanceRial: 1000000,
              onConfirm: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(ChoiceChip, 'سلف مهندسی'));
        await tester.pumpAndSettle();

        expect(
          find.text('لیست غذای این سلف خوانده نشده است.'),
          findsOneWidget,
        );
        final confirmBtn = tester.widget<FilledButton>(
          find.byType(FilledButton),
        );
        expect(confirmBtn.onPressed, isNull);
      },
    );
  });

  group('removing meals from batch list', () {
    testWidgets(
      'removing a meal updates header count, total price in real time, and confirmed offerings',
      (tester) async {
        List<MealOffering>? confirmedOfferings;

        await tester.pumpWidget(
          wrap(
            BatchBookingSheet(
              menus: testMenus,
              selectedRows: [rowSaturday, rowSunday],
              currentBalanceRial: 1000000,
              onConfirm: (offerings) async {
                confirmedOfferings = offerings;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('رزرو دسته‌ای ۲ وعده'), findsOneWidget);
        expect(find.text(formatTomanPersian(750000)), findsWidgets);
        expect(find.text('تایید و ثبت رزرو (۲ وعده)'), findsOneWidget);

        final removeButtons = find.byTooltip('حذف از لیست رزرو گروهی');
        expect(removeButtons, findsNWidgets(2));

        // Remove Saturday (350,000 Rial)
        await tester.tap(removeButtons.first);
        await tester.pumpAndSettle();

        expect(find.text('رزرو دسته‌ای ۱ وعده'), findsOneWidget);
        expect(find.text('چلوخورشت سبزی'), findsNothing);
        expect(find.text('شوید پلو با تن ماهی'), findsOneWidget);
        // Total immediately updates to 40,000 Toman (400,000 Rial)
        expect(find.text(formatTomanPersian(400000)), findsWidgets);
        expect(find.text('تایید و ثبت رزرو (۱ وعده)'), findsOneWidget);

        await tester.tap(find.text('تایید و ثبت رزرو (۱ وعده)'));
        await tester.pumpAndSettle();

        expect(confirmedOfferings, hasLength(1));
        expect(confirmedOfferings!.single.date, sunday);
        expect(confirmedOfferings!.single.option.id, optFish.id);
      },
    );

    testWidgets(
      'removing a meal updates deficit and passes updated deficit and offerings to onTopUp',
      (tester) async {
        int? capturedDeficit;
        List<MealOffering>? capturedTopUpOfferings;

        await tester.pumpWidget(
          wrap(
            BatchBookingSheet(
              menus: testMenus,
              selectedRows: [rowSaturday, rowSunday],
              currentBalanceRial: 200000,
              onConfirm: (_) async {},
              onTopUp: (deficit, offerings) {
                capturedDeficit = deficit;
                capturedTopUpOfferings = offerings;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('کسری موجودی: ${formatTomanPersian(550000)}'),
          findsOneWidget,
        );

        await tester.tap(find.byTooltip('حذف از لیست رزرو گروهی').first);
        await tester.pumpAndSettle();

        expect(
          find.text('کسری موجودی: ${formatTomanPersian(200000)}'),
          findsOneWidget,
        );
        expect(
          find.text('شارژ حساب (${formatTomanPersian(200000)}) و رزرو خودکار'),
          findsOneWidget,
        );

        await tester.tap(
          find.text('شارژ حساب (${formatTomanPersian(200000)}) و رزرو خودکار'),
        );
        await tester.pumpAndSettle();

        expect(capturedDeficit, 200000);
        expect(capturedTopUpOfferings, hasLength(1));
        expect(capturedTopUpOfferings!.single.date, sunday);
      },
    );

    testWidgets(
      'removing a meal hides deficit banner and switches top-up button to confirm when deficit is eliminated',
      (tester) async {
        List<MealOffering>? confirmedOfferings;

        await tester.pumpWidget(
          wrap(
            BatchBookingSheet(
              menus: testMenus,
              selectedRows: [rowSaturday, rowSunday],
              currentBalanceRial: 450000,
              onConfirm: (offerings) async {
                confirmedOfferings = offerings;
              },
              onTopUp: (_, _) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('کسری موجودی: ${formatTomanPersian(300000)}'),
          findsOneWidget,
        );

        await tester.tap(find.byTooltip('حذف از لیست رزرو گروهی').first);
        await tester.pumpAndSettle();

        expect(find.textContaining('کسری موجودی'), findsNothing);
        expect(find.text('تایید و ثبت رزرو (۱ وعده)'), findsOneWidget);

        await tester.tap(find.text('تایید و ثبت رزرو (۱ وعده)'));
        await tester.pumpAndSettle();

        expect(confirmedOfferings, hasLength(1));
        expect(confirmedOfferings!.single.date, sunday);
      },
    );

    testWidgets(
      'removing all meals shows empty state, sets total to zero, hides deficit, and disables confirm',
      (tester) async {
        await tester.pumpWidget(
          wrap(
            BatchBookingSheet(
              menus: testMenus,
              selectedRows: [rowSaturday, rowSunday],
              currentBalanceRial: 100000,
              onConfirm: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('حذف از لیست رزرو گروهی').first);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('حذف از لیست رزرو گروهی').first);
        await tester.pumpAndSettle();

        expect(find.text('رزرو دسته‌ای ۰ وعده'), findsOneWidget);
        expect(
          find.text('وعده‌ای در لیست رزرو باقی نمانده است.'),
          findsOneWidget,
        );
        expect(find.text(formatTomanPersian(0)), findsOneWidget);
        expect(find.textContaining('کسری موجودی'), findsNothing);
        expect(find.text('تایید و ثبت رزرو (۰ وعده)'), findsOneWidget);

        final confirmBtn = tester.widget<FilledButton>(
          find.byType(FilledButton),
        );
        expect(confirmBtn.onPressed, isNull);
      },
    );

    testWidgets(
      'removing a meal while hall options are loading unblocks remaining meals and ignores stale fetch completion',
      (tester) async {
        final hall2Completer = Completer<Map<MealRef, List<MenuOption>>>();
        List<MealOffering>? confirmedOfferings;

        final hall1SunDishes = [
          const MenuOption(id: '64590', name: 'قیمه نثار', priceRial: 400000),
        ];
        final menusWithUnreadSatHall2 = [
          MealMenu(
            date: saturday,
            slot: MealSlot.lunch,
            halls: [hallCentral, hallEng],
            dishes: [optQormeh],
            optionsByHall: {
              '1': [optQormeh],
            },
            reservable: true,
          ),
          MealMenu(
            date: sunday,
            slot: MealSlot.lunch,
            halls: [hallCentral, hallEng],
            dishes: hall1SunDishes,
            optionsByHall: {'1': hall1SunDishes, '2': hall1SunDishes},
            reservable: true,
          ),
        ];

        await tester.pumpWidget(
          wrap(
            BatchBookingSheet(
              menus: menusWithUnreadSatHall2,
              selectedRows: [rowSaturday, rowSunday],
              currentBalanceRial: 1000000,
              onConfirm: (offerings) async {
                confirmedOfferings = offerings;
              },
              onLoadHallOptions: (_, _) => hall2Completer.future,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch Saturday's per-meal hall to سلف مهندسی (triggers loading for Saturday)
        await tester.tap(find.byType(DropdownButton<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('سلف مهندسی').last);
        await tester.pump();

        expect(
          find.text('در حال دریافت لیست غذای این سلف...'),
          findsOneWidget,
        );
        expect(
          tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNull,
        );

        // Remove the loading Saturday meal
        await tester.tap(find.byTooltip('حذف از لیست رزرو گروهی').first);
        await tester.pumpAndSettle();

        // Loading is cleared and confirm becomes enabled immediately
        expect(find.text('در حال دریافت لیست غذای این سلف...'), findsNothing);
        expect(find.text(formatTomanPersian(400000)), findsWidgets);
        expect(
          tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNotNull,
        );

        // Complete stale fetch for Saturday
        hall2Completer.complete({
          MealRef(date: saturday, slot: MealSlot.lunch): [optJoojeh],
        });
        await tester.pumpAndSettle();

        // Total and offerings remain unaffected by stale completion
        expect(find.text('رزرو دسته‌ای ۱ وعده'), findsOneWidget);
        expect(find.text(formatTomanPersian(400000)), findsWidgets);

        await tester.tap(find.text('تایید و ثبت رزرو (۱ وعده)'));
        await tester.pumpAndSettle();

        expect(confirmedOfferings, hasLength(1));
        expect(confirmedOfferings!.single.date, sunday);
        expect(confirmedOfferings!.single.option.id, '64590');
      },
    );
  });

  group('slot filter chips and undo restore', () {
    testWidgets(
      'slot filter chips exclude and restore an entire slot with real-time total update, and hide when only one slot exists',
      (tester) async {
        // Single-slot case: chips must not be shown
        await tester.pumpWidget(
          wrap(
            BatchBookingSheet(
              menus: testMenus,
              selectedRows: [rowSaturday, rowSunday],
              currentBalanceRial: 1000000,
              onConfirm: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(FilterChip), findsNothing);

        // Multi-slot case: breakfast (2), lunch (1), dinner (1)
        final rowSatBreakfast = MealRow(
          date: saturday,
          slot: MealSlot.breakfast,
          dishName: 'نیمرو',
          hallName: hallCentral.name,
          priceRial: 100000,
          status: MealRowStatus.bookable,
        );
        final rowSatDinner = MealRow(
          date: saturday,
          slot: MealSlot.dinner,
          dishName: 'ماکارونی',
          hallName: hallCentral.name,
          priceRial: 200000,
          status: MealRowStatus.bookable,
        );
        final rowSunBreakfast = MealRow(
          date: sunday,
          slot: MealSlot.breakfast,
          dishName: 'پنیر و کره',
          hallName: hallCentral.name,
          priceRial: 100000,
          status: MealRowStatus.bookable,
        );
        final multiSlotMenus = [
          MealMenu(
            date: saturday,
            slot: MealSlot.breakfast,
            halls: [hallCentral],
            dishes: const [
              MenuOption(id: '99', name: 'نیمرو', priceRial: 100000),
            ],
            reservable: true,
          ),
          MealMenu(
            date: saturday,
            slot: MealSlot.lunch,
            halls: [hallCentral],
            dishes: [optQormeh],
            reservable: true,
          ),
          MealMenu(
            date: saturday,
            slot: MealSlot.dinner,
            halls: [hallCentral],
            dishes: const [
              MenuOption(id: '88', name: 'ماکارونی', priceRial: 200000),
            ],
            reservable: true,
          ),
          MealMenu(
            date: sunday,
            slot: MealSlot.breakfast,
            halls: [hallCentral],
            dishes: const [
              MenuOption(id: '77', name: 'پنیر و کره', priceRial: 100000),
            ],
            reservable: true,
          ),
        ];

        List<MealOffering>? confirmedOfferings;

        await tester.pumpWidget(
          wrap(
            BatchBookingSheet(
              key: const ValueKey('multi-slot-sheet'),
              menus: multiSlotMenus,
              selectedRows: [
                rowSatBreakfast,
                rowSaturday,
                rowSatDinner,
                rowSunBreakfast,
              ],
              currentBalanceRial: 10000000,
              onConfirm: (offerings) async {
                confirmedOfferings = offerings;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.widgetWithText(FilterChip, 'صبحانه (۲)'), findsOneWidget);
        expect(find.widgetWithText(FilterChip, 'ناهار (۱)'), findsOneWidget);
        expect(find.widgetWithText(FilterChip, 'شام (۱)'), findsOneWidget);
        expect(find.text(formatTomanPersian(750000)), findsWidgets);

        // Toggle off breakfast slot
        await tester.tap(find.widgetWithText(FilterChip, 'صبحانه (۲)'));
        await tester.pumpAndSettle();

        expect(find.text('رزرو دسته‌ای ۲ وعده'), findsOneWidget);
        expect(find.text(formatTomanPersian(550000)), findsWidgets);
        expect(find.widgetWithText(FilterChip, 'صبحانه'), findsOneWidget);
        expect(find.text('۲ وعده صبحانه حذف شد'), findsOneWidget);
        expect(find.text('نیمرو'), findsNothing);
        expect(find.text('پنیر و کره'), findsNothing);

        // Toggle breakfast slot back on
        await tester.tap(find.widgetWithText(FilterChip, 'صبحانه'));
        await tester.pumpAndSettle();

        expect(find.text('رزرو دسته‌ای ۴ وعده'), findsOneWidget);
        expect(find.text(formatTomanPersian(750000)), findsWidgets);
        expect(find.widgetWithText(FilterChip, 'صبحانه (۲)'), findsOneWidget);
        expect(find.text('بازگردانی'), findsNothing);

        await tester.tap(find.text('تایید و ثبت رزرو (۴ وعده)'));
        await tester.pumpAndSettle();

        expect(confirmedOfferings, hasLength(4));
        expect(confirmedOfferings![0].slot, MealSlot.breakfast);
        expect(confirmedOfferings![1].slot, MealSlot.lunch);
        expect(confirmedOfferings![2].slot, MealSlot.dinner);
        expect(confirmedOfferings![3].slot, MealSlot.breakfast);
      },
    );

    testWidgets(
      'inline undo restores removed meal with its previously chosen dish and updates total immediately',
      (tester) async {
        List<MealOffering>? confirmedOfferings;

        await tester.pumpWidget(
          wrap(
            BatchBookingSheet(
              menus: testMenus,
              selectedRows: [rowSaturday, rowSunday],
              currentBalanceRial: 1000000,
              onConfirm: (offerings) async {
                confirmedOfferings = offerings;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Choose Joojeh (500,000 Rial) for Saturday -> total 900,000 Rial
        await tester.tap(find.text('چلو جوجه کباب'));
        await tester.pumpAndSettle();
        expect(find.text(formatTomanPersian(900000)), findsWidgets);

        // Remove Saturday -> total drops to 400,000 Rial and undo strip appears
        await tester.tap(find.byTooltip('حذف از لیست رزرو گروهی').first);
        await tester.pumpAndSettle();

        expect(find.text('رزرو دسته‌ای ۱ وعده'), findsOneWidget);
        expect(find.text(formatTomanPersian(400000)), findsWidgets);
        expect(find.text('بازگردانی'), findsOneWidget);

        // Tap inline undo
        await tester.tap(find.text('بازگردانی'));
        await tester.pumpAndSettle();

        expect(find.text('رزرو دسته‌ای ۲ وعده'), findsOneWidget);
        expect(find.text(formatTomanPersian(900000)), findsWidgets);
        expect(find.text('بازگردانی'), findsNothing);

        await tester.tap(find.text('تایید و ثبت رزرو (۲ وعده)'));
        await tester.pumpAndSettle();

        expect(confirmedOfferings, hasLength(2));
        expect(confirmedOfferings![0].date, saturday);
        expect(confirmedOfferings![0].option.id, optJoojeh.id);
        expect(confirmedOfferings![1].date, sunday);
        expect(confirmedOfferings![1].option.id, optFish.id);
      },
    );

    testWidgets(
      'empty-state restore all button restores all removed meals and re-enables confirm',
      (tester) async {
        await tester.pumpWidget(
          wrap(
            BatchBookingSheet(
              menus: testMenus,
              selectedRows: [rowSaturday, rowSunday],
              currentBalanceRial: 1000000,
              onConfirm: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('حذف از لیست رزرو گروهی').first);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('حذف از لیست رزرو گروهی').first);
        await tester.pumpAndSettle();

        expect(
          find.text('وعده‌ای در لیست رزرو باقی نمانده است.'),
          findsOneWidget,
        );
        expect(find.text('بازگردانی همه وعده‌ها'), findsOneWidget);
        expect(
          tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNull,
        );

        await tester.tap(find.text('بازگردانی همه وعده‌ها'));
        await tester.pumpAndSettle();

        expect(find.text('رزرو دسته‌ای ۲ وعده'), findsOneWidget);
        expect(find.text(formatTomanPersian(750000)), findsWidgets);
        expect(
          tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNotNull,
        );
      },
    );

    testWidgets(
      'inline undo restores all meals removed by a slot filter chip toggle',
      (tester) async {
        final rowSatBreakfast = MealRow(
          date: saturday,
          slot: MealSlot.breakfast,
          dishName: 'نیمرو',
          hallName: hallCentral.name,
          priceRial: 100000,
          status: MealRowStatus.bookable,
        );
        final rowSunBreakfast = MealRow(
          date: sunday,
          slot: MealSlot.breakfast,
          dishName: 'پنیر و کره',
          hallName: hallCentral.name,
          priceRial: 100000,
          status: MealRowStatus.bookable,
        );
        final menus = [
          MealMenu(
            date: saturday,
            slot: MealSlot.breakfast,
            halls: [hallCentral],
            dishes: const [
              MenuOption(id: '99', name: 'نیمرو', priceRial: 100000),
            ],
            reservable: true,
          ),
          MealMenu(
            date: saturday,
            slot: MealSlot.lunch,
            halls: [hallCentral],
            dishes: [optQormeh],
            reservable: true,
          ),
          MealMenu(
            date: sunday,
            slot: MealSlot.breakfast,
            halls: [hallCentral],
            dishes: const [
              MenuOption(id: '77', name: 'پنیر و کره', priceRial: 100000),
            ],
            reservable: true,
          ),
        ];

        await tester.pumpWidget(
          wrap(
            BatchBookingSheet(
              menus: menus,
              selectedRows: [rowSatBreakfast, rowSaturday, rowSunBreakfast],
              currentBalanceRial: 1000000,
              onConfirm: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(formatTomanPersian(550000)), findsWidgets);

        await tester.tap(find.widgetWithText(FilterChip, 'صبحانه (۲)'));
        await tester.pumpAndSettle();

        expect(find.text('رزرو دسته‌ای ۱ وعده'), findsOneWidget);
        expect(find.text('۲ وعده صبحانه حذف شد'), findsOneWidget);
        expect(find.text(formatTomanPersian(350000)), findsWidgets);

        await tester.tap(find.text('بازگردانی'));
        await tester.pumpAndSettle();

        expect(find.text('رزرو دسته‌ای ۳ وعده'), findsOneWidget);
        expect(find.text(formatTomanPersian(550000)), findsWidgets);
        expect(find.text('بازگردانی'), findsNothing);
      },
    );
  });
}
