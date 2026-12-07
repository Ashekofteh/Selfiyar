import 'package:bahonar_nut/core/auth/session_manager.dart';
import 'package:bahonar_nut/core/hunt/hunt_config.dart';
import 'package:bahonar_nut/core/hunt/snipe.dart';
import 'package:bahonar_nut/core/hunt/snipe_engine.dart';
import 'package:bahonar_nut/core/meal/models.dart';
import 'package:bahonar_nut/core/portal/portal.dart';
import 'package:bahonar_nut/core/shared/time.dart';
import 'package:test/test.dart';

void main() {
  group('Pillar 2 — Infinity (∞) Mode & Engine Safety', () {
    test('HuntBounds correctly clamps peak and off-peak intervals', () {
      expect(HuntBounds.clampPeak(Duration.zero), Duration.zero);
      expect(
        HuntBounds.clampPeak(const Duration(milliseconds: 500)),
        const Duration(seconds: 2),
      );
      expect(
        HuntBounds.clampPeak(const Duration(seconds: 1)),
        const Duration(seconds: 2),
      );
      expect(
        HuntBounds.clampPeak(const Duration(seconds: 10)),
        const Duration(seconds: 10),
      );
      expect(
        HuntBounds.clampPeak(const Duration(seconds: 120)),
        const Duration(seconds: 60),
      );

      // Off-peak is never infinity
      expect(
        HuntBounds.clampOffPeak(Duration.zero),
        HuntBounds.minOffPeakInterval,
      );
      expect(
        HuntBounds.clampOffPeak(const Duration(seconds: 5)),
        HuntBounds.minOffPeakInterval,
      );
    });

    test('risk acknowledgement is required for infinity mode', () {
      expect(HuntBounds.needsRiskAcknowledgement(Duration.zero), isTrue);
      expect(
        HuntRate(peakInterval: Duration.zero).needsRiskAcknowledgement,
        isTrue,
      );
    });

    test(
      'projectedRequests returns -1 (unbounded) for infinity mode during peak',
      () {
        final config = HuntConfig(
          targetSlot: MealSlot.dinner,
          windowStart: const ClockTime(16, 30),
          windowEnd: const ClockTime(20, 30),
          rate: HuntRate(peakInterval: Duration.zero),
        );

        expect(config.projectedRequests(), equals(-1));
      },
    );

    test(
      'computeBudget returns unbounded budget for infinity mode without ceiling',
      () {
        final budget = HuntConfig.computeBudget(
          windowStart: const ClockTime(16, 30),
          windowEnd: const ClockTime(20, 30),
          targetSlot: MealSlot.dinner,
          rate: HuntRate(peakInterval: Duration.zero),
          targetDate: DateTime.utc(2026, 11, 23),
        );

        // User explicitly directed: No safety ceiling. Budget is effectively infinite.
        expect(budget, equals(1000000000));
      },
    );

    test('HuntBounds.minBackoffInterval is 5 seconds', () {
      expect(
        HuntBounds.minBackoffInterval,
        equals(const Duration(seconds: 5)),
      );
    });
  });

  group('Pillar 3 — Multi-Account Concurrency', () {
    test('SnipeEngine routes notifications to per-rule listeners', () async {
      final engine = DefaultSnipeEngine(
        client: FakePortalClient(),
        sessions: FakeSessionManager(),
        clock: FakeClock(now: DateTime.utc(2026, 11, 23)),
      );

      var listener1Called = false;
      var listener2Called = false;

      final listener1 = _RecordingListener(
        onClaimedCallback: () => listener1Called = true,
      );
      final listener2 = _RecordingListener(
        onClaimedCallback: () => listener2Called = true,
      );

      engine.setListener('hunt-account1', listener1);
      engine.setListener('hunt-account2', listener2);

      // Trigger listener on rule 1
      await engine
          .listenerFor('hunt-account1')
          ?.onClaimed(
            ruleId: 'hunt-account1',
            listing: _dummyListing(),
            reservation: _dummyReservation(),
          );

      expect(listener1Called, isTrue);
      expect(listener2Called, isFalse);

      // Trigger listener on rule 2
      await engine
          .listenerFor('hunt-account2')
          ?.onClaimed(
            ruleId: 'hunt-account2',
            listing: _dummyListing(),
            reservation: _dummyReservation(),
          );

      expect(listener2Called, isTrue);

      engine.clearListener('hunt-account1');
      expect(engine.listenerFor('hunt-account1'), isNull);
      expect(engine.listenerFor('hunt-account2'), isNotNull);
    });
  });
}

class _RecordingListener implements HuntOutcomeListener {
  _RecordingListener({this.onClaimedCallback});
  final void Function()? onClaimedCallback;

  @override
  Future<void> onClaimed({
    required String ruleId,
    required Listing listing,
    required Reservation reservation,
  }) async {
    onClaimedCallback?.call();
  }

  @override
  Future<void> onEnded({
    required String ruleId,
    required SnipeState state,
    required String reason,
  }) async {}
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

class FakePortalClient implements PortalClient {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeSessionManager implements SessionManager {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeClock implements ServerClock {
  FakeClock({required this.now});
  final DateTime now;

  @override
  DateTime get nowUtc => now;

  @override
  bool get isSynced => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
