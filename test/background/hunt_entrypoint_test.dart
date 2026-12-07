/// The headless hunt's decisions.
///
/// ## The defect this pins
///
/// F85: the hunt's alarm fired and the service started, but the Dart engine
/// did not run with the app closed — the request was recorded and the hunt
/// started on the *next launch*. For a 16:30 snipe, "the next launch" is
/// usually after the meal is gone.
///
/// The headless entrypoint is what closes that gap. Its decision to start a
/// hunt is the part that spends money, so it is a pure function and it is
/// tested directly: no engine, no network, no platform.
///
/// The two mistakes that matter are both refusals in one direction and a
/// purchase in the other:
///
///  * a hunt that starts when the student switched it off **spends their
///    money** and burns the account's goodwill with the portal;
///  * a hunt that refuses silently **looks like a broken app** — and a
///    student with no screen to check has no way to tell a refusal from a
///    failure.
library;

import 'dart:async';

import 'package:bahonar_nut/background/hunt_entrypoint.dart';
import 'package:bahonar_nut/core/hunt/hunt_config.dart';
import 'package:bahonar_nut/core/hunt/snipe.dart';
import 'package:bahonar_nut/core/hunt/snipe_engine.dart';
import 'package:bahonar_nut/core/meal/models.dart';
import 'package:bahonar_nut/core/portal/preflight.dart';
import 'package:bahonar_nut/core/shared/time.dart';
import 'package:test/test.dart';

void main() {
  group('the headless decision', () {
    test('a hunt with no configuration does not run', () {
      // No configuration means no window, no dishes and no account's worth of
      // intent. There is nothing to hunt for.
      final decision = decideHeadlessHunt(null);

      expect(decision.shouldRun, isFalse);
      expect(
        decision.reason,
        isNotNull,
        reason: 'a refusal must carry a reason, or it is not actionable',
      );
    });

    test('a switched-off hunt does not run', () {
      // The switch is the student's own decision, and it is checked on every
      // path — the platform can ask for a hunt when nobody is looking.
      final decision = decideHeadlessHunt(
        HuntConfig(targetDate: DateTime.utc(2026, 10, 22), enabled: false),
      );

      expect(
        decision.shouldRun,
        isFalse,
        reason:
            'a hunt the student switched off must not start because an '
            'alarm fired',
      );
      expect(
        decision.reason,
        contains('خاموش'),
        reason: 'and the refusal must say why',
      );
    });

    test('a switched-on hunt runs', () {
      final decision = decideHeadlessHunt(
        HuntConfig(targetDate: DateTime.utc(2026, 10, 22), enabled: true),
      );

      expect(decision.shouldRun, isTrue);
      expect(decision.reason, isNull);
    });

    test('the default configuration does not run', () {
      // `HuntConfig()` is off by default, and the default is what a hunt
      // looks like when it was never configured.
      final decision = decideHeadlessHunt(HuntConfig());

      expect(decision.shouldRun, isFalse);
    });
  });

  group('the refusal reaches the student', () {
    // A headless hunt that silently did nothing is indistinguishable from a
    // broken app. The wording is shared with the hunt screen so the two
    // cannot drift — the copy nobody is looking at is the one that matters
    // most when the app is closed.
    test('the reason names the problem', () {
      expect(
        describePreflightFailures([PreflightFailure.insufficientFunds]),
        contains('موجودی'),
      );
      expect(
        describePreflightFailures([PreflightFailure.noSession]),
        contains('ورود'),
      );
      expect(
        describePreflightFailures([PreflightFailure.clockUnsynced]),
        contains('ساعت سرور'),
      );
    });

    test('an unknown failure still says something', () {
      // An empty list is not a real outcome, but the text must never be
      // empty: an empty body is a refusal the student cannot act on.
      expect(describePreflightFailures([]), isNotEmpty);
    });

    test('the first reason is the one that is reported', () {
      // Several failures can hold at once. The order is the priority order,
      // and it is the same order the screen uses.
      final text = describePreflightFailures([
        PreflightFailure.insufficientFunds,
        PreflightFailure.alreadyBooked,
      ]);

      expect(
        text,
        contains('تکراری'),
        reason: 'the double-purchase guard is the more urgent of the two',
      );
    });
  });

  group('computeHeadlessHuntTimeout', () {
    test('adds grace margin to remaining window duration', () {
      // 12:00 UTC == 15:30 portal time; dinner window ends at 17:30 portal (14:00 UTC).
      final nowUtc = DateTime.utc(2026, 10, 22, 12, 0);
      final config = HuntConfig(
        targetSlot: MealSlot.dinner,
        targetDate: DateTime.utc(2026, 10, 22),
        windowStart: const ClockTime(16, 30),
        windowEnd: const ClockTime(17, 30),
      );

      expect(
        computeHeadlessHuntTimeout(config, nowUtc: nowUtc),
        const Duration(hours: 2, minutes: 5),
      );
    });

    test('clamps long windows below Android 15 dataSync limit', () {
      // 08:30 UTC == 12:00 portal time; window ends at 22:00 portal (10h away).
      final nowUtc = DateTime.utc(2026, 10, 22, 8, 30);
      final config = HuntConfig(
        targetSlot: MealSlot.dinner,
        targetDate: DateTime.utc(2026, 10, 22),
        windowStart: const ClockTime(12, 0),
        windowEnd: const ClockTime(22, 0),
      );

      expect(
        computeHeadlessHuntTimeout(config, nowUtc: nowUtc),
        kHeadlessHuntMaxTimeout,
      );
    });

    test('clamps elapsed windows to minimum teardown margin', () {
      // 18:30 UTC == 22:00 portal time; window ended at 20:30 portal.
      final nowUtc = DateTime.utc(2026, 10, 22, 18, 30);
      final config = HuntConfig(
        targetSlot: MealSlot.dinner,
        targetDate: DateTime.utc(2026, 10, 22),
        windowStart: const ClockTime(16, 30),
        windowEnd: const ClockTime(20, 30),
      );

      expect(
        computeHeadlessHuntTimeout(config, nowUtc: nowUtc),
        kHeadlessHuntMinTimeout,
      );
    });

    test('resolves bare time-of-day to today when ahead and tomorrow when past', () {
      // 12:00 UTC == 15:30 portal time.
      final nowUtc = DateTime.utc(2026, 10, 22, 12, 0);
      final aheadConfig = HuntConfig(
        targetSlot: MealSlot.dinner,
        windowStart: const ClockTime(16, 30),
        windowEnd: const ClockTime(17, 30),
      );
      expect(
        computeHeadlessHuntTimeout(aheadConfig, nowUtc: nowUtc),
        const Duration(hours: 2, minutes: 5),
      );

      // 15:00 portal ended before 15:30 portal -> resolves to tomorrow (23.5h -> clamped).
      final pastConfig = HuntConfig(
        targetSlot: MealSlot.lunch,
        windowStart: const ClockTime(9, 0),
        windowEnd: const ClockTime(15, 0),
      );
      expect(
        computeHeadlessHuntTimeout(pastConfig, nowUtc: nowUtc),
        kHeadlessHuntMaxTimeout,
      );
    });
  });

  group('awaitHuntCompletion', () {
    test('returns true immediately when engine is not running', () async {
      final engine = _FakeSnipeEngine(running: false);
      final completed = await awaitHuntCompletion(
        engine,
        'hunt-a1',
        timeout: const Duration(milliseconds: 50),
      );

      expect(completed, isTrue);
      expect(engine.stopped, isEmpty);
    });

    test('returns true when stream emits a terminal state', () async {
      final engine = _FakeSnipeEngine(running: true);

      Future<void>.delayed(const Duration(milliseconds: 10), () {
        engine.emit(
          const SnipeRunStatus(ruleId: 'hunt-a1', state: SnipeState.claimed),
        );
      });

      final completed = await awaitHuntCompletion(
        engine,
        'hunt-a1',
        timeout: const Duration(seconds: 2),
      );

      expect(completed, isTrue);
      expect(engine.stopped, isEmpty);
      await engine.dispose();
    });

    test('returns true when stream closes', () async {
      final engine = _FakeSnipeEngine(running: true);

      Future<void>.delayed(const Duration(milliseconds: 10), () async {
        await engine.closeStream();
      });

      final completed = await awaitHuntCompletion(
        engine,
        'hunt-a1',
        timeout: const Duration(seconds: 2),
      );

      expect(completed, isTrue);
      expect(engine.stopped, isEmpty);
    });

    test('stops engine and returns false on timeout', () async {
      final engine = _FakeSnipeEngine(running: true);

      final completed = await awaitHuntCompletion(
        engine,
        'hunt-a1',
        timeout: const Duration(milliseconds: 30),
      );

      expect(completed, isFalse);
      expect(engine.stopped, ['hunt-a1']);
      await engine.dispose();
    });

    test('returns false without throwing if engine.stop throws on timeout', () async {
      final engine = _FakeSnipeEngine(running: true, stopThrows: true);

      final completed = await awaitHuntCompletion(
        engine,
        'hunt-a1',
        timeout: const Duration(milliseconds: 30),
      );

      expect(completed, isFalse);
      expect(engine.stopped, ['hunt-a1']);
      await engine.dispose();
    });
  });
}

