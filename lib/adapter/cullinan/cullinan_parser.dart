/// Facade over the per-page Cullinan portal HTML parsers under `parsers/`.
///
/// Kept intact so all existing imports and callers of [CullinanParser] keep
/// working seamlessly while page-specific logic lives in cohesive modules.
library;

import '../../core/finance/top_up.dart';
import '../../core/meal/models.dart';
import '../../core/portal/portal.dart';
import 'parsers/basket_buy_parser.dart';
import 'parsers/basket_sale_parser.dart';
import 'parsers/finance_profile_parser.dart';
import 'parsers/receipt_parser.dart';
import 'parsers/reservation_parser.dart';

export 'parsers/basket_buy_parser.dart';
export 'parsers/basket_sale_parser.dart';
export 'parsers/finance_profile_parser.dart';
export 'parsers/receipt_parser.dart';
export 'parsers/reservation_parser.dart';

/// Parses the portal's pages.
abstract final class CullinanParser {
  static String gridIdFor(MealSlot slot) =>
      CullinanReservationParser.gridIdFor(slot);

  static String saveButtonFor(MealSlot slot) =>
      CullinanReservationParser.saveButtonFor(slot);

  static const List<MealSlot> reservationSlots =
      CullinanReservationParser.reservationSlots;

  static List<MealOffering> parseOfferings(String html, DateTime date) =>
      CullinanReservationParser.parseOfferings(html, date);

  static List<MealMenu> parseMenu(String html, DateTime date) =>
      CullinanReservationParser.parseMenu(html, date);

  static List<MealMenu> parseMenus(String html) =>
      CullinanReservationParser.parseMenus(html);

  static List<Reservation> parseReservations(String html) =>
      CullinanReservationParser.parseReservations(html);

  static List<Listing> parseBasket(
    String html,
    DateTime date, {
    bool includeClosed = false,
  }) => CullinanBasketBuyParser.parseBasket(
    html,
    date,
    includeClosed: includeClosed,
  );

  static String dishName(String optionText) =>
      CullinanReservationParser.dishName(optionText);

  static String? buyPageDate(String html) =>
      CullinanBasketBuyParser.buyPageDate(html);

  static Map<String, String>? claimFormBody(
    String html, {
    required String listingId,
    required String hallId,
    String? date,
  }) => CullinanBasketBuyParser.claimFormBody(
    html,
    listingId: listingId,
    hallId: hallId,
    date: date,
  );

  static Map<String, String>? hallSwitchBody(
    String html, {
    required MealSlot slot,
    required String hallId,
    String? date,
  }) => CullinanBasketBuyParser.hallSwitchBody(
    html,
    slot: slot,
    hallId: hallId,
    date: date,
  );

  static Map<String, String>? reservationHallSwitchBody(
    String html, {
    required MealSlot slot,
    required DateTime date,
    required String hallId,
  }) => CullinanReservationParser.reservationHallSwitchBody(
    html,
    slot: slot,
    date: date,
    hallId: hallId,
  );

  static ({Hall hall, List<MenuOption> options})? renderedReservationRow(
    String html, {
    required MealSlot slot,
    required DateTime date,
  }) => CullinanReservationParser.renderedReservationRow(
    html,
    slot: slot,
    date: date,
  );

  static Map<String, String> extractAllFormFields(String html) =>
      CullinanReservationParser.extractAllFormFields(html);

  static ({String name, String value, bool isEventTarget})
  parseSaleReloadButton(String html) =>
      CullinanBasketSaleParser.parseSaleReloadButton(html);

  static Map<String, String> saleFormBody(
    String html, {
    required String jalaliDate,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
  }) => CullinanBasketSaleParser.saleFormBody(
    html,
    jalaliDate: jalaliDate,
    slot: slot,
    reserveType: reserveType,
  );

  static Map<String, String> saleReloadFormBody(
    String html, {
    required String jalaliDate,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
  }) => CullinanBasketSaleParser.saleReloadFormBody(
    html,
    jalaliDate: jalaliDate,
    slot: slot,
    reserveType: reserveType,
  );

  static ({String name, String value, bool isEventTarget})?
  parseSaleSubmitButton(String html) =>
      CullinanBasketSaleParser.parseSaleSubmitButton(html);

  static ({String name, String value, bool isEventTarget})?
  parseSaleCancelButton(String html) =>
      CullinanBasketSaleParser.parseSaleCancelButton(html);

  static Map<String, String> saleConfirmFormBody(
    String html, {
    required String jalaliDate,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
    required String buttonName,
    required String buttonValue,
    bool isEventTarget = false,
  }) => CullinanBasketSaleParser.saleConfirmFormBody(
    html,
    jalaliDate: jalaliDate,
    slot: slot,
    reserveType: reserveType,
    buttonName: buttonName,
    buttonValue: buttonValue,
    isEventTarget: isEventTarget,
  );

  static Map<String, String> saleCancelFormBody(
    String html, {
    required String jalaliDate,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
  }) => CullinanBasketSaleParser.saleCancelFormBody(
    html,
    jalaliDate: jalaliDate,
    slot: slot,
    reserveType: reserveType,
  );

  static bool isListedInBasketOnPage(String html) =>
      CullinanBasketSaleParser.isListedInBasketOnPage(html);

  static bool isReservedNotForSaleOnPage(String html) =>
      CullinanBasketSaleParser.isReservedNotForSaleOnPage(html);

  static String? parseSaleAlert(String html) =>
      CullinanBasketSaleParser.parseSaleAlert(html);

  static Map<String, String> forgotReceiptFormBody(
    String html, {
    required String jalaliDate,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
  }) => CullinanReceiptParser.forgotReceiptFormBody(
    html,
    jalaliDate: jalaliDate,
    slot: slot,
    reserveType: reserveType,
  );

  static ({String name, String value, bool isEventTarget})?
  parseForgotReceiptAgreeButton(String html) =>
      CullinanReceiptParser.parseForgotReceiptAgreeButton(html);

  static ({bool isQuotaExceeded, String? refusalReason, int? usedCount})
  parseForgotReceiptStep1Status(String html) =>
      CullinanReceiptParser.parseForgotReceiptStep1Status(html);

  static Map<String, String> forgotReceiptStep2FormBody(
    String html, {
    required ({String name, String value, bool isEventTarget}) button,
    required String jalaliDate,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
  }) => CullinanReceiptParser.forgotReceiptStep2FormBody(
    html,
    button: button,
    jalaliDate: jalaliDate,
    slot: slot,
    reserveType: reserveType,
  );

  static ForgotReceiptOutcome parseForgotReceiptOutcome(
    String html, {
    required DateTime date,
    required MealSlot slot,
  }) => CullinanReceiptParser.parseForgotReceiptOutcome(
    html,
    date: date,
    slot: slot,
  );

  static BasketHoldStatus? heldOnBuyPage(String html, String optionId) =>
      CullinanBasketBuyParser.heldOnBuyPage(html, optionId);

  static List<Transaction> parseTransactions(
    String html, {
    AccountId accountId = '',
  }) => CullinanFinanceProfileParser.parseTransactions(
    html,
    accountId: accountId,
  );

  static List<TopUpPayment> parseTopUpPayments(String html) =>
      CullinanFinanceProfileParser.parseTopUpPayments(html);

  static String? parseProfileName(String html) =>
      CullinanFinanceProfileParser.parseProfileName(html);

  static String? extractStudentName(String text) =>
      CullinanFinanceProfileParser.extractStudentName(text);
}
