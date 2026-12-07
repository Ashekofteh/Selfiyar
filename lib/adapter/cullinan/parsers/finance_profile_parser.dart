/// Parsing for transaction history (`MyTransaction.aspx`), internet payments
/// (`MyePayList.aspx`), and authenticated student profile names.
library;

import '../../../core/finance/top_up.dart';
import '../../../core/meal/models.dart';
import '../../../core/portal/portal.dart';
import '../../../transport/html_parsing.dart';

/// Parses `MyTransaction.aspx`, `MyePayList.aspx`, and profile headers.
abstract final class CullinanFinanceProfileParser {
  static const Map<String, MealSlot> _ledgerSlots = {
    'صبحانه': MealSlot.breakfast,
    'ناهار': MealSlot.lunch,
    'شام': MealSlot.dinner,
  };

  static final RegExp _userPrefixPattern = RegExp(r'^کاربر\s*:\s*');
  static final RegExp _trailingDigitsPattern = RegExp(r'\s*\d+\s*$');

  /// Parses the transaction ledger (`MyTransaction.aspx`).
  static List<Transaction> parseTransactions(
    String html, {
    AccountId accountId = '',
  }) {
    final out = <Transaction>[];

    final detailIds = RegExp(r'id="(cphMain_grdContent_grdDetail_\d+)"')
        .allMatches(html)
        .map((m) => m.group(1)!)
        .toList();

    for (final id in detailIds) {
      out.addAll(_transactionRows(tableRows(html, id), accountId));
    }

    if (out.isEmpty) {
      out.addAll(_transactionRows(tableRows(html, 'grdContent'), accountId));
    }

    return out;
  }

  static List<Transaction> _transactionRows(
    List<ParsedRow> rows,
    AccountId accountId,
  ) {
    final out = <Transaction>[];

    for (final row in rows) {
      final cells = row.cells;
      if (cells.length < 7) continue;
      if (cells[0].trim().isEmpty) continue;

      out.add(
        Transaction(
          accountId: accountId,
          type: cells[0].trim(),
          foodName: cells[1].trim(),
          slot: _ledgerSlots[cells[2].trim()],
          weekday: cells[3].trim(),
          date: cells[4].trim(),
          count: int.tryParse(cells[5].trim()) ?? 0,
          amountRial: parseRial(cells[6]) ?? 0,
        ),
      );
    }

    return out;
  }

  /// Parses the internet-payment list (`MyePayList.aspx`).
  static List<TopUpPayment> parseTopUpPayments(String html) {
    final rows = tableRows(html, 'grdContent');
    if (rows.isEmpty) return const [];

    final out = <TopUpPayment>[];

    for (final row in rows) {
      final cells = row.cells;
      final raw = row.raw;
      if (cells.length < 8) continue;

      if (int.tryParse(cells[0].trim()) == null) continue;

      final amount = parseRial(cells[3]);
      if (amount == null || amount <= 0) continue;

      final hasVerifyButton =
          (RegExp(
                r'<input[^>]*(?:name="[^"]*(?:imgbtnVerify|btnVerify|imgVerify|btnInquiry|btnCheck|imgbtnCheck|lnkVerify)"|value="استعلام"|title="استعلام")[^>]*>',
                caseSensitive: false,
              ).hasMatch(raw) ||
              RegExp(
                r'''<a[^>]*href=["']javascript:(?:__doPostBack|WebForm_DoPostBackWithOptions)[^>]*>(?:(?!</a>).)*استعلام''',
                caseSensitive: false,
              ).hasMatch(raw) ||
              RegExp(
                r'''<a[^>]*href=["']javascript:(?:__doPostBack|WebForm_DoPostBackWithOptions)\([^"']*(?:Verify|Inquiry|Check|Estelam)''',
                caseSensitive: false,
              ).hasMatch(raw)) &&
          !raw.contains('disabled="disabled"') &&
          !raw.contains('aspNetDisabled');

      out.add(
        TopUpPayment(
          amountRial: amount,
          status: _topUpStatus(
            raw,
            cells[7].trim(),
            hasVerifyButton: hasVerifyButton,
          ),
          paidAtJalali: _emptyToNull(cells[2].trim()),
          invoiceNumber: _emptyToNull(cells[4].trim()),
          bank: _emptyToNull(cells[6].trim()),
          message: _emptyToNull(cells[7].trim()),
          hasVerifyButton: hasVerifyButton,
        ),
      );
    }

    return out;
  }

  /// Parses the student's name from an authenticated page.
  static String? parseProfileName(String html) {
    final divUser = elementText(html, 'divUsername');
    if (divUser != null && divUser.trim().isNotEmpty) {
      return divUser.trim();
    }

    final raw =
        labelText(html, 'cphMain_titleBoxValue') ??
        elementText(html, 'titleBoxValue');
    if (raw == null || raw.trim().isEmpty) return null;

    return extractStudentName(raw);
  }

  /// Extracts the student's name from a header string such as
  /// `"کاربر: علی محمدی - 401000000"`.
  static String? extractStudentName(String text) {
    var cleaned = text.trim();
    cleaned = cleaned.replaceFirst(_userPrefixPattern, '').trim();
    if (cleaned.isEmpty) return null;
    final dashIndex = cleaned.lastIndexOf('-');
    if (dashIndex != -1) {
      final namePart = cleaned.substring(0, dashIndex).trim();
      if (namePart.isNotEmpty) return namePart;
    }
    cleaned = cleaned.replaceAll(_trailingDigitsPattern, '').trim();
    return cleaned.isNotEmpty ? cleaned : null;
  }

  static TopUpStatus _topUpStatus(
    String rowHtml,
    String message, {
    bool hasVerifyButton = false,
  }) {
    final icon = RegExp(
      r'<img[^>]*src="([^"]*)"',
      dotAll: true,
    ).firstMatch(rowHtml)?.group(1)?.toLowerCase();

    if (icon != null) {
      if (icon.contains('accept')) return TopUpStatus.paid;
      if (icon.contains('cancel')) {
        return hasVerifyButton ? TopUpStatus.pending : TopUpStatus.failed;
      }
    }

    if (message.contains('موفق')) return TopUpStatus.paid;
    if (message.contains('خطا') || message.contains('ناموفق')) {
      return hasVerifyButton ? TopUpStatus.pending : TopUpStatus.failed;
    }
    if (message.isEmpty) return TopUpStatus.pending;

    return hasVerifyButton ? TopUpStatus.pending : TopUpStatus.unknown;
  }

  static String? _emptyToNull(String value) =>
      value.isEmpty || value == '-' ? null : value;
}
