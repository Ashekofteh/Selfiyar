/// Coordinates Food Basket hunt scheduling, alarm arming, marketplace menu
/// loading, pre-flight validation, and live hunt execution for `HomeShell`.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/auth/session_manager.dart'
    show PortalUnreachableException, SessionUnavailableException;
import '../../../core/hunt/hunt_config.dart';
import '../../../core/hunt/hunt_notify.dart' show mealSlotPersian;
import '../../../core/hunt/hunt_schedule.dart';
import '../../../core/hunt/snipe.dart';
import '../../../core/meal/models.dart';
import '../../../core/meal/pending_request.dart';
import '../../../core/portal/preflight.dart';
import '../../../core/shared/persian.dart';
import '../../../core/shared/service_calendar.dart';
import '../../../core/shared/time.dart';
import '../../../platform/hunt_service.dart';
import '../../features/hunt/hunt_screen.dart'
    show HuntDishOption, confirmRiskAcknowledgement;
import 'shell_host.dart';

/// Manages hunt configuration updates, menu loading, scheduling, and lifecycle.
class HuntCoordinator {
  HuntCoordinator(this.host);

  final HomeShellHost host;

  final Map<AccountId, StreamSubscription<SnipeRunStatus>> _huntStatusSubs = {};
  final Map<AccountId, DateTime> _lastPreflightPassTimes = {};

  /// The dishes the menu is offering, read from the weekly menu.
  ///
  /// Read once per date, when the hunt screen is opened: the menu changes
  /// slowly compared with a hunt's window, and every read is a request
  /// pattern.
  List<HuntDishOption> marketDishes = const [];
  List<Hall> marketHalls = const [];

  /// The whole menu that was read, for every meal slot of the target date.
  ///
  /// Held because the weekly page carries all three meals for the day, so
  /// changing the meal slot is answered from here — with no request.
  List<MealMenu>? _menus;

  /// Why the menu could not be read, when it could not.
  ///
  /// Null means the read succeeded. An empty dish list is ambiguous on its
  /// own — it reads as "there is no food that day" — so the failure is stated
  /// rather than left for the user to infer.
  String? marketError;

  /// The hunt configuration the menu was last read for.
  ///
  /// Held so a stale read is not mistaken for a current one: the menu is
  /// read for a specific date, and a read for yesterday's must not be shown
  /// for today's.
  HuntConfig? _marketFor;

  /// Whether the refusal that stopped the switch was about money.
  bool _enableNeedsTopUp = false;

  /// The hunt configuration currently being edited.
  HuntConfig? get _currentHuntConfig => host.state.activeHuntConfig;

  /// Whether the enable refusal currently shown is the money one.
  ///
  /// True only while an insufficient-funds refusal is the one on screen, so the
  /// screen offers "افزایش اعتبار" exactly when a top-up is what would fix it.
  bool get refusalNeedsTopUp =>
      _enableNeedsTopUp && host.state.huntEnableRefusal != null;

  void dispose() {
    for (final sub in _huntStatusSubs.values) {
      unawaited(sub.cancel());
    }
    _huntStatusSubs.clear();
  }

  /// Synchronizes active hunt subscriptions when the app resumes.
  void reconcileOnResume() {
    unawaited(host.state.reloadHuntConfigs());
    for (final acc in host.state.accounts) {
      final ruleId = 'hunt-${acc.id}';
      if (!host.services.engine.isRunning(ruleId)) {
        unawaited(_huntStatusSubs[acc.id]?.cancel());
        _huntStatusSubs.remove(acc.id);
        host.state.setHuntRunning(false, acc.id);
      } else if (!_huntStatusSubs.containsKey(acc.id)) {
        _huntStatusSubs[acc.id] = host.services.engine.watch(ruleId).listen((
          status,
        ) {
          if (host.mounted) host.state.setHuntStatus(status, acc.id);
        });
        host.state.setHuntRunning(true, acc.id);
      }
    }
  }

