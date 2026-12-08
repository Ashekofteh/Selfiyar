/// Coordinates interactive reservation, modification, cancellation, basket
/// sale, batch booking, and forgot-receipt user flows for `HomeShell`.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/auth/account.dart';
import '../../../core/auth/session_manager.dart'
    show
        LoginRejectedException,
        PortalUnreachableException,
        SessionUnavailableException;
import '../../../core/meal/meal_invariant.dart' show MealSource;
import '../../../core/meal/models.dart';
import '../../../core/portal/portal.dart';
import '../../../core/shared/persian.dart';
import '../../../core/shared/time.dart';
import '../../../platform/reservation_service.dart'
    show BatchReservationOutcome, ReservationFailure;
import '../../features/reservations/batch_booking_loading_dialog.dart';
import '../../features/reservations/booking_sheet.dart';
import '../../features/reservations/meal_detail_sheet.dart';
import '../../features/reservations/receipt_loading_dialog.dart';
import '../../features/reservations/reservation_table_model.dart';
import 'shell_host.dart';

/// Handles all per-meal and batch reservation actions triggered from the UI.
class ReservationActionsCoordinator {
  ReservationActionsCoordinator(this.host);

  final HomeShellHost host;

  /// The `(date, slot)` or `'batch'` key an action is currently in flight for.
  String? busyKey;

  /// Fetches dish options for [meals] in [hallId] from the portal and persists
  /// them into `menuStore` for [accountId].
  Future<Map<MealRef, List<MenuOption>>> loadHallOptions(
    AccountId accountId,
    List<MealRef> meals,
    HallId hallId,
  ) async {
    if (meals.isEmpty) return const {};
    if (host.services.connectivity.isOffline) {
      final online = await host.services.connectivity.checkConnection();
      if (!online) {
        throw const PortalUnreachableException(
          'برای دریافت لیست غذای این سلف اتصال به اینترنت الزامی است.',
        );
      }
    }

    final fetched = await host.services.sessions.withSession(
      accountId,
      (session) => host.services.client.fetchHallOptions(
        session,
        meals: meals,
        hallId: hallId,
      ),
    );

    if (fetched.isNotEmpty) {
      final updatedMenus = <MealMenu>[];
      for (final entry in fetched.entries) {
        final existing = host.findMenuFor(
          accountId,
          entry.key.date,
          entry.key.slot,
        );
        if (existing == null) continue;
        updatedMenus.add(
          MealMenu(
            date: existing.date,
            slot: existing.slot,
            halls: existing.halls,
            dishes: existing.dishes,
            reservable: existing.reservable,
            optionsByHall: {...existing.optionsByHall, hallId: entry.value},
          ),
        );
      }
      if (updatedMenus.isNotEmpty) {
        host.services.menuStore.store.upsert(updatedMenus, accountId: accountId);
        await host.services.menuStore.persist();
        host.state.menusChanged();
      }
    }

    return fetched;
  }

  /// Opens the booking sheet for a `(date, slot)` the student tapped.
  Future<void> bookMeal(DateTime date, MealSlot slot) async {
    final accountId =
        host.state.selectedReservationsAccountId ??
        (host.state.accounts.isEmpty ? null : host.state.accounts.first.id);
    if (accountId == null) return;

    var menu = host.findMenuFor(accountId, date, slot);
    if (menu == null && host.mounted) {
      await host.refreshTable(quiet: true, targetAccount: accountId);
      menu = host.findMenuFor(accountId, date, slot);
    }
    if (menu == null) return;
    final currentMenu = menu;

    final currentBalance = host.state.balanceFor(accountId);
    final account = host.state.accountFor(accountId);
    final ctx = host.mountedContext;
    if (ctx == null || !ctx.mounted) return;

    await BookingSheet.show(
      ctx,
      menu: currentMenu,
      accountName: account?.resolvedName,
      currentBalanceRial: currentBalance,
      onLoadHallOptions: (hallId) async {
        final ref = MealRef(date: currentMenu.date, slot: currentMenu.slot);
        final fetched = await loadHallOptions(accountId, [ref], hallId);
        return fetched[ref];
      },
      onTopUp: (deficit, offering) {
        if (offering != null) {
          host.pendingAction = PendingReserveOfferingsAction(
            accountId: accountId,
            createdAt: DateTime.now(),
            offerings: [offering],
          );
        }
        unawaited(host.startTopUpFor(accountId, suggestedAmountRial: deficit));
      },
      onBook: (offering) => book(accountId, offering),
    );
  }

