/// Coordinates top-up payment flows, settlement verification, and automatic
/// post-payment continuation of deferred user actions for `HomeShell`.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/auth/account.dart';
import '../../../core/finance/top_up.dart';
import '../../../core/meal/models.dart';
import '../../features/reservations/reservation_table_model.dart';
import '../../features/top_up/top_up_gateway_screen.dart';
import '../../features/top_up/top_up_sheet.dart';
import '../../../core/shared/persian.dart';
import '../../../platform/platform_services.dart' show portalBaseUrl;
import '../../../platform/reservation_service.dart' show ReservationOutcome;
import 'shell_host.dart';

/// Handles wallet top-ups, gateway navigation, settlement, and auto-resume.
class TopUpCoordinator {
  TopUpCoordinator(this.host);

  final HomeShellHost host;

  bool isSettlingTopUp = false;
  bool isTopUpFlowOpen = false;
  int _gatewaySessionToken = 0;

  /// Deferred user operation waiting for payment completion.
  PendingUserAction? pendingAction;

  /// Starts a top-up for [accountId], looked up from saved accounts.
  Future<void> startTopUpFor(
    AccountId accountId, {
    int? suggestedAmountRial,
  }) async {
    final account = host.state.accounts
        .where((a) => a.id == accountId)
        .cast<SavedAccount?>()
        .firstWhere((_) => true, orElse: () => null);
    if (account == null) return;
    await startTopUp(account, suggestedAmountRial: suggestedAmountRial);
  }