  /// Arms the wake-up for every account that has a hunt.
  ///
  /// The alarm is derived from the configuration, so it is armed on **load**
  /// as well as on change: a hunt that was set up yesterday must still start
  /// by itself today, with the app closed and never opened since. And a
  /// reboot clears every alarm, so the re-arm after a reboot is the same
  /// call.
  Future<void> armHunts() async {
    await Future.wait(
      host.state.accounts.map((account) async {
        final config = host.state.huntConfigFor(account.id);
        if (config == null) return;
        await armHunt(account.id, config);
      }),
    );
  }

  /// Arms the wake-up for one account's hunt, and records the schedule.
  ///
  /// The result is recorded so the hunt screen can say **when** the hunt will
  /// start. A card that claims the hunt starts by itself, without saying
  /// when, is a claim the student cannot check — and the whole point of the
  /// switch is that they can.
  Future<void> armHunt(AccountId accountId, HuntConfig config) async {
    try {
      final result = await host.services.huntSchedule.arm(
        accountId: accountId,
        config: config,
        clock: host.services.clock,
      );
      if (!host.mounted) return;
      host.state.setHuntSchedule(accountId, result);
    } catch (e) {
      // The platform may not be ready, or the exact-alarm permission may not
      // be granted. The hunt screen states the permission situation, and a
      // failed arm must not take the app down with it.
      host.services.diagLog.record(
        area: 'hunt',
        code: 'arm_failed',
        detail: e.runtimeType.toString(),
      );
    }
  }

  /// Starts the hunt the platform asked for.
  ///
  /// Returns whether the hunt was started. A request for an account with no
  /// hunt configuration, or with the hunt switched off, is **not** answered:
  /// there is nothing to start, and clearing the request would lose the fact
  /// that the platform asked.
  ///
  /// ## The record is cleared once the hunt is under way
  ///
  /// The native side records a hunt request **before** it looks for a Dart
  /// side, because it cannot know whether one will be there — that is the
  /// F75 safety net, and it is why a hunt survives the app dying between the
  /// alarm and the hand-over.
  ///
  /// So the record outlives the hand-over, and something has to clear it. If
  /// nothing did, the next launch would read the record and start the hunt a
  /// **second** time, for an account that has already been hunted — and
  /// because the two runs are separate, nothing would notice.
  ///
  /// So the side that acts clears the record. The headless engine does the
  /// same thing in the background entrypoint: the rule is the same, and both
  /// paths clear only their own account's entry.
  Future<bool> answerHuntRequest(AccountId accountId) async {
    final config = host.state.huntConfigFor(accountId);
    if (config == null) return false;
    if (!config.enabled) return false;

    final started = await startHunt(accountId, config);

    if (!started) {
      // The pre-flight refused, or the screen went away. The platform's
      // foreground service is standing with nothing behind it, so it is
      // released here — the same rule the headless path follows, where the
      // service stops rather than sit on screen claiming to watch the basket.
      //
      // The record is left owed: the platform asked, and the answer was no.
      // Clearing it would lose the fact that a wake-up was missed, and the
      // next launch should try again once the reason is fixed.
      await releaseHuntService(accountId);
      return false;
    }

    await _clearPendingHuntRequest(accountId);

    return true;
  }

  /// Clears the recorded hunt request for [accountId].
  ///
  /// A failure to clear is not worth failing the hunt over: the hunt has
  /// started, and a leftover record would only make the *next* launch repeat
  /// it — which is worse, but not as bad as not hunting at all.
  Future<void> _clearPendingHuntRequest(AccountId accountId) async {
    try {
      await host.services.bridge.clearPendingRequests([
        PendingRequest.hunt(accountId).entry,
      ]);
    } catch (e) {
      // A duplicate hunt is better than a lost one.
      host.services.diagLog.record(
        area: 'hunt',
        code: 'clear_pending_request_failed',
        detail: e.runtimeType.toString(),
      );
    }
  }

