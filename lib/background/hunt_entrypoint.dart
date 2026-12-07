/// The headless hunt: the Dart side that runs when the phone is asleep.
///
/// ## Why this file exists
///
/// A hunt is a snipe — a burst of requests against the portal's market during
/// a window of minutes, ending in a purchase. The window is published in
/// advance, and the student is not going to be holding the phone at 16:30.
///
/// So the hunt has to run **without the app being open**. The alarm fires,
/// the native service starts, and this entrypoint is what the service runs.
///
/// ## Why it is its own entrypoint, and not the app's `main`
///
/// The app's `main` calls `runApp`, which builds a widget tree and shows a
/// screen. A background hunt has no screen — and more importantly, it must
/// not have one: a hunt that is waiting for its window can sit for hours, and
/// a widget tree for hours is a memory cost for nothing.
///
/// The native side runs this file by name:
///
/// ```kotlin
/// DartEntrypoint(bundlePath, "package:bahonar_nut/background/hunt_entrypoint.dart", "main")
/// ```
///
/// and passes the account id as the entrypoint's argument.
///
/// ## Why it runs in its own `FlutterEngine`
///
/// Because a *spawned isolate* cannot use the method channel. A spawned
/// isolate's `MethodChannel` resolves to `BackgroundIsolateBinaryMessenger`,
/// which cannot receive messages and throws when a handler is set on it. Only
/// a **root isolate** gets a real `defaultBinaryMessenger`.
///
/// A second `FlutterEngine`'s Dart *is* a root isolate — the engine's
/// `GetRootIsolateToken()` returns a non-zero token for one — so this
/// entrypoint's `MethodChannel` resolves to the background engine's own
/// messenger, and the native side registers a handler there.
///
/// ## What it must not do
///
/// It must not call `startHuntService`. The native service is already
/// running — it is what started this engine. Calling it would re-enter the
/// same service.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/hunt/hunt_config.dart';
import '../core/hunt/hunt_notify.dart' show mealSlotPersian;
import '../core/meal/models.dart';
import '../core/meal/pending_request.dart';
import '../core/portal/preflight.dart';
import '../core/hunt/snipe.dart';
import '../core/hunt/snipe_engine.dart';
import '../core/shared/persian.dart' show formatPersianDate;
import '../core/shared/time.dart';
import '../platform/hunt_service.dart';
import '../platform/notification_ids.dart';
import '../platform/platform_bridge.dart';
import '../platform/platform_services.dart';

/// The entrypoint the native service runs.
///
/// The account id arrives as the entrypoint's argument, because the native
/// side knows which account's alarm fired and the Dart side does not.
@pragma('vm:entry-point')
void main(List<String> args) {
  // The Flutter bindings must exist before anything touches the method
  // channel, and calling this is what makes the root isolate's token
  // non-null — which is what makes the channel resolve to *this* engine's
  // messenger rather than to the background one.
  //
  // There is deliberately no `runApp`: a background hunt has no screen, and a
  // widget tree kept alive for hours is a memory cost for nothing.
  WidgetsFlutterBinding.ensureInitialized();

  final accountId = args.isNotEmpty ? args.first : null;
  if (accountId == null || accountId.isEmpty) {
    // Nothing to hunt for. There is no account to name the hunt after, and a
    // hunt without an account is a hunt that cannot spend money — so this is
    // not a failure, it is a no-op.
    return;
  }

  unawaited(runHeadlessHunt(accountId));
}

