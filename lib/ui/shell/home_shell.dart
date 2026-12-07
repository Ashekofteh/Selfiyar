import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/auth/account.dart';
import '../../core/hunt/hunt_config.dart';
import '../../core/hunt/hunt_notify.dart' show mealSlotPersian;
import '../../core/hunt/hunt_schedule.dart';
import '../../core/meal/models.dart';
import '../../core/meal/local_menu_store.dart';
import '../../core/shared/persian.dart';
import '../../core/meal/pending_request.dart';
import '../../core/portal/portal.dart';
import '../../core/portal/preflight.dart';
import '../../core/shared/service_calendar.dart';
import '../../core/hunt/snipe.dart';
import '../../core/auth/session.dart'
    show SessionNeedsCaptcha, SessionReady, SessionUnavailable;
import '../../core/auth/session_manager.dart'
    show
        LoginRejectedException,
        PortalUnreachableException,
        SessionUnavailableException;
import '../../core/shared/time.dart';
import '../../core/finance/top_up.dart';
import '../../platform/hunt_service.dart';
import '../../platform/notification_ids.dart';
import '../../platform/platform_services.dart';
import '../../platform/portal_sync.dart';
import '../../platform/reminder_delivery.dart';
import '../../platform/reminder_service.dart';
import '../../platform/app_update_service.dart';
import '../../platform/reservation_service.dart'
    show BatchReservationOutcome, ReservationFailure, ReservationOutcome;
import '../../core/meal/meal_invariant.dart' show MealSource;
import '../app_state.dart';
import '../../core/reminder/reminder.dart' show ReminderSlot;
import '../features/accounts/accounts_screen.dart';
import '../features/reminders/meal_reminder_screen.dart';
import 'onboarding_sheet.dart';
import '../features/reservations/booking_sheet.dart';
import '../features/reservations/meal_detail_sheet.dart';
import '../features/accounts/captcha_dialog.dart';
import '../features/accounts/portal_message_dialog.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/hunt/hunt_screen.dart';
import '../features/reminders/reminders_screen.dart';
import '../features/reservations/reservations_screen.dart';

import 'package:flutter/services.dart';

import '../features/top_up/top_up_gateway_screen.dart';
import '../features/top_up/top_up_sheet.dart';
import '../features/reservations/reservation_table_model.dart';
import '../features/reservations/receipt_loading_dialog.dart';
import '../features/reservations/batch_booking_loading_dialog.dart';
import '../../platform/basket_sale_monitor.dart';

