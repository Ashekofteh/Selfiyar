/// The Cullinan portal adapter: the only code that knows this particular
/// website exists.
///
/// Everything above this layer reasons in domain terms (listings,
/// reservations, meals) and everything below it moves bytes. When the
/// university redesigns their site, this layer is what breaks — and it is the
/// only thing that should.
///
/// ## Shape
///
/// The portal is one site but many pages, and each page family has its own
/// rules. So the adapter is split by page area, and this class is the
/// composition root: it owns one transport, one clock, and one collaborator per
/// area, and it delegates every [PortalClient] call to the collaborator that
/// speaks that page.
///
///  * [CullinanAuth] — login, CAPTCHA, refresh, logout, server time;
///  * [CullinanReservation] — weekly menus, held reservations, reserve/cancel;
///  * [CullinanBasketBuy] — buy-page listings, the date filter, the purchase;
///  * [CullinanBasketSale] — listing a held meal for sale and taking it back;
///  * [CullinanReceipt] — the forgot-card slip;
///  * [CullinanTransactions] — the transaction history;
///  * [CullinanTopUp] — the ePay amount form, bank hand-off, and history.
///
/// The collaborators never call each other. They share only the transport and
/// the clock, which is what keeps a change in one page area from rippling
/// through the others.
///
/// ## What the portal's pages actually look like
///
/// `FoodBasketBuy.aspx` renders one row per (date, meal slot) for a single
/// date, chosen by the `txtDate` filter. Each row carries a `chkReserve`
/// checkbox, a hall dropdown, a **food dropdown holding the purchasable
/// options**, a count dropdown, a price, and a shared `btnSave`.
///
/// The important consequence: **the individual listings live in the food
/// dropdown, not in the grid rows.** A row for lunch carried two options
/// (`62726` and `62729`), each with its own menu item and price. A "listing" is
/// therefore `(date, slot, option id)` — which is why
/// [Listing.compositeListingId] exists.
///
/// `Reservation.aspx` renders three grids (breakfast, lunch, dinner) of seven
/// days each, with a per-grid `btnSaveBreakfast` / `btnSaveLunch` /
/// `btnSaveDinner`.
///
/// ## Out of scope: the cafeteria page
///
/// `/Reservation/CafeteriaReservation.aspx` (رستوران مکمل, the daily/cafeteria
/// sale) has **no adapter path**. It was closed during the audit, and its
/// behaviour — including the `btnPay` / `btnPayHidden` / `btnCancelHidden`
/// controls and the daily quota — was never verified with a live write (M2).
/// [ReserveType.daily] therefore exists only as the portal's own numeric value
/// for receipt requests; it does not mean the daily page is supported. Adding
/// it is a separate feature, not an extension of the weekly adapter.
///
/// The portal is ASP.NET WebForms: every POST must carry `__VIEWSTATE` from the
/// page it came from, and `__EVENTVALIDATION` is absent, so option ids come
/// from the live dropdowns rather than from constants.
library;

import '../../core/auth/session_manager.dart' show PortalUnreachableException;
import '../../core/finance/top_up.dart';
import '../../core/meal/models.dart';
import '../../core/portal/portal.dart';
import '../../transport/http_transport.dart';
import 'cullinan_auth.dart';
import 'cullinan_basket_buy.dart';
import 'cullinan_basket_sale.dart';
import 'cullinan_forms.dart';
import 'cullinan_messages.dart';
import 'cullinan_receipt.dart';
import 'cullinan_reservation.dart';
import 'cullinan_top_up.dart';
import 'cullinan_transactions.dart';

