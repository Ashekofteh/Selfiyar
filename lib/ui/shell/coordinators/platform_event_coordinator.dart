/// Coordinates connectivity/platform bridge events, deep links, reminders,
/// pending platform requests, onboarding, and update checks for `HomeShell`.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/meal/models.dart' show AccountId;
import '../../../core/meal/pending_request.dart';
import '../../../core/portal/portal.dart';
import '../../../core/reminder/reminder.dart' show ReminderSlot;
import '../../../core/shared/persian.dart';
import '../../../platform/app_update_service.dart';
import '../../../platform/basket_sale_monitor.dart';
import '../../../platform/reminder_service.dart';
import '../../features/reminders/meal_reminder_screen.dart';
import '../onboarding_sheet.dart';
import 'shell_host.dart';

/// Wires platform streams, app callbacks, deep links, and reminder delivery.
class PlatformEventCoordinator {
  PlatformEventCoordinator(
    this.host, {
    required this.onStartupTrigger,
  });

  final HomeShellHost host;
  final VoidCallback onStartupTrigger;

  StreamSubscription<bool>? _connectivitySub;
  StreamSubscription<List<PortalMessage>>? _portalMessagesSub;
  AccountId? _pendingTargetAccount;
  bool _pendingTargetIsHunt = false;
  bool _isMealReminderScreenOpen = false;