class _FakeSnipeEngine implements SnipeEngine {
  _FakeSnipeEngine({required this.running, this.stopThrows = false});

  final bool running;
  final bool stopThrows;
  final StreamController<SnipeRunStatus> _controller =
      StreamController<SnipeRunStatus>.broadcast();
  final List<String> stopped = [];

  void emit(SnipeRunStatus status) {
    if (!_controller.isClosed) _controller.add(status);
  }

  Future<void> closeStream() => _controller.close();

  Future<void> dispose() async {
    if (!_controller.isClosed) await _controller.close();
  }

  @override
  bool isRunning(String ruleId) => running;

  @override
  Stream<SnipeRunStatus> watch(String ruleId) => _controller.stream;

  @override
  Future<void> stop(String ruleId) async {
    stopped.add(ruleId);
    if (stopThrows) {
      throw StateError('stop failed');
    }
  }

  @override
  SnipeRunStatus? statusFor(String ruleId) => null;

  @override
  void clearListener(String ruleId) {}

  @override
  HuntOutcomeListener? listenerFor(String ruleId) => null;

  @override
  set listener(HuntOutcomeListener value) {}

  @override
  Future<PreflightResult> preflight(SnipeRule rule, {HuntConfig? hunt}) async =>
      const PreflightResult.passed();

  @override
  void setListener(String ruleId, HuntOutcomeListener listener) {}

  @override
  Future<void> start(SnipeRule rule, {HuntConfig? hunt}) async {}
}
