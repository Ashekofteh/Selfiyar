/// Parsing for the weekly `Reservation.aspx` grids and shared form helpers.
library;

import '../../../core/meal/models.dart';
import '../../../core/shared/persian.dart';
import '../../../transport/html_parsing.dart';

/// The Persian meal names the portal renders.
const Map<String, MealSlot> mealSlotByPersianName = {
  'صبحانه': MealSlot.breakfast,
  'ناهار': MealSlot.lunch,
  'شام': MealSlot.dinner,
};

/// Parses `Reservation.aspx` grids and full WebForms form state.
abstract final class CullinanReservationParser {
  /// The reservation grid for a meal slot.
  static String gridIdFor(MealSlot slot) => switch (slot) {
    MealSlot.breakfast => 'grdReservationBreakfast',
    MealSlot.lunch => 'grdReservationLunch',
    MealSlot.dinner => 'grdReservationDinner',
  };

  /// The save button for a meal slot's grid.
  static String saveButtonFor(MealSlot slot) => switch (slot) {
    MealSlot.breakfast => 'ctl00\$cphMain\$btnSaveBreakfast',
    MealSlot.lunch => 'ctl00\$cphMain\$btnSaveLunch',
    MealSlot.dinner => 'ctl00\$cphMain\$btnSaveDinner',
  };

  /// The meal slots a reservation page carries, in grid order.
  static const List<MealSlot> reservationSlots = [
    MealSlot.breakfast,
    MealSlot.lunch,
    MealSlot.dinner,
  ];

  /// The name of a menu option, without its trailing price.
  ///
  /// The portal renders `زرشک پلو با مرغ,سس مرغ, ماست 500000 ریال`; the dish is
  /// everything before the price, and the price is parsed separately.
  static String dishName(String optionText) =>
      optionText.replaceAll(RegExp(r'\s*\d[\d,٬]*\s*ریال\s*$'), '').trim();

  /// Parses the reservation grids into the meals available on [date].
  static List<MealOffering> parseOfferings(String html, DateTime date) {
    final offerings = <MealOffering>[];

    for (final slot in reservationSlots) {
      for (final row in tableRows(html, gridIdFor(slot))) {
        if (row.cells.length < 4) continue;

        final rowDate = parseJalaliDate(row.cell(1));
        if (rowDate == null || !_sameDate(rowDate, date)) continue;

        final food = selectBySuffix(row.raw, 'drpFood');
        final self = selectBySuffix(row.raw, 'drpSelf');
        if (food == null || self == null) continue;

        final hallValue = self.selected?.value ?? '-1';
        if (hallValue == '-1') continue;

        final reservable = !_isDisabled(row.raw, 'chkReserve');

        for (final option in food.options) {
          if (option.value == '-1') continue;
          final price = parseRial(option.text);
          if (price == null) continue;

          offerings.add(
            MealOffering(
              date: rowDate,
              slot: slot,
              hall: Hall(id: hallValue, name: self.selected?.text ?? ''),
              option: MenuOption(
                id: option.value,
                name: dishName(option.text),
                priceRial: price,
              ),
              reservable: reservable,
            ),
          );
        }
      }
    }

    return offerings;
  }

  /// Parses the reservation grids into the official menu for [date].
  static List<MealMenu> parseMenu(String html, DateTime date) {
    final menus = <MealMenu>[];

    for (final slot in reservationSlots) {
      for (final row in tableRows(html, gridIdFor(slot))) {
        if (row.cells.length < 4) continue;

        final rowDate = parseJalaliDate(row.cell(1));
        if (rowDate == null || !_sameDate(rowDate, date)) continue;

        final menu = _menuFromRow(row.raw, rowDate, slot);
        if (menu != null) menus.add(menu);
      }
    }

    return menus;
  }

