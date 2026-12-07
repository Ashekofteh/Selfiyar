/// Parsing for `ForgotReceipt.aspx` forgot-card slip issuance and quota checks.
library;

import '../../../core/meal/models.dart';
import '../../../core/portal/portal.dart';
import '../../../transport/html_parsing.dart';
import 'reservation_parser.dart';

/// Parses `ForgotReceipt.aspx` forms, quotas, confirmation buttons, and slips.
abstract final class CullinanReceiptParser {
  static final RegExp _codeRegex = RegExp(
    r'(?:کد\s*فیش\s*(?:فراموشی)?|شماره\s*فیش|کد\s*رهگیری|کد\s*رسید|کد\s*فراموشی|کد\s*ژتون|ژتون\s*(?:موقت)?|توکن|کد(?!\s*(?:ملی|دانشجوی[یی]|پرسنلی)))[^0-9۰-۹:\r\n]*[:=]?\s*([0-9۰-۹]{3,10})',
  );

  /// Form data for requesting a forgot receipt on `ForgotReceipt.aspx`.
  static Map<String, String> forgotReceiptFormBody(
    String html, {
    required String jalaliDate,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
  }) {
    final viewState = hiddenFieldValue(html, '__VIEWSTATE');
    final viewStateGen = hiddenFieldValue(html, '__VIEWSTATEGENERATOR');
    final eventValidation = hiddenFieldValue(html, '__EVENTVALIDATION');

    final btnMatch =
        RegExp(
          r'''name=["']([^"']*btnOk[^"']*)["'][^>]*value=["']([^"']*)["']''',
          caseSensitive: false,
        ).firstMatch(html) ??
        RegExp(
          r'''value=["']([^"']*)["'][^>]*name=["']([^"']*btnOk[^"']*)["']''',
          caseSensitive: false,
        ).firstMatch(html);

    final btnName = btnMatch != null
        ? (btnMatch.group(1)!.contains('btnOk')
              ? btnMatch.group(1)!
              : btnMatch.group(2)!)
        : r'ctl00$cphMain$btnOk';
    final btnVal = btnMatch != null
        ? (btnMatch.group(1)!.contains('btnOk')
              ? btnMatch.group(2)!
              : btnMatch.group(1)!)
        : 'تأیید';

    return <String, String>{
      '__VIEWSTATE': viewState,
      '__VIEWSTATEGENERATOR': viewStateGen,
      if (eventValidation.isNotEmpty) '__EVENTVALIDATION': eventValidation,
      '__VIEWSTATEENCRYPTED': '',
      '__EVENTTARGET': '',
      '__EVENTARGUMENT': '',
      r'ctl00$cphMain$txtDate': jalaliDate,
      r'ctl00$cphMain$drpReserveType': reserveType.value.toString(),
      r'ctl00$cphMain$drpFoodType': switch (slot) {
        MealSlot.breakfast => '1',
        MealSlot.lunch => '2',
        MealSlot.dinner => '3',
      },
      btnName: btnVal,
    };
  }