  /// Reads the menu's dishes and halls for the hunt screen.
  ///
  /// The dishes and the halls come from the **official weekly menu**
  /// (`Reservation.aspx`), not from the marketplace (`FoodBasketBuy.aspx`).
  Future<void> loadMarket({DateTime? date}) async {
    final accounts = host.state.accounts;
    if (accounts.isEmpty) return;

    final accountId = host.state.activeHuntAccount ?? accounts.first.id;
    final targetDate =
        date ??
        _currentHuntConfig?.targetDate ??
        defaultHuntTargetDate(_currentHuntConfig?.targetSlot ?? MealSlot.dinner);

    // Remember what this read is for, so a later change of target knows the
    // list on screen is stale.
    _marketFor = _currentHuntConfig;

    try {
      final menus = await host.services.sessions.withSession(
        accountId,
        (session) => host.services.client.fetchMenu(session, targetDate),
      );
      if (!host.mounted) return;
      final currentAccountId =
          host.state.activeHuntAccount ??
          (host.state.accounts.isEmpty ? null : host.state.accounts.first.id);
      if (currentAccountId != accountId) return;

      // The menu is read once per **date**, not per (date, slot): the page
      // carries all three meals for the day. So switching the meal slot
      // re-reads nothing — the other slots' halls and dishes are already
      // here.
      _applyMenu(menus);
    } on SessionUnavailableException catch (e) {
      _reportMarketError(e.reason);
    } on PortalUnreachableException catch (e) {
      // The portal could not be reached, and it says why. Swallowing that
      // would tell the user the menu is empty, when the truth is that the app
      // never reached the portal.
      _reportMarketError('ارتباط با سامانه برقرار نشد: ${e.message}');
    } catch (_) {
      _reportMarketError('خواندن منوی غذا از سامانه ممکن نشد.');
    }
  }

  /// Records a failed menu read, so the screen says why it is empty.
  void _reportMarketError(String message) {
    if (!host.mounted) return;
    marketDishes = const [];
    marketHalls = const [];
    _menus = null;
    marketError = message;
    host.markNeedsBuild();
  }

  /// The dates the hunt may target.
  ///
  /// Starts from today (in portal time, falling back to local date if unsynced),
  /// covering 14 days, because the secondary market (Food Basket) allows purchasing
  /// meals for today and upcoming days as other students release them.
  List<DateTime> targetDates() {
    final clock = host.services.clock;
    final today = clock.isSynced
        ? clock.portalTodayUtc
        : DateTime.now().toUtc();
    final todayUtc = DateTime.utc(today.year, today.month, today.day);

    return List.generate(
      14,
      (i) => DateTime.utc(todayUtc.year, todayUtc.month, todayUtc.day + i),
    );
  }

  /// The first servable date for hunt, defaulting to today or the next servable day.
  DateTime defaultHuntTargetDate([MealSlot slot = MealSlot.dinner]) {
    final clock = host.services.clock;
    final today = clock.isSynced
        ? clock.portalTodayUtc
        : DateTime.now().toUtc();
    final todayUtc = DateTime.utc(today.year, today.month, today.day);

    final dates = targetDates();
    if (dates.isNotEmpty) {
      final calendar = const ServiceCalendar();
      final servable = calendar.servableDates(dates, slot);

      final windowEnd =
          distributionWindows[slot]?.end ?? const ClockTime(20, 30);
      final nowUtc = clock.isSynced ? clock.nowUtc : DateTime.now().toUtc();
      final portalNow = nowUtc.add(ServerClock.portalUtcOffset);
      final currentClockTime = ClockTime(portalNow.hour, portalNow.minute);

      for (final d in servable) {
        final collection = HuntSchedules.collectionDate(
          targetDate: d,
          slot: slot,
          calendar: calendar,
        );
        if (collection == null) continue;
        if (collection.isBefore(todayUtc)) continue;
        if (collection.year == todayUtc.year &&
            collection.month == todayUtc.month &&
            collection.day == todayUtc.day &&
            currentClockTime >= windowEnd) {
          continue;
        }
        return d;
      }
      return servable.firstOrNull ?? todayUtc;
    }
    return todayUtc;
  }

