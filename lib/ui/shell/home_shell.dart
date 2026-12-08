import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/auth/account.dart';
import '../../core/hunt/hunt_config.dart';
import '../../core/meal/models.dart';
import '../../core/portal/portal.dart';
import '../../core/reminder/reminder.dart' show ReminderSlot;
import '../../platform/basket_sale_monitor.dart';
import '../../platform/platform_services.dart';
import '../../platform/portal_sync.dart';
import '../../platform/reminder_delivery.dart';
import '../app_state.dart';
import '../features/accounts/accounts_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/hunt/hunt_screen.dart';
import '../features/reminders/reminders_screen.dart';
import '../features/reservations/reservations_screen.dart';
import 'coordinators/hunt_coordinator.dart';
import 'coordinators/platform_event_coordinator.dart';
import 'coordinators/reservation_actions_coordinator.dart';
import 'coordinators/shell_host.dart';
import 'coordinators/sync_coordinator.dart';
import 'coordinators/top_up_coordinator.dart';

export 'coordinators/shell_host.dart'
    show
        PendingHuntEnableAction,
        PendingModifyMealAction,
        PendingReserveOfferingsAction,
        PendingUserAction;

/// The app's navigation shell.
///
/// A bottom navigation bar rather than a drawer: the app has five destinations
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

