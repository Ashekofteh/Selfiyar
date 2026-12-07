import 'package:bahonar_nut/core/auth/account.dart';
import 'package:bahonar_nut/core/hunt/hunt_success.dart';
import 'package:bahonar_nut/core/hunt/hunt_success_store.dart';
import 'package:bahonar_nut/core/hunt/snipe.dart';
import 'package:bahonar_nut/core/meal/models.dart';
import 'package:bahonar_nut/ui/state/hunt_state.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/memory_stores.dart';

void main() {
  group('Pillar 4 — HuntState Multi-Account Isolation', () {
    test(
      'HuntState isolates running status, live status, and last success per account',
      () async {
        final memoryStore = MemoryPlainStore();
        final successStore = PreferencesHuntSuccessStore(memoryStore);
        final huntState = HuntState(
          accounts: () => [
            const SavedAccount(id: 'acc1', studentId: '111', alias: 'User 1'),
            const SavedAccount(id: 'acc2', studentId: '222', alias: 'User 2'),
          ],
          successStore: successStore,
        );

        // Track running state independently
        huntState.setRunning(true, 'acc1');
        expect(huntState.isHuntRunning('acc1'), isTrue);
        expect(huntState.isHuntRunning('acc2'), isFalse);

        // Track status independently
        final status1 = SnipeRunStatus(
          ruleId: 'hunt-acc1',
          state: SnipeState.hunting,
          pollCount: 5,
        );
        huntState.setStatus(status1, 'acc1');
        expect(huntState.huntStatusFor('acc1')?.pollCount, equals(5));
        expect(huntState.huntStatusFor('acc2'), isNull);

        // Track successes independently
        final success = HuntSuccess(
          accountId: 'acc1',
          dishName: 'چلو خورشت قیمه',
          hallName: 'مرکزی خواهران',
          priceRial: 320000,
          date: DateTime.utc(2026, 11, 24),
          slot: MealSlot.dinner,
          claimedAt: DateTime.utc(2026, 11, 23, 17, 0),
        );
        await successStore.save(success);
        await huntState.loadSuccesses();

        expect(
          huntState.lastSuccessFor('acc1')?.dishName,
          equals('چلو خورشت قیمه'),
        );
        expect(huntState.lastSuccessFor('acc2'), isNull);

        // Dismissing success for acc1 removes it
        await huntState.dismissSuccess('acc1');
        expect(huntState.lastSuccessFor('acc1'), isNull);
        expect(await successStore.load('acc1'), isNull);
      },
    );
  });
}
