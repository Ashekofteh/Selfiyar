/// Shared contract and helper value types for `HomeShell` coordinators.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/auth/account.dart';
import '../../../core/hunt/hunt_config.dart';
import '../../../core/meal/models.dart';
import '../../../core/portal/portal.dart';
import '../../../core/reminder/reminder.dart' show ReminderSlot;
import '../../../platform/basket_sale_monitor.dart';
import '../../../platform/platform_services.dart';
import '../../../platform/portal_sync.dart';
import '../../../platform/reminder_delivery.dart';
import '../../app_state.dart';

/// Serializes asynchronous actions so modal flows such as CAPTCHA and portal
/// message dialogs never stack over one another.
class AsyncMutex {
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

/// Result of reading the weekly bookable menus for an account.
class BookableMenuResult {
  const BookableMenuResult({this.menus, this.error});

  final BookableMenus? menus;
  final Object? error;
}

/// How a CAPTCHA question ended.
///
/// The three endings need three different reports, so they are three
/// different values rather than a bool.
class CaptchaOutcome {
  const CaptchaOutcome.accepted() : declined = false, refusalReason = null;

  const CaptchaOutcome.declined() : declined = true, refusalReason = null;

  const CaptchaOutcome.refused(String reason)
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

/// Host surface exposed by `_HomeShellState` to its domain coordinators.
abstract interface class HomeShellHost {
  AppState get state;
  AppServices get services;
  BuildContext get context;
  BuildContext? get mountedContext;
  bool get mounted;

  void markNeedsBuild();

  PortalSync get sync;
  ReminderDelivery get delivery;
  BasketSaleMonitor get basketSaleMonitor;
  Future<void> get menuRestoreFuture;

  int get tabIndex;
  void setTabIndex(int index);

  int get reservationsWeekOffset;
  void setReservationsWeekOffset(int offset);

  bool get isRefreshing;
  bool get isTopUpFlowOpen;

  PendingUserAction? get pendingAction;
  set pendingAction(PendingUserAction? value);

  void setBusyKey(String? key);

  List<MealMenu> menusForAccount(AccountId? accountId);
  MealMenu? findMenuFor(AccountId accountId, DateTime date, MealSlot slot);

  Future<void> refreshFromPortal({
    bool isAutoRefresh = false,
    bool? fetchTableMenu,
  });

  Future<void> refreshTable({
    bool quiet = false,
    AccountId? targetAccount,
    bool refreshMenus = true,
  });

  Future<void> fetchAccountBalance(AccountId accountId);
  int? freshBalanceRial(AccountId accountId);
  void onPortalMessagesReceived(List<PortalMessage> incoming);
  Future<void> flushPendingPortalMessages();

  Future<void> loadMarket({DateTime? date});

  Future<void> startTopUp(SavedAccount account, {int? suggestedAmountRial});
  Future<void> startTopUpFor(
    AccountId accountId, {
    int? suggestedAmountRial,
  });

  Future<void> armHunt(AccountId accountId, HuntConfig config);
  Future<void> armHunts();
  Future<bool> answerHuntRequest(AccountId accountId);
  Future<void> releaseHuntService([AccountId? accountId]);

  Future<void> handleForgotReceipt(
    DateTime date,
    MealSlot slot,
    String? dishName, [
    ReserveType reserveType = ReserveType.weekly,
    AccountId? targetAccount,
  ]);

  Future<void> sellMeal(
    DateTime date,
    MealSlot slot, {
    AccountId? targetAccount,
    ReserveType reserveType = ReserveType.weekly,
  });

  Future<void> removeFromSell(
    DateTime date,
    MealSlot slot, {
    AccountId? targetAccount,
    ReserveType reserveType = ReserveType.weekly,
  });

  Future<void> openMealReminderScreen(ReminderSlot slot);
  void showBookingProblem(String message);
}
