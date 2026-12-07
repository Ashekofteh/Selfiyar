/// Reserving and cancelling a weekly meal.
///
/// ## Why this is a service and not a screen
///
/// A reservation is a **write** to the portal, and it is not undoable by
/// simply forgetting it: once the cutoff passes, the meal is committed and
/// cannot be given back. So the decision to book lives in the platform layer,
/// where it can be checked against the one-meal rule and the account's
/// balance **before** the request goes out, and where the outcome is
/// established by reading the portal back rather than by trusting the
/// response.
///
/// The write path itself is proven — a live book-and-cancel cycle (F14) and a
/// live basket purchase (F16) — so what was missing was not the ability to
/// reserve but any way for the user to ask for it.
library;

import '../core/meal/local_meal_store.dart';
import '../core/meal/meal_invariant.dart';
import '../core/meal/models.dart';
import '../core/portal/portal.dart';
import '../core/auth/session_manager.dart';

/// Why a reservation could not be made.
enum ReservationFailure {
  /// The account already holds a meal for that date and slot.
  ///
  /// The one-meal rule. The portal does **not** enforce it (F22), so the app
  /// must — and a second meal for a slot the student already has is money
  /// spent on food that cannot be collected.
  slotAlreadyHeld,

  /// The date's cutoff has passed, so the portal will refuse the booking.
  locked,

  /// The balance cannot cover the meal's price.
  insufficientFunds,

  /// The account has no usable session.
  noSession,

  /// The portal does not serve the requested dish in the requested hall.
  ///
  /// The dish ids belong to one hall, so a (hall, dish) pair read from another
  /// hall's `drpFood` is not valid. The adapter refuses before any write.
  notOffered,
}

/// The outcome of a reservation attempt.
class ReservationOutcome {
  const ReservationOutcome.reserved(this.reservation)
    : failure = null,
      message = null,
      deficitRial = null,
      substitution = null;

  /// The write landed, but the portal saved a different hall or dish.
  const ReservationOutcome.substituted(this.substitution)
    : reservation = null,
      failure = null,
      deficitRial = null,
      message = 'رزرو ثبت شد، ولی سامانه غذا یا سلف را تغییر داد.';

  const ReservationOutcome.failed(
    this.failure,
    this.message, {
    this.deficitRial,
  }) : reservation = null,
       substitution = null;

  /// The reservation the account now holds, when it succeeded **as asked**.
  final Reservation? reservation;

  /// When the portal saved something else, what was asked for and what landed.
  ///
  /// A substituted write is a real booking — the meal in
  /// [ReservationSubstitution.saved] is held and the money moved — but it is
  /// not a clean success, and the UI must say what was actually saved (C4).
  final ReservationSubstitution? substitution;

  /// Why it failed, when it did.
  final ReservationFailure? failure;

  /// The message to show the user.
  final String? message;

  /// When [failure] is [ReservationFailure.insufficientFunds], the missing
  /// amount in Rial.
  final int? deficitRial;

  /// Whether the requested meal was booked exactly as asked.
  bool get succeeded => reservation != null;

  /// Whether the portal saved a different hall or dish.
  bool get wasSubstituted => substitution != null;

  @override
  String toString() => succeeded
      ? 'ReservationOutcome.reserved(${reservation!.id})'
      : wasSubstituted
      ? 'ReservationOutcome.substituted(${substitution!})'
      : 'ReservationOutcome.failed(${failure?.name})';
}

/// The outcome of a batch reservation attempt.
class BatchReservationOutcome {
  const BatchReservationOutcome({
    this.succeeded = const [],
    this.substituted = const [],
    this.failed = const [],
    this.failure,
    this.message,
    this.deficitRial,
    this.refusedBeforeRequest = false,
  });

  /// The reservations the account now holds **exactly as requested**.
  final List<Reservation> succeeded;

  /// Writes that landed with a different hall or dish than requested.
  ///
  /// These are real bookings, and the mirror stores what the portal actually
  /// saved, but they are not clean successes: the UI must report them (C4).
  final List<ReservationSubstitution> substituted;