  /// Parses the agreement/confirm button appearing on `ForgotReceipt.aspx` after step 1.
  static ({String name, String value, bool isEventTarget})?
  parseForgotReceiptAgreeButton(String html) {
    for (final inp in inputs(html)) {
      if (inp.disabled) continue;
      final val = inp.value.trim();
      final lowerVal = val.toLowerCase();
      final lowerName = inp.name.toLowerCase();
      final lowerId = inp.id.toLowerCase();

      if (lowerVal.contains('انصراف') ||
          lowerVal.contains('بازگشت') ||
          lowerName.contains('cancel') ||
          lowerId.contains('cancel')) {
        continue;
      }

      if (val.contains('موافق')) {
        return (name: inp.name, value: inp.value, isEventTarget: false);
      }

      if (lowerName.contains('agree') ||
          lowerName.contains('confirm') ||
          lowerName.contains('accept') ||
          lowerName.contains('btnyes') ||
          lowerId.contains('agree') ||
          lowerId.contains('confirm') ||
          lowerId.contains('accept')) {
        return (
          name: inp.name,
          value: inp.value.isNotEmpty ? inp.value : 'موافقم',
          isEventTarget: false,
        );
      }
    }

    final buttonPattern = RegExp(
      r'<button([^>]*)>([\s\S]*?)<\/button>',
      caseSensitive: false,
    );
    for (final match in buttonPattern.allMatches(html)) {
      final attrs = match.group(1)!;
      final text = stripTags(match.group(2)!);
      final name =
          RegExp(
            r'''name=["']([^"']+)["']''',
            caseSensitive: false,
          ).firstMatch(attrs)?.group(1) ??
          '';
      final id =
          RegExp(
            r'''id=["']([^"']+)["']''',
            caseSensitive: false,
          ).firstMatch(attrs)?.group(1) ??
          '';
      final val =
          RegExp(
            r'''value=["']([^"']+)["']''',
            caseSensitive: false,
          ).firstMatch(attrs)?.group(1) ??
          '';
      final disabled = RegExp(
        r'''disabled''',
        caseSensitive: false,
      ).hasMatch(attrs);
      if (disabled) continue;

      if (text.contains('انصراف') ||
          text.contains('بازگشت') ||
          val.contains('انصراف') ||
          val.contains('بازگشت') ||
          name.toLowerCase().contains('cancel') ||
          id.toLowerCase().contains('cancel')) {
        continue;
      }

      final postBackTarget = RegExp(r'''__doPostBack\s*\(\s*['"]([^'"]+)['"]''')
          .firstMatch(attrs)
          ?.group(1);

      if (text.contains('موافق') || val.contains('موافق')) {
        if (postBackTarget != null) {
          return (
            name: postBackTarget,
            value: val.isNotEmpty ? val : text,
            isEventTarget: true,
          );
        }
        return (
          name: name.isNotEmpty ? name : id,
          value: val.isNotEmpty ? val : text,
          isEventTarget: false,
        );
      }

      final lowerName = name.toLowerCase();
      final lowerId = id.toLowerCase();
      if (lowerName.contains('agree') ||
          lowerName.contains('confirm') ||
          lowerName.contains('accept') ||
          lowerId.contains('agree') ||
          lowerId.contains('confirm') ||
          lowerId.contains('accept')) {
        if (postBackTarget != null) {
          return (
            name: postBackTarget,
            value: val.isNotEmpty ? val : text,
            isEventTarget: true,
          );
        }
        return (
          name: name.isNotEmpty ? name : id,
          value: val.isNotEmpty ? val : text,
          isEventTarget: false,
        );
      }
    }

    final linkPattern = RegExp(
      r'''<a[^>]*href=["']javascript:(?:__doPostBack|WebForm_DoPostBackWithOptions\s*\(\s*new\s*WebForm_PostBackOptions)\s*\(\s*(?:&quot;|['"])([^'"&]+)(?:&quot;|['"])[^>]*>([\s\S]*?)<\/a>''',
      caseSensitive: false,
    );
    for (final match in linkPattern.allMatches(html)) {
      final target = match.group(1)!;
      final text = stripTags(match.group(2)!);
      final lowerTarget = target.toLowerCase();

      if (text.contains('انصراف') ||
          text.contains('بازگشت') ||
          lowerTarget.contains('cancel')) {
        continue;
      }

      if (text.contains('موافق') ||
          lowerTarget.contains('agree') ||
          lowerTarget.contains('confirm') ||
          lowerTarget.contains('accept')) {
        return (
          name: target,
          value: text.isNotEmpty ? text : 'موافقم',
          isEventTarget: true,
        );
      }
    }

    return null;
  }