class _HomeShellState extends State<HomeShell>
    with WidgetsBindingObserver
    implements HomeShellHost {
  int _index = 0;
  int _reservationsWeekOffset = 0;

  /// Reads the portal for the saved accounts and refreshes the local mirror.
  late final PortalSync _sync;

  /// Delivers a fired reminder alarm.
  late final ReminderDelivery _delivery;

  /// Monitors Food Basket listings in the background.
  late final BasketSaleMonitor _basketSaleMonitor;

  late final Future<void> _menuRestoreFuture;

  late final SyncCoordinator _syncCoordinator;
  late final ReservationActionsCoordinator _reservations;
  late final TopUpCoordinator _topUp;
  late final HuntCoordinator _hunt;
  late final PlatformEventCoordinator _platform;

  @override
  AppState get state => widget.state;

  @override
  AppServices get services => widget.services;

  @override
  BuildContext? get mountedContext => mounted ? context : null;

  @override
  void markNeedsBuild() {
    if (mounted) setState(() {});
  }

  @override
  PortalSync get sync => _sync;

  @override
  ReminderDelivery get delivery => _delivery;

  @override
  BasketSaleMonitor get basketSaleMonitor => _basketSaleMonitor;

  @override
  Future<void> get menuRestoreFuture => _menuRestoreFuture;

  @override
  int get tabIndex => _index;

  @override
  void setTabIndex(int index) {
    if (mounted) {
      setState(() => _index = index);
    } else {
      _index = index;
    }
  }

  @override
  int get reservationsWeekOffset => _reservationsWeekOffset;

  @override
  void setReservationsWeekOffset(int offset) {
    _reservationsWeekOffset = offset;
  }

  @override
  bool get isRefreshing => _syncCoordinator.isRefreshing;

  @override
  bool get isTopUpFlowOpen => _topUp.isTopUpFlowOpen;

  @override
  PendingUserAction? get pendingAction => _topUp.pendingAction;

  @override
  set pendingAction(PendingUserAction? value) => _topUp.pendingAction = value;

  @override
  void setBusyKey(String? key) {
    if (mounted) {
      setState(() => _reservations.busyKey = key);
    } else {
      _reservations.busyKey = key;
    }
  }

  @override
  List<MealMenu> menusForAccount(AccountId? accountId) {
    if (accountId == null) return widget.services.menuStore.store.all;
    return widget.services.menuStore.store.forAccount(accountId);
  }

  @override
  MealMenu? findMenuFor(AccountId accountId, DateTime date, MealSlot slot) =>
      widget.services.menuStore.store.find(date, slot, accountId: accountId);

  @override
  Future<void> refreshFromPortal({
    bool isAutoRefresh = false,
    bool? fetchTableMenu,
  }) => _syncCoordinator.refreshFromPortal(
    isAutoRefresh: isAutoRefresh,
    fetchTableMenu: fetchTableMenu,
  );

  @override
  Future<void> refreshTable({
    bool quiet = false,
    AccountId? targetAccount,
    bool refreshMenus = true,
  }) => _syncCoordinator.refreshTable(
    quiet: quiet,
    targetAccount: targetAccount,
    refreshMenus: refreshMenus,
  );

  @override
  Future<void> fetchAccountBalance(AccountId accountId) =>
      _syncCoordinator.fetchAccountBalance(accountId);

  @override
  int? freshBalanceRial(AccountId accountId) =>
      _syncCoordinator.freshBalanceRial(accountId);

  @override
  void onPortalMessagesReceived(List<PortalMessage> incoming) =>
      _syncCoordinator.onPortalMessagesReceived(incoming);

  @override
  Future<void> flushPendingPortalMessages() =>
      _syncCoordinator.flushPendingPortalMessages();

  @override
  Future<void> loadMarket({DateTime? date}) => _hunt.loadMarket(date: date);

  @override
  Future<void> startTopUp(SavedAccount account, {int? suggestedAmountRial}) =>
      _topUp.startTopUp(account, suggestedAmountRial: suggestedAmountRial);

  @override
  Future<void> startTopUpFor(
    AccountId accountId, {
    int? suggestedAmountRial,
  }) => _topUp.startTopUpFor(
    accountId,
    suggestedAmountRial: suggestedAmountRial,
  );

  @override
  Future<void> armHunt(AccountId accountId, HuntConfig config) =>
      _hunt.armHunt(accountId, config);

  @override
  Future<void> armHunts() => _hunt.armHunts();

  @override
  Future<bool> answerHuntRequest(AccountId accountId) =>
      _hunt.answerHuntRequest(accountId);

  @override
  Future<void> releaseHuntService([AccountId? accountId]) =>
      _hunt.releaseHuntService(accountId);

  @override
  Future<void> handleForgotReceipt(
    DateTime date,
    MealSlot slot,
    String? dishName, [
    ReserveType reserveType = ReserveType.weekly,
    AccountId? targetAccount,
  ]) => _reservations.handleForgotReceipt(
    date,
    slot,
    dishName,
    reserveType,
    targetAccount,
  );

  @override
  Future<void> sellMeal(
    DateTime date,
    MealSlot slot, {
    AccountId? targetAccount,
    ReserveType reserveType = ReserveType.weekly,
  }) => _reservations.sellMeal(
    date,
    slot,
    targetAccount: targetAccount,
    reserveType: reserveType,
  );

  @override
  Future<void> removeFromSell(
    DateTime date,
    MealSlot slot, {
    AccountId? targetAccount,
    ReserveType reserveType = ReserveType.weekly,
  }) => _reservations.removeFromSell(
    date,
    slot,
    targetAccount: targetAccount,
    reserveType: reserveType,
  );

  @override
  Future<void> openMealReminderScreen(ReminderSlot slot) =>
      _platform.openMealReminderScreen(slot);

  @override
  void showBookingProblem(String message) =>
      _reservations.showBookingProblem(message);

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

    _basketSaleMonitor = BasketSaleMonitor(
      bridge: widget.services.bridge,
      state: widget.state,
      sync: _sync,
      clock: widget.services.clock,
    );

    _syncCoordinator = SyncCoordinator(this);
    _reservations = ReservationActionsCoordinator(this);
    _topUp = TopUpCoordinator(this);
    _hunt = HuntCoordinator(this);
    _platform = PlatformEventCoordinator(
      this,
      onStartupTrigger: _syncCoordinator.triggerAutoRefreshOnStartup,
    );

    _platform.attach();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycleState) {
    if (lifecycleState == AppLifecycleState.resumed) {
      _hunt.reconcileOnResume();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _platform.dispose();
    _syncCoordinator.dispose();
    _hunt.dispose();
    unawaited(_basketSaleMonitor.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final busyKey = _reservations.busyKey;
    final screens = <Widget>[
      AccountsScreen(
        state: widget.state,
        services: widget.services,
        onRefresh: refreshFromPortal,
        onTopUp: startTopUp,
        onAccountAdded: (account) {
          unawaited(refreshTable(quiet: true, targetAccount: account.id));
        },
      ),
      ReservationsScreen(
        state: widget.state,
        menusForAccount: menusForAccount,
        clock: widget.services.clock,
        busy: busyKey != null,
        busyKey: busyKey,
        onBook: _reservations.bookMeal,
        onCancel: _reservations.cancelMeal,
        onSell: sellMeal,
        onRemoveFromSell: removeFromSell,
        onForgotReceipt: handleForgotReceipt,
        onMealDetails: _reservations.showMealDetails,
        onBatchBookOfferings: (offerings) => _reservations.batchBookOfferings(
          widget.state.selectedReservationsAccountId ??
              widget.state.accounts.first.id,
          offerings,
        ),
        onBatchBook: (rows) => _reservations.batchBook(
          widget.state.selectedReservationsAccountId ??
              widget.state.accounts.first.id,
          rows,
        ),
        onLoadHallOptions: (meals, hallId) => _reservations.loadHallOptions(
          widget.state.selectedReservationsAccountId ??
              widget.state.accounts.first.id,
          meals,
          hallId,
        ),
        onTopUpOfferings: (deficit, offerings) => _topUp.handleReservationsTopUp(
          widget.state.selectedReservationsAccountId ??
              widget.state.accounts.first.id,
          deficit,
          pendingOfferings: offerings,
        ),
        onTopUp: (deficit, {pendingRows}) => _topUp.handleReservationsTopUp(
          widget.state.selectedReservationsAccountId ??
              widget.state.accounts.first.id,
          deficit,
          pendingRows: pendingRows,
        ),
        onRefresh: refreshFromPortal,
        onAccountChanged: _syncCoordinator.onReservationsAccountChanged,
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
        onOpenReminderSlot: openMealReminderScreen,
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
        final defaultDate = _hunt.defaultHuntTargetDate(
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
        final conflict = _hunt.findMealConflict(activeId, effectiveConfig);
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
          dishes: _hunt.marketDishes,
          halls: _hunt.marketHalls,
          marketError: _hunt.marketError,
          targetDates: _hunt.targetDates(),
          isRunning: state.isHuntRunning(activeId),
          huntStatus: state.huntStatusFor(activeId),
          lastSuccess: state.lastHuntSuccessFor(activeId),
          onDismissSuccess: () => state.dismissHuntSuccess(activeId),
          schedule: calculatedSchedule,
          preflightSummary: state.huntPreflightSummary,
          preflightRefusal: state.huntPreflightRefusal,
          onConfigChanged: _hunt.onConfigChanged,
          onStart: () {
            final current = widget.state.huntConfigFor(activeId) ?? config;
            unawaited(_hunt.startHunt(activeId, current.copyWith(enabled: true)));
          },
          onStop: () => _hunt.stopHunt(activeId),
          enableRefusal: effectiveEnableRefusal,
          onTopUp: _hunt.refusalNeedsTopUp
              ? () => startTopUpFor(activeId)
              : null,
        );
      },
    );
  }
}