  /// Stores deferred reservation offerings and launches the top-up sheet.
  Future<void> handleReservationsTopUp(
    AccountId accountId,
    int deficitRial, {
    List<MealRow>? pendingRows,
    List<MealOffering>? pendingOfferings,
  }) async {
    if (pendingOfferings != null && pendingOfferings.isNotEmpty) {
      pendingAction = PendingReserveOfferingsAction(
        accountId: accountId,
        createdAt: DateTime.now(),
        offerings: pendingOfferings,
      );
    } else if (pendingRows != null && pendingRows.isNotEmpty) {
      final offerings = <MealOffering>[];
      for (final row in pendingRows) {
        final matchingMenu = host.findMenuFor(accountId, row.date, row.slot);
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
        pendingAction = PendingReserveOfferingsAction(
          accountId: accountId,
          createdAt: DateTime.now(),
          offerings: offerings,
        );
      }
    }
    await startTopUpFor(accountId, suggestedAmountRial: deficitRial);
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
  Future<void> startTopUp(
    SavedAccount account, {
    int? suggestedAmountRial,
  }) async {
    if (isTopUpFlowOpen) return;
    isTopUpFlowOpen = true;
    try {
      if (host.services.connectivity.isOffline) {
        final online = await host.services.connectivity.checkConnection();
        if (!online) {
          host.showBookingProblem(
            'برای افزایش اعتبار اتصال به اینترنت الزامی است.',
          );
          return;
        }
      }

      final page = await host.services.topUp.page(account.id);

      if (!host.mounted) return;

      if (page == null) {
        host.showBookingProblem(
          'ارتباط با سامانه برقرار نشد. اتصال را بررسی کنید و دوباره تلاش '
          'کنید.',
        );
        return;
      }

      if (page.banks.isEmpty) {
        host.showBookingProblem('درگاه پرداختی برای افزایش اعتبار در دسترس نیست.');
        return;
      }

      // The banks that work. The portal lists one that is not configured and
      // errors when it is used (F57), so it is not offered.
      final banks = _workingBanks(page.banks);

      if (banks.isEmpty) {
        host.showBookingProblem('درگاه پرداختی برای افزایش اعتبار در دسترس نیست.');
        return;
      }

      var amountRial = 0;

      final sheetCtx = host.mountedContext;
      if (sheetCtx == null || !sheetCtx.mounted) {
        pendingAction = null;
        return;
      }

      await TopUpSheet.show(
        sheetCtx,
        balanceRial: page.balanceRial,
        banks: banks,
        suggestedAmounts: _topUpSuggestions(),
        initialAmountRial: suggestedAmountRial,
        savedCards: host.state.savedBankCards,
        onSubmit: (amount, bank) async {
          amountRial = amount;
          return _beginTopUp(account, amount, bank);
        },
      );

      // The sheet closed. If the student got as far as the gateway, the
      // payment is settled when the gateway returns — which the gateway
      // screen reports back.
      if (amountRial == 0 || !host.mounted) {
        pendingAction = null;
        return;
      }
    } finally {
      isTopUpFlowOpen = false;
      if (host.mounted) {
        unawaited(host.flushPendingPortalMessages());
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
    final outcome = await host.services.topUp.begin(
      accountId: account.id,
      amountRial: amountRial,
      bank: bank,
    );

    if (!host.mounted) return outcome.message;

    if (!outcome.succeeded) {
      pendingAction = null;
      return outcome.message ?? 'افزایش اعتبار انجام نشد.';
    }

    final gateway = outcome.gateway!;
    final cookies = outcome.cookies.isNotEmpty
        ? outcome.cookies
        : await host.services.sessions.cookiesFor(account.id);

    bool settled = false;
    Future<void> settle() async {
      if (settled) return;
      settled = true;
      await _settleTopUp(account, amountRial);
    }

    final pushCtx = host.mountedContext;
    if (pushCtx == null || !pushCtx.mounted) return null;

    // Scope bridge callbacks to this gateway instance so a delayed dispose()
    // running at the end of a pop transition cannot clear a newer payment
    // session's SMS User Consent listeners or stop its receiver.
    final sessionToken = ++_gatewaySessionToken;
    final bridge = host.services.bridge;

    await Navigator.of(pushCtx).push(
      MaterialPageRoute<void>(
        builder: (_) => TopUpGatewayScreen(
          gateway: gateway,
          cookies: cookies,
          portalHost: Uri.parse(portalBaseUrl).host,
          savedCards: host.state.savedBankCards,
          onSaveCard: host.state.saveBankCard,
          onDeleteCard: host.state.deleteBankCard,
          onAuthenticateBiometric: bridge.authenticateBiometric,
          onStartSmsUserConsent: () => _gatewaySessionToken == sessionToken
              ? bridge.startSmsUserConsent()
              : Future<bool>.value(false),
          onRestartSmsUserConsent: () => _gatewaySessionToken == sessionToken
              ? bridge.startSmsUserConsent(force: true)
              : Future<bool>.value(false),
          onListenOtpSms: (handler) {
            if (_gatewaySessionToken == sessionToken) {
              bridge.onOtpSmsReceived(handler);
            }
          },
          onListenSmsConsentEnded: (handler) {
            if (_gatewaySessionToken == sessionToken) {
              bridge.onSmsConsentEnded(handler);
            }
          },
          onStopSmsUserConsent: () => _gatewaySessionToken == sessionToken
              ? bridge.stopSmsUserConsent()
              : Future<void>.value(),
          onSetWebViewCookies: bridge.setWebViewCookies,
          onProtectWebViewRenderer: bridge.protectWebViewRenderer,
          onCleanupPaymentWebView: () => _gatewaySessionToken == sessionToken
              ? bridge.cleanupPaymentWebView()
              : Future<void>.value(),
          onListenWebViewRendererGone: (handler) {
            if (_gatewaySessionToken == sessionToken) {
              bridge.onWebViewRendererGone(handler);
            }
          },
          diagLog: host.services.diagLog,
          onReturned: settle,
        ),
      ),
    );

    if (host.mounted && !settled) {
      await settle();
    }
    return null;
  }

  /// Reads back what the portal says about the payment.
  Future<void> _settleTopUp(SavedAccount account, int amountRial) async {
    if (isSettlingTopUp) return;
    isSettlingTopUp = true;
    try {
      final report = await host.services.topUp.settle(
        accountId: account.id,
        amountRial: amountRial,
      );

      if (!host.mounted) return;

      if (report.balanceRial != null) {
        host.state.setBalance(account.id, report.balanceRial!);
      }

      final matched = report.matched;

      if (matched != null && matched.status.isPaid) {
        // Optimistic / Real-time balance update if report didn't contain new balance
        if (report.balanceRial == null) {
          final current = host.state.balanceFor(account.id);
          if (current != null) {
            host.state.setBalance(
              account.id,
              current + amountRial,
              fromPortal: false,
            );
          }
        }

        final action = pendingAction;
        pendingAction = null;

        if (action != null &&
            action.accountId == account.id &&
            !action.isExpired(DateTime.now())) {
          await _executePendingAction(account, action);
          return;
        }

        // Always trigger live reconciliation from portal when there's no pending action
        unawaited(host.fetchAccountBalance(account.id));

        final msgCtx = host.mountedContext;
        if (msgCtx != null && msgCtx.mounted) {
          ScaffoldMessenger.of(msgCtx)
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
        pendingAction = null;
        host.showBookingProblem(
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
      isSettlingTopUp = false;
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
        await host.state.saveHuntConfig(armed);
        unawaited(host.armHunt(account.id, armed));

        final msgCtx = host.mountedContext;
        if (msgCtx != null && msgCtx.mounted) {
          ScaffoldMessenger.of(msgCtx)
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
        host.setBusyKey('batch');
        try {
          final outcome = await host.services.reservations.batchReserve(
            accountId: account.id,
            offerings: offerings,
            knownBalanceRial: host.freshBalanceRial(account.id),
          );

          final bookedCount =
              outcome.succeeded.length + outcome.substituted.length;
          if (bookedCount > 0) {
            final totalSpent = [
              ...outcome.succeeded,
              ...outcome.substituted.map((s) => s.saved),
            ].fold<int>(0, (sum, r) => sum + r.option.priceRial);
            final current = host.state.balanceFor(account.id);
            if (current != null) {
              final next = current - totalSpent;
              host.state.setBalance(
                account.id,
                next > 0 ? next : 0,
                fromPortal: false,
              );
            }
          }

          await host.services.mealStore.persist();
          host.state.mealsChanged();
          unawaited(
            host.refreshTable(
              quiet: true,
              targetAccount: account.id,
              refreshMenus: false,
            ),
          );

          final msgCtx = host.mountedContext;
          if (msgCtx == null || !msgCtx.mounted) return;

          if (bookedCount > 0 && outcome.failed.isEmpty) {
            final subMsg = outcome.substituted.isNotEmpty
                ? ' (${toPersianDigits(outcome.substituted.length)} وعده با غذای جایگزین سلف)'
                : '';
            final message = offerings.length == 1
                ? (outcome.substituted.isNotEmpty
                      ? 'پرداخت با موفقیت انجام شد؛ اما سامانه غذا یا سلف را به «${outcome.substituted.first.saved.option.name}» تغییر داد.'
                      : 'پرداخت با موفقیت انجام شد و غذای «${offerings.first.option.name}» به طور خودکار رزرو گردید.')
                : 'پرداخت با موفقیت انجام شد و ${toPersianDigits(bookedCount)} وعده به طور خودکار رزرو شدند$subMsg.';
            ScaffoldMessenger.of(msgCtx)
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
            ScaffoldMessenger.of(msgCtx)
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
            ScaffoldMessenger.of(msgCtx)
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
          if (host.mounted) {
            host.setBusyKey(null);
          }
        }

      case PendingModifyMealAction(:final offering):
        final existingMeal = host.state.mealStore.find(
          account.id,
          offering.date,
          offering.slot,
        );
        int existingPrice = existingMeal?.priceRial ?? 0;
        if (existingPrice == 0) {
          final menu = host.findMenuFor(
            account.id,
            offering.date,
            offering.slot,
          );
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
          host.setBusyKey(
            '${offering.date.year}-${offering.date.month}-${offering.date.day}|${offering.slot.name}',
          );

          outcome = await host.services.reservations.modifyReservation(
            accountId: account.id,
            offering: offering,
          );
        } finally {
          host.setBusyKey(null);
        }

        if ((outcome.succeeded || outcome.wasSubstituted) && priceDiff > 0) {
          final effectivePrice =
              outcome.reservation?.option.priceRial ??
              outcome.substitution?.saved.option.priceRial ??
              offering.option.priceRial;
          final diff = effectivePrice - existingPrice;
          if (diff > 0) {
            final current = host.state.balanceFor(account.id);
            if (current != null) {
              final next = current - diff;
              host.state.setBalance(
                account.id,
                next > 0 ? next : 0,
                fromPortal: false,
              );
            }
          }
        }

        await host.services.mealStore.persist();
        host.state.mealsChanged();
        unawaited(host.fetchAccountBalance(account.id));
        unawaited(host.refreshTable(quiet: true, targetAccount: account.id));

        final msgCtx = host.mountedContext;
        if (msgCtx == null || !msgCtx.mounted) return;

        if (outcome.succeeded || outcome.wasSubstituted) {
          final message = outcome.wasSubstituted
              ? 'پرداخت با موفقیت انجام شد؛ اما سامانه غذا یا سلف را به «${outcome.substitution!.saved.option.name}» در «${outcome.substitution!.saved.hall.name}» تغییر داد.'
              : 'پرداخت با موفقیت انجام شد و تغییر غذا به «${offering.option.name}» به طور خودکار ثبت گردید.';
          ScaffoldMessenger.of(msgCtx)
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
          ScaffoldMessenger.of(msgCtx)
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
        context: host.context,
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
                pendingAction = null;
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
}
