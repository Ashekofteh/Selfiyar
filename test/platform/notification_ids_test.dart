/// The notification id bands.
///
/// ## The defect this pins
///
/// Android replaces a notification that is posted with an id already in use.
/// The hunt outcome and the basket-sale notice both used 4150, so a sale
/// returning credit could erase a hunt's result — or the reverse — and the
/// student would only ever see one of them.
///
/// The bands are declared once, in `NotificationIds`, and this test is what
/// keeps them apart: a new notice has to claim a free band instead of quietly
/// landing on one, and a per-account slot has to stay inside its own range.
library;

import 'package:bahonar_nut/background/hunt_entrypoint.dart';
import 'package:bahonar_nut/platform/basket_sale_monitor.dart';
import 'package:bahonar_nut/platform/hunt_service.dart';
import 'package:bahonar_nut/platform/notification_ids.dart';
import 'package:test/test.dart';

void main() {
  // Every range the app posts into, in one place. A single-id feature is a
  // one-wide range, so the overlap check treats every feature the same way.
  final bands = <String, (int, int)>{
    'the foreground service': (
      NotificationIds.foregroundService,
      NotificationIds.foregroundService,
    ),
    'the basket-sale notice': (
      NotificationIds.basketSale,
      NotificationIds.basketSale,
    ),
    'the lunch reminder': (
      NotificationIds.reminderLunch,
      NotificationIds.reminderLunch,
    ),
    'the evening reminder': (
      NotificationIds.reminderEvening,
      NotificationIds.reminderEvening,
    ),
    'the next-week nudge': (
      NotificationIds.reminderNudge,
      NotificationIds.reminderNudge,
    ),
    'hunt outcomes': (
      NotificationIds.huntOutcomeBase,
      NotificationIds.huntOutcomeBase + NotificationIds.perAccountSlots - 1,
    ),
    'hunt refusals': (
      NotificationIds.huntRefusalBase,
      NotificationIds.huntRefusalBase + NotificationIds.perAccountSlots - 1,
    ),
  };

  group('the notification id bands', () {
    test('do not overlap', () {
      final names = bands.keys.toList();
      for (var i = 0; i < names.length; i++) {
        for (var j = i + 1; j < names.length; j++) {
          final a = bands[names[i]]!;
          final b = bands[names[j]]!;
          expect(
            a.$1 <= b.$2 && b.$1 <= a.$2,
            isFalse,
            reason:
                '${names[i]} (${a.$1}–${a.$2}) and ${names[j]} '
                '(${b.$1}–${b.$2}) would replace each other',
          );
        }
      }
    });

    test('are all positive', () {
      // A negative id is accepted by Android — and posted as a notification of
      // its own, outside every band this file knows about.
      for (final entry in bands.entries) {
        expect(
          entry.value.$1,
          greaterThan(0),
          reason: '${entry.key} starts below zero',
        );
      }
    });

    test('hold the ids the features actually post', () {
      expect(BasketSaleMonitor.notificationId, NotificationIds.basketSale);

      for (final account in ['a', 'b', 'user-1', 'زهرا', 'حساب-۲']) {
        expect(
          HuntService.outcomeNotificationId(account),
          inInclusiveRange(
            NotificationIds.huntOutcomeBase,
            NotificationIds.huntOutcomeBase + NotificationIds.perAccountSlots - 1,
          ),
        );
        expect(
          refusalNotificationId(account),
          inInclusiveRange(
            NotificationIds.huntRefusalBase,
            NotificationIds.huntRefusalBase + NotificationIds.perAccountSlots - 1,
          ),
        );
      }
    });

    test('give each account its own outcome slot', () {
      // The band exists so two accounts hunting at once both get to report.
      final ids = {
        for (final account in ['a', 'b', 'c']) HuntService.outcomeNotificationId(
          account,
        ),
      };

      expect(
        ids.length,
        greaterThan(1),
        reason: 'concurrent accounts must not overwrite each other',
      );
    });

    test('keep every account slot inside the band', () {
      // `%` can be negative and `abs()` of the extreme negative hash stays
      // negative, so the arithmetic is checked rather than assumed.
      for (final account in ['a', 'é', 'حساب', '0', 'a-string-of-some-length']) {
        expect(
          NotificationIds.slotFor(account),
          inInclusiveRange(0, NotificationIds.perAccountSlots - 1),
        );
      }
    });
  });
}