/// Runs a hunt for [accountId] with no screen.
///
/// Returns when the hunt is over, so the caller can let the process go.
Future<void> runHeadlessHunt(AccountId accountId) async {
  final services = AppServices.forAndroid();
  final bridge = services.bridge;

  // The hunt's configuration is read from the same store the UI writes to,
  // so the headless hunt and the screen the student configured always agree.
  final config = await services.huntConfigStore.load(accountId);

  final decision = decideHeadlessHunt(config);
  if (!decision.shouldRun) {
    // The hunt is off, or there is no hunt for this account. Nothing is
    // started, and nothing is announced: a hunt the student switched off must
    // not become a notification.
    services.dispose();
    await _releaseService(bridge, accountId: accountId);
    return;
  }

  final hunt = config!;
  final rule = hunt.toRule(id: _ruleId(accountId), account: accountId);

  // Restore persisted held meals so conflict checks and updates have the true baseline
  await services.mealStore.restore();

  // A student cannot hold two meals for the same (date, slot). If a meal is
  // already held, the hunt cannot succeed and would waste requests or fail.
  if (hunt.targetDate != null) {
    final heldMeal = services.mealStore.store.find(
      accountId,
      hunt.targetDate!,
      hunt.targetSlot,
    );
    if (heldMeal != null && !heldMeal.isConsumed) {
      final dateStr = formatPersianDate(hunt.targetDate!);
      final slotStr = mealSlotPersian(hunt.targetSlot);
      await _announceRefusal(
        bridge,
        accountId: accountId,
        body:
            'شما برای این وعده ($slotStr) در تاریخ ($dateStr) از قبل غذا رزرو کرده‌اید. طبق قوانین سلف، امکان داشتن دو غذا در یک وعده وجود ندارد.',
      );
      // The request is answered here, so it is cleared here.
      //
      // This branch switches the hunt **off**, and the in-app path refuses to
      // run a hunt that is off — so a record left owed could never be cleared:
      // every launch would read it, decline, and keep it. The rule is the same
      // one the pre-flight refusal below follows: the side that acts clears the
      // record.
      await _clearPendingRequest(bridge, accountId);
      await _finishHunt(services, bridge, accountId);
      return;
    }
  }

  // The request that brought the headless engine here is now answered, so it
  // is cleared.
  //
  // The native side records the request *before* it looks for a Dart side,
  // because it cannot know whether one will be there. When the background
  // engine takes the hunt, that record is still standing — and the next app
  // launch would read it and start the hunt a **second** time, for an account
  // that has already been hunted. So the side that acts clears the record,
  // which is the same rule the in-app path follows.
  await _clearPendingRequest(bridge, accountId);

  // The pre-flight is run **here**, before the hunt, so a refusal is reported
  // with its reason rather than the hunt simply ending in silence. The
  // engine runs the same check again inside its loop — this copy exists to
  // give the student a reason while there is still a screen-free way to say
  // it.
  final verdict = await services.engine.preflight(rule, hunt: hunt);
  if (!verdict.passed) {
    await _announceRefusal(
      bridge,
      accountId: accountId,
      body: describePreflightFailures(verdict.failures),
    );
    await _finishHunt(services, bridge, accountId);
    return;
  }

  try {
    // The listener must be in place before the hunt starts: the purchase
    // notification is posted from it, and a hunt that wins in its first second
    // must not find the listener missing.
    services.engine.setListener(
      _ruleId(accountId),
      HuntNotifier(
        service: services.hunts,
        accountId: accountId,
        configStore: services.huntConfigStore,
        mealStore: services.mealStore.store,
        successStore: services.huntSuccessStore,
        onPersistMealStore: () => services.mealStore.persist(),
      ),
    );

    await services.engine.start(rule, hunt: hunt);

    // Wait for the run to finish.
    //
    // The engine has no "await this run" method, but it publishes every state
    // change, and a terminal state means the hunt is over. The wait has a
    // ceiling so a run that never reaches a terminal state cannot hold the
    // service — and the foreground service has a daily limit on Android 15+.
    final nowUtc = services.clock.isSynced
        ? services.clock.nowUtc
        : DateTime.now().toUtc();
    await awaitHuntCompletion(
      services.engine,
      _ruleId(accountId),
      timeout: computeHeadlessHuntTimeout(hunt, nowUtc: nowUtc),
    );
  } finally {
    await _finishHunt(services, bridge, accountId);
  }
}

/// Ends a hunt that will not run, or has finished running.
///
/// Three exits end the same way — a held meal for the target slot, a failed
/// pre-flight, and a completed run — so they share one path: the hunt is
/// switched off so no alarm can start it again, its alarm is cancelled, the
/// services are disposed, and the foreground service is released. Keeping the
/// order here is what stops a fourth exit from quietly forgetting a step; the
/// steps themselves are unchanged.
Future<void> _finishHunt(
  AppServices services,
  PlatformBridge bridge,
  AccountId accountId,
) async {
  final currentHunt = await services.huntConfigStore.load(accountId);
  if (currentHunt != null && currentHunt.enabled) {
    await services.huntConfigStore.save(
      accountId,
      currentHunt.copyWith(enabled: false),
    );
  }
  await bridge.cancelHuntAlarm(accountId);
  services.dispose();
  await _releaseService(bridge, accountId: accountId);
}