  void attach() {
    host.state.setOffline(host.services.connectivity.isOffline);
    unawaited(host.services.connectivity.checkConnection());

    _connectivitySub = host.services.connectivity.onConnectivityChanged.listen((
      isOnline,
    ) {
      if (!host.mounted) return;
      host.state.setOffline(!isOnline);
      if (isOnline) {
        unawaited(
          host.refreshFromPortal(isAutoRefresh: true, fetchTableMenu: true),
        );
      }
    });

    _portalMessagesSub = host.services.portalMessages.listen(
      host.onPortalMessagesReceived,
    );

    // A configuration change re-arms the alarms, so the alarms always match
    // the settings the user sees.
    host.state.onReminderConfigChanged = (config) {
      unawaited(
        host.services.reminders
            .schedule(config, clock: host.services.clock)
            .catchError((_) {}),
      );
    };

    // A hunt configuration change re-arms that account's wake-up, so the
    // promise the hunt screen makes — «این شکار ... هنگام بازه زمانی خود شروع
    // می‌شود» — is kept in step with the settings the student can see.
    //
    // The callback carries the account, because the alarm is per account.
    host.state.onHuntConfigChanged = (accountId, config) {
      unawaited(host.armHunt(accountId, config));
    };

    host.state.onBasketSalesChanged = () {
      unawaited(host.basketSaleMonitor.startOrUpdate());
    };

    host.state.onBasketMealSold =
        (key, accId, date, slot, dishName, priceRial) {
          unawaited(
            host.basketSaleMonitor.notifySold(
              dishName: dishName,
              priceRial: priceRial,
            ),
          );
          if (host.mounted) {
            final priceText = formatTomanPersian(priceRial);
            ScaffoldMessenger.of(host.context).showSnackBar(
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

    unawaited(host.basketSaleMonitor.startOrUpdate());

    // The platform can ask for a hunt, or report that a reminder alarm fired.
    host.services.bridge.onHuntRequested((payload) {
      if (!host.mounted) return;
      if (payload == null) return;
      if (handleDeepLink(payload)) return;
      if (!host.state.accounts.any((a) => a.id == payload)) return;
      unawaited(host.answerHuntRequest(payload));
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
    host.state.onLoaded = () {
      if (host.mounted) {
        host.markNeedsBuild();
        _applyPendingTargetAccount();
        _runOnLoadedStartupTasks();
      }
    };

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!host.mounted) return;
      unawaited(_checkFirstRunOnboarding());
      unawaited(
        host.services.bridge.getInitialDeepLink().then((deepLink) {
          if (!host.mounted || deepLink == null) return;
          handleDeepLink(deepLink);
        }),
      );
      if (host.state.isLoaded) {
        _runOnLoadedStartupTasks();
      }
    });
  }

  void dispose() {
    unawaited(_connectivitySub?.cancel());
    unawaited(_portalMessagesSub?.cancel());
    host.state.onBasketSalesChanged = null;
    host.state.onBasketMealSold = null;
    host.state.onReminderConfigChanged = null;
    host.state.onHuntConfigChanged = null;
    host.state.onLoaded = null;
  }

  void _applyPendingTargetAccount() {
    if (_pendingTargetAccount == null) return;
    if (host.state.accounts.any((a) => a.id == _pendingTargetAccount)) {
      if (_pendingTargetIsHunt) {
        host.state.selectHuntAccount(_pendingTargetAccount!);
        unawaited(host.state.reloadHuntSuccess(_pendingTargetAccount!));
      } else {
        host.state.selectReservationsAccount(_pendingTargetAccount!);
      }
    }
    _pendingTargetAccount = null;
    _pendingTargetIsHunt = false;
  }

  void _runOnLoadedStartupTasks() {
    unawaited(_armReminders());
    unawaited(host.armHunts());
    unawaited(_deliverPending());
    unawaited(_answerPendingRequests());
    onStartupTrigger();
    unawaited(_checkUpdatesQuietly());
  }

  /// Shows onboarding guide on first launch for brand new users.
  Future<void> _checkFirstRunOnboarding() async {
    try {
      final seen =
          await host.services.plainStore.readBool('onboarding_completed') ??
          false;
      if (seen) return;

      if (!host.state.isLoaded) {
        await host.state.load();
      }

      // If user already has accounts saved, they are an existing user who upgraded.
      // Silently mark as completed so we do not disrupt their daily food booking.
      if (host.state.accounts.isNotEmpty) {
        await host.services.plainStore.writeBool(
          'onboarding_completed',
          true,
        );
        return;
      }

      final ctx = host.mountedContext;
      if (ctx != null && ctx.mounted) {
        unawaited(
          showOnboardingGuide(
            ctx,
            plainStore: host.services.plainStore,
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
      final result = await host.services.updates.checkForUpdates(
        force: false,
      );
      if (host.mounted && result.status == AppUpdateStatus.updateAvailable) {
        host.state.setHasAvailableUpdate(true);
      }
    } catch (e) {
      // Quiet background check: never throw or disrupt the user
      host.services.diagLog.record(
        area: 'updates',
        code: 'quiet_check_failed',
        detail: e.runtimeType.toString(),
      );
    }
  }

  /// Answers the requests the platform made while the app was not running.
  Future<void> _answerPendingRequests() async {
    final bridge = host.services.bridge;

    List<String> entries;
    try {
      entries = await bridge.pendingRequests();
    } catch (e) {
      host.services.diagLog.record(
        area: 'platform',
        code: 'pending_requests_failed',
        detail: e.runtimeType.toString(),
      );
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
          await host.armHunts();
          answered.add(entry);

        case PendingRequestKind.hunt:
          if (await host.answerHuntRequest(request.payload!)) {
            answered.add(entry);
          }
      }
    }

    // Only what was answered is cleared, so a request that was recorded and
    // then could not be carried out stays owed.
    if (answered.isEmpty) return;
    try {
      await bridge.clearPendingRequests(answered);
    } catch (e) {
      // A duplicate answer is better than a lost one.
      host.services.diagLog.record(
        area: 'platform',
        code: 'clear_pending_requests_failed',
        detail: e.runtimeType.toString(),
      );
    }
  }

  /// Arms the reminder alarms for the current configuration.
  Future<void> _armReminders() async {
    try {
      await host.services.reminders.schedule(
        host.state.reminderConfig,
        clock: host.services.clock,
      );
    } catch (e) {
      // The platform may not be ready, or the exact-alarm permission may not
      // be granted. The reminder screen states the permission situation, and a
      // failed arm must not take the app down with it.
      host.services.diagLog.record(
        area: 'reminders',
        code: 'arm_failed',
        detail: e.runtimeType.toString(),
      );
    }
  }

  /// Delivers the reminders that were owed while the app was not running.
  Future<void> _deliverPending() async {
    final bridge = host.services.bridge;
    List<String> pending;
    try {
      pending = await bridge.pendingDeliveries();
    } catch (e) {
      host.services.diagLog.record(
        area: 'reminders',
        code: 'pending_deliveries_failed',
        detail: e.runtimeType.toString(),
      );
      return;
    }
    if (pending.isEmpty) return;

    host.delivery
      ..config = host.state.reminderConfig
      ..accounts = host.state.accounts;

    final delivered = await host.delivery.deliverPending(pending);

    // Only what was actually delivered is cleared. A delivery that failed
    // stays owed, so it is not lost by a transient failure.
    if (delivered.isNotEmpty) {
      try {
        await bridge.clearPendingDeliveries(delivered);
      } catch (e) {
        // The record is cleared on the next successful delivery anyway: a
        // duplicate digest is better than a lost one.
        host.services.diagLog.record(
          area: 'reminders',
          code: 'clear_pending_deliveries_failed',
          detail: e.runtimeType.toString(),
        );
      }
    }
  }

  /// Opens the dedicated meal reminder screen for the given slot.
  Future<void> openMealReminderScreen(ReminderSlot slot) async {
    if (!host.mounted || _isMealReminderScreenOpen) return;
    _isMealReminderScreenOpen = true;

    try {
      await Navigator.of(host.context).push(
        MaterialPageRoute<void>(
          builder: (_) => MealReminderScreen(
            slot: slot,
            state: host.state,
            services: host.services,
            onRefresh: host.refreshFromPortal,
            onForgotReceipt:
                (date, mealSlot, dishName, reserveType, {targetAccount}) =>
                    host.handleForgotReceipt(
                      date,
                      mealSlot,
                      dishName,
                      reserveType,
                      targetAccount,
                    ),
            onSellMeal: (date, mealSlot, dishName, {targetAccount}) =>
                host.sellMeal(date, mealSlot, targetAccount: targetAccount),
            onRemoveFromSell: (date, mealSlot) =>
                host.removeFromSell(date, mealSlot),
            onOpenHunt: (targetSlot, targetDate) {
              Navigator.of(host.context).pop();
              host.setTabIndex(4);
              unawaited(host.loadMarket(date: targetDate));
            },
          ),
        ),
      );
    } finally {
      _isMealReminderScreenOpen = false;
    }
  }

  /// Parses deep link payload for reminders (e.g. reminder/lunch, reminder://evening).
  static ReminderSlot? parseReminderDeepLink(String? payload) {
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
  bool handleDeepLink(String deepLink) {
    if (deepLink == 'refresh') {
      unawaited(host.refreshFromPortal());
      return true;
    }
    if (deepLink == BasketSaleMonitor.payload) {
      unawaited(host.basketSaleMonitor.checkNow());
      return true;
    }
    if (deepLink == BasketSaleMonitor.deepLink ||
        deepLink == 'transactions' ||
        deepLink == 'finance') {
      host.setTabIndex(2);
      return true;
    }
    final reminderSlot = parseReminderDeepLink(deepLink);
    if (reminderSlot != null) {
      unawaited(openMealReminderScreen(reminderSlot));
      return true;
    }
    if (deepLink == 'reminder/nudge' ||
        deepLink == 'reminder://nudge' ||
        deepLink == ReminderService.nudgePayload) {
      host.setTabIndex(1);
      return true;
    }
    if (ReminderService.slotFor(deepLink) != null) {
      unawaited(_onReminderFired(deepLink));
      return true;
    }
    if (deepLink.startsWith('reservations://')) {
      final target = deepLink.replaceFirst('reservations://', '');
      if (target.startsWith('week/')) {
        host.state.setHuntRunning(false);
        final offset = int.tryParse(target.replaceFirst('week/', '')) ?? 0;
        host.setReservationsWeekOffset(offset);
        host.setTabIndex(1);
        return true;
      }
      if (target.isNotEmpty && target != 'menus') {
        host.state.setHuntRunning(false, target);
        if (host.state.isLoaded &&
            host.state.accounts.any((a) => a.id == target)) {
          host.state.selectReservationsAccount(target);
        } else {
          _pendingTargetAccount = target;
          _pendingTargetIsHunt = false;
        }
        unawaited(host.state.reloadHuntConfig(target));
      } else {
        host.state.setHuntRunning(false);
      }
      host.setTabIndex(1);
      return true;
    }
    final uri = Uri.tryParse(deepLink);
    if (uri != null && uri.scheme == 'nut' && uri.host == 'hunt-success') {
      final account = uri.queryParameters['account'];
      if (account != null) {
        host.state.setHuntRunning(false, account);
        if (host.state.isLoaded &&
            host.state.accounts.any((a) => a.id == account)) {
          host.state.selectHuntAccount(account);
        } else {
          _pendingTargetAccount = account;
          _pendingTargetIsHunt = true;
        }
        unawaited(host.state.reloadHuntConfig(account));
        unawaited(host.state.reloadHuntSuccess(account));
        // The notification is the student's first sight of a purchase that may
        // have happened while the app was not in front of them, so the balance
        // they see next to it must be the portal's, not the one from before
        // the hunt.
        unawaited(host.fetchAccountBalance(account));
      } else {
        unawaited(host.state.reloadHuntConfigs());
      }

      unawaited(host.loadMarket());
      host.setTabIndex(4);
      return true;
    }
    return false;
  }

  /// Delivers a reminder whose alarm fired.
  Future<void> _onReminderFired(String? payload) async {
    host.delivery
      ..config = host.state.reminderConfig
      ..accounts = host.state.accounts;
    await host.delivery.handleFire(payload);

    // The receiver records the payload before handing it over, so a live
    // fire has already left a copy of it owed. That copy is cleared here:
    // the digest has been delivered, and the next launch must not deliver it
    // a second time.
    if (payload == null) return;
    try {
      await host.services.bridge.clearPendingDeliveries([payload]);
    } catch (_) {
      // A duplicate digest is better than a lost one.
    }
  }
}