  /// Extracts the status of step 1 on `ForgotReceipt.aspx`.
  static ({bool isQuotaExceeded, String? refusalReason, int? usedCount})
  parseForgotReceiptStep1Status(String html) {
    final cleanHtml = html
        .replaceAll(
          RegExp(
            r'توجه\s*[-:]\s*گرفتن\s*فیش\s*فراموشی\s*تا\s*سقف[\s\S]*?(?:غیرفعال\s*می\s*گردد|درخواست\s*درماه)',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(
          RegExp(
            r'<[^>]*id="[^"]*messageBox[^"]*"[^>]*>[\s\S]*?<\/(?:div|label|span|p)>',
            caseSensitive: false,
          ),
          '',
        );

    final toastrMatch =
        RegExp(
          r'''toastr\.(?:error|warning|info|success)\s*\(\s*['"]([^'"]+)['"]''',
        ).firstMatch(cleanHtml) ??
        RegExp(r'''scriptToast\s*\(\s*['"][^'"]*['"]\s*,\s*['"]([^'"]+)['"]''')
            .firstMatch(cleanHtml);
    final notificationText = toastrMatch?.group(1)!.trim();

    final alertText =
        (elementText(cleanHtml, 'cphMain_alertBoxValue') ??
                labelText(cleanHtml, 'cphMain_alertBoxValue') ??
                elementText(cleanHtml, 'cphMain_lblMessage') ??
                elementText(cleanHtml, 'cphMain_lblError') ??
                elementText(cleanHtml, 'cphMain_lblInfo'))
            ?.trim();

    final searchScope =
        '${notificationText ?? ''} ${alertText ?? ''} ${stripTags(cleanHtml)}';
    final usedCount = _extractUsedCount(searchScope);

    final isQuotaExceeded =
        (usedCount != null && usedCount >= 2) ||
        searchScope.contains('شما دو فیش خود را دریافت کرده اید') ||
        searchScope.contains('شما دو فیش خود را دریافت کرده‌اید') ||
        searchScope.contains('شما ۲ فیش خود را دریافت کرده') ||
        searchScope.contains('شما 2 فیش خود را دریافت کرده') ||
        searchScope.contains('تعداد درخواست در ماه بیش از سقف مجاز است') ||
        searchScope.contains('بیش از سقف مجاز') ||
        searchScope.contains('اتمام سقف');

    String? refusalReason;
    if (isQuotaExceeded) {
      refusalReason = (alertText != null && alertText.isNotEmpty)
          ? alertText
          : (notificationText != null && notificationText.isNotEmpty)
          ? notificationText
          : 'شما دو فیش خود را دریافت کرده‌اید و سقف مجاز دریافت فیش فراموشی (۲ بار در ماه) برای این وعده به پایان رسیده است.';
    } else {
      for (final text in [alertText, notificationText]) {
        if (text != null && text.isNotEmpty) {
          final hasRefusalWord =
              text.contains('خطا') ||
              text.contains('غیرفعال') ||
              text.contains('یافت نشد') ||
              text.contains('مقدور') ||
              text.contains('مجاز') ||
              text.contains('نمی باشد') ||
              text.contains('امکان پذیر نیست') ||
              text.contains('به پایان رسیده');
          if (hasRefusalWord) {
            refusalReason = text;
            break;
          }
        }
      }
    }

    return (
      isQuotaExceeded: isQuotaExceeded,
      refusalReason: refusalReason,
      usedCount: usedCount,
    );
  }

  /// Form body for submitting step 2 ("موافقم") of forgot receipt.
  static Map<String, String> forgotReceiptStep2FormBody(
    String html, {
    required ({String name, String value, bool isEventTarget}) button,
    required String jalaliDate,
    required MealSlot slot,
    ReserveType reserveType = ReserveType.weekly,
  }) {
    final body = CullinanReservationParser.extractAllFormFields(html);
    body[r'ctl00$cphMain$txtDate'] = jalaliDate;
    body[r'ctl00$cphMain$drpReserveType'] = reserveType.value.toString();
    body[r'ctl00$cphMain$drpFoodType'] = switch (slot) {
      MealSlot.breakfast => '1',
      MealSlot.lunch => '2',
      MealSlot.dinner => '3',
    };

    for (final inp in inputs(html)) {
      final lowerName = inp.name.toLowerCase();
      final lowerId = inp.id.toLowerCase();
      if (inp.type == 'checkbox' &&
          (lowerName.contains('agree') ||
              lowerId.contains('agree') ||
              lowerName.contains('confirm') ||
              lowerId.contains('confirm'))) {
        body[inp.name] = 'on';
      }
    }

    if (button.isEventTarget) {
      body['__EVENTTARGET'] = button.name;
      body['__EVENTARGUMENT'] = '';
    } else {
      body[button.name] = button.value;
      body.putIfAbsent('__EVENTTARGET', () => '');
      body.putIfAbsent('__EVENTARGUMENT', () => '');
    }

    return body;
  }

  /// Parses the response of a `ForgotReceipt.aspx` submission.
  static ForgotReceiptOutcome parseForgotReceiptOutcome(
    String html, {
    required DateTime date,
    required MealSlot slot,
  }) {
    if (html.contains('id="txtUsername"') || html.contains('ورود به سامانه')) {
      return const ForgotReceiptRefused(
        'نشست کاربری منقضی شده است. لطفاً مجدداً وارد شوید.',
      );
    }

    final toastrMatch =
        RegExp(
          r'''toastr\.(?:error|warning|info|success)\s*\(\s*['"]([^'"]+)['"]''',
        ).firstMatch(html) ??
        RegExp(r'''scriptToast\s*\(\s*['"][^'"]*['"]\s*,\s*['"]([^'"]+)['"]''')
            .firstMatch(html);
    if (toastrMatch != null) {
      final classified = _classifyReceiptMessage(
        toastrMatch.group(1)!.trim(),
        date: date,
        slot: slot,
      );
      if (classified != null) return classified;
    }

    final alert =
        elementText(html, 'cphMain_alertBoxValue') ??
        labelText(html, 'cphMain_alertBoxValue') ??
        elementText(html, 'cphMain_lblMessage') ??
        elementText(html, 'cphMain_lblError');

    if (alert != null && alert.trim().isNotEmpty) {
      final classified = _classifyReceiptMessage(
        alert.trim(),
        date: date,
        slot: slot,
      );
      if (classified != null) return classified;
    }

    final cleanBody = html
        .replaceAll(
          RegExp(r'<script\b[\s\S]*?<\/script>', caseSensitive: false),
          ' ',
        )
        .replaceAll(
          RegExp(r'<style\b[\s\S]*?<\/style>', caseSensitive: false),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'توجه\s*[-:]\s*گرفتن\s*فیش\s*فراموشی\s*تا\s*سقف[\s\S]*?(?:غیرفعال\s*می\s*گردد|درخواست\s*درماه)',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'<[^>]*id="[^"]*messageBox[^"]*"[^>]*>[\s\S]*?<\/(?:div|label|span|p)>',
            caseSensitive: false,
          ),
          ' ',
        );
    final textOnly = stripTags(cleanBody);

    final fallbackMatch = RegExp(
      r'(?:کد\s*فیش\s*(?:فراموشی)?|شماره\s*فیش|کد\s*رهگیری|کد\s*رسید|کد\s*فراموشی|کد\s*ژتون|ژتون\s*(?:موقت)?)[^0-9۰-۹\r\n]{0,20}[:=-]?\s*([0-9۰-۹]{3,10})',
    ).firstMatch(textOnly);

    if (fallbackMatch != null) {
      final used = _extractUsedCount(textOnly);
      return ForgotReceiptSucceeded(
        date: date,
        slot: slot,
        code: _toAsciiDigits(fallbackMatch.group(1)!),
        message: 'فیش فراموشی با موفقیت دریافت شد.',
        quotaRemaining: used == null ? null : (2 - used).clamp(0, 2),
      );
    }

    if (alert != null && alert.trim().isNotEmpty) {
      return ForgotReceiptRefused(alert.trim());
    }

    return const ForgotReceiptAmbiguous(
      'درخواستی از سمت سامانه دانشگاه ثبت نشد. دریافت فیش فقط در روز توزیع و در ساعات مجاز (ناهار ۹:۰۰ تا ۱۵:۳۰، شام و صبحانه ۱۶:۳۰ تا ۲۰:۳۰) امکان‌پذیر است.',
    );
  }

  static ForgotReceiptOutcome? _classifyReceiptMessage(
    String text, {
    required DateTime date,
    required MealSlot slot,
  }) {
    final hasExplicitError =
        text.contains('خطا') ||
        text.contains('غیرفعال') ||
        text.contains('یافت نشد') ||
        text.contains('امکان پذیر نیست') ||
        text.contains('مقدور نمی باشد');

    final codeMatch = _codeRegex.firstMatch(text);
    if (codeMatch != null && !hasExplicitError) {
      final used = _extractUsedCount(text);
      return ForgotReceiptSucceeded(
        date: date,
        slot: slot,
        code: _toAsciiDigits(codeMatch.group(1)!),
        message: text,
        quotaRemaining: used == null ? null : (2 - used).clamp(0, 2),
      );
    }

    final hasRefusalWord =
        hasExplicitError ||
        text.contains('مقدور') ||
        text.contains('مجاز') ||
        text.contains('نمی باشد') ||
        text.contains('به پایان رسیده') ||
        text.contains('دو فیش') ||
        text.contains('۲ فیش') ||
        text.contains('2 فیش') ||
        text.contains('بیش از سقف');

    if (hasRefusalWord) {
      return ForgotReceiptRefused(text);
    }
    return null;
  }

  static int? _extractUsedCount(String text) {
    final countMatch = RegExp(
      r'(?:تعداد\s*فیش(?:‌های|های)?\s*(?:فراموشی\s*)?(?:استفاده|دریافت)?\s*شده[^\d:۰-۹]*[:=]?\s*|تعداد\s*(?:فیش|دریافت|استفاده)[^\d:۰-۹]*[:=]?\s*)([0-9۰-۹]+|صفر|یک|دو)',
    ).firstMatch(text);

    if (countMatch != null) {
      final token = countMatch.group(1)!;
      if (token == 'صفر') return 0;
      if (token == 'یک') return 1;
      if (token == 'دو') return 2;
      return int.tryParse(_toAsciiDigits(token));
    }

    if (RegExp(r'شما\s*(?:دو|۲|2)\s*فیش\s*(?:خود\s*را\s*)?دریافت')
        .hasMatch(text)) {
      return 2;
    }
    if (RegExp(r'شما\s*(?:یک|۱|1)\s*فیش\s*(?:خود\s*را\s*)?دریافت')
        .hasMatch(text)) {
      return 1;
    }
    if (RegExp(r'شما\s*(?:صفر|۰|0)\s*فیش\s*(?:خود\s*را\s*)?دریافت')
        .hasMatch(text)) {
      return 0;
    }
    return null;
  }

  static String _toAsciiDigits(String str) => str
      .replaceAllMapped(
        RegExp(r'[۰-۹]'),
        (m) => '${m.group(0)!.codeUnitAt(0) - 0x06F0}',
      )
      .replaceAllMapped(
        RegExp(r'[٠-٩]'),
        (m) => '${m.group(0)!.codeUnitAt(0) - 0x0660}',
      );
}