  /// Parses every date the page carries into menus in page order.
  static List<MealMenu> parseMenus(String html) {
    final menus = <MealMenu>[];

    for (final slot in reservationSlots) {
      for (final row in tableRows(html, gridIdFor(slot))) {
        if (row.cells.length < 4) continue;

        final rowDate = parseJalaliDate(row.cell(1));
        if (rowDate == null) continue;

        final menu = _menuFromRow(row.raw, rowDate, slot);
        if (menu != null) menus.add(menu);
      }
    }

    return menus;
  }

  static MealMenu? _menuFromRow(
    String rowHtml,
    DateTime rowDate,
    MealSlot slot,
  ) {
    final food = selectBySuffix(rowHtml, 'drpFood');
    final self = selectBySuffix(rowHtml, 'drpSelf');
    if (food == null || self == null) return null;

    final halls = <Hall>[
      for (final option in self.options)
        if (option.value != '-1') Hall(id: option.value, name: option.text),
    ];
    if (halls.isEmpty) return null;

    final dishes = <MenuOption>[];
    for (final option in food.options) {
      if (option.value == '-1') continue;
      final price = parseRial(option.text);
      if (price == null) continue;
      dishes.add(
        MenuOption(
          id: option.value,
          name: dishName(option.text),
          priceRial: price,
        ),
      );
    }
    if (dishes.isEmpty) return null;

    final selected = self.selected?.value;
    final renderedHall = (selected != null && selected != '-1')
        ? selected
        : self.options.where((o) => o.value != '-1').firstOrNull?.value;

    final optionsByHall = <HallId, List<MenuOption>>{
      ?renderedHall: dishes,
    };

    return MealMenu(
      date: rowDate,
      slot: slot,
      halls: halls,
      dishes: dishes,
      reservable: !_isDisabled(rowHtml, 'chkReserve'),
      optionsByHall: optionsByHall,
    );
  }

  /// Parses the reservation grids into the meals the student holds.
  static List<Reservation> parseReservations(String html) {
    final reservations = <Reservation>[];

    for (final slot in reservationSlots) {
      for (final row in tableRows(html, gridIdFor(slot))) {
        if (row.cells.length < 4) continue;

        final checkbox = inputBySuffix(row.raw, 'chkReserve');
        if (checkbox == null || !checkbox.checked) continue;

        final status = rowStatus(row.raw);
        if (!status.held) continue;
        if ((parseRial(row.cell(6)) ?? 0) <= 0) continue;

        final date = parseJalaliDate(row.cell(1));
        if (date == null) continue;

        final food = selectBySuffix(row.raw, 'drpFood');
        final self = selectBySuffix(row.raw, 'drpSelf');
        if (food == null || self == null) continue;

        final selected = food.selected;
        if (selected == null || selected.value == '-1') continue;

        final price = parseRial(selected.text) ?? 0;

        reservations.add(
          Reservation(
            id: 'row-${slot.name}-${_dateKey(date)}',
            date: date,
            slot: slot,
            hall: Hall(
              id: self.selected?.value ?? '-1',
              name: self.selected?.text ?? '',
            ),
            option: MenuOption(
              id: selected.value,
              name: dishName(selected.text),
              priceRial: price,
            ),
            state: status.consumed
                ? ReservationState.consumed
                : ReservationState.active,
          ),
        );
      }
    }

    return reservations;
  }

