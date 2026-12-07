/// Parsing for `FoodBasketBuy.aspx` secondary-market listings and claims.
library;

import '../../../core/meal/models.dart';
import '../../../core/portal/portal.dart';
import '../../../transport/html_parsing.dart';
import 'reservation_parser.dart';

/// Parses `FoodBasketBuy.aspx` grids and constructs buy/hall-switch postbacks.
abstract final class CullinanBasketBuyParser {
  /// Parses the basket buy grid into the listings the page actually offers.
  static List<Listing> parseBasket(
    String html,
    DateTime date, {
    bool includeClosed = false,
  }) {
    final listings = <Listing>[];

    for (final row in tableRows(html, 'grdFoodBasketReservation')) {
      if (row.cells.length < 4) continue;

      final slot = mealSlotByPersianName[row.cell(1).trim()];
      if (slot == null) continue;

      final food = selectBySuffix(row.raw, 'drpFood');
      final self = selectBySuffix(row.raw, 'drpSelf');
      if (food == null || self == null) continue;

      final checkbox = inputBySuffix(row.raw, 'chkReserve');
      final buyable = checkbox != null && !checkbox.disabled;
      if (!buyable && !includeClosed) continue;

      final selectedHall = self.selected;
      if (selectedHall == null || selectedHall.value == '-1') continue;
      final hall = Hall(id: selectedHall.value, name: selectedHall.text);

      for (final option in food.options) {
        if (option.value == '-1') continue;
        final price = parseRial(option.text);
        if (price == null) continue;

        listings.add(
          Listing.composite(
            date: date,
            slot: slot,
            hall: hall,
            option: MenuOption(
              id: option.value,
              name: CullinanReservationParser.dishName(option.text),
              priceRial: price,
            ),
            buyable: buyable,
          ),
        );
      }
    }

    return listings;
  }

  /// The buy page's date filter (`txtDate`), in the portal's Jalali format.
  static String? buyPageDate(String html) {
    final value = inputBySuffix(html, 'txtDate')?.value.trim();
    if (value != null && value.isNotEmpty) return value;

    final match = RegExp(
      '<input[^>]*id="[^"]*txtDate"[^>]*value="([^"]*)"',
      dotAll: true,
    ).firstMatch(html);
    final fallback = match?.group(1)?.trim();
    return (fallback == null || fallback.isEmpty) ? null : fallback;
  }

  /// The complete form state of the buy page with one listing selected.
  static Map<String, String>? claimFormBody(
    String html, {
    required String listingId,
    required String hallId,
    String? date,
  }) {
    final body = <String, String>{
      '__VIEWSTATE': hiddenFieldValue(html, '__VIEWSTATE'),
      '__VIEWSTATEGENERATOR': hiddenFieldValue(html, '__VIEWSTATEGENERATOR'),
      '__VIEWSTATEENCRYPTED': '',
      '__EVENTTARGET': '',
      '__EVENTARGUMENT': '',
    };
    if (date != null) body['ctl00\$cphMain\$txtDate'] = date;

    var targetFound = false;

    for (final row in tableRows(html, 'grdFoodBasketReservation')) {
      final food = selectBySuffix(row.raw, 'drpFood');
      final self = selectBySuffix(row.raw, 'drpSelf');
      final count = selectBySuffix(row.raw, 'drpFoodCount');
      if (food == null || self == null) continue;

      final checkbox = inputBySuffix(row.raw, 'chkReserve');
      final isTarget = food.options.any((o) => o.value == listingId);

      if (checkbox != null && checkbox.checked) body[checkbox.name] = 'on';

      body[self.name] = self.selected?.value ?? '-1';
      body[food.name] = food.selected?.value ?? '-1';
      if (count != null) body[count.name] = count.selected?.value ?? '-1';

      if (!isTarget) continue;

      if (checkbox == null || checkbox.disabled) return null;
      if (self.selected?.value != hallId) return null;

      targetFound = true;
      body[checkbox.name] = 'on';
      body[self.name] = hallId;
      body[food.name] = listingId;
      if (count != null) body[count.name] = '1';
    }

    if (!targetFound) return null;

    body['ctl00\$cphMain\$btnSave'] = 'ذخیره';
    return body;
  }

  /// Postback body that reselects [hallId] in the buy-page row for [slot].
  static Map<String, String>? hallSwitchBody(
    String html, {
    required MealSlot slot,
    required String hallId,
    String? date,
  }) {
    final body = <String, String>{
      '__VIEWSTATE': hiddenFieldValue(html, '__VIEWSTATE'),
      '__VIEWSTATEGENERATOR': hiddenFieldValue(html, '__VIEWSTATEGENERATOR'),
      '__VIEWSTATEENCRYPTED': '',
      '__EVENTARGUMENT': '',
    };
    final eventValidation = hiddenFieldValue(html, '__EVENTVALIDATION');
    if (eventValidation.isNotEmpty) {
      body['__EVENTVALIDATION'] = eventValidation;
    }
    if (date != null) body['ctl00\$cphMain\$txtDate'] = date;

    String? targetName;
    var rowFound = false;

    for (final row in tableRows(html, 'grdFoodBasketReservation')) {
      if (row.cells.length < 4) continue;

      final rowSlot = mealSlotByPersianName[row.cell(1).trim()];
      if (rowSlot == null) continue;

      final food = selectBySuffix(row.raw, 'drpFood');
      final self = selectBySuffix(row.raw, 'drpSelf');
      final count = selectBySuffix(row.raw, 'drpFoodCount');
      if (food == null || self == null) continue;

      body[self.name] = self.selected?.value ?? '-1';
      body[food.name] = food.selected?.value ?? '-1';
      if (count != null) body[count.name] = count.selected?.value ?? '-1';
      final checkbox = inputBySuffix(row.raw, 'chkReserve');
      if (checkbox != null && checkbox.checked) body[checkbox.name] = 'on';

      if (rowSlot != slot) continue;

      rowFound = true;
      if (checkbox == null || checkbox.disabled) return null;
      if (!self.options.any((option) => option.value == hallId)) return null;
      if (self.selected?.value == hallId) return null;

      body[self.name] = hallId;
      targetName = self.name;
    }

    if (!rowFound || targetName == null) return null;

    body['__EVENTTARGET'] = targetName;
    return body;
  }

  /// Whether the buy page shows [optionId] as held (checked and charged).
  static BasketHoldStatus? heldOnBuyPage(String html, String optionId) {
    for (final row in tableRows(html, 'grdFoodBasketReservation')) {
      if (row.cells.length < 7) continue;

      final food = selectBySuffix(row.raw, 'drpFood');
      if (food == null) continue;
      if (!food.options.any((o) => o.value == optionId)) continue;

      final checkbox = inputBySuffix(row.raw, 'chkReserve');
      return BasketHoldStatus(
        checked: checkbox?.checked ?? false,
        amountRial: parseRial(row.cell(6)) ?? 0,
      );
    }
    return null;
  }
}