/// The rule id a hunt runs under.
///
/// The same id the UI's hunt uses, so the two paths name a run the same way.
String _ruleId(AccountId accountId) => 'hunt-$accountId';

/// What the headless entrypoint should do with the configuration it found.
class HeadlessHuntDecision {
  const HeadlessHuntDecision({required this.shouldRun, this.reason});

  /// Whether the hunt may start.
  final bool shouldRun;

  /// Why it may not, when it may not.
  final String? reason;

  /// The hunt should not start, and this is why.
  const HeadlessHuntDecision.refused(String this.reason) : shouldRun = false;

  /// The hunt should start.
  static const HeadlessHuntDecision run = HeadlessHuntDecision(shouldRun: true);
}

/// Decides whether a headless hunt may start.
///
/// ## Why this is a separate function
///
/// Because it is the part that can be **wrong**, and it is the part that
/// spends money. A hunt that starts when it should not spends the student's
/// money and the account's goodwill with the portal; a hunt that does not
/// start when it should is a silent failure.
///
/// So the decision is a pure function of the configuration, and it is tested
/// directly — no engine, no network, no platform.
HeadlessHuntDecision decideHeadlessHunt(HuntConfig? config) {
  if (config == null) {
    return const HeadlessHuntDecision.refused(
      'برای این حساب، شکاری تنظیم نشده است.',
    );
  }
  if (!config.enabled) {
    // The switch is the student's own decision, and it is checked on every
    // path — not only the one the student touched. The platform can ask for
    // a hunt at a moment when nobody is looking at the screen, and a hunt
    // that spends money must not start because an alarm fired.
    return const HeadlessHuntDecision.refused(
      'این شکار خاموش است. برای اجرای خودکار، آن را روشن کنید.',
    );
  }
  return HeadlessHuntDecision.run;
}

/// Extra grace after [HuntConfig.windowEnd] so an in-flight claim/reconcile
/// finishes cleanly before the headless timeout cuts in.
const Duration kHeadlessHuntGraceMargin = Duration(minutes: 5);

/// Lower bound on the headless hunt timeout so an immediately expiring or
/// already-elapsed window still allows preflight and teardown to finish.
const Duration kHeadlessHuntMinTimeout = Duration(minutes: 5);

/// Upper bound on the headless hunt timeout, kept strictly under Android 15+'s
/// 6-hour daily `dataSync` foreground-service limit.
const Duration kHeadlessHuntMaxTimeout = Duration(hours: 5, minutes: 45);

/// Maximum wait for [SnipeEngine.stop] when the headless wait times out.
const Duration kHeadlessHuntStopTimeout = Duration(seconds: 10);

/// Computes the maximum time the headless entrypoint should wait for [hunt]
/// to reach a terminal state, anchored to [nowUtc].
Duration computeHeadlessHuntTimeout(
  HuntConfig hunt, {
  required DateTime nowUtc,
}) {
  final portalNow = nowUtc.add(ServerClock.portalUtcOffset);
  final todayPortal = DateTime.utc(
    portalNow.year,
    portalNow.month,
    portalNow.day,
  );
  final day =
      hunt.collectionDate ??
      (hunt.windowEnd.minutesSinceMidnight <=
              portalNow.hour * 60 + portalNow.minute
          ? todayPortal.add(const Duration(days: 1))
          : todayPortal);

  final windowEndUtc = DateTime.utc(
    day.year,
    day.month,
    day.day,
    hunt.windowEnd.hour,
    hunt.windowEnd.minute,
  ).subtract(ServerClock.portalUtcOffset);

  final raw = windowEndUtc.difference(nowUtc) + kHeadlessHuntGraceMargin;
  if (raw < kHeadlessHuntMinTimeout) return kHeadlessHuntMinTimeout;
  if (raw > kHeadlessHuntMaxTimeout) return kHeadlessHuntMaxTimeout;
  return raw;
}