  /// Returns a refusal explanation if the account already holds an active meal
  /// (either weekly reservation or bought in basket) for the hunt's target date & slot.
  String? findMealConflict(AccountId accountId, HuntConfig config) {
    final targetDate = config.targetDate;
    if (targetDate == null) return null;

    final heldMeals = host.state.reservations.mealsFor(accountId);
    final hasConflict = heldMeals.any(
      (m) =>
          !m.isConsumed &&
          _sameDate(m.date, targetDate) &&
          m.slot == config.targetSlot,
    );

    final isListedInBasket = host.state.reservations.isListedInBasket(
      accountId,
      targetDate,
      config.targetSlot,
    );

    if (hasConflict || isListedInBasket) {
      final dateStr = formatPersianDate(targetDate);
      final slotStr = mealSlotPersian(config.targetSlot);
      return 'شما برای این وعده ($slotStr) در تاریخ ($dateStr) از قبل غذا رزرو کرده‌اید. طبق قوانین سلف، امکان داشتن دو غذا در یک وعده وجود ندارد.';
    }
    return null;
  }

  /// Saves a changed hunt configuration, and re-reads the menu if the target
  /// date moved.
  ///
  /// The menu is a per-**date** view: the page carries all three meals for
  /// the day, so changing the meal slot needs no request — only a change of
  /// date does. The read is also skipped when only the rate changed, for the
  /// same reason: every read is a request the portal sees.
  Future<void> onConfigChanged(HuntConfig updated) async {
    // Turning the hunt **on** is not an ordinary edit: it is the moment the
    // app promises to start a hunt by itself, hours from now, with the app
    // closed. So it is the moment to check that the promise can be kept —
    // before the flag is stored, not after the alarm has already fired.
    //
    // Every other change (date, window, meal, rate) is saved as before. Only
    // the off→on edge is gated.
    final turningOn =
        updated.enabled && !(_currentHuntConfig?.enabled ?? false);
    if (turningOn) {
      // True means "no objection": either the check passed, or the answer
      // arrived after the screen was gone and there is nothing to report.
      final allowed = await _confirmHuntEnable(updated);
      if (!host.mounted) return;
      if (!allowed) {
        // The flag is not stored, so the switch springs back and the screen
        // keeps saying why. Storing it and refusing afterwards would leave a
        // hunt that claims to be on with no alarm behind it — the exact state
        // the student cannot tell from a working one.
        return;
      }
    }

    final accountId = host.state.activeHuntAccount;
    if (accountId != null) {
      final conflict = findMealConflict(accountId, updated);
      host.state.setHuntEnableRefusal(conflict);
    } else {
      host.state.setHuntEnableRefusal(null);
    }
    await host.state.saveHuntConfig(updated);

    final dateMoved = !_sameDate(_marketFor?.targetDate, updated.targetDate);

    if (!dateMoved) {
      // The date is the same, so the menu we already hold still answers the
      // question — but the *slot* may have changed, and the list on screen
      // belongs to the slot. Redraw it from the menu we have.
      _applyMenu();
      return;
    }

    await loadMarket(date: updated.targetDate);
  }