  /// The offerings that could not be reserved.
  final List<MealOffering> failed;

  /// Why it failed, when it did.
  final ReservationFailure? failure;

  /// The message to show the user.
  final String? message;

  /// When [failure] is [ReservationFailure.insufficientFunds], the missing
  /// amount in Rial across all requested meals.
  final int? deficitRial;

  /// Whether the refusal was decided from a balance the caller supplied,
  /// **before** any portal request. When true, nothing on the portal changed
  /// and the caller does not need to re-read it.
  final bool refusedBeforeRequest;

  bool get isFullSuccess =>
      failed.isEmpty && failure == null && substituted.isEmpty;

  @override
  String toString() =>
      'BatchReservationOutcome(succeeded: ${succeeded.length}, failed: ${failed.length}, failure: ${failure?.name})';
}

/// Books and cancels weekly meals.
class ReservationService {
  ReservationService({
    required this.client,
    required this.sessions,
    required this.mealStore,
    this.persist,
  });

  final PortalClient client;
  final SessionManager sessions;

  /// The mirror of held meals, which the one-meal rule is checked against.
  final LocalMealStore mealStore;

  /// Persists the mirror after a change.
  final Future<void> Function()? persist;

  /// Books [offering] for [accountId].
  ///
  /// ## The order of the checks
  ///
  /// The one-meal rule is checked **first**, against the local mirror,
  /// because it is free and it is the rule the portal does not enforce. A
  /// booking that would give the student two lunches for one day is refused
  /// before a single request is made.
  ///
  /// The balance is checked next, for the same reason: a booking the account
  /// cannot pay for is refused before the request, not after the money has
  /// moved.
  ///
  /// The cutoff is the portal's own: a locked row is refused **silently** by
  /// the server (F: session 12), so the client checks it first rather than
  /// discovering it from an absent reservation.
  ///
  /// [knownBalanceRial] is a balance the caller has just read from the
  /// portal. When it is given, the balance read is skipped — the write path
  /// reads the same page anyway — but the price check still runs. Omit it
  /// when the figure is not fresh; the service then reads the balance itself.
  Future<ReservationOutcome> reserve({
    required AccountId accountId,
    required MealOffering offering,
    int? knownBalanceRial,
  }) async {
    // The one-meal rule, checked against the mirror.
    final ledger = mealStore.toLedger();
    final admission = ledger.check(
      accountId: accountId,
      date: offering.date,
      slot: offering.slot,
      source: MealSource.weeklyReservation,
    );
    if (!admission.isAllowed) {
      return const ReservationOutcome.failed(
        ReservationFailure.slotAlreadyHeld,
        'برای این تاریخ و وعده، غذای دیگری در حساب شما ثبت شده است.',
      );
    }

    // The cutoff. The portal renders a locked row `disabled` and ignores the
    // post entirely, so this is checked before the request rather than
    // discovered from its absence afterwards.
    if (!offering.reservable) {
      return const ReservationOutcome.failed(
        ReservationFailure.locked,
        'مهلت رزرو این تاریخ به پایان رسیده است.',
      );
    }

    // The balance. A booking the account cannot pay for must not be sent.
    //
    // When the caller already holds a fresh balance — the reservations header
    // is drawn from one — the read is skipped. Only a portal reading can be
    // fresh (a local adjustment clears the timestamp), and the adapter checks
    // the write page's own `lblCredit` before posting, so a changed balance
    // cannot turn a refusal into a success.
    int? balanceRial = knownBalanceRial;
    if (balanceRial == null) {
      final balance = await _readBalance(accountId);
      balanceRial = balance?.amountRial;
      if (balanceRial == null) {
        return const ReservationOutcome.failed(
          ReservationFailure.noSession,
          'ورود به سامانه ممکن نشد، پس رزرو انجام نشد.',
        );
      }
    }
    if (balanceRial < offering.option.priceRial) {
      final deficit = offering.option.priceRial - balanceRial;
      return ReservationOutcome.failed(
        ReservationFailure.insufficientFunds,
        'موجودی حساب برای این وعده کافی نیست.',
        deficitRial: deficit,
      );
    }

    // The write.
    try {
      final reservation = await sessions.withSession(
        accountId,
        (session) => client.reserve(session, offering),
      );

      // The mirror follows the portal, not the other way round: the portal is
      // the authority for what is held.
      mealStore.put(
        StoredMeal(
          accountId: accountId,
          date: reservation.date,
          slot: reservation.slot,
          source: MealSource.weeklyReservation,
          capturedAt: DateTime.now().toUtc(),
          optionId: reservation.option.id,
          dishName: reservation.option.name,
          hallName: reservation.hall.name,
          priceRial: reservation.option.priceRial,
        ),
      );
      await persist?.call();

      return ReservationOutcome.reserved(reservation);
    } on ReservationSubstitutedException catch (e) {
      // The meal is real and held; the mirror must follow the portal. But the
      // outcome is a substitution, not a success (C4).
      final saved = e.saved;
      mealStore.put(
        StoredMeal(
          accountId: accountId,
          date: saved.date,
          slot: saved.slot,
          source: MealSource.weeklyReservation,
          capturedAt: DateTime.now().toUtc(),
          optionId: saved.option.id,
          dishName: saved.option.name,
          hallName: saved.hall.name,
          priceRial: saved.option.priceRial,
        ),
      );
      await persist?.call();
      return ReservationOutcome.substituted(e.substitution);
    } on ReservationNotOfferedException catch (e) {
      return ReservationOutcome.failed(
        ReservationFailure.notOffered,
        e.message,
      );
    } on InsufficientBalanceException catch (e) {
      return ReservationOutcome.failed(
        ReservationFailure.insufficientFunds,
        'موجودی حساب برای این وعده کافی نیست.',
        deficitRial: e.deficitRial,
      );
    } on ReservationLockedException {
      return const ReservationOutcome.failed(
        ReservationFailure.locked,
        'مهلت رزرو این تاریخ به پایان رسیده است.',
      );
    } on SessionUnavailableException catch (e) {
      return ReservationOutcome.failed(
        ReservationFailure.noSession,
        e.reason,
      );
    } on LoginRejectedException {
      return const ReservationOutcome.failed(
        ReservationFailure.noSession,
        'نشست منقضی شده است. دوباره تلاش کنید.',
      );
    } catch (error) {
      return ReservationOutcome.failed(
        ReservationFailure.noSession,
        'رزرو انجام نشد: $error',
      );
    }
  }