  /// Postback body that reselects [hallId] in the reservation row for ([slot], [date]).
  static Map<String, String>? reservationHallSwitchBody(
    String html, {
    required MealSlot slot,
    required DateTime date,
    required String hallId,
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

    String? targetName;
    var rowFound = false;

    for (final rowSlot in reservationSlots) {
      for (final row in tableRows(html, gridIdFor(rowSlot))) {
        if (row.cells.length < 4) continue;

        final self = selectBySuffix(row.raw, 'drpSelf');
        final food = selectBySuffix(row.raw, 'drpFood');
        final count = selectBySuffix(row.raw, 'drpFoodCount');
        if (self == null || food == null) continue;

        body[self.name] = self.selected?.value ?? '-1';
        body[food.name] = food.selected?.value ?? '-1';
        if (count != null) body[count.name] = count.selected?.value ?? '0';
        final checkbox = inputBySuffix(row.raw, 'chkReserve');
        if (checkbox != null && checkbox.checked) body[checkbox.name] = 'on';

        final rowDate = parseJalaliDate(row.cell(1));
        if (rowSlot != slot ||
            rowDate == null ||
            !_sameDate(rowDate, date)) {
          continue;
        }

        rowFound = true;
        if (checkbox == null || checkbox.disabled) return null;
        if (!self.options.any((option) => option.value == hallId)) return null;
        if ((self.selected?.value ?? '-1') == hallId) return null;

        body[self.name] = hallId;
        targetName = self.name;
      }
    }

    if (!rowFound || targetName == null) return null;

    body['__EVENTTARGET'] = targetName;
    return body;
  }

  /// The hall and dish list one reservation row rendered, or null when absent.
  static ({Hall hall, List<MenuOption> options})? renderedReservationRow(
    String html, {
    required MealSlot slot,
    required DateTime date,
  }) {
    for (final row in tableRows(html, gridIdFor(slot))) {
      if (row.cells.length < 4) continue;

      final rowDate = parseJalaliDate(row.cell(1));
      if (rowDate == null || !_sameDate(rowDate, date)) continue;

      final self = selectBySuffix(row.raw, 'drpSelf');
      final food = selectBySuffix(row.raw, 'drpFood');
      if (self == null || food == null) return null;

      final selected = self.selected?.value;
      final hallValue = (selected != null && selected != '-1')
          ? selected
          : self.options
                .where((o) => o.value != '-1')
                .firstOrNull
                ?.value;
      if (hallValue == null) return null;

      final selectedOption = self.optionWithValue(hallValue);
      final options = <MenuOption>[
        for (final option in food.options)
          if (option.value != '-1')
            if (parseRial(option.text) case final price?)
              MenuOption(
                id: option.value,
                name: dishName(option.text),
                priceRial: price,
              ),
      ];

      return (
        hall: Hall(id: hallValue, name: selectedOption?.text ?? ''),
        options: options,
      );
    }
    return null;
  }

  /// Extracts all active form inputs, hidden tokens, and dropdown values from [html].
  static Map<String, String> extractAllFormFields(String html) {
    final fields = <String, String>{};
    for (final inp in inputs(html)) {
      if (inp.name.isEmpty) continue;
      if (inp.disabled) continue;
      if (inp.type == 'checkbox' || inp.type == 'radio') {
        if (inp.checked) {
          fields[inp.name] = inp.value.isNotEmpty ? inp.value : 'on';
        }
      } else if (inp.type != 'submit' &&
          inp.type != 'image' &&
          inp.type != 'button') {
        fields[inp.name] = inp.value;
      }
    }
    for (final sel in selects(html)) {
      if (sel.name.isEmpty) continue;
      fields[sel.name] =
          sel.selected?.value ??
          (sel.options.isNotEmpty ? sel.options.first.value : '');
    }
    fields.putIfAbsent(
      '__VIEWSTATE',
      () => hiddenFieldValue(html, '__VIEWSTATE'),
    );
    fields.putIfAbsent(
      '__VIEWSTATEGENERATOR',
      () => hiddenFieldValue(html, '__VIEWSTATEGENERATOR'),
    );
    final ev = hiddenFieldValue(html, '__EVENTVALIDATION');
    if (ev.isNotEmpty) fields['__EVENTVALIDATION'] = ev;
    fields['__VIEWSTATEENCRYPTED'] = '';
    return fields;
  }

  static bool _isDisabled(String rowHtml, String suffix) =>
      inputBySuffix(rowHtml, suffix)?.disabled ?? false;

  static bool _sameDate(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static String _dateKey(DateTime date) =>
      '${date.year}-${date.month}-${date.day}';
}