  /// Whether the hunt may be switched on.
  ///
  /// Records the refusal and its kind on the state when it may not, so the
  /// screen can say why (and, for money, offer the top-up).
  Future<bool> _confirmHuntEnable(HuntConfig config) async {
    final schedule = host.services.huntSchedule.scheduleFor(
      config,
      host.services.clock,
    );

    // A hunt with no window left to start in is refused from the schedule
    // alone — no request, and the reason is one the student can act on by
    // changing the date.
    final scheduleRefusal = _windowRefusalFor(schedule.status);
    if (scheduleRefusal != null) {
      host.state.setHuntEnableRefusal(scheduleRefusal);
      _enableNeedsTopUp = false;
      return false;
    }

    // Nothing selected yet: there is no cost to check and no dish to buy, so
    // the hunt may be switched on.
    if (config.dishPriority.isEmpty) return true;

    final accountId = host.state.activeHuntAccount;
    if (accountId == null) return true;

    final conflict = findMealConflict(accountId, config);
    if (conflict != null) {
      host.state.setHuntEnableRefusal(conflict);
      _enableNeedsTopUp = false;
      return false;
    }

    // Rule: If multiple dishes in priority, calculate deficit on the MORE EXPENSIVE dish
    var requiredCostRial = 0;
    for (final dish in config.dishPriority) {
      HuntDishOption? match;
      for (final d in marketDishes) {
        if (d.name == dish.name) {
          match = d;
          break;
        }
      }
      final price =
          match?.priceRial ?? (dish.priceRial > 0 ? dish.priceRial : 350000);
      if (price > requiredCostRial) {
        requiredCostRial = price;
      }
    }

    final balance = host.state.balanceFor(accountId) ?? 0;
    final deficitRial = requiredCostRial - balance;
    if (deficitRial > 0) {
      final goToTopUp = await showDialog<bool>(
        context: host.context,
        builder: (ctx) => AlertDialog(
          title: const Text('کمبود موجودی برای شکار'),
          content: Text(
            'موجودی شما ${formatTomanPersian(balance)} است و برای رزرو غذاهایی که در اولویت آورده‌اید کافی نیست.\n'
            'کسری موجودی: ${formatTomanPersian(deficitRial)}\n\n'
            'در صورتی که دو غذا در اولویت باشند، غذای گران‌تر مبنای محاسبه است.\n'
            'آیا مایلید برای افزایش اعتبار به صفحه پرداخت هدایت شوید؟ (پس از پرداخت، شکار به طور خودکار فعال می‌شود)',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('لغو فرایند'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('افزایش موجودی'),
            ),
          ],
        ),
      );

      if (goToTopUp == true && host.mounted) {
        host.pendingAction = PendingHuntEnableAction(
          accountId: accountId,
          createdAt: DateTime.now(),
          config: config,
        );
        await host.startTopUpFor(accountId, suggestedAmountRial: deficitRial);
      }

      host.state.setHuntEnableRefusal(
        'کسری موجودی: ${formatTomanPersian(deficitRial)}',
      );
      _enableNeedsTopUp = true;
      return false;
    }

    final rule = config.toRule(id: 'hunt-$accountId', account: accountId);
    final verdict = await host.services.engine.preflight(rule, hunt: config);

    // The answer arrived after the screen went away: there is nobody to tell,
    // and blocking the store would leave the app in a state the student cannot
    // see. The Start button's pre-flight re-checks on the way in.
    if (!host.mounted) return true;

    if (verdict.passed) {
      _enableNeedsTopUp = false;
      _lastPreflightPassTimes[accountId] = DateTime.now();
      return true;
    }

    host.state.setHuntEnableRefusal(
      describePreflightFailures(verdict.failures),
    );
    _enableNeedsTopUp = verdict.failures.contains(
      PreflightFailure.insufficientFunds,
    );
    return false;
  }

  /// Why a schedule cannot be switched on, or null when it can.
  String? _windowRefusalFor(HuntScheduleStatus status) {
    switch (status) {
      case HuntScheduleStatus.windowPassed:
        return 'بازه زمانی این شکار گذشته است. برای فعال‌سازی، تاریخ یا بازه '
            'زمانی را تغییر دهید.';
      case HuntScheduleStatus.mealNotServed:
        return 'این وعده در این تاریخ ارائه نمی‌شود، پس شکاری برای آن معنا '
            'ندارد. برای فعال‌سازی، تاریخ یا وعده را تغییر دهید.';
      case HuntScheduleStatus.noTargetDate:
        return 'برای فعال‌سازی خودکار، ابتدا تاریخ این وعده را انتخاب کنید.';
      case HuntScheduleStatus.windowInvalid:
        return 'بازه زمانی معتبر نیست: ساعت پایان باید پس از ساعت شروع باشد.';
      case HuntScheduleStatus.windowOpen:
      case HuntScheduleStatus.scheduled:
      case HuntScheduleStatus.disabled:
      case HuntScheduleStatus.clockUnsynced:
        // An open window starts at once — that is the student's own action, so
        // it is allowed. An unsynced clock is not a reason to refuse the
        // switch: the alarm falls back to the device clock and the screen says
        // the schedule is not yet known. Refusing here would make the hunt
        // hard to switch on before the first sync.
        return null;
    }
  }

