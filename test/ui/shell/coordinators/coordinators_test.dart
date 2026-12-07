import 'dart:async';

import 'package:bahonar_nut/core/hunt/hunt_config.dart';
import 'package:bahonar_nut/core/meal/models.dart';
import 'package:bahonar_nut/ui/shell/coordinators/shell_host.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AsyncMutex', () {
    test('serializes concurrent operations strictly in arrival order', () async {
      final mutex = AsyncMutex();
      final events = <String>[];
      final gate1 = Completer<void>();

      final f1 = mutex.protect(() async {
        events.add('start-1');
        await gate1.future;
        events.add('end-1');
        return 1;
      });

      final f2 = mutex.protect(() async {
        events.add('start-2');
        events.add('end-2');
        return 2;
      });

      await Future<void>.delayed(Duration.zero);
      expect(events, ['start-1']);

      gate1.complete();
      expect(await f1, 1);
      expect(await f2, 2);
      expect(events, ['start-1', 'end-1', 'start-2', 'end-2']);
    });

    test('releases lock when protected action throws', () async {
      final mutex = AsyncMutex();

      await expectLater(
        mutex.protect(() async => throw StateError('boom')),
        throwsStateError,
      );

      final result = await mutex.protect(() async => 'recovered');
      expect(result, 'recovered');
    });
  });

  group('PendingUserAction expiry', () {
    test('expires after 15 minutes or on >1 minute backwards clock drift', () {
      final createdAt = DateTime(2026, 12, 1, 12, 0);
      final action = PendingHuntEnableAction(
        accountId: 'acc-1',
        createdAt: createdAt,
        config: HuntConfig(targetSlot: MealSlot.lunch),
      );

      expect(action.isExpired(createdAt.add(const Duration(minutes: 14))), isFalse);
      expect(action.isExpired(createdAt.add(const Duration(minutes: 16))), isTrue);
      expect(
        action.isExpired(createdAt.subtract(const Duration(minutes: 2))),
        isTrue,
      );
      expect(
        action.isExpired(createdAt.subtract(const Duration(seconds: 30))),
        isFalse,
      );
    });
  });
}