  /// Books an offering, and reports the outcome.
  Future<String?> book(AccountId accountId, MealOffering offering) async {
    if (host.services.connectivity.isOffline) {
      final online = await host.services.connectivity.checkConnection();
      if (!online) {
        showBookingProblem('برای رزرو غذا اتصال به اینترنت الزامی است.');
        return 'اتصال به اینترنت برقرار نیست.';
      }
    }

    host.setBusyKey(
      '${offering.date.year}-${offering.date.month}-'
      '${offering.date.day}|${offering.slot.name}',
    );

    // The sheet already showed a balance read from the portal. If it is still
    // fresh, the service can check the price against it instead of fetching
    // the same `Reservation.aspx` page a second time before the write.
    final balanceRial = host.freshBalanceRial(accountId);

    final outcome = await host.services.reservations.reserve(
      accountId: accountId,
      offering: offering,
      knownBalanceRial: balanceRial,
    );

    if (!host.mounted) return outcome.message;

    host.setBusyKey(null);

    // The portal is the authority for what is held, so the mirror is read
    // back rather than patched locally. A booking that the portal accepted
    // but the mirror missed would show the student an empty reservations
    // screen, and a booking that failed would show a meal they do not have.
    await host.services.mealStore.persist();
    host.state.mealsChanged();
    final wasSubstituted = outcome.wasSubstituted;
    if (outcome.succeeded || wasSubstituted) {
      final current = host.state.balanceFor(accountId);
      if (current != null) {
        final price =
            outcome.reservation?.option.priceRial ??
            outcome.substitution?.saved.option.priceRial ??
            offering.option.priceRial;
        final next = current - price;
        host.state.setBalance(
          accountId,
          next > 0 ? next : 0,
          fromPortal: false,
        );
      }
      unawaited(
        host.refreshTable(
          quiet: true,
          targetAccount: accountId,
          refreshMenus: false,
        ),
      );
    }

    final ctx = host.mountedContext;
    if (ctx == null || !ctx.mounted) return outcome.message;

    if (wasSubstituted) {
      final saved = outcome.substitution!.saved;
      ScaffoldMessenger.of(ctx).showSnackBar(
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
        context: ctx,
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

      if (goToTopUp == true && host.mounted) {
        host.pendingAction = PendingReserveOfferingsAction(
          accountId: accountId,
          createdAt: DateTime.now(),
          offerings: [offering],
        );
        await host.startTopUpFor(accountId, suggestedAmountRial: deficit);
        return null;
      }
      return outcome.message;
    }

    if (!outcome.succeeded) {
      showBookingProblem(outcome.message ?? 'رزرو انجام نشد.');
    }

    return outcome.message;
  }

  /// Opens the details and edit bottom sheet for an existing meal row.
  Future<void> showMealDetails(MealRow row) async {
    final accountId =
        host.state.selectedReservationsAccountId ??
        (host.state.accounts.isEmpty ? null : host.state.accounts.first.id);
    if (accountId == null) return;

    final menu = host.findMenuFor(accountId, row.date, row.slot);

    final currentBalance = host.state.balanceFor(accountId);
    final account = host.state.accountFor(accountId);
    if (!host.mounted) return;

    await MealDetailSheet.show(
      host.context,
      row: row,
      menu: menu,
      accountName: account?.resolvedName,
      currentBalanceRial: currentBalance,
      onLoadHallOptions: menu == null
          ? null
          : (hallId) async {
              final ref = MealRef(date: menu.date, slot: menu.slot);
              final fetched = await loadHallOptions(accountId, [ref], hallId);
              return fetched[ref];
            },
      onModify: (offering) => modifyMeal(accountId, offering),
      onTopUp: (deficit, offering) {
        if (offering != null) {
          host.pendingAction = PendingModifyMealAction(
            accountId: accountId,
            createdAt: DateTime.now(),
            offering: offering,
          );
        }
        unawaited(host.startTopUpFor(accountId, suggestedAmountRial: deficit));
      },
      onCancel: () => cancelMeal(row.date, row.slot),
      onSell: () => sellMeal(
        row.date,
        row.slot,
        targetAccount: accountId,
        reserveType: row.reserveType,
      ),
      onRemoveFromSell: () => removeFromSell(
        row.date,
        row.slot,
        targetAccount: accountId,
        reserveType: row.reserveType,
      ),
      onForgotReceipt: () => handleForgotReceipt(
        row.date,
        row.slot,
        row.dishName,
        row.reserveType,
      ),
    );
  }

  /// Modifies an existing reservation with the new dish or hall offering.
  Future<String?> modifyMeal(
    AccountId accountId,
    MealOffering offering,
  ) async {
    host.setBusyKey(
      '${offering.date.year}-${offering.date.month}-'
      '${offering.date.day}|${offering.slot.name}',
    );

    final outcome = await host.services.reservations.modifyReservation(
      accountId: accountId,
      offering: offering,
    );

    if (!host.mounted) return outcome.message;

    host.setBusyKey(null);

    await host.services.mealStore.persist();
    host.state.mealsChanged();
    final ctx = host.mountedContext;
    if (ctx == null || !ctx.mounted) return outcome.message;

    if (outcome.succeeded || outcome.wasSubstituted) {
      unawaited(host.fetchAccountBalance(accountId));
      unawaited(host.refreshTable(quiet: true, targetAccount: accountId));
      if (outcome.wasSubstituted) {
        final saved = outcome.substitution!.saved;
        ScaffoldMessenger.of(ctx)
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
        ScaffoldMessenger.of(ctx)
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
      final existingMeal = host.state.mealStore.find(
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
        context: ctx,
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

      if (goToTopUp == true && host.mounted) {
        host.pendingAction = PendingModifyMealAction(
          accountId: accountId,
          createdAt: DateTime.now(),
          offering: offering,
        );
        await host.startTopUpFor(accountId, suggestedAmountRial: deficit);
        return null;
      }
      return outcome.message;
    }

    final message = outcome.message ?? 'تغییر رزرو انجام نشد.';
    showBookingProblem(message);
    return message;
  }

  /// Cancels a held meal.
  Future<void> cancelMeal(DateTime date, MealSlot slot) async {
    final accounts = host.state.accounts;
    if (accounts.isEmpty) return;

    final accountId =
        host.state.selectedReservationsAccountId ?? accounts.first.id;

    if (host.services.connectivity.isOffline) {
      final online = await host.services.connectivity.checkConnection();
      if (!online) {
        showBookingProblem('برای لغو رزرو اتصال به اینترنت الزامی است.');
        return;
      }
    }

    final held = host.state.mealStore.find(accountId, date, slot);
    int? refundPrice = held?.priceRial;
    if (refundPrice == null) {
      final menu = host.findMenuFor(accountId, date, slot);
      if (menu != null && menu.dishes.isNotEmpty) {
        refundPrice = menu.dishes.first.priceRial;
      }
    }

    host.setBusyKey('${date.year}-${date.month}-${date.day}|${slot.name}');

    final outcome = await host.services.reservations.cancel(
      accountId: accountId,
      date: date,
      slot: slot,
    );

    if (!host.mounted) return;

    host.setBusyKey(null);

    await host.services.mealStore.persist();
    host.state.mealsChanged();

    // The three outcomes are told apart, because they call for different
    // things from the student (F63).
    //
    // A **refusal** is the portal's rule, not a fault: the date has locked,
    // so the meal cannot be given back. The meal is still held, and the row
    // says so — nothing was lost, and nothing needs doing.
    switch (outcome) {
      case CancelSucceeded():
        final current = host.state.balanceFor(accountId);
        if (current != null && refundPrice != null) {
          host.state.setBalance(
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
          host.refreshTable(
            quiet: true,
            targetAccount: accountId,
            refreshMenus: false,
          ),
        );
        showBookingProblem('رزرو لغو شد.');
      case CancelRefused(reason: final reason):
        showBookingProblem(reason);
      case CancelAmbiguous():
        showBookingProblem(
          'لغو انجام شد ولی تایید نشد. به‌روزرسانی بزنید تا وضعیت رزرو '
          'مشخص شود.',
        );
    }
  }

  /// Lists a held weekly meal for sale in the Food Basket.
  Future<void> sellMeal(
    DateTime date,
    MealSlot slot, {
    AccountId? targetAccount,
    ReserveType reserveType = ReserveType.weekly,
  }) async {
    final accounts = host.state.accounts;
    if (accounts.isEmpty) return;

    final accountId =
        targetAccount ??
        host.state.selectedReservationsAccountId ??
        accounts.first.id;

    if (isMealDistributionPassed(date, slot, clock: host.services.clock)) {
      ScaffoldMessenger.of(host.context).showSnackBar(
        const SnackBar(
          content: Text(
            'مهلت توزیع و فروش این وعده در سبد غذایی به پایان رسیده است.',
          ),
        ),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: host.context,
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

    if (confirmed != true || !host.mounted) return;

    host.setBusyKey('${date.year}-${date.month}-${date.day}|${slot.name}');

    final held = host.state.mealStore.find(accountId, date, slot);
    if (held?.source == MealSource.basketPurchase ||
        reserveType == ReserveType.foodBasket) {
      host.setBusyKey(null);
      showBookingProblem(
        'غذای خریداری‌شده از سبد غذایی، امکان فروش مجدد در سبد را ندارد.',
      );
      return;
    }

    final outcome = await host.services.reservations.listForSale(
      accountId: accountId,
      date: date,
      slot: slot,
      reserveType: reserveType,
    );

    if (!host.mounted) return;

    host.setBusyKey(null);

    switch (outcome) {
      case SaleListingSucceeded(message: final message):
        final updatedHeld = host.state.mealStore.find(accountId, date, slot);
        host.state.markListedInBasket(
          accountId,
          date,
          slot,
          dishName: updatedHeld?.dishName,
          priceRial: updatedHeld?.priceRial,
        );
        showBookingProblem(
          message ?? 'غذا با موفقیت در سبد غذایی برای فروش قرار گرفت.',
        );
      case SaleListingRefused(reason: final reason):
        showBookingProblem(reason);
      case SaleListingAmbiguous():
        showBookingProblem(
          'ثبت در سبد انجام شد ولی تایید نشد. وضعیت را در سایت بررسی کنید.',
        );
    }
  }

  /// Removes a listed meal from the Food Basket sale list.
  Future<void> removeFromSell(
    DateTime date,
    MealSlot slot, {
    AccountId? targetAccount,
    ReserveType reserveType = ReserveType.weekly,
  }) async {
    final accounts = host.state.accounts;
    if (accounts.isEmpty) return;

    final accountId =
        targetAccount ??
        host.state.selectedReservationsAccountId ??
        accounts.first.id;

    final confirmed = await showDialog<bool>(
      context: host.context,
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

    if (confirmed != true || !host.mounted) return;

    host.setBusyKey('${date.year}-${date.month}-${date.day}|${slot.name}');

    // The basket page is the authority on whether the meal is still held and
    // still listed. `removeFromSale` reads that page itself (the reload post),
    // so a separate full-account read before the call would spend four
    // requests to learn what the first post reports anyway.
    final held = host.state.mealStore.find(accountId, date, slot);

    if (held?.source == MealSource.basketPurchase ||
        reserveType == ReserveType.foodBasket) {
      host.setBusyKey(null);
      showBookingProblem(
        'غذای خریداری‌شده از سبد در بخش فروش سبد وجود ندارد.',
      );
      return;
    }

    final outcome = await host.services.reservations.removeFromSale(
      accountId: accountId,
      date: date,
      slot: slot,
      reserveType: reserveType,
    );

    if (!host.mounted) return;

    host.setBusyKey(null);

    switch (outcome) {
      case SaleListingSucceeded(message: final message):
        // The meal is still held and no longer listed: neither the balance nor
        // the reservation mirror changed, so there is nothing to re-read.
        host.state.unmarkListedInBasket(accountId, date, slot);
        showBookingProblem(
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
          host.state.unmarkListedInBasket(accountId, date, slot);
          final soldCtx = host.mountedContext;
          if (soldCtx != null && soldCtx.mounted) {
            await showDialog<void>(
              context: soldCtx,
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
          }
          unawaited(
            host.refreshTable(
              quiet: true,
              targetAccount: accountId,
              refreshMenus: false,
            ),
          );
        } else {
          showBookingProblem(reason);
        }
      case SaleListingAmbiguous():
        host.state.unmarkListedInBasket(accountId, date, slot);
        showBookingProblem(
          'عملیات حذف در سامانه انجام شد. لطفاً وضعیت را مجدداً بررسی فرمایید.',
        );
        unawaited(
          host.refreshTable(
            quiet: true,
            targetAccount: accountId,
            refreshMenus: false,
          ),
        );
    }
  }

  /// Books multiple offerings in sequence or batch.
  Future<bool> batchBook(AccountId accountId, List<MealRow> rows) async {
    final offerings = <MealOffering>[];
    for (final row in rows) {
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
              reservable: true,
            ),
          );
        }
      }
    }
    if (offerings.isEmpty) return false;
    return batchBookOfferings(accountId, offerings);
  }

  /// Books multiple offerings with specific student choices of dish and dining hall atomically.
  Future<bool> batchBookOfferings(
    AccountId accountId,
    List<MealOffering> offerings,
  ) async {
    if (offerings.isEmpty) return false;
    host.setBusyKey('batch');

    final rootNav = Navigator.of(host.context, rootNavigator: true);
    var isDialogOpen = true;
    unawaited(
      showDialog<void>(
        context: host.context,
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
      outcome = await host.services.reservations.batchReserve(
        accountId: accountId,
        offerings: offerings,
        knownBalanceRial: host.freshBalanceRial(accountId),
      );
    } finally {
      if (isDialogOpen && rootNav.mounted) {
        rootNav.pop();
      }
      if (host.mounted) {
        host.setBusyKey(null);
      }
    }

    if (outcome.succeeded.isNotEmpty || outcome.substituted.isNotEmpty) {
      final totalSpent = [
        ...outcome.succeeded,
        ...outcome.substituted.map((s) => s.saved),
      ].fold<int>(0, (sum, r) => sum + r.option.priceRial);
      final current = host.state.balanceFor(accountId);
      if (current != null) {
        final int next = current - totalSpent;
        host.state.setBalance(
          accountId,
          next > 0 ? next : 0,
          fromPortal: false,
        );
      }
      host.state.mealsChanged();
    }

    // A refusal decided from the caller's fresh balance never touched the
    // portal, so there is nothing to re-read: a quiet sync here would spend
    // four requests to learn what is already known. Every other outcome may
    // have changed server state (or revealed a newer balance), so it syncs.
    if (!outcome.refusedBeforeRequest) {
      unawaited(
        host.refreshTable(
          quiet: true,
          targetAccount: accountId,
          refreshMenus: false,
        ),
      );
    }

    final ctx = host.mountedContext;
    if (ctx == null || !ctx.mounted) return outcome.succeeded.isNotEmpty;

    if (outcome.failure == ReservationFailure.insufficientFunds) {
      final deficit =
          outcome.deficitRial ??
          offerings.fold<int>(0, (sum, o) => sum + o.option.priceRial);
      final goToTopUp = await showDialog<bool>(
        context: ctx,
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

      if (goToTopUp == true && host.mounted) {
        host.pendingAction = PendingReserveOfferingsAction(
          accountId: accountId,
          createdAt: DateTime.now(),
          offerings: offerings,
        );
        await host.startTopUpFor(accountId, suggestedAmountRial: deficit);
      }
      return false;
    }

    if (outcome.failed.isEmpty) {
      if (outcome.substituted.isNotEmpty) {
        ScaffoldMessenger.of(ctx).showSnackBar(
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
        ScaffoldMessenger.of(ctx).showSnackBar(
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
      ScaffoldMessenger.of(ctx).showSnackBar(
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

  String _mealSlotName(MealSlot slot) => switch (slot) {
    MealSlot.breakfast => 'صبحانه',
    MealSlot.lunch => 'ناهار',
    MealSlot.dinner => 'شام',
  };

  /// Issues or retrieves the cached forgot-card receipt code for a meal.
  Future<void> handleForgotReceipt(
    DateTime date,
    MealSlot slot,
    String? dishName, [
    ReserveType reserveType = ReserveType.weekly,
    AccountId? targetAccount,
  ]) async {
    final accountId =
        targetAccount ??
        host.state.selectedReservationsAccountId ??
        (host.state.accounts.isEmpty ? null : host.state.accounts.first.id);
    if (accountId == null) return;

    final account = host.state.accounts.firstWhere((a) => a.id == accountId);

    // If the meal is currently listed for sale in the basket, receipt cannot be issued or viewed.
    if (host.state.isListedInBasket(accountId, date, slot)) {
      ScaffoldMessenger.of(host.context).showSnackBar(
        const SnackBar(
          content: Text(
            'این وعده در سبد فروش قرار دارد و دریافت فیش برای آن امکان‌پذیر نیست.',
          ),
        ),
      );
      return;
    }

    // 1. If already issued and cached, display immediately with zero server calls.
    final cachedCode = host.state.receiptCodeFor(accountId, date, slot);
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
    if (isMealDistributionPassed(date, slot, clock: host.services.clock)) {
      ScaffoldMessenger.of(host.context).showSnackBar(
        const SnackBar(
          content: Text(
            'مهلت توزیع و دریافت فیش فراموشی برای این وعده به پایان رسیده است.',
          ),
        ),
      );
      return;
    }

    final today = host.services.clock.portalTodayUtc;
    final distDate = mealDistributionDate(date, slot);
    final isDistributionDay =
        distDate.year == today.year &&
        distDate.month == today.month &&
        distDate.day == today.day;

    final confirm = await showDialog<bool>(
      context: host.context,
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

    final receiptCtx = host.mountedContext;
    if (confirm != true || receiptCtx == null || !receiptCtx.mounted) return;

    host.setBusyKey('${date.year}-${date.month}-${date.day}|${slot.name}');

    final rootNav = Navigator.of(receiptCtx, rootNavigator: true);
    var isDialogOpen = true;
    unawaited(
      showDialog<void>(
        context: receiptCtx,
        barrierDismissible: false,
        useRootNavigator: true,
        builder: (dialogCtx) => const ForgotReceiptLoadingDialog(),
      ).then((_) {
        isDialogOpen = false;
      }),
    );

    ForgotReceiptOutcome? outcome;
    try {
      outcome = await host.services.sessions.withSession(
        accountId,
        (session) => host.services.client.requestForgotReceipt(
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
      if (host.mounted) {
        host.setBusyKey(null);
      }
    }

    if (!host.mounted || outcome == null) return;

    if (outcome is ForgotReceiptSucceeded) {
      host.state.recordReceipt(accountId, date, slot, outcome.code);
      if (!host.mounted) return;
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
      showBookingProblem(outcome.reason);
    } else if (outcome is ForgotReceiptAmbiguous) {
      showBookingProblem(outcome.diagnostic);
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
      context: host.context,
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
                        ? Theme.of(
                            ctx,
                          ).colorScheme.errorContainer.withValues(alpha: 0.5)
                        : Theme.of(
                            ctx,
                          ).colorScheme.tertiaryContainer.withValues(alpha: 0.5),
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
                          style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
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
        await host.services.bridge.sendSms(text: text);
      } else {
        await host.services.bridge.shareText(
          text: text,
          title: 'کد فیش فراموشی سلف',
        );
      }
      final ctx = host.mountedContext;
      if (ctx != null && ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          const SnackBar(content: Text('صفحه ارسال باز شد')),
        );
      }
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
      final ctx = host.mountedContext;
      if (ctx != null && ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          const SnackBar(
            content: Text(
              'متن پیام برای ارسال در حافظه موقت (کلیپ‌بورد) کپی شد',
            ),
          ),
        );
      }
    }
  }

  /// Says why a booking could not be started, on the screen the student is on.
  void showBookingProblem(String message) {
    if (!host.mounted) return;
    ScaffoldMessenger.of(host.context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}
