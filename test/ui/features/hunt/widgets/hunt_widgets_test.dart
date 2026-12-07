import 'package:bahonar_nut/core/hunt/hunt_config.dart';
import 'package:bahonar_nut/core/meal/models.dart';
import 'package:bahonar_nut/ui/features/hunt/widgets/hunt_preferences_cards.dart';
import 'package:bahonar_nut/ui/features/hunt/widgets/hunt_preflight_and_risk.dart';
import 'package:bahonar_nut/ui/features/hunt/widgets/hunt_status_cards.dart';
import 'package:bahonar_nut/ui/features/hunt/widgets/hunt_target_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Extracted hunt widgets', () {
    test('relativeDayTag computes Persian relative labels in UTC', () {
      final today = DateTime.utc(2026, 12, 1, 22, 0);
      expect(relativeDayTag(DateTime.utc(2026, 12, 1), today), 'امروز');
      expect(relativeDayTag(DateTime.utc(2026, 12, 2), today), 'فردا');
      expect(relativeDayTag(DateTime.utc(2026, 12, 3), today), 'پس‌فردا');
      expect(relativeDayTag(DateTime.utc(2026, 12, 4), today), isNull);
    });

    testWidgets('HuntBanner, HuntPeakNote, HuntDishesCard, and HuntPreflightCard render cleanly', (
      tester,
    ) async {
      HuntConfig config = HuntConfig(targetSlot: MealSlot.lunch);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  const HuntBanner(
                    icon: Icons.info_outline,
                    text: 'پیام نمونه',
                    background: Colors.teal,
                    foreground: Colors.white,
                  ),
                  const HuntPeakNote(slot: MealSlot.dinner),
                  HuntDateRow(
                    date: DateTime.utc(2026, 12, 2),
                    dates: [DateTime.utc(2026, 12, 2)],
                    slot: MealSlot.dinner,
                    today: DateTime.utc(2026, 12, 1),
                    onChanged: (_) {},
                  ),
                  HuntDishesCard(
                    config: config,
                    dishes: const [
                      HuntDishOption(
                        optionId: '100',
                        name: 'زرشک پلو',
                        priceRial: 250000,
                        halls: [Hall(id: '1', name: 'مرکزی')],
                      ),
                    ],
                    onChanged: (updated) => config = updated,
                  ),
                  HuntPreflightCard(
                    config: config,
                    summary: 'آماده',
                    refusal: null,
                    isRunning: false,
                    onStart: () {},
                    onStop: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('پیام نمونه'), findsOneWidget);
      expect(find.textContaining('بازه اوج شام'), findsOneWidget);
      expect(find.textContaining('فردا'), findsOneWidget);
      expect(find.text('زرشک پلو'), findsOneWidget);
      expect(find.text('آماده'), findsOneWidget);
    });
  });
}
