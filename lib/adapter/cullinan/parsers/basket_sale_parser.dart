/// Parsing for `FoodBasketSale.aspx` meal resale and cancellation flows.
library;

import '../../../core/meal/models.dart';
import '../../../core/portal/portal.dart';
import '../../../transport/html_parsing.dart';
import 'reservation_parser.dart';

/// Parses `FoodBasketSale.aspx` controls, alerts, and builds WebForms bodies.
abstract final class CullinanBasketSaleParser {
  static final RegExp _disabledAttrPattern = RegExp(
    r'\bdisabled\b',
    caseSensitive: false,
  );
  static final RegExp _inputTagPattern = RegExp(
    r'<input[^>]+>',
    caseSensitive: false,
  );
  static final RegExp _buttonTagPattern = RegExp(
    r'<button[^>]*>([\s\S]*?)<\/button>',
    caseSensitive: false,
  );
  static final RegExp _linkButtonPattern = RegExp(
    r'''<a[^>]*href=["']javascript:(?:__doPostBack|WebForm_DoPostBackWithOptions)\s*\(\s*(?:&quot;|['"])([^'"&]+)(?:&quot;|['"])[^>]*>([\s\S]*?)<\/a>''',
    caseSensitive: false,
  );

  /// Extracts the reload button ("بارگذاری غذا") on `FoodBasketSale.aspx`.
  static ({String name, String value, bool isEventTarget})
  parseSaleReloadButton(String html) {
    return _findActionButton(
          html,
          matchesText: (text) => text.contains('بارگذاری'),
          defaultName: r'ctl00$cphMain$btnFoodReload',
          defaultValue: 'بارگذاری غذا',
        ) ??
        (
          name: r'ctl00$cphMain$btnFoodReload',
          value: 'بارگذاری غذا',
          isEventTarget: false,
        );
  }

  /// Extracts the submit button for selling a meal on `FoodBasketSale.aspx`.
  static ({String name, String value, bool isEventTarget})?
  parseSaleSubmitButton(String html) {
    return _findActionButton(
      html,
      matchesText: (text) => text.contains('فروش') && !text.contains('بارگذاری'),
      defaultName: r'ctl00$cphMain$btnFoodSell',
      defaultValue: 'فروش به سبد غذا',
      fallbackInputPattern: RegExp(
        r'''<input[^>]*name=["']([^"']*(?:btnFoodSell|btnSell|btnFoodBasketSale|btnFoodSave|btnConfirmSell)[^"']*)["'][^>]*>''',
        caseSensitive: false,
      ),
    );
  }

  /// Extracts the cancel button for withdrawing a sale listing on `FoodBasketSale.aspx`.
  static ({String name, String value, bool isEventTarget})?
  parseSaleCancelButton(String html) {
    return _findActionButton(
      html,
      matchesText: (text) =>
          text.contains('انصراف') ||
          text.contains('حذف') ||
          text.contains('لغو'),
      defaultName: r'ctl00$cphMain$btnCancel',
      defaultValue: 'انصراف',
      fallbackInputPattern: RegExp(
        r'''<input[^>]*name=["']([^"']*(?:btnDelete|btnCancel|btnFoodDelete|btnFoodCancel|btnCancelSale)[^"']*)["'][^>]*>''',
        caseSensitive: false,
      ),
    );
  }

  /// The form fields for listing a meal for sale on `FoodBasketSale.aspx` (Step 1 reload).
  static Map<String, String> saleFormBody(
    String html, {
    required String jalaliDate,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
  }) {
    final body = _baseSaleBody(
      html,
      jalaliDate: jalaliDate,
      slot: slot,
      reserveType: reserveType,
    );
    final reloadBtn = parseSaleReloadButton(html);
    if (reloadBtn.isEventTarget) {
      body['__EVENTTARGET'] = reloadBtn.name;
      body['__EVENTARGUMENT'] = '';
    } else {
      body[reloadBtn.name] = reloadBtn.value;
      body['__EVENTTARGET'] = '';
      body['__EVENTARGUMENT'] = '';
    }
    return body;
  }

  /// Alias for Step 1 reload body on `FoodBasketSale.aspx`.
  static Map<String, String> saleReloadFormBody(
    String html, {
    required String jalaliDate,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
  }) => saleFormBody(
    html,
    jalaliDate: jalaliDate,
    slot: slot,
    reserveType: reserveType,
  );

  /// Form fields for Step 2: Confirming sale or cancellation on `FoodBasketSale.aspx`.
  static Map<String, String> saleConfirmFormBody(
    String html, {
    required String jalaliDate,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
    required String buttonName,
    required String buttonValue,
    bool isEventTarget = false,
  }) {
    final body = _baseSaleBody(
      html,
      jalaliDate: jalaliDate,
      slot: slot,
      reserveType: reserveType,
    );

    for (final inp in inputs(html)) {
      final lowerName = inp.name.toLowerCase();
      final lowerId = inp.id.toLowerCase();
      if (inp.type == 'checkbox' &&
          (lowerName.contains('agree') ||
              lowerId.contains('agree') ||
              lowerName.contains('confirm') ||
              lowerId.contains('confirm') ||
              lowerName.contains('accept') ||
              lowerId.contains('accept'))) {
        body[inp.name] = 'on';
      }
    }

    if (isEventTarget) {
      body['__EVENTTARGET'] = buttonName;
      body['__EVENTARGUMENT'] = '';
    } else {
      body[buttonName] = buttonValue;
      body['__EVENTTARGET'] = '';
      body['__EVENTARGUMENT'] = '';
    }
    return body;
  }