  /// Books multiple [offerings] in an atomic-first batch for [accountId].
  ///
  /// ## Financial and pre-flight safety
  ///
  /// The total price of all requested offerings is calculated and checked
  /// against the account's balance **before** any reservation attempt is made.
  /// If the balance is insufficient for the full batch, [ReservationFailure.insufficientFunds]
  /// is returned immediately with the total deficit, avoiding partial bookings
  /// and unexpected insufficient funds popups.
  /// [knownBalanceRial] is a balance the caller has just read from the
  /// portal. When it cannot cover the batch, the batch is refused without
  /// touching the portal at all. It is **not** used to approve the batch: the
  /// adapter checks the total against the balance of the reservation page it
  /// has to read anyway, so the approval uses a figure no older than the
  /// write itself.
  Future<BatchReservationOutcome> batchReserve({
    required AccountId accountId,
    required List<MealOffering> offerings,
    int? knownBalanceRial,
  }) async {
    if (offerings.isEmpty) {
      return const BatchReservationOutcome();
    }

    final ledger = mealStore.toLedger();
    final validOfferings = <MealOffering>[];
    final failedOfferings = <MealOffering>[];

    final seenSlots = <String>{};
    for (final offering in offerings) {
      final slotKey =
          '${offering.date.year}-${offering.date.month}-${offering.date.day}|${offering.slot.name}';
      if (seenSlots.contains(slotKey)) {
        failedOfferings.add(offering);
        continue;
      }
      seenSlots.add(slotKey);

      final admission = ledger.check(
        accountId: accountId,
        date: offering.date,
        slot: offering.slot,
        source: MealSource.weeklyReservation,
      );
      if (!admission.isAllowed) {
        failedOfferings.add(offering);
        continue;
      }
      if (!offering.reservable) {
        failedOfferings.add(offering);
        continue;
      }
      validOfferings.add(offering);
    }

    if (validOfferings.isEmpty) {
      return BatchReservationOutcome(
        failed: offerings,
        failure: ReservationFailure.slotAlreadyHeld,
        message: 'هیچ‌یک از وعده‌ها قابل رزرو نیستند.',
      );
    }

    final totalPrice = validOfferings.fold<int>(
      0,
      (sum, o) => sum + o.option.priceRial,
    );

    final balanceRial = knownBalanceRial;
    if (balanceRial != null && balanceRial < totalPrice) {
      return BatchReservationOutcome(
        failed: offerings,
        failure: ReservationFailure.insufficientFunds,
        message: 'موجودی حساب برای رزرو این وعده‌ها کافی نیست.',
        deficitRial: totalPrice - balanceRial,
        refusedBeforeRequest: true,
      );
    }

    try {
      final reservations = await sessions.withSession(
        accountId,
        (session) => client.reserveAll(
          session,
          validOfferings,
          requiredBalanceRial: totalPrice,
        ),
      );

      for (final reservation in reservations) {
        mealStore.put(
          StoredMeal(
            accountId: accountId,
            date: reservation.date,
            slot: reservation.slot,
            source: MealSource.weeklyReservation,
            capturedAt: DateTime.now().toUtc(),
            optionId: reservation.option.id,
            dishName: reservation.option.name,
            hallName: reservation.hall.name,
            priceRial: reservation.option.priceRial,
          ),
        );
      }
      await persist?.call();

      String keyOf(MealOffering o) =>
          '${o.date.year}-${o.date.month}-${o.date.day}|${o.slot.name}';

      final returnedKeys = <String>{};
      final exact = <Reservation>[];
      final substituted = <ReservationSubstitution>[];

      for (final reservation in reservations) {
        final key =
            '${reservation.date.year}-${reservation.date.month}-'
            '${reservation.date.day}|${reservation.slot.name}';
        returnedKeys.add(key);

        final requested = validOfferings
            .where((o) => keyOf(o) == key)
            .firstOrNull;
        if (requested == null) continue;

        if (requested.matches(reservation)) {
          exact.add(reservation);
        } else {
          // The portal saved something else for this row. It is a real
          // booking, but not the one requested (C4).
          substituted.add(
            ReservationSubstitution(requested: requested, saved: reservation),
          );
        }
      }

      final failed = offerings
          .where((o) => !returnedKeys.contains(keyOf(o)))
          .toList();

      return BatchReservationOutcome(
        succeeded: exact,
        substituted: substituted,
        failed: failed,
        failure: failed.isNotEmpty ? ReservationFailure.locked : null,
        message: failed.isNotEmpty
            ? 'برخی از وعده‌ها رزرو نشدند.'
            : (substituted.isNotEmpty
                  ? 'برخی وعده‌ها با غذای یا سلف دیگری ثبت شدند.'
                  : null),
      );
    } on ReservationSubstitutedException catch (e) {
      final saved = e.saved;
      mealStore.put(
        StoredMeal(
          accountId: accountId,
          date: saved.date,
          slot: saved.slot,
          source: MealSource.weeklyReservation,
          capturedAt: DateTime.now().toUtc(),
          optionId: saved.option.id,
          dishName: saved.option.name,
          hallName: saved.hall.name,
          priceRial: saved.option.priceRial,
        ),
      );
      await persist?.call();
      return BatchReservationOutcome(
        substituted: [e.substitution],
        failed: offerings.where((o) => !identical(o, e.requested)).toList(),
        message: 'برخی وعده‌ها با غذای یا سلف دیگری ثبت شدند.',
      );
    } on ReservationNotOfferedException catch (e) {
      return BatchReservationOutcome(
        failed: offerings,
        failure: ReservationFailure.notOffered,
        message: e.message,
      );
    } on InsufficientBalanceException catch (e) {
      return BatchReservationOutcome(
        failed: offerings,
        failure: ReservationFailure.insufficientFunds,
        message: 'موجودی حساب برای رزرو این وعده‌ها کافی نیست.',
        deficitRial: e.deficitRial,
      );
    } on ReservationLockedException catch (e) {
      return BatchReservationOutcome(
        failed: offerings,
        failure: ReservationFailure.locked,
        message: e.message,
      );
    } on SessionUnavailableException catch (e) {
      return BatchReservationOutcome(
        failed: offerings,
        failure: ReservationFailure.noSession,
        message: e.reason,
      );
    } on LoginRejectedException {
      return BatchReservationOutcome(
        failed: offerings,
        failure: ReservationFailure.noSession,
        message: 'نشست منقضی شده است. دوباره تلاش کنید.',
      );
    } catch (error) {
      return BatchReservationOutcome(
        failed: offerings,
        failure: ReservationFailure.noSession,
        message: 'رزرو انجام نشد: $error',
      );
    }
  }