  /// Redraws the dish and hall lists from a menu.
  ///
  /// The menu holds every meal slot for the day, so a change of slot is
  /// answered from the menu already in hand — no request.
  ///
  /// With no menu in hand there is nothing to redraw, and a failed read must
  /// keep saying *why* it failed: replacing the error with "no food on that
  /// day" would tell the user the portal has nothing, when the truth is that
  /// the app could not reach it.
  void _applyMenu([List<MealMenu>? menus]) {
    if (!host.mounted) return;

    final list = menus ?? _menus;
    if (list == null) return;

    _menus = list;

    final config = _currentHuntConfig;
    final targetSlot = config?.targetSlot;

    final choice = targetSlot == null
        ? null
        : MenuChoice.from(list, targetSlot);

    final halls = <Hall>[
      for (final hall in choice?.halls ?? const <HuntHall>[])
        Hall(id: hall.id, name: hall.name),
    ];
    final dishes = <HuntDishOption>[
      for (final dish in choice?.dishes ?? const <HuntDish>[])
        HuntDishOption(
          optionId: dish.optionId,
          name: dish.name,
          priceRial: dish.priceRial,
          halls: halls,
        ),
    ];

    marketDishes = dishes;
    marketHalls = halls;
    _marketFor = config;
    marketError = null;
    host.markNeedsBuild();
  }