/// The app's navigation shell.
///
/// A bottom navigation bar rather than a drawer: the app has four destinations
/// and a student checks it a few times a day, so the bar keeps them one tap away
/// instead of behind a menu.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.state, required this.services});

  final AppState state;

  /// The platform services, so the screens can reach the portal.
  final AppServices services;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _index = 0;

  /// Reads the portal for the saved accounts and refreshes the local mirror.
  late final PortalSync _sync;

  /// Delivers a fired reminder alarm.
  late final ReminderDelivery _delivery;

  /// Monitors Food Basket listings in the background.
  late final BasketSaleMonitor _basketSaleMonitor;

  bool _isSettlingTopUp = false;
  bool _isTopUpFlowOpen = false;
  StreamSubscription<bool>? _connectivitySub;
  StreamSubscription<List<PortalMessage>>? _portalMessagesSub;
  final List<PortalMessage> _pendingPortalMessages = [];
  Timer? _portalMessageFlushTimer;
  bool _isShowingPortalMessages = false;
  final Map<AccountId, StreamSubscription<SnipeRunStatus>> _huntStatusSubs = {};
  final Map<AccountId, DateTime> _lastPreflightPassTimes = {};
  AccountId? _pendingTargetAccount;
  bool _pendingTargetIsHunt = false;
  int _reservationsWeekOffset = 0;
  late final Future<void> _menuRestoreFuture;
  final Set<AccountId> _menuFetchInFlight = {};

  List<MealMenu> _menusForAccount(AccountId? accountId) {
    if (accountId == null) return widget.services.menuStore.store.all;
    return widget.services.menuStore.store.forAccount(accountId);
  }

  MealMenu? _findMenuFor(AccountId accountId, DateTime date, MealSlot slot) =>
      widget.services.menuStore.store.find(date, slot, accountId: accountId);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    if (widget.state.clock == null) {
      widget.state.clock = widget.services.clock;
    }

    _menuRestoreFuture = widget.services.menuStore.restore().then((_) {
      if (mounted && widget.services.menuStore.store.isNotEmpty) {
        widget.state.menusChanged();
        setState(() {});
      }
    });
    unawaited(_menuRestoreFuture);

    widget.state.setOffline(widget.services.connectivity.isOffline);
    unawaited(widget.services.connectivity.checkConnection());
    _connectivitySub = widget.services.connectivity.onConnectivityChanged
        .listen((isOnline) {
          if (!mounted) return;
          widget.state.setOffline(!isOnline);
          if (isOnline) {
            unawaited(
              refreshFromPortal(isAutoRefresh: true, fetchTableMenu: true),
            );
          }
        });
    _portalMessagesSub = widget.services.portalMessages.listen(
      _onPortalMessagesReceived,
    );

    _sync = PortalSync(
      client: widget.services.client,
      sessions: widget.services.sessions,
      mealStore: widget.services.mealStore.store,
      // The mirror is shared with the UI and the reminder service, so a
      // change has to be persisted and the screens have to redraw.
      persist: widget.services.mealStore.persist,
      onMealsChanged: widget.state.mealsChanged,
    );

    _delivery = ReminderDelivery(
      service: widget.services.reminders,
      accounts: widget.state.accounts,
      clock: widget.services.clock,
      // The nudge asks what an account does not hold, so it needs a live read
      // rather than the mirror: a cache cannot tell "not booked" from "not
      // read yet".
      readReservations: (accountId) => widget.services.sessions.withSession(
        accountId,
        (session) => widget.services.client.fetchReservations(session),
      ),
      persist: widget.services.mealStore.persist,
    );

    // A configuration change re-arms the alarms, so the alarms always match
    // the settings the user sees.
    widget.state.onReminderConfigChanged = (config) {
      unawaited(
        widget.services.reminders
            .schedule(config, clock: widget.services.clock)
            .catchError((_) {}),
      );
    };

    // A hunt configuration change re-arms that account's wake-up, so the
    // promise the hunt screen makes — «این شکار ... هنگام بازه زمانی خود شروع
    // می‌شود» — is kept in step with the settings the student can see.
    //
    // The callback carries the account, because the alarm is per account.
    widget.state.onHuntConfigChanged = (accountId, config) {
      unawaited(_armHunt(accountId, config));
    };

    _basketSaleMonitor = BasketSaleMonitor(
      bridge: widget.services.bridge,
      state: widget.state,
      sync: _sync,
      clock: widget.services.clock,
    );

    widget.state.onBasketSalesChanged = () {
      unawaited(_basketSaleMonitor.startOrUpdate());
    };

    widget
        .state
        .onBasketMealSold = (key, accId, date, slot, dishName, priceRial) {
      unawaited(
        _basketSaleMonitor.notifySold(dishName: dishName, priceRial: priceRial),
      );
      if (mounted) {
        final priceText = formatTomanPersian(priceRial);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'غذای «$dishName» در سبد به فروش رسید و مبلغ $priceText به اعتبارتان بازگشت.',
            ),
            backgroundColor: Colors.green.shade700,
            duration: const Duration(seconds: 5),
          ),
        );
      }
    };

    unawaited(_basketSaleMonitor.startOrUpdate());

    // The platform can ask for a hunt, or report that a reminder alarm fired.
    widget.services.bridge.onHuntRequested((payload) {
      if (!mounted) return;
      if (payload == null) return;
      if (_handleDeepLink(payload)) return;
      if (!widget.state.accounts.any((a) => a.id == payload)) return;
      unawaited(_answerHuntRequest(payload));
    });

    // The alarms are armed from the configuration, so they exist as soon as
    // the app starts. A reminder that only works after the user has opened
    // the app once is not a reminder.
    //
    // **After the load, not on the first frame.** The configuration lives on
    // disk and is read asynchronously, so arming on the first frame would use
    // the *default* configuration — which names no accounts, so no alarm
    // would be set. The failure is silent: the app looks healthy and the
    // reminders never fire.
    //
    // Both orders are handled. The load may finish before this shell is
    // built, or after — and the app root starts the load without awaiting it,
    // so "after" is the normal cold-start order. The callback covers the
    // second, and the check below covers the first.
    widget.state.onLoaded = () {
      if (mounted) {
        setState(() {});
        if (_pendingTargetAccount != null) {
          if (widget.state.accounts.any((a) => a.id == _pendingTargetAccount)) {
            if (_pendingTargetIsHunt) {
              widget.state.selectHuntAccount(_pendingTargetAccount!);
              unawaited(widget.state.reloadHuntSuccess(_pendingTargetAccount!));
            } else {
              widget.state.selectReservationsAccount(_pendingTargetAccount!);
            }
          }
          _pendingTargetAccount = null;
          _pendingTargetIsHunt = false;
        }
        unawaited(_armReminders());
        unawaited(_armHunts());
        unawaited(_deliverPending());
        unawaited(_answerPendingRequests());
        _triggerAutoRefreshOnStartup();
        unawaited(_checkUpdatesQuietly());
      }
    };
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_checkFirstRunOnboarding());
      unawaited(
        widget.services.bridge.getInitialDeepLink().then((deepLink) {
          if (!mounted || deepLink == null) return;
          _handleDeepLink(deepLink);
        }),
      );
      if (widget.state.isLoaded) {
        unawaited(_armReminders());
        unawaited(_armHunts());
        unawaited(_deliverPending());
        unawaited(_answerPendingRequests());
        _triggerAutoRefreshOnStartup();
        unawaited(_checkUpdatesQuietly());
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycleState) {
    if (lifecycleState == AppLifecycleState.resumed) {
      unawaited(widget.state.reloadHuntConfigs());
      for (final acc in widget.state.accounts) {
        final ruleId = 'hunt-${acc.id}';
        if (!widget.services.engine.isRunning(ruleId)) {
          unawaited(_huntStatusSubs[acc.id]?.cancel());
          _huntStatusSubs.remove(acc.id);
          widget.state.setHuntRunning(false, acc.id);
        } else if (!_huntStatusSubs.containsKey(acc.id)) {
          _huntStatusSubs[acc.id] = widget.services.engine.watch(ruleId).listen((
            status,
          ) {
            if (mounted) widget.state.setHuntStatus(status, acc.id);
          });
          widget.state.setHuntRunning(true, acc.id);
        }
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_connectivitySub?.cancel());
    unawaited(_portalMessagesSub?.cancel());
    _portalMessageFlushTimer?.cancel();
    for (final sub in _huntStatusSubs.values) {
      unawaited(sub.cancel());
    }
    _huntStatusSubs.clear();
    unawaited(_basketSaleMonitor.stop());
    widget.state.onBasketSalesChanged = null;
    widget.state.onBasketMealSold = null;
    widget.state.onReminderConfigChanged = null;
    widget.state.onHuntConfigChanged = null;
    widget.state.onLoaded = null;
    super.dispose();
  }

  /// Reads every account's balance once, at launch, without a prompt.
  ///
  /// ## Why this is not [refreshFromPortal]
  ///
  /// The student asked for the balance to be fresh whenever they open the app
  /// — it is the figure they judge a hunt against, and a balance from three
  /// days ago is the figure the hunt's own pre-flight will contradict the
  /// moment it wakes. But a launched app is not a student looking at a dialog:
  /// if the portal wants a CAPTCHA, [refreshFromPortal] would open a modal
  /// over whatever screen the app started on.
  ///
  /// So this path never prompts. The session is asked for with no solver
  /// fallback — `SessionManager.sync` returns `needsCaptcha` rather than
  /// stopping for an answer — and a result that needs one is left alone: the
  /// balance stays as it was, the student's own refresh (which *does* ask) is
  /// how they answer it, and nothing is reported as an error. A quiet failure
  /// that leaves a stale figure is better than a modal the student did not
  /// ask for.
  ///
  /// ## Why it does not touch the syncing flag
  ///
  /// That flag drives the refresh button's spinner. A quiet read that never
  /// prompted must not make the button look busy — the student would read it
  /// as "a refresh is running" and wait for a result that is not coming.
  /// Shows onboarding guide on first launch for brand new users.
  Future<void> _checkFirstRunOnboarding() async {
    try {
      final seen =
          await widget.services.plainStore.readBool('onboarding_completed') ??
          false;
      if (seen) return;

      if (!widget.state.isLoaded) {
        await widget.state.load();
      }

      // If user already has accounts saved, they are an existing user who upgraded.
      // Silently mark as completed so we do not disrupt their daily food booking.
      if (widget.state.accounts.isNotEmpty) {
        await widget.services.plainStore.writeBool(
          'onboarding_completed',
          true,
        );
        return;
      }

      if (mounted) {
        unawaited(
          showOnboardingGuide(
            context,
            plainStore: widget.services.plainStore,
            isFirstLaunch: true,
          ),
        );
      }
    } catch (_) {}
  }

  /// Checks for application updates silently in the background.
  ///
  /// Adheres to standard 24-hour rate limits and never displays disruptive modal popups.
  /// If a new version is available, it illuminates a subtle badge on the About icon.
  Future<void> _checkUpdatesQuietly() async {
    try {
      final result = await widget.services.updates.checkForUpdates(
        force: false,
      );
      if (mounted && result.status == AppUpdateStatus.updateAvailable) {
        widget.state.setHasAvailableUpdate(true);
      }
    } catch (_) {
      // Quiet background check: never throw or disrupt the user
    }
  }

  bool _hasAutoRefreshedOnLaunch = false;

  void _triggerAutoRefreshOnStartup() {
    if (_hasAutoRefreshedOnLaunch) return;
    if (widget.state.accounts.isEmpty) return;
    if (widget.services.connectivity.isOffline) return;
    _hasAutoRefreshedOnLaunch = true;
    unawaited(_autoRefreshOnStartup());
  }

  /// Performs a non-blocking parallel refresh upon application startup.
  ///
  /// Spins the refresh button smoothly, refreshes all accounts in parallel,
  /// hydrates missing per-account weekly menus when multiple accounts are
  /// registered, and avoids opening disruptive blocking CAPTCHA modals.
  Future<void> _autoRefreshOnStartup() async {
    await _menuRestoreFuture;
    if (!mounted) return;
    final accounts = widget.state.accounts;
    final needsPerAccountMenuSync =
        accounts.length > 1 &&
        accounts.any(
          (a) => !widget.services.menuStore.store.hasMenusForAccount(a.id),
        );
    await refreshFromPortal(
      isAutoRefresh: true,
      fetchTableMenu: needsPerAccountMenuSync ? true : null,
    );
  }

  /// The balance shown to the student, when it is fresh enough to stand in
  /// for a pre-write portal read.
  ///
  /// The window is deliberately short: a stale figure must not stand in for
  /// the portal's own answer.
  int? _freshBalanceRial(AccountId accountId) {
    final balance = widget.state.balanceFor(accountId);
    final readAt = widget.state.balanceReadAtFor(accountId);
    if (balance == null || readAt == null) return null;
    final age = DateTime.now().toUtc().difference(readAt.toUtc());
    return age < const Duration(minutes: 2) ? balance : null;
  }

  /// Fetches the fresh balance for [accountId] directly from the portal and
  /// updates [widget.state], keeping the reservations header and accounts
  /// screen in exact sync.
  Future<void> _fetchAccountBalance(AccountId accountId) async {
    try {
      final balance = await widget.services.sessions.withSession(
        accountId,
        (session) => widget.services.client.fetchBalance(session),
      );
      if (mounted) {
        widget.state.setBalance(accountId, balance.amountRial);
        if (balance.profileName != null &&
            balance.profileName!.trim().isNotEmpty) {
          await widget.state.setProfileName(
            accountId,
            balance.profileName!.trim(),
          );
        }
      }
    } catch (_) {
      try {
        final syncResult = await _sync.sync(accountId);
        if (syncResult.ok && mounted && syncResult.balanceRial != null) {
          widget.state.setBalance(accountId, syncResult.balanceRial!);
        }
      } catch (_) {}
    }
  }

  /// Arms the wake-up for every account that has a hunt.
  ///
  /// The alarm is derived from the configuration, so it is armed on **load**
  /// as well as on change: a hunt that was set up yesterday must still start
  /// by itself today, with the app closed and never opened since. And a
  /// reboot clears every alarm, so the re-arm after a reboot is the same
  /// call.
  Future<void> _armHunts() async {
    await Future.wait(
      widget.state.accounts.map((account) async {
        final config = widget.state.huntConfigFor(account.id);
        if (config == null) return;
        await _armHunt(account.id, config);
      }),
    );
  }

  /// Arms the wake-up for one account's hunt, and records the schedule.
  ///
  /// The result is recorded so the hunt screen can say **when** the hunt will
  /// start. A card that claims the hunt starts by itself, without saying
  /// when, is a claim the student cannot check — and the whole point of the
  /// switch is that they can.
  Future<void> _armHunt(AccountId accountId, HuntConfig config) async {
    try {
      final result = await widget.services.huntSchedule.arm(
        accountId: accountId,
        config: config,
        clock: widget.services.clock,
      );
      if (!mounted) return;
      widget.state.setHuntSchedule(accountId, result);
    } catch (_) {
      // The platform may not be ready, or the exact-alarm permission may not
      // be granted. The hunt screen states the permission situation, and a
      // failed arm must not take the app down with it.
    }
  }

  /// Answers the requests the platform made while the app was not running.
  ///
  /// ## Why this exists
  ///
  /// The platform can ask the Dart side to do things at moments when there is
  /// no Dart side to ask. A **hunt** wake-up fires from an alarm, and a
  /// **reboot** fires from `BootReceiver` — and at boot the process is by
  /// definition dead, so the reboot's signal could never arrive even in
  /// principle. Both were delivered through a channel that only exists while
  /// the activity is alive, so both were lost: the service started, posted
  /// its notification, and told nobody.
  ///
  /// The native side records them now, and this picks them up.
  ///
  /// ## The re-arm comes first
  ///
  /// The alarms are cleared by a reboot, so the re-arm is the request that
  /// must not be lost. And it is cheap — it needs no network and no session.
  /// The hunt is answered afterwards, and only if its account's configuration
  /// says the hunt is switched on: a hunt the student turned off must not be
  /// started by a wake-up they did not ask for.
  Future<void> _answerPendingRequests() async {
    final bridge = widget.services.bridge;

    List<String> entries;
    try {
      entries = await bridge.pendingRequests();
    } catch (_) {
      return;
    }
    if (entries.isEmpty) return;

    final answered = <String>[];

    for (final entry in entries) {
      final request = PendingRequest.parse(entry);
      if (request == null) continue;

      switch (request.kind) {
        case PendingRequestKind.rearm:
          // The alarms were cleared by the reboot; arm them again.
          await _armReminders();
          await _armHunts();
          answered.add(entry);

        case PendingRequestKind.hunt:
          if (await _answerHuntRequest(request.payload!)) {
            answered.add(entry);
          }
      }
    }

    // Only what was answered is cleared, so a request that was recorded and
    // then could not be carried out stays owed.
    if (answered.isEmpty) return;
    try {
      await bridge.clearPendingRequests(answered);
    } catch (_) {
      // A duplicate answer is better than a lost one.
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
  Future<bool> _answerHuntRequest(AccountId accountId) async {
    final config = widget.state.huntConfigFor(accountId);
    if (config == null) return false;
    if (!config.enabled) return false;

    final started = await _startHunt(accountId, config);

    if (!started) {
      // The pre-flight refused, or the screen went away. The platform's
      // foreground service is standing with nothing behind it, so it is
      // released here — the same rule the headless path follows, where the
      // service stops rather than sit on screen claiming to watch the basket.
      //
      // The record is left owed: the platform asked, and the answer was no.
      // Clearing it would lose the fact that a wake-up was missed, and the
      // next launch should try again once the reason is fixed.
      await _releaseHuntService(accountId);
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
      await widget.services.bridge.clearPendingRequests([
        PendingRequest.hunt(accountId).entry,
      ]);
    } catch (_) {
      // A duplicate hunt is better than a lost one.
    }
  }

  /// Arms the reminder alarms for the current configuration.
  Future<void> _armReminders() async {
    try {
      await widget.services.reminders.schedule(
        widget.state.reminderConfig,
        clock: widget.services.clock,
      );
    } catch (_) {
      // The platform may not be ready, or the exact-alarm permission may not
      // be granted. The reminder screen states the permission situation, and a
      // failed arm must not take the app down with it.
    }
  }

  /// Delivers the reminders that were owed while the app was not running.
  ///
  /// The alarm fires when the app may not be running, and the digest is
  /// composed in Dart — so when the process was dead the alarm fired into
  /// nothing and the reminder was lost without a sound. The native side
  /// records the delivery, and this delivers it.
  ///
  /// It runs after the configuration is loaded, because the digest is
  /// composed against the configuration: delivering against the *default*
  /// configuration would name no accounts and say nothing, which is the same
  /// silence the bug produced.
  Future<void> _deliverPending() async {
    final bridge = widget.services.bridge;
    List<String> pending;
    try {
      pending = await bridge.pendingDeliveries();
    } catch (_) {
      return;
    }
    if (pending.isEmpty) return;

    _delivery
      ..config = widget.state.reminderConfig
      ..accounts = widget.state.accounts;

    final delivered = await _delivery.deliverPending(pending);

    // Only what was actually delivered is cleared. A delivery that failed
    // stays owed, so it is not lost by a transient failure.
    if (delivered.isNotEmpty) {
      try {
        await bridge.clearPendingDeliveries(delivered);
      } catch (_) {
        // The record is cleared on the next successful delivery anyway: a
        // duplicate digest is better than a lost one.
      }
    }
  }

  bool _isMealReminderScreenOpen = false;

  /// Opens the dedicated meal reminder screen for the given slot.
  Future<void> _openMealReminderScreen(ReminderSlot slot) async {
    if (!mounted || _isMealReminderScreenOpen) return;
    _isMealReminderScreenOpen = true;

    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MealReminderScreen(
            slot: slot,
            state: widget.state,
            services: widget.services,
            onRefresh: refreshFromPortal,
            onForgotReceipt:
                (date, mealSlot, dishName, reserveType, {targetAccount}) =>
                    _handleForgotReceipt(
                      date,
                      mealSlot,
                      dishName,
                      reserveType,
                      targetAccount,
                    ),
            onSellMeal: (date, mealSlot, dishName, {targetAccount}) =>
                _sellMeal(date, mealSlot, targetAccount: targetAccount),
            onRemoveFromSell: (date, mealSlot) =>
                _removeFromSell(date, mealSlot),
            onOpenHunt: (targetSlot, targetDate) {
              Navigator.of(context).pop();
              setState(() => _index = 4);
              unawaited(loadMarket(date: targetDate));
            },
          ),
        ),
      );
    } finally {
      _isMealReminderScreenOpen = false;
    }
  }

  /// Parses deep link payload for reminders (e.g. reminder/lunch, reminder://evening).
  static ReminderSlot? _parseReminderDeepLink(String? payload) {
    if (payload == null) return null;
    final clean = payload
        .replaceFirst('reminder://', '')
        .replaceFirst('reminder/', '')
        .trim();
    if (clean == 'lunch') return ReminderSlot.lunch;
    if (clean == 'evening') return ReminderSlot.evening;
    return null;
  }

  /// Handles various deep links and actions from notifications and platform intents.
  bool _handleDeepLink(String deepLink) {
    if (deepLink == 'refresh') {
      unawaited(refreshFromPortal());
      return true;
    }
    if (deepLink == BasketSaleMonitor.payload) {
      unawaited(_basketSaleMonitor.checkNow());
      return true;
    }
    if (deepLink == BasketSaleMonitor.deepLink ||
        deepLink == 'transactions' ||
        deepLink == 'finance') {
      setState(() => _index = 2);
      return true;
    }
    final reminderSlot = _parseReminderDeepLink(deepLink);
    if (reminderSlot != null) {
      unawaited(_openMealReminderScreen(reminderSlot));
      return true;
    }
    if (deepLink == 'reminder/nudge' ||
        deepLink == 'reminder://nudge' ||
        deepLink == ReminderService.nudgePayload) {
      setState(() => _index = 1);
      return true;
    }
    if (ReminderService.slotFor(deepLink) != null) {
      unawaited(_onReminderFired(deepLink));
      return true;
    }
    if (deepLink.startsWith('reservations://')) {
      final target = deepLink.replaceFirst('reservations://', '');
      if (target.startsWith('week/')) {
        widget.state.setHuntRunning(false);
        final offset = int.tryParse(target.replaceFirst('week/', '')) ?? 0;
        setState(() {
          _reservationsWeekOffset = offset;
          _index = 1;
        });
        return true;
      }
      if (target.isNotEmpty && target != 'menus') {
        widget.state.setHuntRunning(false, target);
        if (widget.state.isLoaded &&
            widget.state.accounts.any((a) => a.id == target)) {
          widget.state.selectReservationsAccount(target);
        } else {
          _pendingTargetAccount = target;
          _pendingTargetIsHunt = false;
        }
        unawaited(widget.state.reloadHuntConfig(target));
      } else {
        widget.state.setHuntRunning(false);
      }
      setState(() => _index = 1);
      return true;
    }
    final uri = Uri.tryParse(deepLink);
    if (uri != null && uri.scheme == 'nut' && uri.host == 'hunt-success') {
      final account = uri.queryParameters['account'];
      if (account != null) {
        widget.state.setHuntRunning(false, account);
        if (widget.state.isLoaded &&
            widget.state.accounts.any((a) => a.id == account)) {
          widget.state.selectHuntAccount(account);
        } else {
          _pendingTargetAccount = account;
          _pendingTargetIsHunt = true;
        }
        unawaited(widget.state.reloadHuntConfig(account));
        unawaited(widget.state.reloadHuntSuccess(account));
        // The notification is the student's first sight of a purchase that may
        // have happened while the app was not in front of them, so the balance
        // they see next to it must be the portal's, not the one from before
        // the hunt.
        unawaited(_fetchAccountBalance(account));
      } else {
        unawaited(widget.state.reloadHuntConfigs());
      }

      unawaited(loadMarket());
      setState(() => _index = 4);
      return true;
    }
    return false;
  }

  /// Delivers a reminder whose alarm fired.
  Future<void> _onReminderFired(String? payload) async {
    _delivery
      ..config = widget.state.reminderConfig
      ..accounts = widget.state.accounts;
    await _delivery.handleFire(payload);

    // The receiver records the payload before handing it over, so a live
    // fire has already left a copy of it owed. That copy is cleared here:
    // the digest has been delivered, and the next launch must not deliver it
    // a second time.
    if (payload == null) return;
    try {
      await widget.services.bridge.clearPendingDeliveries([payload]);
    } catch (_) {
      // A duplicate digest is better than a lost one.
    }
  }

  /// Reads the menu's dishes and halls for the hunt screen.
  ///
  /// The dishes and the halls come from the **official weekly menu**
  /// (`Reservation.aspx`), not from the marketplace (`FoodBasketBuy.aspx`).
  ///
  /// ## Why the menu and not the marketplace
  ///
  /// The portal answers two different questions with two different pages:
  ///
  ///  * the **weekly menu** names the halls that *serve* a meal, and the
  ///    dishes the university offers for it;
  ///  * the **buy page** names the halls that have *released* a meal into the
  ///    marketplace.
  ///
  /// The marketplace's hall list is a strict **subset** of the menu's: a
  /// hall appears there only once one of its students has released that
  /// meal. A list built from the marketplace therefore hides every hall that
  /// has not yet released anything — and a hall that has not released
  /// anything *yet* is exactly the one a hunt needs to be able to name,
  /// because the market fills up **during** the hunt window. A "prefer
  /// Central, fall back to Engineering" hunt that could not name Engineering
  /// would never use the fallback.
  ///
  /// The marketplace remains the source of **listings** — that is where a
  /// hunt's matching and claiming happen — and only there.
  ///
  /// The read is for the hunt's **target date**, because the menu is a
  /// per-date view: the portal publishes a different set of dishes every day.
  /// A hunt for tomorrow's dinner must show tomorrow's menu, not today's.
  ///
  /// The read **establishes a session** rather than reusing one that happens
  /// to be lying around. A hunt screen opened on a cold start would otherwise
  /// show an empty menu, and an empty menu looks exactly like a menu with
  /// nothing on it — a message the user would read as "no food that day"
  /// rather than "the app could not reach the portal".
  Future<void> loadMarket({DateTime? date}) async {
    final accounts = widget.state.accounts;
    if (accounts.isEmpty) return;

    final accountId = widget.state.activeHuntAccount ?? accounts.first.id;
    final targetDate =
        date ??
        _currentHuntConfig?.targetDate ??
        _defaultHuntTargetDate(
          _currentHuntConfig?.targetSlot ?? MealSlot.dinner,
        );

    // Remember what this read is for, so a later change of target knows the
    // list on screen is stale.
    _marketFor = _currentHuntConfig;

    try {
      final menus = await widget.services.sessions.withSession(
        accountId,
        (session) => widget.services.client.fetchMenu(session, targetDate),
      );
      if (!mounted) return;
      final currentAccountId =
          widget.state.activeHuntAccount ??
          (widget.state.accounts.isEmpty ? null : widget.state.accounts.first.id);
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
    } catch (e) {
      _reportMarketError('خواندن منوی غذا از سامانه ممکن نشد.');
    }
  }

  /// Records a failed menu read, so the screen says why it is empty.
  void _reportMarketError(String message) {
    if (!mounted) return;
    setState(() {
      _marketDishes = const [];
      _marketHalls = const [];
      _menus = null;
      _marketError = message;
    });
  }

  bool _isRefreshing = false;
  final _AsyncMutex _captchaDialogMutex = _AsyncMutex();

  /// Reads every account's balance and reservations from the portal in parallel,
  /// as well as the active account's weekly bookable menu.
  ///
  /// Concurrently refreshes all accounts without blocking the UI,
  void _notifyMealStatusChange(MealStatusChange change) {
    // Eaten/consumed meals should not trigger user notifications.
    if (change.type == MealChangeType.consumed) {
      return;
    }

    final jDate = toJalali(change.date);
    final slotStr = change.slot.persianName;
    final dish = change.dishName ?? 'غذا';
    final String title;
    final String body;

    switch (change.type) {
      case MealChangeType.consumed:
        return;
      case MealChangeType.cancelled:
        title = 'لغو رزرو';
        body = 'رزرو وعده «$dish» ($slotStr ${jDate.dayMonth}) لغو شد.';
        break;
      case MealChangeType.booked:
        title = 'ثبت رزرو';
        body = 'رزرو وعده «$dish» ($slotStr ${jDate.dayMonth}) ثبت شد.';
        break;
    }

    unawaited(
      widget.services.bridge.postNotification(
        id: NotificationIds.mealStatusId(
          day: change.date.day,
          slotIndex: change.slot.index,
        ),
        title: title,
        body: body,
        deepLink: 'reservations://${change.accountId}',
      ),
    );

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(body),
          duration: const Duration(seconds: 4),
          action: SnackBarAction(
            label: 'مشاهده',
            onPressed: () {
              widget.state.selectReservationsAccount(change.accountId);
              setState(() => _index = 1);
            },
          ),
        ),
      );
    }
  }

  void _handleMenuDiff(MenuDiffResult diff) {
    if (diff.nextWeekPublished) {
      const msg = 'برنامه غذایی هفته بعد در سامانه فعال شد.';
      unawaited(
        widget.services.bridge.postNotification(
          id: NotificationIds.menuWeekPublished,
          title: 'برنامه غذایی جدید',
          body: msg,
          deepLink: 'reservations://week/1',
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(msg),
            duration: const Duration(seconds: 4),
            action: SnackBarAction(
              label: 'مشاهده',
              onPressed: () {
                setState(() {
                  _reservationsWeekOffset = 1;
                  _index = 1;
                });
              },
            ),
          ),
        );
      }
    }
    if (diff.changedMenus.isNotEmpty) {
      final String msg;
      if (diff.changedMenus.length == 1) {
        final m = diff.changedMenus.first;
        final jDate = toJalali(m.date);
        final weekday =
            (m.date.weekday >= 1 && m.date.weekday < persianWeekdays.length)
            ? persianWeekdays[m.date.weekday]
            : '';
        final slotStr = m.slot.persianName;
        msg =
            'برنامه غذایی: قیمت یا منوی وعده $slotStr $weekday (${jDate.dayMonth}) تغییر یافت.';
      } else {
        msg =
            'برنامه غذایی: منو یا قیمت ${toPersianDigits(diff.changedMenus.length)} وعده تغییر یافت.';
      }

      unawaited(
        widget.services.bridge.postNotification(
          id: NotificationIds.menuChanged,
          title: 'تغییر در برنامه غذایی',
          body: msg,
          deepLink: 'reservations://menus',
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('برنامه غذایی به‌روزرسانی شد.'),
            duration: const Duration(seconds: 4),
            action: _index != 1
                ? SnackBarAction(
                    label: 'مشاهده',
                    onPressed: () => setState(() => _index = 1),
                  )
                : null,
          ),
        );
      }
    }
  }

  /// Refreshes state by querying the portal for all saved accounts,
  /// updates all balances and transactions, and updates the weekly reservation table.
  /// If [isAutoRefresh] is true, challenging CAPTCHA prompts are suppressed
  /// to keep startup non-intrusive.
  Future<void> refreshFromPortal({
    bool isAutoRefresh = false,
    bool? fetchTableMenu,
  }) async {
    if (widget.services.connectivity.isOffline) {
      final online = await widget.services.connectivity.checkConnection();
      if (!online) {
        if (!isAutoRefresh && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'اتصال به اینترنت برقرار نیست. آخرین اطلاعات ذخیره‌شده نمایش داده می‌شوند.',
              ),
              duration: Duration(seconds: 4),
            ),
          );
        }
        return;
      }
    }
    if (_isRefreshing) return;
    final accounts = widget.state.accounts;
    if (accounts.isEmpty) return;

    final shouldFetchTable = fetchTableMenu ?? !isAutoRefresh;

    _isRefreshing = true;
    widget.state.setSyncing(true);

    try {
      final activeAccount = accounts.firstWhere(
        (a) => a.id == widget.state.selectedReservationsAccountId,
        orElse: () => accounts.first,
      );
      final activeAccountId = activeAccount.id;

      // Prioritize the active account first in the pool so that menu fetching
      // unblocks without waiting behind other background accounts.
      final orderedAccounts = [
        activeAccount,
        ...accounts.where((a) => a.id != activeAccountId),
      ];

      final activeSyncCompleter = Completer<AccountSyncResult>();
      final otherAccountMenus = <AccountId, _BookableMenuResult>{};

      // 1. Concurrently sync all accounts in parallel with bounded pool,
      // and simultaneously fetch the weekly bookable menus for active account.
      final syncFuture = _runInPool<SavedAccount, AccountSyncResult>(
        orderedAccounts,
        (account) async {
          try {
            final result = await _readAccount(
              account.id,
              isAutoRefresh: isAutoRefresh,
            );
            if (account.id == activeAccountId &&
                !activeSyncCompleter.isCompleted) {
              activeSyncCompleter.complete(result);
            }
            if (shouldFetchTable &&
                account.id != activeAccountId &&
                result.ok) {
              otherAccountMenus[account.id] = await _fetchBookableMenus(
                account.id,
                isAutoRefresh: isAutoRefresh,
              );
            }
            return result;
          } catch (e) {
            final fallback = AccountSyncResult(
              accountId: account.id,
              ok: false,
              error: e.toString(),
            );
            if (account.id == activeAccountId &&
                !activeSyncCompleter.isCompleted) {
              activeSyncCompleter.complete(fallback);
            }
            return fallback;
          }
        },
        maxConcurrency: 3,
      );

      final menuFuture = shouldFetchTable
          ? _fetchBookableMenus(
              activeAccountId,
              activeAccountSync: activeSyncCompleter.future,
              isAutoRefresh: isAutoRefresh,
            )
          : Future<_BookableMenuResult>.value(const _BookableMenuResult());

      final results = await Future.wait([syncFuture, menuFuture]);

      if (!mounted) return;

      final syncResults = results[0] as List<AccountSyncResult>;
      final bookableResult = results[1] as _BookableMenuResult;

      // 2. Update weekly bookable menus per account if queried.
      if (shouldFetchTable) {
        final menusByAccount = <AccountId, _BookableMenuResult>{
          activeAccountId: bookableResult,
          ...otherAccountMenus,
        };
        final now = widget.services.clock.isSynced
            ? widget.services.clock.portalTodayUtc
            : DateTime.now().toUtc();
        final activeMenus = bookableResult.menus;
        final activeDiff = activeMenus != null
            ? widget.services.menuStore.store.diff(
                activeMenus.menus,
                now,
                accountId: activeAccountId,
              )
            : null;
        final activePartial = activeMenus?.partial ?? true;

        var anyUpserted = false;
        for (final entry in menusByAccount.entries) {
          final read = entry.value.menus;
          if (read != null) {
            widget.services.menuStore.store.upsert(
              read.menus,
              accountId: entry.key,
            );
            anyUpserted = true;
          }
        }

        if (anyUpserted) {
          await widget.services.menuStore.persist();
          widget.state.menusChanged();
          if (mounted) {
            setState(() {});
          }
        }

        if (activeDiff != null && !activePartial) {
          _handleMenuDiff(activeDiff);
        } else if (activeMenus == null &&
            !isAutoRefresh &&
            bookableResult.error != null &&
            _index == 1) {
          _showBookingProblem(
            'ارتباط با سامانه برقرار نشد. اتصال را بررسی کنید و دوباره تلاش '
            'کنید.',
          );
        }
      }

      // 3. Process account sync results and isolate transaction updates.
      for (final result in syncResults) {
        if (result.ok) {
          widget.state.setBalance(result.accountId, result.balanceRial ?? 0);
          if (result.profileName != null &&
              result.profileName!.trim().isNotEmpty) {
            await widget.state.setProfileName(
              result.accountId,
              result.profileName!.trim(),
            );
          }
          widget.state.updateTransactionsForAccount(
            result.accountId,
            result.transactions,
          );
          for (final change in result.statusChanges) {
            _notifyMealStatusChange(change);
          }
        } else {
          widget.state.setSyncError(
            result.accountId,
            result.error ?? 'خطای نامشخص',
          );
        }
      }

      await widget.services.mealStore.persist();
      widget.state.mealsChanged();
    } finally {
      _isRefreshing = false;
      if (mounted) widget.state.setSyncing(false);
      if (mounted && _pendingPortalMessages.isNotEmpty) {
        unawaited(_flushPendingPortalMessages());
      }
    }
  }

  /// Concurrently executes tasks with a bounded pool size to avoid overwhelming
  /// the network or server.
  static Future<List<R>> _runInPool<T, R>(
    List<T> items,
    Future<R> Function(T) worker, {
    int maxConcurrency = 3,
  }) async {
    if (items.isEmpty) return [];
    final results = List<R?>.filled(items.length, null);
    var index = 0;

    Future<void> runWorker() async {
      while (true) {
        final i = index++;
        if (i >= items.length) break;
        results[i] = await worker(items[i]);
      }
    }

    final workers = List.generate(
      math.min(maxConcurrency, items.length),
      (_) => runWorker(),
    );
    await Future.wait(workers);
    return results.cast<R>();
  }

  /// Fetches the weekly bookable menus for [accountId].
  Future<_BookableMenuResult> _fetchBookableMenus(
    AccountId accountId, {
    Future<AccountSyncResult>? activeAccountSync,
    bool isAutoRefresh = false,
  }) async {
    try {
      // If the active account has no live session and is actively syncing,
      // wait for it to complete authentication first so we don't issue
      // conflicting concurrent CAPTCHA login challenges.
      if (widget.services.sessions.sessionFor(accountId) == null &&
          activeAccountSync != null) {
        final timeout = isAutoRefresh
            ? const Duration(seconds: 35)
            : const Duration(seconds: 90);
        final syncResult = await activeAccountSync.timeout(
          timeout,
          onTimeout: () => AccountSyncResult(
            accountId: accountId,
            ok: false,
            error: 'Session sync timed out',
          ),
        );
        if (!syncResult.ok) {
          return _BookableMenuResult(error: syncResult.error);
        }
      }

      final menus = await widget.services.sessions.withSession(
        accountId,
        (session) => widget.services.client.fetchBookableMenus(session),
      );
      return _BookableMenuResult(menus: menus);
    } catch (e) {
      return _BookableMenuResult(error: e);
    }
  }

  /// Reads one account, asking the student for the CAPTCHA when it is needed.
  ///
  /// ## Why the answer is asked for twice
  ///
  /// The solver declined, so the student was asked and gave an answer. The
  /// login then succeeded — and the read that followed was **bounced** by the
  /// portal, because the session had been replaced while the student was
  /// reading. The read is retried with a fresh login, and that fresh login
  /// needs a CAPTCHA again.
  ///
  /// So a second question is legitimate, and the loop here handles it. The
  /// loop is bounded: the student can cancel, and a refusal ends it.
  ///
  /// ## Why the reported error is the last one
  ///
  /// The first sync's error says the solver could not read the code. That is
  /// true, and it is **no longer what happened** once the student answered.
  /// Reporting it would blame the app's own reader for a failure that came
  /// after the student did their part. So the error that reaches the screen
  /// is the one from the last attempt — the one that describes where things
  /// actually stopped.
  Future<AccountSyncResult> _readAccount(
    AccountId accountId, {
    bool isAutoRefresh = false,
  }) async {
    var result = await _sync.sync(accountId);
    if (!mounted) return result;

    // The solver declined and the portal wants the student to read the
    // CAPTCHA. That is not a dead end — it is a question — so the
    // student is asked, and the account is read again with their answer.
    var challenge = result.needsCaptcha;
    while (challenge != null) {
      final outcome = await _askForCaptcha(
        challenge,
        isAutoRefresh: isAutoRefresh,
      );
      if (!mounted) return result;

      if (outcome.declined) {
        // The student gave up. The first error is the truthful one: the code
        // was never read.
        return result;
      }

      if (outcome.refusalReason != null) {
        // The portal refused the answer, and it said why. That reason is the
        // one the student can act on — a wrong password, or a portal that
        // could not be reached — so it is the one that is reported.
        return AccountSyncResult(
          accountId: accountId,
          ok: false,
          error: outcome.refusalReason,
        );
      }

      // The session is now live, so the read goes through.
      result = await _sync.sync(accountId);
      if (!mounted) return result;
      challenge = result.needsCaptcha;
    }

    return result;
  }

  /// Asks the student to read the CAPTCHA, and logs in with their answer.
  ///
  /// Serialized through [_captchaDialogMutex] so that if multiple accounts require
  /// CAPTCHA entry concurrently, dialogs are presented sequentially rather than
  /// stacking over each other.
  Future<_CaptchaOutcome> _askForCaptcha(
    SessionNeedsCaptcha challenge, {
    bool isAutoRefresh = false,
  }) async {
    if (isAutoRefresh) {
      return const _CaptchaOutcome.declined();
    }

    return _captchaDialogMutex.protect(() => _askForCaptchaGuarded(challenge));
  }

  void _onPortalMessagesReceived(List<PortalMessage> incoming) {
    if (!mounted || incoming.isEmpty) return;
    _pendingPortalMessages.addAll(incoming);
    if (_isRefreshing || _isTopUpFlowOpen) return;
    _portalMessageFlushTimer?.cancel();
    _portalMessageFlushTimer = Timer(const Duration(milliseconds: 250), () {
      unawaited(_flushPendingPortalMessages());
    });
  }

  Future<void> _flushPendingPortalMessages() async {
    if (!mounted ||
        _isShowingPortalMessages ||
        _isRefreshing ||
        _isTopUpFlowOpen ||
        _pendingPortalMessages.isEmpty) {
      return;
    }
    _portalMessageFlushTimer?.cancel();
    _portalMessageFlushTimer = null;

    await _captchaDialogMutex.protect(() async {
      _isShowingPortalMessages = true;
      try {
        while (mounted &&
            !_isRefreshing &&
            !_isTopUpFlowOpen &&
            _pendingPortalMessages.isNotEmpty) {
          final batch = List<PortalMessage>.from(_pendingPortalMessages);
          _pendingPortalMessages.clear();
          final entries = PortalMessageDialog.groupMessages(
            batch,
            (accountId) =>
                widget.state.accountFor(accountId)?.resolvedName ?? accountId,
          );
          if (entries.isEmpty) continue;
          await PortalMessageDialog.show(context, entries: entries);
        }
      } finally {
        _isShowingPortalMessages = false;
      }
    });
  }

  Future<_CaptchaOutcome> _askForCaptchaGuarded(
    SessionNeedsCaptcha challenge,
  ) async {
    final account = widget.state.accountFor(challenge.accountId);
    final label = account?.alias ?? account?.studentId;

    final answer = await CaptchaDialog.show(
      context,
      imageBytes: challenge.imageBytes,
      previousAttempts: challenge.previousAttempts,
      accountLabel: label,
    );
    if (answer == null) return const _CaptchaOutcome.declined();

    // The session the image was fetched in is passed with the answer: the
    // portal judges the answer against that session, and it mints a new one
    // whenever it renders the login page. So an answer posted in the wrong
    // session is refused however correct the digits are.
    final result = await widget.services.sessions.loginWithCaptcha(
      challenge.accountId,
      answer,
      sessionId: challenge.sessionId,
    );

    if (result is SessionReady) return const _CaptchaOutcome.accepted();

    // A refused answer brings a **fresh** challenge, because the portal has
    // rotated the one the student answered. Showing the old image again
    // would invite the same wrong answer.
    if (result is SessionNeedsCaptcha) {
      if (!mounted) return const _CaptchaOutcome.declined();
      return _askForCaptchaGuarded(result);
    }

    // A plain refusal — a wrong password, or the portal unreachable. The
    // student has to fix that, and the sync reports it.
    return _CaptchaOutcome.refused((result as SessionUnavailable).reason);
  }

  /// Opens the booking screen, with the menu for the targetable dates.
  ///
  /// The menu is read for the whole week at once, because the weekly page
  /// carries a whole week of grids. Reading a page per date would mean
  /// seven reads — and fourteen once the week boundary is crossed — for a
  /// question one read answers.
  ///
  /// The read is also what fills the **table**: the reservations screen shows
  /// every meal that can still be acted on, and the menu is what says which
  /// of those are bookable.
  Future<void> _refreshTable({
    bool quiet = false,
    AccountId? targetAccount,
    bool refreshMenus = true,
  }) async {
    final accounts = widget.state.accounts;
    if (accounts.isEmpty) return;

    final accountId =
        targetAccount ??
        widget.state.selectedReservationsAccountId ??
        accounts.first.id;

    if (widget.services.connectivity.isOffline) {
      final online = await widget.services.connectivity.checkConnection();
      if (!online) {
        if (!quiet && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'اتصال به اینترنت برقرار نیست. آخرین اطلاعات ذخیره‌شده نمایش داده می‌شوند.',
              ),
              duration: Duration(seconds: 4),
            ),
          );
        }
        return;
      }
    }

    if (!quiet) widget.state.setSyncing(true);
    BookableMenus read = const BookableMenus(dates: [], menus: []);
    Object? failure;
    if (refreshMenus) {
      try {
        read = await widget.services.sessions.withSession(
          accountId,
          (session) => widget.services.client.fetchBookableMenus(session),
        );
      } catch (error) {
        failure = error;
      }
    }

    try {
      final syncResult = quiet
          ? await _sync.sync(accountId)
          : await _readAccount(accountId);
      if (syncResult.ok) {
        widget.state.setBalance(accountId, syncResult.balanceRial ?? 0);
        if (syncResult.profileName != null &&
            syncResult.profileName!.trim().isNotEmpty) {
          await widget.state.setProfileName(
            accountId,
            syncResult.profileName!.trim(),
          );
        }
        widget.state.updateTransactionsForAccount(
          accountId,
          syncResult.transactions,
        );
        for (final change in syncResult.statusChanges) {
          _notifyMealStatusChange(change);
        }
      }
    } catch (_) {}

    await widget.services.mealStore.persist();
    widget.state.mealsChanged();

    if (mounted && !quiet && !_isRefreshing) widget.state.setSyncing(false);
    if (!mounted) return;

    if (read.menus.isNotEmpty) {
      final now = widget.services.clock.isSynced
          ? widget.services.clock.portalTodayUtc
          : DateTime.now().toUtc();
      final diff = widget.services.menuStore.store.diff(
        read.menus,
        now,
        accountId: accountId,
      );
      widget.services.menuStore.store.upsert(read.menus, accountId: accountId);
      await widget.services.menuStore.persist();
      widget.state.menusChanged();
      setState(() {});
      if (!read.partial) {
        _handleMenuDiff(diff);
      }
    }

    if (!quiet && refreshMenus && (failure != null || read.menus.isEmpty)) {
      if (failure != null) {
        _showBookingProblem(
          'ارتباط با سامانه برقرار نشد. اتصال را بررسی کنید و دوباره تلاش '
          'کنید.',
        );
      } else if (!widget.services.clock.isSynced) {
        _showBookingProblem(
          'ساعت سرور همگام نشد. اتصال سامانه را بررسی کنید و دوباره تلاش '
          'کنید.',
        );
      } else {
        _showBookingProblem('هنوز تاریخی برای رزرو در دسترس نیست.');
      }
    }
  }

  void _onReservationsAccountChanged(AccountId accountId) {
    widget.state.selectReservationsAccount(accountId);
    if (mounted) {
      setState(() {});
    }
    if (!widget.services.menuStore.store.hasMenusForAccount(accountId) &&
        !widget.services.connectivity.isOffline &&
        !_isRefreshing) {
      unawaited(_fetchMenusOnlyForAccount(accountId));
    }
  }

  Future<void> _fetchMenusOnlyForAccount(AccountId accountId) async {
    if (!_menuFetchInFlight.add(accountId)) return;
    try {
      final read = await widget.services.sessions.withSession(
        accountId,
        (session) => widget.services.client.fetchBookableMenus(session),
      );
      if (read.menus.isNotEmpty) {
        widget.services.menuStore.store.upsert(
          read.menus,
          accountId: accountId,
        );
        await widget.services.menuStore.persist();
        widget.state.menusChanged();
        if (mounted) {
          setState(() {});
        }
      }
    } catch (_) {
      // Quiet background hydration on account switch; never disrupt browsing.
    } finally {
      _menuFetchInFlight.remove(accountId);
    }
  }

  /// The (date, slot) an action is in flight for.
  String? _busyKey;

  /// Deferred user operation waiting for payment completion.
  PendingUserAction? _pendingAction;

  /// Opens the booking sheet for a (date, slot) the student tapped.
  Future<void> _bookMeal(DateTime date, MealSlot slot) async {
    final accountId =
        widget.state.selectedReservationsAccountId ??
        (widget.state.accounts.isEmpty ? null : widget.state.accounts.first.id);
    if (accountId == null) return;

    var menu = _findMenuFor(accountId, date, slot);
    if (menu == null && mounted) {
      await _refreshTable(quiet: true, targetAccount: accountId);
      menu = _findMenuFor(accountId, date, slot);
    }
    if (menu == null) return;

    final currentBalance = widget.state.balanceFor(accountId);
    final account = widget.state.accountFor(accountId);
    if (!mounted) return;

    await BookingSheet.show(
      context,
      menu: menu,
      accountName: account?.resolvedName,
      currentBalanceRial: currentBalance,
      onTopUp: (deficit, offering) {
        if (offering != null) {
          _pendingAction = PendingReserveOfferingsAction(
            accountId: accountId,
            createdAt: DateTime.now(),
            offerings: [offering],
          );
        }
        unawaited(_startTopUpFor(accountId, suggestedAmountRial: deficit));
      },
      onBook: (offering) => _book(accountId, offering),
    );
  }

  /// Books an offering, and reports the outcome.
  Future<String?> _book(AccountId accountId, MealOffering offering) async {
    if (widget.services.connectivity.isOffline) {
      final online = await widget.services.connectivity.checkConnection();
      if (!online) {
        _showBookingProblem('برای رزرو غذا اتصال به اینترنت الزامی است.');
        return 'اتصال به اینترنت برقرار نیست.';
      }
    }

    setState(() {
      _busyKey =
          '${offering.date.year}-${offering.date.month}-'
          '${offering.date.day}|${offering.slot.name}';
    });

    // The sheet already showed a balance read from the portal. If it is still
    // fresh, the service can check the price against it instead of fetching
    // the same `Reservation.aspx` page a second time before the write.
    final balanceRial = _freshBalanceRial(accountId);

    final outcome = await widget.services.reservations.reserve(
      accountId: accountId,
      offering: offering,
      knownBalanceRial: balanceRial,
    );

    if (!mounted) return outcome.message;

    setState(() {
      _busyKey = null;
    });

    // The portal is the authority for what is held, so the mirror is read
    // back rather than patched locally. A booking that the portal accepted
    // but the mirror missed would show the student an empty reservations
    // screen, and a booking that failed would show a meal they do not have.
    await widget.services.mealStore.persist();
    widget.state.mealsChanged();
    final wasSubstituted = outcome.wasSubstituted;
    if (outcome.succeeded || wasSubstituted) {
      final current = widget.state.balanceFor(accountId);
      if (current != null) {
        final price = outcome.reservation?.option.priceRial ??
            outcome.substitution?.saved.option.priceRial ??
            offering.option.priceRial;
        final next = current - price;
        widget.state.setBalance(
          accountId,
          next > 0 ? next : 0,
          fromPortal: false,
        );
      }
      unawaited(
        _refreshTable(
          quiet: true,
          targetAccount: accountId,
          refreshMenus: false,
        ),
      );
    }

    if (!mounted) return outcome.message;

    if (wasSubstituted) {
      final saved = outcome.substitution!.saved;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'رزرو انجام شد، اما سامانه غذا یا سلف را به ${saved.option.name} در ${saved.hall.name} تغییر داد.',
          ),
          backgroundColor: Colors.amber.shade900,
        ),
      );
      return null;
    }

    if (outcome.failure == ReservationFailure.insufficientFunds) {
      final deficit = outcome.deficitRial ?? offering.option.priceRial;
      final goToTopUp = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('کمبود موجودی حساب'),
          content: Text(
            'موجودی حساب شما برای رزرو این غذا کافی نیست.\n'
            'کسری موجودی: ${formatTomanPersian(deficit)}\n\n'
            'آیا مایلید برای افزایش اعتبار به صفحه پرداخت هدایت شوید؟ (پس از پرداخت موفق، غذا خودکار رزرو می‌شود)',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('انصراف'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('افزایش موجودی'),
            ),
          ],
        ),
      );

      if (goToTopUp == true && mounted) {
        _pendingAction = PendingReserveOfferingsAction(
          accountId: accountId,
          createdAt: DateTime.now(),
          offerings: [offering],
        );
        await _startTopUpFor(accountId, suggestedAmountRial: deficit);
        return null;
      }
      return outcome.message;
    }

    if (!outcome.succeeded) {
      _showBookingProblem(outcome.message ?? 'رزرو انجام نشد.');
    }

    return outcome.message;
  }

  /// Opens the details and edit bottom sheet for an existing meal row.
  Future<void> _showMealDetails(MealRow row) async {
    final accountId =
        widget.state.selectedReservationsAccountId ??
        (widget.state.accounts.isEmpty ? null : widget.state.accounts.first.id);
    if (accountId == null) return;

    final menu = _findMenuFor(accountId, row.date, row.slot);

    final currentBalance = widget.state.balanceFor(accountId);
    final account = widget.state.accountFor(accountId);
    if (!mounted) return;

    await MealDetailSheet.show(
      context,
      row: row,
      menu: menu,
      accountName: account?.resolvedName,
      currentBalanceRial: currentBalance,
      onModify: (offering) => _modifyMeal(accountId, offering),
      onTopUp: (deficit, offering) {
        if (offering != null) {
          _pendingAction = PendingModifyMealAction(
            accountId: accountId,
            createdAt: DateTime.now(),
            offering: offering,
          );
        }
        unawaited(_startTopUpFor(accountId, suggestedAmountRial: deficit));
      },
      onCancel: () => _cancelMeal(row.date, row.slot),
      onSell: () => _sellMeal(
        row.date,
        row.slot,
        targetAccount: accountId,
        reserveType: row.reserveType,
      ),
      onRemoveFromSell: () => _removeFromSell(
        row.date,
        row.slot,
        targetAccount: accountId,
        reserveType: row.reserveType,
      ),
      onForgotReceipt: () => _handleForgotReceipt(
        row.date,
        row.slot,
        row.dishName,
        row.reserveType,
      ),
    );
  }

  /// Modifies an existing reservation with the new dish or hall offering.
  Future<String?> _modifyMeal(
    AccountId accountId,
    MealOffering offering,
  ) async {
    setState(() {
      _busyKey =
          '${offering.date.year}-${offering.date.month}-'
          '${offering.date.day}|${offering.slot.name}';
    });

    final outcome = await widget.services.reservations.modifyReservation(
      accountId: accountId,
      offering: offering,
    );

    if (!mounted) return outcome.message;

    setState(() {
      _busyKey = null;
    });

    await widget.services.mealStore.persist();
    widget.state.mealsChanged();
    if (!mounted) return outcome.message;

    if (outcome.succeeded || outcome.wasSubstituted) {
      unawaited(_fetchAccountBalance(accountId));
      unawaited(_refreshTable(quiet: true, targetAccount: accountId));
      if (outcome.wasSubstituted) {
        final saved = outcome.substitution!.saved;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                'تغییر رزرو انجام شد، اما سامانه غذا یا سلف را به ${saved.option.name} در ${saved.hall.name} تغییر داد.',
              ),
              backgroundColor: Colors.amber.shade900,
            ),
          );
      } else {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: const Text('تغییر رزرو با موفقیت انجام شد.'),
              backgroundColor: Colors.green.shade700,
            ),
          );
      }
      return null;
    }

    if (outcome.failure == ReservationFailure.insufficientFunds) {
      final existingMeal = widget.state.mealStore.find(
        accountId,
        offering.date,
        offering.slot,
      );
      final existingPrice = existingMeal?.priceRial ?? 0;
      final deficit =
          outcome.deficitRial ??
          (offering.option.priceRial > existingPrice
              ? offering.option.priceRial - existingPrice
              : offering.option.priceRial);

      final goToTopUp = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('کمبود موجودی حساب'),
          content: Text(
            'موجودی حساب شما برای پرداخت مابه‌التفاوت این غذا کافی نیست.\n'
            'کسری موجودی: ${formatTomanPersian(deficit)}\n\n'
            'آیا مایلید برای افزایش اعتبار به صفحه پرداخت هدایت شوید؟ (پس از پرداخت موفق، تغییر غذا خودکار اعمال می‌شود)',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('انصراف'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('افزایش موجودی'),
            ),
          ],
        ),
      );

      if (goToTopUp == true && mounted) {
        _pendingAction = PendingModifyMealAction(
          accountId: accountId,
          createdAt: DateTime.now(),
          offering: offering,
        );
        await _startTopUpFor(accountId, suggestedAmountRial: deficit);
        return null;
      }
      return outcome.message;
    }

    final message = outcome.message ?? 'تغییر رزرو انجام نشد.';
    _showBookingProblem(message);
    return message;
  }

  /// Starts a top-up for an account.
  ///
  /// ## The order of the steps
  ///
  /// 1. Read the top-up page: the balance, and the banks that work.
  /// 2. Show the sheet, where the amount is checked against the portal's
  ///    bounds — the portal's own refusal is silent (F56), so the app is the
  ///    only place the student can be told.
  /// 3. Mint the gateway token and open the bank's page in a WebView.
  /// 4. When the gateway returns to the portal, re-read the payment list and
  ///    the balance, and say what happened.
  Future<void> _startTopUp(
    SavedAccount account, {
    int? suggestedAmountRial,
  }) async {
    if (_isTopUpFlowOpen) return;
    _isTopUpFlowOpen = true;
    try {
      if (widget.services.connectivity.isOffline) {
        final online = await widget.services.connectivity.checkConnection();
        if (!online) {
          _showBookingProblem('برای افزایش اعتبار اتصال به اینترنت الزامی است.');
          return;
        }
      }

      final page = await widget.services.topUp.page(account.id);

      if (!mounted) return;

      if (page == null) {
        _showBookingProblem(
          'ارتباط با سامانه برقرار نشد. اتصال را بررسی کنید و دوباره تلاش '
          'کنید.',
        );
        return;
      }

      if (page.banks.isEmpty) {
        _showBookingProblem('درگاه پرداختی برای افزایش اعتبار در دسترس نیست.');
        return;
      }

      // The banks that work. The portal lists one that is not configured and
      // errors when it is used (F57), so it is not offered.
      final banks = _workingBanks(page.banks);

      if (banks.isEmpty) {
        _showBookingProblem('درگاه پرداختی برای افزایش اعتبار در دسترس نیست.');
        return;
      }

      var amountRial = 0;

      await TopUpSheet.show(
        context,
        balanceRial: page.balanceRial,
        banks: banks,
        suggestedAmounts: _topUpSuggestions(),
        initialAmountRial: suggestedAmountRial,
        savedCards: widget.state.savedBankCards,
        onSubmit: (amount, bank) async {
          amountRial = amount;
          return _beginTopUp(account, amount, bank);
        },
      );

      // The sheet closed. If the student got as far as the gateway, the
      // payment is settled when the gateway returns — which the gateway
      // screen reports back.
      if (amountRial == 0 || !mounted) {
        _pendingAction = null;
        return;
      }
    } finally {
      _isTopUpFlowOpen = false;
      if (mounted && _pendingPortalMessages.isNotEmpty) {
        unawaited(_flushPendingPortalMessages());
      }
    }
  }

  /// The banks that actually work.
  ///
  /// The portal's list contains gateways that are not configured on the
  /// university's side and answer with a server error when used (F57).
  /// Offering one would be offering a button that cannot work, so only one is
  /// offered — but it is selected **by identity**, not by position: the
  /// portal controls the order, and a reorder must not hide the working
  /// gateway (M3). See [workingTopUpBanks].
  List<TopUpBank> _workingBanks(List<TopUpBank> banks) =>
      workingTopUpBanks(banks);

  /// The amounts offered as one-tap chips.
  ///
  /// The meal prices, because the top-up is almost always about covering
  /// meals: a breakfast is 150,000 Rial and a lunch 350,000.
  List<int> _topUpSuggestions() => const [150000, 350000, 500000, 1000000];

  /// Mints the gateway token and opens the bank's page.
  Future<String?> _beginTopUp(
    SavedAccount account,
    int amountRial,
    TopUpBank bank,
  ) async {
    final outcome = await widget.services.topUp.begin(
      accountId: account.id,
      amountRial: amountRial,
      bank: bank,
    );

    if (!mounted) return outcome.message;

    if (!outcome.succeeded) {
      _pendingAction = null;
      return outcome.message ?? 'افزایش اعتبار انجام نشد.';
    }

    final gateway = outcome.gateway!;
    final cookies = outcome.cookies.isNotEmpty
        ? outcome.cookies
        : await widget.services.sessions.cookiesFor(account.id);

    bool settled = false;
    Future<void> settle() async {
      if (settled) return;
      settled = true;
      await _settleTopUp(account, amountRial);
    }

    if (!mounted) return null;

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TopUpGatewayScreen(
          gateway: gateway,
          cookies: cookies,
          portalHost: Uri.parse(portalBaseUrl).host,
          savedCards: widget.state.savedBankCards,
          onSaveCard: widget.state.saveBankCard,
          onDeleteCard: widget.state.deleteBankCard,
          onAuthenticateBiometric: widget.services.bridge.authenticateBiometric,
          onStartSmsUserConsent: widget.services.bridge.startSmsUserConsent,
          onRestartSmsUserConsent: () =>
              widget.services.bridge.startSmsUserConsent(force: true),
          onListenOtpSms: widget.services.bridge.onOtpSmsReceived,
          onListenSmsConsentEnded: widget.services.bridge.onSmsConsentEnded,
          onStopSmsUserConsent: widget.services.bridge.stopSmsUserConsent,
          onSetWebViewCookies: widget.services.bridge.setWebViewCookies,
          onProtectWebViewRenderer:
              widget.services.bridge.protectWebViewRenderer,
          onCleanupPaymentWebView: widget.services.bridge.cleanupPaymentWebView,
          onListenWebViewRendererGone:
              widget.services.bridge.onWebViewRendererGone,
          onReturned: settle,
        ),
      ),
    );

    if (mounted && !settled) {
      await settle();
    }
    return null;
  }

  /// Reads back what the portal says about the payment.
  Future<void> _settleTopUp(SavedAccount account, int amountRial) async {
    if (_isSettlingTopUp) return;
    _isSettlingTopUp = true;
    try {
      final report = await widget.services.topUp.settle(
        accountId: account.id,
        amountRial: amountRial,
      );

      if (!mounted) return;

      if (report.balanceRial != null) {
        widget.state.setBalance(account.id, report.balanceRial!);
      }

      final matched = report.matched;

      if (matched != null && matched.status.isPaid) {
        // Optimistic / Real-time balance update if report didn't contain new balance
        if (report.balanceRial == null) {
          final current = widget.state.balanceFor(account.id);
          if (current != null) {
            widget.state.setBalance(
              account.id,
              current + amountRial,
              fromPortal: false,
            );
          }
        }

        final action = _pendingAction;
        _pendingAction = null;

        if (action != null &&
            action.accountId == account.id &&
            !action.isExpired(DateTime.now())) {
          await _executePendingAction(account, action);
          return;
        }

        // Always trigger live reconciliation from portal when there's no pending action
        unawaited(_fetchAccountBalance(account.id));

        if (mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: const Text(
                  'پرداخت با موفقیت انجام شد و اعتبار حساب افزایش یافت.',
                ),
                backgroundColor: Colors.green.shade700,
              ),
            );
        }
        return;
      }

      if (matched != null &&
          matched.status == TopUpStatus.failed &&
          !matched.hasVerifyButton) {
        _pendingAction = null;
        _showBookingProblem(
          matched.message ?? 'پرداخت انجام نشد. دوباره تلاش کنید.',
        );
        return;
      }

      // If matched == null or matched.status is pending or unknown, or matched has an active verify button:
      final hasVerifyBtn = matched?.hasVerifyButton ?? false;
      _showTopUpPendingDialog(
        account,
        amountRial,
        customMessage: hasVerifyBtn
            ? 'تراکنش شما در سامانه دانشگاه ثبت شده است و دکمه استعلام فعال است.\n\n'
                  'جهت تأیید تراکنش با درگاه بانکی و افزایش موجودی، لطفاً روی دکمه «استعلام مجدد» کلیک کنید.'
            : null,
      );
    } finally {
      _isSettlingTopUp = false;
    }
  }

  /// Executes a deferred user action after successful top-up.
  Future<void> _executePendingAction(
    SavedAccount account,
    PendingUserAction action,
  ) async {
    switch (action) {
      case PendingHuntEnableAction(:final config):
        final armed = config.copyWith(enabled: true);
        await widget.state.saveHuntConfig(armed);
        unawaited(_armHunt(account.id, armed));

        if (mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: const Text(
                  'پرداخت با موفقیت انجام شد و سیستم شکار به طور خودکار فعال شد.',
                ),
                backgroundColor: Colors.green.shade700,
              ),
            );
        }

      case PendingReserveOfferingsAction(:final offerings):
        setState(() => _busyKey = 'batch');
        try {
          final outcome = await widget.services.reservations.batchReserve(
            accountId: account.id,
            offerings: offerings,
            knownBalanceRial: _freshBalanceRial(account.id),
          );

          final bookedCount =
              outcome.succeeded.length + outcome.substituted.length;
          if (bookedCount > 0) {
            final totalSpent = [
              ...outcome.succeeded,
              ...outcome.substituted.map((s) => s.saved),
            ].fold<int>(
              0,
              (sum, r) => sum + r.option.priceRial,
            );
            final current = widget.state.balanceFor(account.id);
            if (current != null) {
              final next = current - totalSpent;
              widget.state.setBalance(
                account.id,
                next > 0 ? next : 0,
                fromPortal: false,
              );
            }
          }

          await widget.services.mealStore.persist();
          widget.state.mealsChanged();
          unawaited(
            _refreshTable(
              quiet: true,
              targetAccount: account.id,
              refreshMenus: false,
            ),
          );

          if (!mounted) return;

          if (bookedCount > 0 && outcome.failed.isEmpty) {
            final subMsg = outcome.substituted.isNotEmpty
                ? ' (${toPersianDigits(outcome.substituted.length)} وعده با غذای جایگزین سلف)'
                : '';
            final message = offerings.length == 1
                ? (outcome.substituted.isNotEmpty
                    ? 'پرداخت با موفقیت انجام شد؛ اما سامانه غذا یا سلف را به «${outcome.substituted.first.saved.option.name}» تغییر داد.'
                    : 'پرداخت با موفقیت انجام شد و غذای «${offerings.first.option.name}» به طور خودکار رزرو گردید.')
                : 'پرداخت با موفقیت انجام شد و ${toPersianDigits(bookedCount)} وعده به طور خودکار رزرو شدند$subMsg.';
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(message),
                  backgroundColor: outcome.substituted.isNotEmpty
                      ? Colors.amber.shade900
                      : Colors.green.shade700,
                ),
              );
          } else if (bookedCount > 0 && outcome.failed.isNotEmpty) {
            final subMsg = outcome.substituted.isNotEmpty
                ? ' (${toPersianDigits(outcome.substituted.length)} وعده جایگزین)'
                : '';
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(
                    'پرداخت با موفقیت انجام شد: ${toPersianDigits(bookedCount)} وعده رزرو شد$subMsg و ${toPersianDigits(outcome.failed.length)} وعده ناموفق بود (مبلغ باقیمانده در حساب محفوظ است).',
                  ),
                  backgroundColor: Colors.amber.shade900,
                ),
              );
          } else {
            final reasonText = outcome.message != null
                ? ' (${outcome.message})'
                : '';
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(
                    'پرداخت شما با موفقیت انجام شد و اعتبار حساب افزایش یافت؛ اما رزرو غذا انجام نشد$reasonText. مبلغ پرداختی در حساب شما محفوظ است.',
                  ),
                  backgroundColor: Colors.amber.shade900,
                  duration: const Duration(seconds: 6),
                ),
              );
          }
        } finally {
          if (mounted) {
            setState(() => _busyKey = null);
          }
        }

      case PendingModifyMealAction(:final offering):
        final existingMeal = widget.state.mealStore.find(
          account.id,
          offering.date,
          offering.slot,
        );
        int existingPrice = existingMeal?.priceRial ?? 0;
        if (existingPrice == 0) {
          final menu = _findMenuFor(account.id, offering.date, offering.slot);
          if (menu != null) {
            for (final dish in menu.dishes) {
              if (dish.id == existingMeal?.optionId ||
                  dish.name == existingMeal?.dishName) {
                existingPrice = dish.priceRial;
                break;
              }
            }
          }
        }
        final priceDiff = offering.option.priceRial - existingPrice;

        ReservationOutcome outcome;
        try {
          setState(() {
            _busyKey =
                '${offering.date.year}-${offering.date.month}-${offering.date.day}|${offering.slot.name}';
          });

          outcome = await widget.services.reservations.modifyReservation(
            accountId: account.id,
            offering: offering,
          );
        } finally {
          setState(() {
            _busyKey = null;
          });
        }

        if ((outcome.succeeded || outcome.wasSubstituted) && priceDiff > 0) {
          final effectivePrice = outcome.reservation?.option.priceRial ??
              outcome.substitution?.saved.option.priceRial ??
              offering.option.priceRial;
          final diff = effectivePrice - existingPrice;
          if (diff > 0) {
            final current = widget.state.balanceFor(account.id);
            if (current != null) {
              final next = current - diff;
              widget.state.setBalance(
                account.id,
                next > 0 ? next : 0,
                fromPortal: false,
              );
            }
          }
        }

        await widget.services.mealStore.persist();
        widget.state.mealsChanged();
        unawaited(_fetchAccountBalance(account.id));
        unawaited(_refreshTable(quiet: true, targetAccount: account.id));

        if (!mounted) return;

        if (outcome.succeeded || outcome.wasSubstituted) {
          final message = outcome.wasSubstituted
              ? 'پرداخت با موفقیت انجام شد؛ اما سامانه غذا یا سلف را به «${outcome.substitution!.saved.option.name}» در «${outcome.substitution!.saved.hall.name}» تغییر داد.'
              : 'پرداخت با موفقیت انجام شد و تغییر غذا به «${offering.option.name}» به طور خودکار ثبت گردید.';
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(message),
                backgroundColor: outcome.wasSubstituted
                    ? Colors.amber.shade900
                    : Colors.green.shade700,
              ),
            );
        } else {
          final reasonText = outcome.message != null
              ? ' (${outcome.message})'
              : '';
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  'پرداخت شما با موفقیت انجام شد و اعتبار حساب افزایش یافت؛ اما تغییر غذا انجام نشد$reasonText. مبلغ در حساب شما محفوظ است.',
                ),
                backgroundColor: Colors.amber.shade900,
                duration: const Duration(seconds: 6),
              ),
            );
        }
    }
  }

  void _showTopUpPendingDialog(
    SavedAccount account,
    int amountRial, {
    String? customMessage,
  }) {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          icon: const Icon(Icons.info_outline, size: 36, color: Colors.orange),
          title: const Text('وضعیت پرداخت اینترنتی'),
          content: Text(
            customMessage ??
                'در صورتی که مبلغ از کارت شما کسر شده اما هنوز در سامانه دانشگاه ثبت نشده است، نگران نباشید:\n\n'
                    '۱. تأیید بانکی در سامانه دانشگاه ممکن است چند دقیقه طول بکشد. می‌توانید با دکمه «استعلام مجدد» وضعیت را دوباره بررسی کنید.\n\n'
                    '۲. طبق قوانین شبکه شاپرک، هرگونه مبلغ کسرشده‌ای که به دلیل اختلال شبکه در سامانه ثبت نگردد، حداکثر ظرف ۷۲ ساعت (معمولاً چند ساعت) به صورت خودکار به همان کارت بانکی بازگشت داده می‌شود.',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                _pendingAction = null;
              },
              child: const Text('متوجه شدم'),
            ),
            FilledButton.icon(
              onPressed: () {
                Navigator.of(context).pop();
                unawaited(_settleTopUp(account, amountRial));
              },
              icon: const Icon(Icons.refresh),
              label: const Text('استعلام مجدد'),
            ),
          ],
        ),
      ),
    );
  }

  /// Cancels a held meal.
  Future<void> _cancelMeal(DateTime date, MealSlot slot) async {
    final accounts = widget.state.accounts;
    if (accounts.isEmpty) return;

    final accountId =
        widget.state.selectedReservationsAccountId ?? accounts.first.id;

    if (widget.services.connectivity.isOffline) {
      final online = await widget.services.connectivity.checkConnection();
      if (!online) {
        _showBookingProblem('برای لغو رزرو اتصال به اینترنت الزامی است.');
        return;
      }
    }

    final held = widget.state.mealStore.find(accountId, date, slot);
    int? refundPrice = held?.priceRial;
    if (refundPrice == null) {
      final menu = _findMenuFor(accountId, date, slot);
      if (menu != null && menu.dishes.isNotEmpty) {
        refundPrice = menu.dishes.first.priceRial;
      }
    }

    setState(() {
      _busyKey = '${date.year}-${date.month}-${date.day}|${slot.name}';
    });

    final outcome = await widget.services.reservations.cancel(
      accountId: accountId,
      date: date,
      slot: slot,
    );

    if (!mounted) return;

    setState(() {
      _busyKey = null;
    });

    await widget.services.mealStore.persist();
    widget.state.mealsChanged();

    // The three outcomes are told apart, because they call for different
    // things from the student (F63).
    //
    // A **refusal** is the portal's rule, not a fault: the date has locked,
    // so the meal cannot be given back. The meal is still held, and the row
    // says so — nothing was lost, and nothing needs doing.
    switch (outcome) {
      case CancelSucceeded():
        final current = widget.state.balanceFor(accountId);
        if (current != null && refundPrice != null) {
          widget.state.setBalance(
            accountId,
            current + refundPrice,
            fromPortal: false,
          );
        }
        // The service already read the portal back and removed the meal from
        // the mirror, and a cancel cannot change the menu. The quiet refresh
        // below syncs the balance, the mirror and the ledger in one pass, so
        // neither the menu nor the balance is read a second time.
        unawaited(
          _refreshTable(
            quiet: true,
            targetAccount: accountId,
            refreshMenus: false,
          ),
        );
        _showBookingProblem('رزرو لغو شد.');
      case CancelRefused(reason: final reason):
        _showBookingProblem(reason);
      case CancelAmbiguous():
        _showBookingProblem(
          'لغو انجام شد ولی تایید نشد. به‌روزرسانی بزنید تا وضعیت رزرو '
          'مشخص شود.',
        );
    }
  }

  Future<void> _sellMeal(
    DateTime date,
    MealSlot slot, {
    AccountId? targetAccount,
    ReserveType reserveType = ReserveType.weekly,
  }) async {
    final accounts = widget.state.accounts;
    if (accounts.isEmpty) return;

    final accountId =
        targetAccount ??
        widget.state.selectedReservationsAccountId ??
        accounts.first.id;

    if (isMealDistributionPassed(date, slot, clock: widget.services.clock)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'مهلت توزیع و فروش این وعده در سبد غذایی به پایان رسیده است.',
          ),
        ),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('فروش در سبد غذایی'),
        content: const Text(
          'آیا مایلید این وعده را در سبد غذایی برای فروش بگذارید؟\n\n'
          'توجه: پس از ثبت در سبد، تا زمانی که غذا توسط شخص دیگری خریداری نشده باشد، می‌توانید آن را از سبد فروش خارج کنید.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('فروش در سبد'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _busyKey = '${date.year}-${date.month}-${date.day}|${slot.name}';
    });

    final held = widget.state.mealStore.find(accountId, date, slot);
    if (held?.source == MealSource.basketPurchase ||
        reserveType == ReserveType.foodBasket) {
      setState(() {
        _busyKey = null;
      });
      _showBookingProblem(
        'غذای خریداری‌شده از سبد غذایی، امکان فروش مجدد در سبد را ندارد.',
      );
      return;
    }

    final outcome = await widget.services.reservations.listForSale(
      accountId: accountId,
      date: date,
      slot: slot,
      reserveType: reserveType,
    );

    if (!mounted) return;

    setState(() {
      _busyKey = null;
    });

    switch (outcome) {
      case SaleListingSucceeded(message: final message):
        final held = widget.state.mealStore.find(accountId, date, slot);
        widget.state.markListedInBasket(
          accountId,
          date,
          slot,
          dishName: held?.dishName,
          priceRial: held?.priceRial,
        );
        _showBookingProblem(
          message ?? 'غذا با موفقیت در سبد غذایی برای فروش قرار گرفت.',
        );
      case SaleListingRefused(reason: final reason):
        _showBookingProblem(reason);
      case SaleListingAmbiguous():
        _showBookingProblem(
          'ثبت در سبد انجام شد ولی تایید نشد. وضعیت را در سایت بررسی کنید.',
        );
    }
  }

  Future<void> _removeFromSell(
    DateTime date,
    MealSlot slot, {
    AccountId? targetAccount,
    ReserveType reserveType = ReserveType.weekly,
  }) async {
    final accounts = widget.state.accounts;
    if (accounts.isEmpty) return;

    final accountId =
        targetAccount ??
        widget.state.selectedReservationsAccountId ??
        accounts.first.id;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.remove_shopping_cart_outlined),
            SizedBox(width: 8),
            Text('حذف از سبد فروش'),
          ],
        ),
        content: const Text(
          'آیا مایلید این وعده را از سبد فروش خارج کنید و به رزروهای عادی خود بازگردانید؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('حذف از سبد'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _busyKey = '${date.year}-${date.month}-${date.day}|${slot.name}';
    });

    // The basket page is the authority on whether the meal is still held and
    // still listed. `removeFromSale` reads that page itself (the reload post),
    // so a separate full-account read before the call would spend four
    // requests to learn what the first post reports anyway.
    final held = widget.state.mealStore.find(accountId, date, slot);

    if (held?.source == MealSource.basketPurchase ||
        reserveType == ReserveType.foodBasket) {
      setState(() {
        _busyKey = null;
      });
      _showBookingProblem(
        'غذای خریداری‌شده از سبد در بخش فروش سبد وجود ندارد.',
      );
      return;
    }

    final outcome = await widget.services.reservations.removeFromSale(
      accountId: accountId,
      date: date,
      slot: slot,
      reserveType: reserveType,
    );

    if (!mounted) return;

    setState(() {
      _busyKey = null;
    });

    switch (outcome) {
      case SaleListingSucceeded(message: final message):
        // The meal is still held and no longer listed: neither the balance nor
        // the reservation mirror changed, so there is nothing to re-read.
        widget.state.unmarkListedInBasket(accountId, date, slot);
        _showBookingProblem(
          message ??
              'غذا با موفقیت از سبد فروش خارج شد و به رزروهای شما بازگشت.',
        );
      case SaleListingRefused(reason: final reason):
        if (reason.contains('فروخته') ||
            reason.contains('یافت نشد') ||
            reason.contains('فروش رفته') ||
            reason.contains('فعال نیست') ||
            reason.contains('رزرو ندارید') ||
            reason.contains('رزروی ندارید') ||
            reason.contains('وجود ندارد')) {
          // Someone bought the meal while the screen was open. The balance
          // and the mirror must be read now, because the sale credits the
          // account and removes the meal.
          widget.state.unmarkListedInBasket(accountId, date, slot);
          await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Row(
                children: [
                  Icon(Icons.info_outline, color: Colors.orange),
                  SizedBox(width: 8),
                  Text('غذا به فروش رفته است'),
                ],
              ),
              content: const Text(
                'این وعده غذایی در سبد به فروش رفته است و دیگر امکان لغو فروش وجود ندارد.',
              ),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('متوجه شدم'),
                ),
              ],
            ),
          );
          unawaited(
            _refreshTable(
              quiet: true,
              targetAccount: accountId,
              refreshMenus: false,
            ),
          );
        } else {
          _showBookingProblem(reason);
        }
      case SaleListingAmbiguous():
        widget.state.unmarkListedInBasket(accountId, date, slot);
        _showBookingProblem(
          'عملیات حذف در سامانه انجام شد. لطفاً وضعیت را مجدداً بررسی فرمایید.',
        );
        unawaited(
          _refreshTable(
            quiet: true,
            targetAccount: accountId,
            refreshMenus: false,
          ),
        );
    }
  }

  /// Books multiple offerings in sequence or batch.
  Future<bool> _batchBook(AccountId accountId, List<MealRow> rows) async {
    final offerings = <MealOffering>[];
    for (final row in rows) {
      final matchingMenu = _findMenuFor(accountId, row.date, row.slot);
      if (matchingMenu != null) {
        final hallId = matchingMenu.optionsByHall.keys.firstOrNull;
        final hall = hallId != null
            ? matchingMenu.halls.firstWhere(
                (h) => h.id == hallId,
                orElse: () => matchingMenu.halls.first,
              )
            : matchingMenu.halls.firstOrNull;
        final dishes = hall != null
            ? matchingMenu.dishesForHall(hall.id)
            : matchingMenu.dishes;
        if (hall != null && dishes.isNotEmpty) {
          offerings.add(
            MealOffering(
              date: row.date,
              slot: row.slot,
              hall: hall,
              option: dishes.first,
              reservable: true,
            ),
          );
        }
      }
    }
    if (offerings.isEmpty) return false;
    return await _batchBookOfferings(accountId, offerings);
  }

  /// Books multiple offerings with specific student choices of dish and dining hall atomically.
  Future<bool> _batchBookOfferings(
    AccountId accountId,
    List<MealOffering> offerings,
  ) async {
    if (offerings.isEmpty) return false;
    setState(() => _busyKey = 'batch');

    final rootNav = Navigator.of(context, rootNavigator: true);
    var isDialogOpen = true;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        useRootNavigator: true,
        builder: (dialogCtx) =>
            BatchBookingLoadingDialog(mealCount: offerings.length),
      ).then((_) {
        isDialogOpen = false;
      }),
    );

    late final BatchReservationOutcome outcome;
    try {
      outcome = await widget.services.reservations.batchReserve(
        accountId: accountId,
        offerings: offerings,
        knownBalanceRial: _freshBalanceRial(accountId),
      );
    } finally {
      if (isDialogOpen && rootNav.mounted) {
        rootNav.pop();
      }
      if (mounted) {
        setState(() => _busyKey = null);
      }
    }

    if (outcome.succeeded.isNotEmpty || outcome.substituted.isNotEmpty) {
      final totalSpent = [
        ...outcome.succeeded,
        ...outcome.substituted.map((s) => s.saved),
      ].fold<int>(
        0,
        (sum, r) => sum + r.option.priceRial,
      );
      final current = widget.state.balanceFor(accountId);
      if (current != null) {
        final int next = current - totalSpent;
        widget.state.setBalance(
          accountId,
          next > 0 ? next : 0,
          fromPortal: false,
        );
      }
      widget.state.mealsChanged();
    }

    // A refusal decided from the caller's fresh balance never touched the
    // portal, so there is nothing to re-read: a quiet sync here would spend
    // four requests to learn what is already known. Every other outcome may
    // have changed server state (or revealed a newer balance), so it syncs.
    if (!outcome.refusedBeforeRequest) {
      unawaited(
        _refreshTable(
          quiet: true,
          targetAccount: accountId,
          refreshMenus: false,
        ),
      );
    }

    if (!mounted) return outcome.succeeded.isNotEmpty;

    if (outcome.failure == ReservationFailure.insufficientFunds) {
      final deficit =
          outcome.deficitRial ??
          offerings.fold<int>(0, (sum, o) => sum + o.option.priceRial);
      final goToTopUp = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('کمبود موجودی حساب'),
          content: Text(
            'موجودی حساب شما برای رزرو این غذاها کافی نیست.\n'
            'کسری موجودی: ${formatTomanPersian(deficit)}\n\n'
            'آیا مایلید برای افزایش اعتبار به صفحه پرداخت هدایت شوید؟ (پس از پرداخت موفق، تمام غذاها خودکار رزرو می‌شوند)',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('انصراف'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('افزایش موجودی'),
            ),
          ],
        ),
      );

      if (goToTopUp == true && mounted) {
        _pendingAction = PendingReserveOfferingsAction(
          accountId: accountId,
          createdAt: DateTime.now(),
          offerings: offerings,
        );
        await _startTopUpFor(accountId, suggestedAmountRial: deficit);
      }
      return false;
    }

    if (outcome.failed.isEmpty) {
      if (outcome.substituted.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${toPersianDigits(outcome.succeeded.length)} وعده رزرو شد، اما ${toPersianDigits(outcome.substituted.length)} وعده با غذای جایگزین سلف ثبت گردید.',
            ),
            backgroundColor: Colors.amber.shade900,
          ),
        );
      } else {
        final details = outcome.succeeded
            .map((o) => '${o.option.name} (${o.hall.name})')
            .join('، ');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              outcome.succeeded.length == 1
                  ? 'وعدهٔ $details با موفقیت رزرو شد.'
                  : '${toPersianDigits(outcome.succeeded.length)} وعده غذایی با موفقیت رزرو شد ($details).',
            ),
            backgroundColor: Colors.green.shade700,
          ),
        );
      }
      return true;
    } else {
      final subNote = outcome.substituted.isNotEmpty
          ? ' (${toPersianDigits(outcome.substituted.length)} وعده جایگزین)'
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${toPersianDigits(outcome.succeeded.length)} وعده رزرو شد$subNote، ${toPersianDigits(outcome.failed.length)} وعده ناموفق بود.${outcome.message != null ? " (${outcome.message})" : ""}',
          ),
          backgroundColor: Colors.amber.shade900,
        ),
      );
      return outcome.succeeded.isNotEmpty || outcome.substituted.isNotEmpty;
    }
  }

  /// Says why a booking could not be started, on the screen the student is on.
  void _showBookingProblem(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final screens = <Widget>[
      AccountsScreen(
        state: widget.state,
        services: widget.services,
        onRefresh: refreshFromPortal,
        onTopUp: _startTopUp,
        onAccountAdded: (account) {
          unawaited(_refreshTable(quiet: true, targetAccount: account.id));
        },
      ),
      ReservationsScreen(
        state: widget.state,
        menusForAccount: _menusForAccount,
        clock: widget.services.clock,
        busy: _busyKey != null,
        busyKey: _busyKey,
        onBook: _bookMeal,
        onCancel: _cancelMeal,
        onSell: _sellMeal,
        onRemoveFromSell: _removeFromSell,
        onForgotReceipt: _handleForgotReceipt,
        onMealDetails: _showMealDetails,
        onBatchBookOfferings: (offerings) => _batchBookOfferings(
          widget.state.selectedReservationsAccountId ??
              widget.state.accounts.first.id,
          offerings,
        ),
        onBatchBook: (rows) => _batchBook(
          widget.state.selectedReservationsAccountId ??
              widget.state.accounts.first.id,
          rows,
        ),
        onTopUpOfferings: (deficit, offerings) => _handleReservationsTopUp(
          widget.state.selectedReservationsAccountId ??
              widget.state.accounts.first.id,
          deficit,
          pendingOfferings: offerings,
        ),
        onTopUp: (deficit, {pendingRows}) => _handleReservationsTopUp(
          widget.state.selectedReservationsAccountId ??
              widget.state.accounts.first.id,
          deficit,
          pendingRows: pendingRows,
        ),
        onRefresh: refreshFromPortal,
        onAccountChanged: _onReservationsAccountChanged,
        initialWeekOffset: _reservationsWeekOffset,
        onWeekOffsetChanged: (offset) => _reservationsWeekOffset = offset,
      ),
      DashboardScreen(
        state: widget.state,
        clock: widget.services.clock,
        onRefresh: refreshFromPortal,
      ),
      RemindersScreen(
        state: widget.state,
        bridge: widget.services.bridge,
        onOpenReminderSlot: _openMealReminderScreen,
      ),
      _huntScreen(),
    ];

    return Scaffold(
      body: IndexedStack(index: _index, children: screens),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (index) {
          setState(() => _index = index);
          // The market is read when the hunt is opened, not on every rebuild:
          // every read is a request pattern, and the market changes slowly
          // compared with a hunt's window.
          if (index == 4) unawaited(loadMarket());
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.people_outline),
            selectedIcon: Icon(Icons.people),
            label: 'حساب‌ها',
          ),
          NavigationDestination(
            icon: Icon(Icons.restaurant_menu_outlined),
            selectedIcon: Icon(Icons.restaurant_menu),
            label: 'رزروها',
          ),
          NavigationDestination(
            icon: Icon(Icons.pie_chart_outline),
            selectedIcon: Icon(Icons.pie_chart),
            label: 'مالی',
          ),
          NavigationDestination(
            icon: Icon(Icons.notifications_outlined),
            selectedIcon: Icon(Icons.notifications),
            label: 'یادآورها',
          ),
          NavigationDestination(
            icon: Icon(Icons.search_outlined),
            selectedIcon: Icon(Icons.search),
            label: 'شکار',
          ),
        ],
      ),
    );
  }

  /// The hunt screen, with the account picker and the live market read.
  Widget _huntScreen() {
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final state = widget.state;
        final accounts = state.accounts;

        if (accounts.isEmpty) {
          return Scaffold(
            appBar: AppBar(title: const Text('شکار')),
            body: const Center(child: Text('ابتدا یک حساب اضافه کنید.')),
          );
        }

        // The first account is the default, so the screen is never empty.
        final activeId = state.activeHuntAccount ?? accounts.first.id;
        if (state.activeHuntAccount == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) state.selectHuntAccount(activeId);
          });
        }

        // A hunt with no stored target starts on the portal's today, not the
        final activeConfig = state.activeHuntConfig;
        final defaultDate = _defaultHuntTargetDate(
          activeConfig?.targetSlot ?? MealSlot.dinner,
        );

        final config = activeConfig == null
            ? HuntConfig(targetDate: defaultDate)
            : (activeConfig.targetDate == null
                  ? activeConfig.copyWith(targetDate: defaultDate)
                  : activeConfig);

        final calculatedSchedule = widget.services.huntSchedule.scheduleFor(
          config,
          widget.services.clock,
        );

        final effectiveConfig = widget.state.huntConfigFor(activeId) ?? config;
        final conflict = _findMealConflict(activeId, effectiveConfig);
        final effectiveEnableRefusal = conflict ?? state.huntEnableRefusal;

        return HuntScreen(
          accounts: accounts,
          activeAccountId: activeId,
          balanceFor: (id) => state.balanceFor(id),
          onAccountChanged: (id) async {
            state.selectHuntAccount(id);
            await loadMarket();
          },
          config: config,
          dishes: _marketDishes,
          halls: _marketHalls,
          marketError: _marketError,
          targetDates: _targetDates(),
          isRunning: state.isHuntRunning(activeId),
          huntStatus: state.huntStatusFor(activeId),
          lastSuccess: state.lastHuntSuccessFor(activeId),
          onDismissSuccess: () => state.dismissHuntSuccess(activeId),
          schedule: calculatedSchedule,
          preflightSummary: state.huntPreflightSummary,
          preflightRefusal: state.huntPreflightRefusal,
          onConfigChanged: (updated) => _onConfigChanged(updated),
          onStart: () {
            final current = widget.state.huntConfigFor(activeId) ?? config;
            unawaited(_startHunt(activeId, current.copyWith(enabled: true)));
          },
          onStop: () => _stopHunt(activeId),
          enableRefusal: effectiveEnableRefusal,
          onTopUp: _refusalNeedsTopUp ? () => _startTopUpFor(activeId) : null,
        );
      },
    );
  }

  /// The dishes the menu is offering, read from the weekly menu.
  ///
  /// Read once per date, when the hunt screen is opened: the menu changes
  /// slowly compared with a hunt's window, and every read is a request
  /// pattern.
  List<HuntDishOption> _marketDishes = const [];
  List<Hall> _marketHalls = const [];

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
  String? _marketError;

  /// The hunt configuration the menu was last read for.
  ///
  /// Held so a stale read is not mistaken for a current one: the menu is
  /// read for a specific date, and a read for yesterday's must not be shown
  /// for today's.
  HuntConfig? _marketFor;

  /// The hunt configuration currently being edited.
  HuntConfig? get _currentHuntConfig => widget.state.activeHuntConfig;

  /// The dates the hunt may target.
  ///
  /// Starts from today (in portal time, falling back to local date if unsynced),
  /// covering 14 days, because the secondary market (Food Basket) allows purchasing
  /// meals for today and upcoming days as other students release them.
  List<DateTime> _targetDates() {
    final clock = widget.services.clock;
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
  DateTime _defaultHuntTargetDate([MealSlot slot = MealSlot.dinner]) {
    final clock = widget.services.clock;
    final today = clock.isSynced
        ? clock.portalTodayUtc
        : DateTime.now().toUtc();
    final todayUtc = DateTime.utc(today.year, today.month, today.day);

    final dates = _targetDates();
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
  String? _findMealConflict(AccountId accountId, HuntConfig config) {
    final targetDate = config.targetDate;
    if (targetDate == null) return null;

    final heldMeals = widget.state.reservations.mealsFor(accountId);
    final hasConflict = heldMeals.any(
      (m) =>
          !m.isConsumed &&
          _sameDate(m.date, targetDate) &&
          m.slot == config.targetSlot,
    );

    final isListedInBasket = widget.state.reservations.isListedInBasket(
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
  Future<void> _onConfigChanged(HuntConfig updated) async {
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
      if (!mounted) return;
      if (!allowed) {
        // The flag is not stored, so the switch springs back and the screen
        // keeps saying why. Storing it and refusing afterwards would leave a
        // hunt that claims to be on with no alarm behind it — the exact state
        // the student cannot tell from a working one.
        return;
      }
    }

    final accountId = widget.state.activeHuntAccount;
    if (accountId != null) {
      final conflict = _findMealConflict(accountId, updated);
      widget.state.setHuntEnableRefusal(conflict);
    } else {
      widget.state.setHuntEnableRefusal(null);
    }
    await widget.state.saveHuntConfig(updated);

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
  ///
  /// ## Why the window is checked here at all
  ///
  /// An alarm set for an instant already gone fires **at once**. So a hunt
  /// enabled after its window opened starts immediately rather than at a
  /// claimed time — which is fine, and is what the student meant by switching
  /// it on inside the window. What is not fine is the case where there is no
  /// window left to start in at all:
  ///
  ///  * the window has **closed** — the meal it was for has been released and
  ///    taken, and the hunt can buy nothing;
  ///  * the meal is **not served** on that date (a dinner on a Thursday, a
  ///    Friday) — there is no listing the portal will ever publish.
  ///
  /// Both are refusals of the *schedule*, derived from the configuration alone,
  /// so they are decided before any request is made.
  ///
  /// ## Why the funds are checked here too
  ///
  /// The hunt spends money, and the balance is the one fact the student can
  /// act on before the window arrives. A hunt armed with a balance below the
  /// priority list's cost refuses the moment it wakes — hours later, with
  /// nobody looking at the screen. Refusing at the switch turns that into a
  /// message the student can fix now (top up), which is the difference between
  /// a silent failure and an actionable one.
  ///
  /// The check needs a live balance, so it costs a portal read. It runs **only
  /// when the switch goes on**, never while the rest of the form is edited.
  ///
  /// ## Only the checks that have something to judge
  ///
  /// The dish priority list is what the funds check is about, and a hunt being
  /// set up for the first time has an empty list — the student picks dishes
  /// *after* choosing the date. Refusing that would block the normal order of
  /// work, so the funds gate applies only when there is a priority list to pay
  /// for. The **Start** button's full pre-flight stays the authority on whether
  /// the hunt may run, with its no-preferences rule intact.
  Future<bool> _confirmHuntEnable(HuntConfig config) async {
    final schedule = widget.services.huntSchedule.scheduleFor(
      config,
      widget.services.clock,
    );

    // A hunt with no window left to start in is refused from the schedule
    // alone — no request, and the reason is one the student can act on by
    // changing the date.
    final scheduleRefusal = _windowRefusalFor(schedule.status);
    if (scheduleRefusal != null) {
      widget.state.setHuntEnableRefusal(scheduleRefusal);
      _enableNeedsTopUp = false;
      return false;
    }

    // Nothing selected yet: there is no cost to check and no dish to buy, so
    // the hunt may be switched on.
    if (config.dishPriority.isEmpty) return true;

    final accountId = widget.state.activeHuntAccount;
    if (accountId == null) return true;

    final conflict = _findMealConflict(accountId, config);
    if (conflict != null) {
      widget.state.setHuntEnableRefusal(conflict);
      _enableNeedsTopUp = false;
      return false;
    }

    // Rule: If multiple dishes in priority, calculate deficit on the MORE EXPENSIVE dish
    var requiredCostRial = 0;
    for (final dish in config.dishPriority) {
      HuntDishOption? match;
      for (final d in _marketDishes) {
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

    final balance = widget.state.balanceFor(accountId) ?? 0;
    final deficitRial = requiredCostRial - balance;
    if (deficitRial > 0) {
      final goToTopUp = await showDialog<bool>(
        context: context,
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

      if (goToTopUp == true && mounted) {
        _pendingAction = PendingHuntEnableAction(
          accountId: accountId,
          createdAt: DateTime.now(),
          config: config,
        );
        await _startTopUpFor(accountId, suggestedAmountRial: deficitRial);
      }

      widget.state.setHuntEnableRefusal(
        'کسری موجودی: ${formatTomanPersian(deficitRial)}',
      );
      _enableNeedsTopUp = true;
      return false;
    }

    final rule = config.toRule(id: 'hunt-$accountId', account: accountId);
    final verdict = await widget.services.engine.preflight(rule, hunt: config);

    // The answer arrived after the screen went away: there is nobody to tell,
    // and blocking the store would leave the app in a state the student cannot
    // see. The Start button's pre-flight re-checks on the way in.
    if (!mounted) return true;

    if (verdict.passed) {
      _enableNeedsTopUp = false;
      _lastPreflightPassTimes[accountId] = DateTime.now();
      return true;
    }

    widget.state.setHuntEnableRefusal(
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

  /// Whether the refusal that stopped the switch was about money.
  bool _enableNeedsTopUp = false;

  /// Whether the enable refusal currently shown is the money one.
  ///
  /// True only while an insufficient-funds refusal is the one on screen, so the
  /// screen offers "افزایش اعتبار" exactly when a top-up is what would fix it.
  bool get _refusalNeedsTopUp =>
      _enableNeedsTopUp && widget.state.huntEnableRefusal != null;

  /// Starts a top-up for [accountId], from the hunt screen's refusal.
  ///
  /// The account is looked up rather than assumed: the top-up flow needs the
  /// saved account, and the hunt screen's active account is an id.
  Future<void> _startTopUpFor(
    AccountId accountId, {
    int? suggestedAmountRial,
  }) async {
    final account = widget.state.accounts
        .where((a) => a.id == accountId)
        .cast<SavedAccount?>()
        .firstWhere((_) => true, orElse: () => null);
    if (account == null) return;
    await _startTopUp(account, suggestedAmountRial: suggestedAmountRial);
  }

  Future<void> _handleReservationsTopUp(
    AccountId accountId,
    int deficitRial, {
    List<MealRow>? pendingRows,
    List<MealOffering>? pendingOfferings,
  }) async {
    if (pendingOfferings != null && pendingOfferings.isNotEmpty) {
      _pendingAction = PendingReserveOfferingsAction(
        accountId: accountId,
        createdAt: DateTime.now(),
        offerings: pendingOfferings,
      );
    } else if (pendingRows != null && pendingRows.isNotEmpty) {
      final offerings = <MealOffering>[];
      for (final row in pendingRows) {
        final matchingMenu = _findMenuFor(accountId, row.date, row.slot);
        if (matchingMenu != null) {
          final hallId = matchingMenu.optionsByHall.keys.firstOrNull;
          final hall = hallId != null
              ? matchingMenu.halls.firstWhere(
                  (h) => h.id == hallId,
                  orElse: () => matchingMenu.halls.first,
                )
              : matchingMenu.halls.firstOrNull;
          final dishes = hall != null
              ? matchingMenu.dishesForHall(hall.id)
              : matchingMenu.dishes;
          if (hall != null && dishes.isNotEmpty) {
            offerings.add(
              MealOffering(
                date: row.date,
                slot: row.slot,
                hall: hall,
                option: dishes.first,
                reservable: matchingMenu.reservable,
              ),
            );
          }
        }
      }
      if (offerings.isNotEmpty) {
        _pendingAction = PendingReserveOfferingsAction(
          accountId: accountId,
          createdAt: DateTime.now(),
          offerings: offerings,
        );
      }
    }
    await _startTopUpFor(accountId, suggestedAmountRial: deficitRial);
  }

  String _mealSlotName(MealSlot slot) => switch (slot) {
    MealSlot.breakfast => 'صبحانه',
    MealSlot.lunch => 'ناهار',
    MealSlot.dinner => 'شام',
  };

  Future<void> _handleForgotReceipt(
    DateTime date,
    MealSlot slot,
    String? dishName, [
    ReserveType reserveType = ReserveType.weekly,
    AccountId? targetAccount,
  ]) async {
    final accountId =
        targetAccount ??
        widget.state.selectedReservationsAccountId ??
        (widget.state.accounts.isEmpty ? null : widget.state.accounts.first.id);
    if (accountId == null) return;

    final account = widget.state.accounts.firstWhere((a) => a.id == accountId);

    // If the meal is currently listed for sale in the basket, receipt cannot be issued or viewed.
    if (widget.state.isListedInBasket(accountId, date, slot)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'این وعده در سبد فروش قرار دارد و دریافت فیش برای آن امکان‌پذیر نیست.',
          ),
        ),
      );
      return;
    }

    // 1. If already issued and cached, display immediately with zero server calls.
    final cachedCode = widget.state.receiptCodeFor(accountId, date, slot);
    if (cachedCode != null) {
      await _showReceiptCodeDialog(
        code: cachedCode,
        account: account,
        date: date,
        slot: slot,
        dishName: dishName,
        isCached: true,
      );
      return;
    }

    // 2. Fresh request confirmation and distribution hours check
    if (isMealDistributionPassed(date, slot, clock: widget.services.clock)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'مهلت توزیع و دریافت فیش فراموشی برای این وعده به پایان رسیده است.',
          ),
        ),
      );
      return;
    }

    final today = widget.services.clock.portalTodayUtc;
    final distDate = mealDistributionDate(date, slot);
    final isDistributionDay =
        distDate.year == today.year &&
        distDate.month == today.month &&
        distDate.day == today.day;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('دریافت فیش فراموشی کارت'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('حساب: ${account.resolvedName}'),
            const SizedBox(height: 4),
            Text('وعده: ${_mealSlotName(slot)} - ${formatPersianDate(date)}'),
            if (dishName != null) ...[
              const SizedBox(height: 4),
              Text('غذا: $dishName'),
            ],
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                slot == MealSlot.breakfast
                    ? 'ساعات مجاز دریافت فیش:\n• صبحانه: عصر روز قبل (۱۶:۳۰ تا ۲۰:۳۰)\n• ناهار: همان روز (۰۹:۰۰ تا ۱۵:۳۰)\n• شام: همان روز (۱۶:۳۰ تا ۲۰:۳۰)\nسقف دریافت فیش: ۲ بار در ماه برای هر وعده.'
                    : 'ساعات مجاز دریافت فیش:\n• ناهار: همان روز (۰۹:۰۰ تا ۱۵:۳۰)\n• شام: همان روز (۱۶:۳۰ تا ۲۰:۳۰)\n• صبحانه: عصر روز قبل (۱۶:۳۰ تا ۲۰:۳۰)\nسقف دریافت فیش: ۲ بار در ماه برای هر وعده.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ),
            if (!isDistributionDay) ...[
              const SizedBox(height: 8),
              Text(
                slot == MealSlot.breakfast
                    ? 'توجه: عصر امروز زمان توزیع این صبحانه نیست. توزیع صبحانه عصر روز قبل (همراه شام) انجام می‌شود.'
                    : 'توجه: امروز روز توزیع این وعده نیست. سامانه دانشگاه معمولاً تنها در روز توزیع و در ساعات مجاز فیش صادر می‌کند.',
                style: TextStyle(
                  color: Theme.of(ctx).colorScheme.error,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('انصراف'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.receipt_long, size: 18),
            label: const Text('دریافت فیش'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    setState(() {
      _busyKey = '${date.year}-${date.month}-${date.day}|${slot.name}';
    });

    final rootNav = Navigator.of(context, rootNavigator: true);
    var isDialogOpen = true;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        useRootNavigator: true,
        builder: (dialogCtx) => const ForgotReceiptLoadingDialog(),
      ).then((_) {
        isDialogOpen = false;
      }),
    );

    ForgotReceiptOutcome? outcome;
    try {
      outcome = await widget.services.sessions.withSession(
        accountId,
        (session) => widget.services.client.requestForgotReceipt(
          session,
          date: date,
          slot: slot,
          reserveType: reserveType,
        ),
      );
    } on SessionUnavailableException catch (e) {
      outcome = ForgotReceiptRefused(e.reason);
    } on LoginRejectedException {
      outcome = const ForgotReceiptRefused(
        'نشست منقضی شده است. لطفاً دوباره تلاش کنید.',
      );
    } catch (e) {
      outcome = ForgotReceiptAmbiguous(e.toString());
    } finally {
      if (isDialogOpen && rootNav.mounted) {
        rootNav.pop();
      }
      if (mounted) {
        setState(() {
          _busyKey = null;
        });
      }
    }

    if (!mounted || outcome == null) return;

    if (outcome is ForgotReceiptSucceeded) {
      widget.state.recordReceipt(accountId, date, slot, outcome.code);
      if (!mounted) return;
      await _showReceiptCodeDialog(
        code: outcome.code,
        account: account,
        date: date,
        slot: slot,
        dishName: dishName,
        isCached: false,
        quotaRemaining: outcome.quotaRemaining,
      );
    } else if (outcome is ForgotReceiptRefused) {
      _showBookingProblem(outcome.reason);
    } else if (outcome is ForgotReceiptAmbiguous) {
      _showBookingProblem(outcome.diagnostic);
    }
  }

  /// Displays the forgot receipt code with copy and sharing options.
  Future<void> _showReceiptCodeDialog({
    required String code,
    required SavedAccount account,
    required DateTime date,
    required MealSlot slot,
    required String? dishName,
    required bool isCached,
    int? quotaRemaining,
  }) async {
    final slotName = _mealSlotName(slot);
    final persianDate = formatPersianDate(date);
    final dishLine = dishName != null ? '🍲 غذا: $dishName\n' : '';
    final shareText =
        'سلام، کد فیش فراموشی من برای سلف دانشگاه:\n\n'
        '🔑 کد فیش: $code\n'
        '🍴 وعده: $slotName ($persianDate)\n'
        '$dishLine'
        '👤 حساب: ${account.resolvedName}\n\n'
        'لطفاً این غذا را برای من تحویل بگیر. ممنون!';

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(
              isCached ? Icons.receipt : Icons.receipt_long,
              color: Theme.of(ctx).colorScheme.primary,
            ),
            const SizedBox(width: 8),
            Text(isCached ? 'مشاهده فیش فراموشی' : 'فیش فراموشی صادر شد'),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (isCached)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.check_circle_outline,
                        size: 16,
                        color: Theme.of(ctx).colorScheme.primary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'این فیش قبلاً صادر شده است و بدون مصرف مجدد سقف ماهانه نمایش داده می‌شود.',
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                )
              else if (quotaRemaining != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: quotaRemaining == 0
                        ? Theme.of(ctx).colorScheme.errorContainer
                              .withValues(alpha: 0.5)
                        : Theme.of(ctx).colorScheme.tertiaryContainer
                              .withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        quotaRemaining == 0
                            ? Icons.info_outline
                            : Icons.check_circle_outline,
                        size: 16,
                        color: quotaRemaining == 0
                            ? Theme.of(ctx).colorScheme.error
                            : Theme.of(ctx).colorScheme.tertiary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          quotaRemaining == 0
                              ? 'این آخرین فیش مجاز شما در این ماه برای این وعده بود (۲ از ۲ استفاده شد).'
                              : 'فیش ۱ از ۲ این ماه صادر شد (۱ سقف دیگر برای این وعده باقی مانده است).',
                          style: Theme.of(ctx).textTheme.bodySmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              Text(
                'کد فیش فراموشی:',
                textAlign: TextAlign.center,
                style: Theme.of(ctx).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              Container(
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(ctx).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SelectableText(
                      code,
                      style: Theme.of(ctx).textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        letterSpacing: 4,
                        color: Theme.of(ctx).colorScheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      onPressed: () {
                        unawaited(Clipboard.setData(ClipboardData(text: code)));
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(content: Text('کد فیش کپی شد')),
                        );
                      },
                      icon: const Icon(Icons.copy, size: 20),
                      tooltip: 'کپی کد فیش',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'این کد را در دستگاه سلف وارد کنید یا اگر خودتان حضور ندارید، برای دوستتان ارسال کنید تا غذا را برایتان بگیرد.',
                textAlign: TextAlign.center,
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                  color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () =>
                    _shareForgotReceipt(shareText, directSms: false),
                icon: const Icon(Icons.share, size: 18),
                label: const Text('ارسال با پیامک یا پیام‌رسان'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () =>
                    _shareForgotReceipt(shareText, directSms: true),
                icon: const Icon(Icons.sms_outlined, size: 18),
                label: const Text('ارسال مستقیم با پیامک (SMS)'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('بستن'),
          ),
        ],
      ),
    );
  }

  /// Sends or shares the forgot receipt code via SMS or messaging apps.
  Future<void> _shareForgotReceipt(
    String text, {
    bool directSms = false,
  }) async {
    try {
      if (directSms) {
        await widget.services.bridge.sendSms(text: text);
      } else {
        await widget.services.bridge.shareText(
          text: text,
          title: 'کد فیش فراموشی سلف',
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('صفحه ارسال باز شد')));
      }
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'متن پیام برای ارسال در حافظه موقت (کلیپ‌بورد) کپی شد',
            ),
          ),
        );
      }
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
    if (!mounted) return;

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

    setState(() {
      _marketDishes = dishes;
      _marketHalls = halls;
      _marketFor = config;
      _marketError = null;
    });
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
  Future<bool> _startHunt(AccountId accountId, HuntConfig config) async {
    final effectiveConfig = config.enabled
        ? config
        : config.copyWith(enabled: true);
    final engine = widget.services.engine;
    final hunts = widget.services.hunts;

    // The ban risk is acknowledged before the hunt starts, not after: a rate
    // below ten seconds is a decision, and the decision is the user's.
    if (effectiveConfig.rate.needsRiskAcknowledgement &&
        !effectiveConfig.riskAcknowledged) {
      final accepted = await confirmRiskAcknowledgement(
        context,
        interval: effectiveConfig.rate.peakInterval,
        projectedRequests: effectiveConfig.projectedRequests(),
      );
      if (!accepted) {
        if (config.enabled) {
          await widget.state.saveHuntConfigFor(
            accountId,
            effectiveConfig.copyWith(enabled: false),
          );
        }
        return false;
      }
      await widget.state.saveHuntConfigFor(
        accountId,
        effectiveConfig.copyWith(riskAcknowledged: true),
      );
    }

    final rule = effectiveConfig.toRule(
      id: 'hunt-$accountId',
      account: accountId,
    );

    final conflict = _findMealConflict(accountId, effectiveConfig);
    if (conflict != null) {
      widget.state.setHuntPreflight(refusal: conflict);
      return false;
    }

    final lastPass = _lastPreflightPassTimes[accountId];
    final recentlyChecked =
        lastPass != null && DateTime.now().difference(lastPass).inSeconds < 15;

    if (!recentlyChecked) {
      final verdict = await engine.preflight(rule, hunt: effectiveConfig);

      // The screen went away before the answer arrived. Nothing is started, and
      // the caller must release any service the platform started.
      if (!mounted) return false;

      if (!verdict.passed) {
        widget.state.setHuntPreflight(
          refusal: _describeFailures(verdict.failures),
        );
        if (config.enabled) {
          await widget.state.saveHuntConfigFor(
            accountId,
            effectiveConfig.copyWith(enabled: false),
          );
        }
        return false;
      }
    }

    _lastPreflightPassTimes[accountId] = DateTime.now();
    widget.state.setHuntPreflight(summary: _describeReady(effectiveConfig));
    widget.state.setHuntRunning(true, accountId);

    // The listener must be in place before the hunt starts: the purchase
    // notification is posted from it, and a hunt that wins in its first
    // second must not find the listener missing.
    engine.setListener(
      'hunt-$accountId',
      HuntNotifier(
        service: hunts,
        accountId: accountId,
        configStore: widget.state.huntConfigStore,
        mealStore: widget.state.reservations.mealStore,
        successStore: widget.state.huntSuccessStore,
        onPersistMealStore: () => widget.services.mealStore.persist(),
        onClaimedCallback: (listing, reservation) async {
          if (!mounted) return;
          // The purchase has already been charged when the claim lands, so the
          // balance on screen is stale by exactly its price. Subtract it right
          // away — that keeps the figure honest even if the portal read below
          // fails — and then read the portal back, which is the authority and
          // also catches anything else that changed during the hunt.
          final currentBalance = widget.state.balanceFor(accountId);
          if (currentBalance != null) {
            final next = currentBalance - listing.priceRial;
            widget.state.setBalance(
              accountId,
              next > 0 ? next : 0,
              fromPortal: false,
            );
          }
          unawaited(_fetchAccountBalance(accountId));
          widget.state.reservations.mealsChanged();
          unawaited(_huntStatusSubs[accountId]?.cancel());
          _huntStatusSubs.remove(accountId);
          widget.state.setHuntRunning(false, accountId);
          await widget.state.reloadHuntSuccess(accountId);
          final current = widget.state.huntConfigFor(accountId);
          if (current != null && current.enabled) {
            await widget.state.saveHuntConfigFor(
              accountId,
              current.copyWith(enabled: false),
            );
          }
        },
        onEndedCallback: (state, reason) async {
          if (!mounted) return;
          unawaited(_huntStatusSubs[accountId]?.cancel());
          _huntStatusSubs.remove(accountId);
          widget.state.setHuntRunning(false, accountId);
          final current = widget.state.huntConfigFor(accountId);
          if (current != null && current.enabled) {
            await widget.state.saveHuntConfigFor(
              accountId,
              current.copyWith(enabled: false),
            );
          }
        },
      ),
    );

    await hunts.start(accountId: accountId, config: effectiveConfig);
    unawaited(_huntStatusSubs[accountId]?.cancel());
    _huntStatusSubs[accountId] = engine.watch('hunt-$accountId').listen((status) {
      if (mounted) widget.state.setHuntStatus(status, accountId);
    });
    return true;
  }

  /// Stops the hunt's foreground service, if one is running.
  ///
  /// Used on the paths where the platform started the service but the hunt
  /// could not run. A foreground service with no hunt behind it is a battery
  /// drain and a notification the student cannot clear.
  Future<void> _releaseHuntService([AccountId? accountId]) async {
    try {
      await widget.services.bridge.stopHuntService(accountId: accountId);
    } catch (_) {
      // The service releases itself when the process ends anyway.
    }
  }

  /// Stops a running hunt.
  Future<void> _stopHunt(AccountId accountId) async {
    unawaited(_huntStatusSubs[accountId]?.cancel());
    _huntStatusSubs.remove(accountId);
    await widget.services.hunts.stop(accountId);
    widget.state.setHuntRunning(false, accountId);
    final current = widget.state.huntConfigFor(accountId);
    if (current != null && current.enabled) {
      await widget.state.saveHuntConfigFor(
        accountId,
        current.copyWith(enabled: false),
      );
    }
    await widget.services.bridge.cancelHuntAlarm(accountId);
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
    final reqsText = reqs < 0 ? 'نامحدود (سرعت حداکثر)' : 'حدود ${toPersianDigits(reqs)}';
    return 'آماده: $dishes — $halls — $reqsText درخواست.';
  }
}

/// Serializes asynchronous operations to ensure only one runs at a time.
class _AsyncMutex {
  Future<void>? _last;

  Future<T> protect<T>(Future<T> Function() action) async {
    final completer = Completer<void>();
    final previous = _last;
    _last = completer.future;

    if (previous != null) {
      try {
        await previous;
      } catch (_) {}
    }

    try {
      return await action();
    } finally {
      completer.complete();
      if (identical(_last, completer.future)) {
        _last = null;
      }
    }
  }
}

class _BookableMenuResult {
  const _BookableMenuResult({this.menus, this.error});
  final BookableMenus? menus;
  final Object? error;
}

/// How a CAPTCHA question ended.
///
/// The three endings need three different reports, so they are three
/// different values rather than a bool. See [_HomeShellState._askForCaptcha].
class _CaptchaOutcome {
  const _CaptchaOutcome.accepted() : declined = false, refusalReason = null;

  const _CaptchaOutcome.declined() : declined = true, refusalReason = null;

  const _CaptchaOutcome.refused(String reason)
    : declined = false,
      refusalReason = reason;

  /// The student closed the dialog without answering.
  final bool declined;

  /// Why the portal refused the answer, when it did.
  final String? refusalReason;
}

/// A deferred user operation waiting for payment completion.
sealed class PendingUserAction {
  const PendingUserAction({required this.accountId, required this.createdAt});

  final AccountId accountId;
  final DateTime createdAt;

  /// Whether this pending action has expired (TTL guard: 15 minutes).
  ///
  /// Also treats the action as expired if the device clock drifted backwards
  /// by more than 1 minute, preventing indefinite deferral on clock changes.
  bool isExpired(DateTime now) {
    if (createdAt.difference(now) > const Duration(minutes: 1)) return true;
    return now.difference(createdAt) > const Duration(minutes: 15);
  }
}

/// A pending meal reservation action to run automatically after top-up.
class PendingReserveOfferingsAction extends PendingUserAction {
  const PendingReserveOfferingsAction({
    required super.accountId,
    required super.createdAt,
    required this.offerings,
  });

  final List<MealOffering> offerings;
}

/// A pending meal modification action to run automatically after top-up.
class PendingModifyMealAction extends PendingUserAction {
  const PendingModifyMealAction({
    required super.accountId,
    required super.createdAt,
    required this.offering,
  });

  final MealOffering offering;
}

/// A pending hunt activation action to run automatically after top-up.
class PendingHuntEnableAction extends PendingUserAction {
  const PendingHuntEnableAction({
    required super.accountId,
    required super.createdAt,
    required this.config,
  });

  final HuntConfig config;
}