/// The Cullinan implementation of [PortalClient].
class CullinanClient implements PortalClient {
  CullinanClient({
    required this.transport,
    DateTime Function()? now,
    this.onPortalMessagesRead,
  }) : _now = now ?? (() => DateTime.now().toUtc()) {
    auth = CullinanAuth(transport: transport, clock: _now);
    reservation = CullinanReservation(transport: transport, clock: _now);
    basketBuy = CullinanBasketBuy(transport: transport, clock: _now);
    basketSale = CullinanBasketSale(transport: transport, clock: _now);
    receipt = CullinanReceipt(transport: transport, clock: _now);
    transactions = CullinanTransactions(transport: transport, clock: _now);
    topUp = CullinanTopUp(transport: transport, clock: _now);
    messages = CullinanMessages(transport: transport, clock: _now);
  }

  final PortalTransport transport;
  final DateTime Function() _now;

  /// Invoked whenever unread mandatory announcements are opened and read to
  /// restore account access.
  final void Function(List<PortalMessage> messages)? onPortalMessagesRead;

  // One collaborator per portal page family.
  late final CullinanAuth auth;
  late final CullinanReservation reservation;
  late final CullinanBasketBuy basketBuy;
  late final CullinanBasketSale basketSale;
  late final CullinanReceipt receipt;
  late final CullinanTransactions transactions;
  late final CullinanTopUp topUp;
  late final CullinanMessages messages;

  Future<T> _withMessageUnlock<T>(
    Session session,
    Future<T> Function() action,
  ) async {
    transport.restoreSession(session.account, session.cookies);
    try {
      return await action();
    } on PortalMessageGateException catch (e) {
      final read = await messages.acknowledgeUnreadFromHtml(session, e.html);
      if (read.isNotEmpty) {
        onPortalMessagesRead?.call(read);
      }
      try {
        return await action();
      } on PortalMessageGateException {
        throw const PortalUnreachableException(
          'حساب به دلیل اطلاعیه خوانده‌نشده در سامانه مسدود مانده است. لطفاً دوباره تلاش کنید.',
        );
      }
    }
  }

  // ---------------------------------------------------------------- auth

  @override
  Future<LoginChallenge?> beginLogin(String username) =>
      auth.beginLogin(username);

  @override
  Future<Session> completeLogin({
    required String username,
    required String password,
    LoginChallengeResponse? challenge,
  }) async {
    final result = await auth.completeLoginWithGate(
      username: username,
      password: password,
      challenge: challenge,
    );
    if (result.messageGateHtml != null) {
      try {
        final read = await messages.acknowledgeUnreadFromHtml(
          result.session,
          result.messageGateHtml!,
        );
        if (read.isNotEmpty) {
          onPortalMessagesRead?.call(read);
        }
        final jar = transport.jars.jarFor(result.session.account);
        return Session(
          account: result.session.account,
          cookies: jar.cookies,
          establishedAt: result.session.establishedAt,
        );
      } catch (_) {
        // Keep the valid authenticated session; subsequent portal calls will
        // retry unlocking or report any persistent block.
      }
    }
    return result.session;
  }

  @override
  Future<Session> refresh(Session session) =>
      _withMessageUnlock(session, () => auth.refresh(session));

  @override
  Future<void> logout(Session session) => auth.logout(session);

  // ---------------------------------------------------------------- time

  @override
  Future<DateTime> fetchServerTime(Session session) =>
      auth.fetchServerTime(session);

  // ---------------------------------------------------------------- reads

  @override
  Future<Balance> fetchBalance(Session session) =>
      _withMessageUnlock(session, () => reservation.fetchBalance(session));

  @override
  // ignore: deprecated_member_use_from_same_package
  Future<List<MealOffering>> fetchOfferings(Session session, DateTime date) =>
      _withMessageUnlock(
        session,
        () => reservation.fetchOfferings(session, date),
      );

  @override
  Future<List<MealMenu>> fetchMenu(Session session, DateTime date) =>
      _withMessageUnlock(session, () => reservation.fetchMenu(session, date));

  @override
  Future<BookableMenus> fetchBookableMenus(Session session, {int days = 7}) =>
      _withMessageUnlock(
        session,
        () => reservation.fetchBookableMenus(session, days: days),
      );