  /// Modifies an existing weekly reservation (e.g. changing the dish option or dining hall).
  ///
  /// Unlike [reserve], this does not refuse with [ReservationFailure.slotAlreadyHeld]
  /// because the student is replacing their existing choice for this slot.
  Future<ReservationOutcome> modifyReservation({
    required AccountId accountId,
    required MealOffering offering,
  }) async {
    // The cutoff.
    if (!offering.reservable) {
      return const ReservationOutcome.failed(
        ReservationFailure.locked,
        'مهلت رزرو این تاریخ به پایان رسیده است.',
      );
    }

    // The balance check for price difference.
    final existing = mealStore.find(accountId, offering.date, offering.slot);
    final existingPrice = existing?.priceRial ?? 0;
    final priceDiff = offering.option.priceRial - existingPrice;

    if (priceDiff > 0) {
      Balance? balance;
      try {
        balance = await _readBalance(accountId);
      } catch (_) {
        balance = null;
      }
      if (balance == null) {
        return const ReservationOutcome.failed(
          ReservationFailure.noSession,
          'ورود به سامانه ممکن نشد، پس تغییر رزرو انجام نشد.',
        );
      }
      if (balance.amountRial < priceDiff) {
        final deficit = priceDiff - balance.amountRial;
        return ReservationOutcome.failed(
          ReservationFailure.insufficientFunds,
          'موجودی حساب برای پرداخت مابه‌التفاوت این غذا کافی نیست.',
          deficitRial: deficit,
        );
      }
    }

    // The write.
    try {
      final reservation = await sessions.withSession(
        accountId,
        (session) => client.reserve(session, offering),
      );

      mealStore.put(
        StoredMeal(
          accountId: accountId,
          date: reservation.date,
          slot: reservation.slot,
          source: MealSource.weeklyReservation,
          capturedAt: DateTime.now().toUtc(),
          optionId: reservation.option.id,
          dishName: reservation.option.name,
          hallName: reservation.hall.name,
          priceRial: reservation.option.priceRial,
        ),
      );
      await persist?.call();

      return ReservationOutcome.reserved(reservation);
    } on ReservationSubstitutedException catch (e) {
      final saved = e.saved;
      mealStore.put(
        StoredMeal(
          accountId: accountId,
          date: saved.date,
          slot: saved.slot,
          source: MealSource.weeklyReservation,
          capturedAt: DateTime.now().toUtc(),
          optionId: saved.option.id,
          dishName: saved.option.name,
          hallName: saved.hall.name,
          priceRial: saved.option.priceRial,
        ),
      );
      await persist?.call();
      return ReservationOutcome.substituted(e.substitution);
    } on ReservationNotOfferedException catch (e) {
      return ReservationOutcome.failed(
        ReservationFailure.notOffered,
        e.message,
      );
    } on InsufficientBalanceException catch (e) {
      return ReservationOutcome.failed(
        ReservationFailure.insufficientFunds,
        'موجودی حساب برای این وعده کافی نیست.',
        deficitRial: e.deficitRial,
      );
    } on ReservationLockedException {
      return const ReservationOutcome.failed(
        ReservationFailure.locked,
        'مهلت رزرو این تاریخ به پایان رسیده است.',
      );
    } on SessionUnavailableException catch (e) {
      return ReservationOutcome.failed(
        ReservationFailure.noSession,
        e.reason,
      );
    } on LoginRejectedException {
      return const ReservationOutcome.failed(
        ReservationFailure.noSession,
        'نشست منقضی شده است. دوباره تلاش کنید.',
      );
    } catch (error) {
      return ReservationOutcome.failed(
        ReservationFailure.noSession,
        'تغییر رزرو انجام نشد: $error',
      );
    }
  }