/// Waits for the run to finish, up to [timeout].
///
/// Returns `true` when the run ended naturally or was not running, and `false`
/// when [timeout] expired (after issuing a best-effort `engine.stop`).
///
/// ## Why the stream's end, and not a terminal state
///
/// The engine closes the run's stream when the run ends, and that is the
/// signal worth waiting for: a **closed** stream means the run is over
/// whether the listener was attached before or after it finished. A
/// terminal *state* on a broadcast stream is not enough — a listener that
/// arrives after the last state was emitted would wait forever.
///
/// So the wait ends when the stream ends, and the terminal state is a
/// belt-and-braces check for a run whose stream somehow stays open.
Future<bool> awaitHuntCompletion(
  SnipeEngine engine,
  String ruleId, {
  required Duration timeout,
}) async {
  final current = engine.statusFor(ruleId);
  if ((current != null && SnipeStateMachine.isTerminal(current.state)) ||
      !engine.isRunning(ruleId)) {
    return true;
  }

  final completer = Completer<void>();
  final subscription = engine
      .watch(ruleId)
      .listen(
        (status) {
          if (!SnipeStateMachine.isTerminal(status.state)) return;
          if (!completer.isCompleted) completer.complete();
        },
        onDone: () {
          if (!completer.isCompleted) completer.complete();
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!completer.isCompleted) completer.complete();
        },
      );

  try {
    await completer.future.timeout(timeout);
    return true;
  } on TimeoutException {
    try {
      await engine.stop(ruleId).timeout(kHeadlessHuntStopTimeout);
    } catch (_) {
      // Best-effort teardown; caller's finally still releases the service.
    }
    return false;
  } finally {
    await subscription.cancel();
  }
}

/// Announces a refusal, with its reason.
///
/// A headless hunt that silently did nothing is indistinguishable from a
/// broken app — and the student has no screen to check. So the hunt says why
/// it is not running, with the wording the hunt screen uses: a failed
/// pre-flight, and a meal already held for the target slot.
///
/// One posting path for both, because the notice is the same notice — the
/// only difference is the sentence, and two copies of the id arithmetic would
/// be two chances to get the per-account slot wrong.
Future<void> _announceRefusal(
  PlatformBridge bridge, {
  required AccountId accountId,
  required String body,
}) async {
  try {
    await bridge.postNotification(
      id: refusalNotificationId(accountId),
      title: '🔎 شکار انجام نشد',
      body: body,
      deepLink: null,
    );
  } catch (_) {
    // A failure to announce is ugly, not dangerous. The hunt did not run, and
    // the student will see that on the screen next time they open the app.
  }
}

/// The notification id of a headless refusal for [accountId].
///
/// ## Why it is per account
///
/// A headless hunt runs once per account, and the phone can hold several. Two
/// accounts can both be refused while the app is closed — one because the meal
/// is already booked, another because the wallet is empty — and a single
/// shared id would make the second notice replace the first, so the student
/// would only ever learn about one of them. Each account gets its own slot in
/// a 1000-wide band, the same scheme [HuntService] uses for outcomes.
///
/// ## Why the band is 5151 and not 4151
///
/// [HuntService.outcomeNotificationId] occupies 4150–5149 (4150 plus an
/// account's slice), so a refusal based at 4151 would collide with another
/// account's outcome — a success could be overwritten by a refusal, or the
/// reverse. Values are otherwise opaque: Android only compares them.
///
/// Public only so the band test can assert the range it produces; the band
/// itself is owned by [NotificationIds].
int refusalNotificationId(AccountId accountId) =>
    NotificationIds.huntRefusalBase + NotificationIds.slotFor(accountId);

/// Clears the pending hunt request for [accountId].
///
/// The native side records a hunt request before it knows whether a Dart side
/// is there to take it, so the record outlives the hand-over unless the side
/// that acts clears it. Leaving it behind would make the next app launch
/// start the hunt a second time.
Future<void> _clearPendingRequest(PlatformBridge bridge, AccountId accountId) {
  try {
    return bridge.clearPendingRequests([PendingRequest.hunt(accountId).entry]);
  } catch (_) {
    // A duplicate hunt is better than a lost one — and the request is only
    // recorded when the platform had no Dart side, so this is the rare path.
    return Future<void>.value();
  }
}

/// Releases the foreground service.
///
/// Every exit path goes through here, because a foreground service that
/// lingers is a battery drain and a notification the student cannot clear.
Future<void> _releaseService(PlatformBridge bridge, {AccountId? accountId}) async {
  try {
    await bridge.stopHuntService(accountId: accountId);
  } catch (_) {
    // The service releases itself when the process ends anyway.
  }
}