  @override
  Future<Map<MealRef, List<MenuOption>>> fetchHallOptions(
    Session session, {
    required List<MealRef> meals,
    required HallId hallId,
  }) => _withMessageUnlock(
    session,
    () => reservation.fetchHallOptions(session, meals: meals, hallId: hallId),
  );

  @override
  Future<List<Reservation>> fetchReservations(Session session) =>
      _withMessageUnlock(
        session,
        () => reservation.fetchReservations(session),
      );

  @override
  Future<List<Transaction>> fetchTransactions(Session session) =>
      _withMessageUnlock(
        session,
        () => transactions.fetchTransactions(session),
      );

  @override
  Future<BasketPage> fetchBasket(
    Session session, {
    String? cursor,
    List<HallId> halls = const [],
    MealSlot? slot,
  }) => _withMessageUnlock(
    session,
    () => basketBuy.fetchBasket(session, cursor: cursor, halls: halls, slot: slot),
  );

  @override
  Future<BasketHoldStatus?> holdingsOnBuyPage(
    Session session, {
    required DateTime date,
    required String optionId,
  }) => _withMessageUnlock(
    session,
    () => basketBuy.holdingsOnBuyPage(session, date: date, optionId: optionId),
  );

  // ---------------------------------------------------------------- writes

  @override
  Future<ClaimResult> claim(Session session, ListingId listingId) =>
      _withMessageUnlock(session, () => basketBuy.claim(session, listingId));

  @override
  Future<Reservation> reserve(Session session, MealOffering offering) =>
      _withMessageUnlock(
        session,
        () => reservation.reserve(session, offering),
      );

  @override
  Future<List<Reservation>> reserveAll(
    Session session,
    List<MealOffering> offerings, {
    int? requiredBalanceRial,
  }) => _withMessageUnlock(
    session,
    () => reservation.reserveAll(
      session,
      offerings,
      requiredBalanceRial: requiredBalanceRial,
    ),
  );

  @override
  Future<CancelOutcome> cancel(Session session, MealRef ref) =>
      _withMessageUnlock(session, () => reservation.cancel(session, ref));

  @override
  Future<SaleListingResult> listMealForSale(
    Session session, {
    required DateTime date,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
  }) => _withMessageUnlock(
    session,
    () => basketSale.listMealForSale(
      session,
      date: date,
      slot: slot,
      reserveType: reserveType,
    ),
  );

  @override
  Future<SaleListingResult> removeFromSale(
    Session session, {
    required DateTime date,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
  }) => _withMessageUnlock(
    session,
    () => basketSale.removeFromSale(
      session,
      date: date,
      slot: slot,
      reserveType: reserveType,
    ),
  );

  @override
  Future<ForgotReceiptOutcome> requestForgotReceipt(
    Session session, {
    required DateTime date,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
  }) => _withMessageUnlock(
    session,
    () => receipt.requestForgotReceipt(
      session,
      date: date,
      slot: slot,
      reserveType: reserveType,
    ),
  );

  // ---------------------------------------------------------------- top-up

  @override
  Future<TopUpPage> fetchTopUpPage(Session session) =>
      _withMessageUnlock(session, () => topUp.fetchTopUpPage(session));

  @override
  Future<Uri> beginTopUp(Session session, int amountRial, TopUpBank bank) =>
      _withMessageUnlock(
        session,
        () => topUp.beginTopUp(session, amountRial, bank),
      );

  @override
  Future<List<TopUpPayment>> fetchTopUpPayments(Session session) =>
      _withMessageUnlock(session, () => topUp.fetchTopUpPayments(session));

  @override
  Future<List<TopUpPayment>> verifyTopUpPayment(Session session) =>
      _withMessageUnlock(session, () => topUp.verifyTopUpPayment(session));

  @override
  Uri? topUpUrl(Session session) => topUp.topUpUrl(session);
}

/// The adapter's historical name.
///
/// Callers and tests instantiate the client by this name, so it stays as an
/// alias for the composed [CullinanClient].
typedef CullinanPortalClient = CullinanClient;