  /// Cancels the meal held for (date, slot).
  ///
  /// The weekly cancel is "uncheck the row and save again" (F14) — there is
  /// no cancel button on the portal. The adapter's [PortalClient.cancel]
  /// posts the row's own state, so the account's other meals are untouched:
  /// an ASP.NET checkbox absent from a post reads as *unchecked*, and posting
  /// only one row would cancel everything.
  ///
  /// ## The mirror follows the portal, not the request
  ///
  /// A locked date is refused **silently** (F14): the server discards the
  /// post and answers `200`, so the request cannot tell success from refusal.
  /// Removing the meal on the strength of the response would hide a meal the
  /// student still holds — and the reminders would stop mentioning it too
  /// (F63). So the adapter reads the portal back, and the mirror is only
  /// touched once the portal says the meal is gone.
  Future<CancelOutcome> cancel({
    required AccountId accountId,
    required DateTime date,
    required MealSlot slot,
  }) async {
    final CancelOutcome outcome;
    try {
      outcome = await sessions.withSession(
        accountId,
        (session) => client.cancel(session, MealRef(date: date, slot: slot)),
      );
    } on SessionUnavailableException catch (e) {
      return CancelAmbiguous(e.reason);
    } catch (_) {
      // The portal could not be reached. The meal may or may not have been
      // released, so nothing is removed and the student is told the cancel
      // could not be confirmed.
      return const CancelAmbiguous('لغو قابل تایید نبود.');
    }

    if (outcome is CancelSucceeded) {
      mealStore.remove(accountId, date, slot);
      await persist?.call();
    }

    return outcome;
  }