  /// Whether two civil dates are the same day.
  static bool _sameDate(DateTime? a, DateTime? b) {
    if (a == null || b == null) return a == b;
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  /// Starts a hunt, after the pre-flight passes.
  ///
  /// ## Why this returns whether the hunt started
  ///
  /// On the **platform's** path the foreground service is already running
  /// before this is called: the alarm receiver starts it and *then* asks the
  /// Dart side. So an early return here — a declined risk acknowledgement, a
  /// failed pre-flight — used to leave the service up, posting
  /// «پایش سبد غذا» over a hunt that never ran. The device showed it: the
  /// notification from an 18:11 wake-up was still standing at 18:23, with
  /// nothing behind it.
  ///
  /// The caller that knows a service is standing is the one that can release
  /// it, so the outcome is reported rather than swallowed.
  Future<bool> startHunt(AccountId accountId, HuntConfig config) async {
    final effectiveConfig = config.enabled
        ? config
        : config.copyWith(enabled: true);
    final engine = host.services.engine;
    final hunts = host.services.hunts;

    // The ban risk is acknowledged before the hunt starts, not after: a rate
    // below ten seconds is a decision, and the decision is the user's.
    if (effectiveConfig.rate.needsRiskAcknowledgement &&
        !effectiveConfig.riskAcknowledged) {
      final accepted = await confirmRiskAcknowledgement(
        host.context,
        interval: effectiveConfig.rate.peakInterval,
        projectedRequests: effectiveConfig.projectedRequests(),
      );
      if (!accepted) {
        if (config.enabled) {
          await host.state.saveHuntConfigFor(
            accountId,
            effectiveConfig.copyWith(enabled: false),
          );
        }
        return false;
      }
      await host.state.saveHuntConfigFor(
        accountId,
        effectiveConfig.copyWith(riskAcknowledged: true),
      );
    }

    final rule = effectiveConfig.toRule(
      id: 'hunt-$accountId',
      account: accountId,
    );

    final conflict = findMealConflict(accountId, effectiveConfig);
    if (conflict != null) {
      host.state.setHuntPreflight(refusal: conflict);
      return false;
    }

    final lastPass = _lastPreflightPassTimes[accountId];
    final recentlyChecked =
        lastPass != null && DateTime.now().difference(lastPass).inSeconds < 15;

    if (!recentlyChecked) {
      final verdict = await engine.preflight(rule, hunt: effectiveConfig);

      // The screen went away before the answer arrived. Nothing is started, and
      // the caller must release any service the platform started.
      if (!host.mounted) return false;

      if (!verdict.passed) {
        host.state.setHuntPreflight(
          refusal: _describeFailures(verdict.failures),
        );
        if (config.enabled) {
          await host.state.saveHuntConfigFor(
            accountId,
            effectiveConfig.copyWith(enabled: false),
          );
        }
        return false;
      }
    }

    _lastPreflightPassTimes[accountId] = DateTime.now();
    host.state.setHuntPreflight(summary: _describeReady(effectiveConfig));
    host.state.setHuntRunning(true, accountId);

    // The listener must be in place before the hunt starts: the purchase
    // notification is posted from it, and a hunt that wins in its first
    // second must not find the listener missing.
    engine.setListener(
      'hunt-$accountId',
      HuntNotifier(
        service: hunts,
        accountId: accountId,
        configStore: host.state.huntConfigStore,
        mealStore: host.state.reservations.mealStore,
        successStore: host.state.huntSuccessStore,
        onPersistMealStore: () => host.services.mealStore.persist(),
        onClaimedCallback: (listing, reservation) async {
          if (!host.mounted) return;
          // The purchase has already been charged when the claim lands, so the
          // balance on screen is stale by exactly its price. Subtract it right
          // away — that keeps the figure honest even if the portal read below
          // fails — and then read the portal back, which is the authority and
          // also catches anything else that changed during the hunt.
          final currentBalance = host.state.balanceFor(accountId);
          if (currentBalance != null) {
            final next = currentBalance - listing.priceRial;
            host.state.setBalance(
              accountId,
              next > 0 ? next : 0,
              fromPortal: false,
            );
          }
          unawaited(host.fetchAccountBalance(accountId));
          host.state.reservations.mealsChanged();
          unawaited(_huntStatusSubs[accountId]?.cancel());
          _huntStatusSubs.remove(accountId);
          host.state.setHuntRunning(false, accountId);
          await host.state.reloadHuntSuccess(accountId);
          final current = host.state.huntConfigFor(accountId);
          if (current != null && current.enabled) {
            await host.state.saveHuntConfigFor(
              accountId,
              current.copyWith(enabled: false),
            );
          }
        },
        onEndedCallback: (state, reason) async {
          if (!host.mounted) return;
          unawaited(_huntStatusSubs[accountId]?.cancel());
          _huntStatusSubs.remove(accountId);
          host.state.setHuntRunning(false, accountId);
          final current = host.state.huntConfigFor(accountId);
          if (current != null && current.enabled) {
            await host.state.saveHuntConfigFor(
              accountId,
              current.copyWith(enabled: false),
            );
          }
        },
      ),
    );

    await hunts.start(accountId: accountId, config: effectiveConfig);
    unawaited(_huntStatusSubs[accountId]?.cancel());
    _huntStatusSubs[accountId] = engine.watch('hunt-$accountId').listen((
      status,
    ) {
      if (host.mounted) host.state.setHuntStatus(status, accountId);
    });
    return true;
  }

  /// Stops the hunt's foreground service, if one is running.
  ///
  /// Used on the paths where the platform started the service but the hunt
  /// could not run. A foreground service with no hunt behind it is a battery
  /// drain and a notification the student cannot clear.
  Future<void> releaseHuntService([AccountId? accountId]) async {
    try {
      await host.services.bridge.stopHuntService(accountId: accountId);
    } catch (_) {
      // The service releases itself when the process ends anyway.
    }
  }

  /// Stops a running hunt.
  Future<void> stopHunt(AccountId accountId) async {
    unawaited(_huntStatusSubs[accountId]?.cancel());
    _huntStatusSubs.remove(accountId);
    await host.services.hunts.stop(accountId);
    host.state.setHuntRunning(false, accountId);
    final current = host.state.huntConfigFor(accountId);
    if (current != null && current.enabled) {
      await host.state.saveHuntConfigFor(
        accountId,
        current.copyWith(enabled: false),
      );
    }
    await host.services.bridge.cancelHuntAlarm(accountId);
  }

  /// The Persian text for a pre-flight refusal.
  ///
  /// The text itself lives in `lib/core/portal/preflight.dart`, because the same
  /// refusal is shown here and in a notification when the hunt ran headless —
  /// and two copies of it would drift, with the copy nobody is looking at
  /// being the one that matters most when the app is closed.
  String _describeFailures(List<PreflightFailure> failures) =>
      describePreflightFailures(failures);

  /// The Persian summary of a ready hunt.
  String _describeReady(HuntConfig config) {
    final dishes = config.dishPriority.map((d) => d.name).join('، ');
    final halls = config.hallPriority.isEmpty
        ? 'هر سلفی'
        : config.hallPriority.map((h) => h.name).join('، ');
    final reqs = config.projectedRequests();
    final reqsText = reqs < 0
        ? 'نامحدود (سرعت حداکثر)'
        : 'حدود ${toPersianDigits(reqs)}';
    return 'آماده: $dishes — $halls — $reqsText درخواست.';
  }
}