  /// Form fields for withdrawing a meal listing on `FoodBasketSale.aspx`.
  static Map<String, String> saleCancelFormBody(
    String html, {
    required String jalaliDate,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
  }) {
    final cancelBtn = parseSaleCancelButton(html);
    return saleConfirmFormBody(
      html,
      jalaliDate: jalaliDate,
      slot: slot,
      reserveType: reserveType,
      buttonName: cancelBtn?.name ?? r'ctl00$cphMain$btnCancel',
      buttonValue: cancelBtn?.value ?? 'انصراف',
      isEventTarget: cancelBtn?.isEventTarget ?? false,
    );
  }

  /// Whether `FoodBasketSale.aspx` shows the meal as listed for sale.
  static bool isListedInBasketOnPage(String html) {
    if (parseSaleCancelButton(html) != null) return true;
    return html.contains('در سبد فروش قرار دارد') ||
        html.contains('برای فروش در سبد قرار گرفته') ||
        (html.contains('در سبد فروش') &&
            !html.contains('خارج شد') &&
            !html.contains('حذف شد') &&
            !html.contains('موفق'));
  }

  /// Whether `FoodBasketSale.aspx` shows the meal as reserved and not yet listed.
  static bool isReservedNotForSaleOnPage(String html) {
    if (parseSaleSubmitButton(html) != null) return true;
    return html.contains('این غذا رزرو شده است') &&
        !html.contains('برای فروش در سبد قرار گرفته');
  }

  /// The alert message shown on `FoodBasketSale.aspx`, if any.
  static String? parseSaleAlert(String html) {
    final toastMatch =
        RegExp(
          r'''toastr\.(?:error|warning|info|success)\s*\(\s*['"]([^'"]+)['"]''',
          caseSensitive: false,
        ).firstMatch(html) ??
        RegExp(
          r'''scriptToast\s*\(\s*['"][^'"]*['"]\s*,\s*['"]([^'"]+)['"]''',
          caseSensitive: false,
        ).firstMatch(html) ??
        RegExp(
          r'''scriptToast\s*\(\s*['"]([^'"]+)['"]''',
          caseSensitive: false,
        ).firstMatch(html);
    if (toastMatch != null) {
      final text = toastMatch.group(1)?.trim();
      if (text != null && text.isNotEmpty) return text;
    }

    final alertJsMatch = RegExp(
      r'''alert\s*\(\s*["']([^"']+)["']\s*\)''',
      caseSensitive: false,
    ).firstMatch(html);
    if (alertJsMatch != null) {
      final text = alertJsMatch.group(1)?.trim();
      if (text != null && text.isNotEmpty) return text;
    }

    final boxText =
        labelText(html, 'cphMain_alertBoxValue') ??
        elementText(html, 'cphMain_alertBoxValue') ??
        elementText(html, 'cphMain_lblMessage') ??
        elementText(html, 'cphMain_lblError') ??
        elementText(html, 'cphMain_titleBoxValue');
    if (boxText != null && boxText.trim().isNotEmpty) {
      return boxText.trim();
    }

    return null;
  }

  static Map<String, String> _baseSaleBody(
    String html, {
    required String jalaliDate,
    required MealSlot slot,
    required ReserveType reserveType,
  }) {
    final body = CullinanReservationParser.extractAllFormFields(html);
    body[r'ctl00$cphMain$txtDate'] = jalaliDate;
    final effectiveValue = reserveType == ReserveType.foodBasket
        ? '0'
        : reserveType.value.toString();
    body[r'ctl00$cphMain$drpReserveType'] = effectiveValue;
    body[r'ctl00$cphMain$drpFoodType'] = switch (slot) {
      MealSlot.breakfast => '1',
      MealSlot.lunch => '2',
      MealSlot.dinner => '3',
    };
    return body;
  }

  static ({String name, String value, bool isEventTarget})? _findActionButton(
    String html, {
    required bool Function(String text) matchesText,
    required String defaultName,
    required String defaultValue,
    RegExp? fallbackInputPattern,
  }) {
    for (final m in _inputTagPattern.allMatches(html)) {
      final tag = m.group(0)!;
      if (_isDisabledTag(tag)) continue;
      final val = _attr(tag, 'value');
      final name = _attr(tag, 'name');
      if (val != null && matchesText(val)) {
        return (
          name: name ?? defaultName,
          value: val,
          isEventTarget: false,
        );
      }
    }

    for (final m in _buttonTagPattern.allMatches(html)) {
      final tag = m.group(0)!;
      if (_isDisabledTag(tag)) continue;
      if (matchesText(m.group(1)!)) {
        return (
          name: _attr(tag, 'name') ?? defaultName,
          value: defaultValue,
          isEventTarget: false,
        );
      }
    }

    for (final m in _linkButtonPattern.allMatches(html)) {
      final tag = m.group(0)!;
      if (_isDisabledTag(tag)) continue;
      final target = m.group(1)!;
      final text = m.group(2)!;
      if (matchesText(text)) {
        return (name: target, value: defaultValue, isEventTarget: true);
      }
    }

    if (fallbackInputPattern != null) {
      final nameMatch = fallbackInputPattern.firstMatch(html);
      if (nameMatch != null) {
        final tag = nameMatch.group(0)!;
        if (!_isDisabledTag(tag)) {
          return (
            name: nameMatch.group(1)!,
            value: _attr(tag, 'value') ?? defaultValue,
            isEventTarget: false,
          );
        }
      }
    }

    return null;
  }

  static bool _isDisabledTag(String tag) =>
      _disabledAttrPattern.hasMatch(tag) || tag.contains('aspNetDisabled');

  static String? _attr(String tag, String name) {
    final m = RegExp(
      '$name\\s*=\\s*["\']([^"\']*)["\']',
      caseSensitive: false,
    ).firstMatch(tag);
    return m?.group(1);
  }
}