  /// Lists the meal held for (date, slot) for sale on the secondary Food Basket
  /// (`FoodBasketSale.aspx`).
  Future<SaleListingResult> listForSale({
    required AccountId accountId,
    required DateTime date,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
  }) async {
    final SaleListingResult outcome;
    try {
      outcome = await sessions.withSession(
        accountId,
        (session) => client.listMealForSale(
          session,
          date: date,
          slot: slot,
          reserveType: reserveType,
        ),
      );
    } on SessionUnavailableException catch (e) {
      return SaleListingRefused(e.reason);
    } on LoginRejectedException {
      return const SaleListingRefused('نشست منقضی شده است. دوباره تلاش کنید.');
    } catch (e) {
      return SaleListingAmbiguous('ارتباط با سامانه برقرار نشد: $e');
    }

    return outcome;
  }

  /// Removes a meal listed for sale in the secondary Food Basket
  /// (`FoodBasketSale.aspx`).
  Future<SaleListingResult> removeFromSale({
    required AccountId accountId,
    required DateTime date,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
  }) async {
    final SaleListingResult outcome;
    try {
      outcome = await sessions.withSession(
        accountId,
        (session) => client.removeFromSale(
          session,
          date: date,
          slot: slot,
          reserveType: reserveType,
        ),
      );
    } on SessionUnavailableException catch (e) {
      return SaleListingRefused(e.reason);
    } on LoginRejectedException {
      return const SaleListingRefused('نشست منقضی شده است. دوباره تلاش کنید.');
    } catch (e) {
      return SaleListingAmbiguous('ارتباط با سامانه برقرار نشد: $e');
    }

    return outcome;
  }

  Future<Balance?> _readBalance(AccountId accountId) async {
    try {
      return await sessions.withSession(
        accountId,
        (session) => client.fetchBalance(session),
      );
    } catch (_) {
      return null;
    }
  }
}
