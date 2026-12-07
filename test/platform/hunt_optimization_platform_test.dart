import 'package:bahonar_nut/core/hunt/hunt_config.dart';
import 'package:bahonar_nut/core/hunt/hunt_success_store.dart';
import 'package:bahonar_nut/core/meal/local_meal_store.dart';
import 'package:bahonar_nut/core/meal/models.dart';
import 'package:bahonar_nut/platform/hunt_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/memory_stores.dart';
import 'hunt_service_test.dart';

void main() {
  group('Pillar 3 — Multi-Account Ref Counting', () {
    test(
      'HuntService ref counts active accounts and only releases when all accounts are stopped',
      () async {
        final bridge = RecordingBridge();
        final store = FakeHuntConfigStore();
        final service = HuntService(
          bridge: bridge,
          engine: NoopEngine(),
          configStore: store,
        );

        // Start account 1
        await service.start(
          accountId: 'acc1',
          config: HuntConfig(enabled: true),
        );
        expect(service.isHunting('acc1'), isTrue);
        expect(service.isHunting('acc2'), isFalse);
        expect(bridge.calls, contains('start:acc1'));

        // Start account 2
        await service.start(
          accountId: 'acc2',
          config: HuntConfig(enabled: true),
        );
        expect(service.isHunting('acc1'), isTrue);
        expect(service.isHunting('acc2'), isTrue);

        // Stop account 1 -> Service must still be active for account 2!
        await service.stop('acc1');
        expect(service.isHunting('acc1'), isFalse);
        expect(service.isHunting('acc2'), isTrue);
        expect(bridge.calls, contains('stop:acc1'));

        // Stop account 2 -> Now both accounts are stopped
        await service.stop('acc2');
        expect(service.isHunting('acc1'), isFalse);
        expect(service.isHunting('acc2'), isFalse);
        expect(bridge.calls, contains('stop:acc2'));
      },
    );
  });

  group('Pillar 4 — Successful Hunt Persistence & Notifications', () {
    test('HuntNotifier persists HuntSuccess upon successful claim', () async {
      final memoryStore = MemoryPlainStore();
      final successStore = PreferencesHuntSuccessStore(memoryStore);
      final bridge = RecordingBridge();
      final service = HuntService(
        bridge: bridge,
        engine: NoopEngine(),
        successStore: successStore,
      );

      final notifier = HuntNotifier(
        service: service,
        accountId: 'student-99',
        successStore: successStore,
      );

      final listing = Listing.composite(
        date: DateTime.utc(2026, 11, 24),
        slot: MealSlot.lunch,
        hall: const Hall(id: '1', name: 'مرکزی برادران'),
        option: const MenuOption(
          id: '101',
          name: 'چلو جوجه کباب زعفرانی',
          priceRial: 380000,
        ),
      );

      final reservation = Reservation(
        id: 'res-1',
        date: DateTime.utc(2026, 11, 24),
        slot: MealSlot.lunch,
        hall: const Hall(id: '1', name: 'مرکزی برادران'),
        option: const MenuOption(
          id: '101',
          name: 'چلو جوجه کباب زعفرانی',
          priceRial: 380000,
        ),
        state: ReservationState.active,
      );

      await notifier.onClaimed(
        ruleId: 'hunt-student-99',
        listing: listing,
        reservation: reservation,
      );

      final saved = await successStore.load('student-99');
      expect(saved, isNotNull);
      expect(saved?.dishName, 'چلو جوجه کباب زعفرانی');
      expect(saved?.hallName, 'مرکزی برادران');
      expect(saved?.priceRial, 380000);
      expect(saved?.priceToman, 38000);
      expect(saved?.slot, MealSlot.lunch);
    });

    test(
      'HuntService.outcomeNotificationId produces distinct IDs for different accounts',
      () {
        final id1 = HuntService.outcomeNotificationId('user-alpha');
        final id2 = HuntService.outcomeNotificationId('user-beta');
        expect(id1, isNot(equals(id2)));
        expect(id1, greaterThanOrEqualTo(4150));
        expect(id2, greaterThanOrEqualTo(4150));
      },
    );

    test(
      'HuntNotifier invokes onPersistMealStore on successful claim',
      () async {
        final mealStore = LocalMealStore();
        final memoryStore = MemoryPlainStore();
        final successStore = PreferencesHuntSuccessStore(memoryStore);
        final configStore = FakeHuntConfigStore();
        final bridge = RecordingBridge();
        final engine = NoopEngine();
        final huntService = HuntService(bridge: bridge, engine: engine);

        var persistCalled = false;
        final notifier = HuntNotifier(
          service: huntService,
          accountId: 'test-acc',
          mealStore: mealStore,
          successStore: successStore,
          configStore: configStore,
          onPersistMealStore: () async {
            persistCalled = true;
          },
        );

        await notifier.onClaimed(
          ruleId: 'hunt-test-acc',
          listing: _dummyListing(),
          reservation: _dummyReservation(),
        );

        expect(persistCalled, isTrue);
        expect(mealStore.all, isNotEmpty);
        expect(await successStore.load('test-acc'), isNotNull);
      },
    );
  });
}

Listing _dummyListing() => Listing.composite(
  date: DateTime.utc(2026, 11, 24),
  slot: MealSlot.lunch,
  hall: const Hall(id: '1', name: 'مرکزی برادران'),
  option: const MenuOption(id: '1', name: 'غذا', priceRial: 300000),
);

Reservation _dummyReservation() => Reservation(
  id: 'r1',
  date: DateTime.utc(2026, 11, 24),
  slot: MealSlot.lunch,
  hall: const Hall(id: '1', name: 'مرکزی برادران'),
  option: const MenuOption(id: '1', name: 'غذا', priceRial: 300000),
  state: ReservationState.active,
);
