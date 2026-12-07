/// The `/MyCullinan/MyMessage.aspx` page: mandatory portal announcements.
///
/// When the university posts a new announcement (`اطلاعیه جدید`), the portal
/// locks the student's session to `/MyCullinan/MyMessage.aspx` and redirects
/// every authenticated request there until the student opens every unread
/// announcement row (`imgbtnMessageText`), which reveals its text in
/// `<p id="cphMain_pMessage">` and marks it read on the server.
library;

import '../../core/auth/session_manager.dart' show LoginRejectedException;
import '../../core/portal/portal.dart';
import '../../transport/html_parsing.dart';
import 'cullinan_forms.dart';
import 'cullinan_parser.dart';

/// A single row from `cphMain_grdContent` on `MyMessage.aspx`.
class ParsedPortalMessageRow {
  const ParsedPortalMessageRow({
    required this.title,
    required this.buttonName,
    required this.sentDate,
    required this.sentTime,
    required this.readDate,
    required this.readTime,
    required this.isUnread,
  });

  final String title;
  final String buttonName;
  final String sentDate;
  final String sentTime;
  final String readDate;
  final String readTime;
  final bool isUnread;

  /// Stable key for tracking which rows we already clicked in one unlock pass.
  String get rowKey => '$title|$sentDate|$sentTime|$buttonName';
}

/// Reads and acknowledges mandatory announcements on `/MyCullinan/MyMessage.aspx`.
class CullinanMessages extends CullinanArea {
  CullinanMessages({required super.transport, required super.clock});

  static const int _maxMessagesPerUnlock = 10;
  static const int _maxPagesPerUnlock = 10;

  static final RegExp _tableStartPattern = RegExp(
    r'''<table[^>]*id=["']?[^"'>]*grdContent["']?[^>]*>''',
    caseSensitive: false,
  );
  static final RegExp _trPattern = RegExp(r'<tr[^>]*>(.*?)</tr>', dotAll: true);
  static final RegExp _tdPattern = RegExp(r'<td[^>]*>(.*?)</td>', dotAll: true);
  static final RegExp _messageButtonTagPattern = RegExp(
    r'<input[^>]*imgbtnMessageText[^>]*>',
    caseSensitive: false,
  );
  static final RegExp _imageInputTagPattern = RegExp(
    r'''<input[^>]*type\s*=\s*["']?image["']?[^>]*>''',
    caseSensitive: false,
  );
  static final RegExp _nameAttrPattern = RegExp(
    r'''\bname\s*=\s*(?:"([^"]*)"|'([^']*)')''',
    caseSensitive: false,
  );
  static final RegExp _pMessagePattern = RegExp(
    r'''<p[^>]*id=["']?[^"'>]*pMessage["']?[^>]*>(.*?)</p>''',
    caseSensitive: false,
    dotAll: true,
  );
  static final RegExp _dialogMessagePattern = RegExp(
    r'''<div[^>]*id=["']?dialog-message["']?[^>]*>(.*?)</div>''',
    caseSensitive: false,
    dotAll: true,
  );
  static final RegExp _brPattern = RegExp(r'<br\s*/?>', caseSensitive: false);
  static final RegExp _blockClosePattern = RegExp(
    r'</(?:p|div|li|tr|h[1-6])>',
    caseSensitive: false,
  );
  static final RegExp _cellClosePattern = RegExp(
    r'</t[dh]>',
    caseSensitive: false,
  );
  static final RegExp _tagPattern = RegExp(r'<[^>]*>');
  static final RegExp _numericDecEntityPattern = RegExp(r'&#(\d+);');
  static final RegExp _numericHexEntityPattern = RegExp(
    r'&#x([0-9a-fA-F]+);',
    caseSensitive: false,
  );
  static final RegExp _pagerLinkPattern = RegExp(
    r'''__doPostBack\s*\(\s*(?:&#39;|&apos;|['"])([^'"&]*grdContent)(?:&#39;|&apos;|['"])\s*,\s*(?:&#39;|&apos;|['"])(Page\$\d+)(?:&#39;|&apos;|['"])\s*\)''',
    caseSensitive: false,
  );

  /// Parses all message rows in `cphMain_grdContent` on `MyMessage.aspx`.
  ///
  /// Ignores the header row and any nested `PagerStyle` table rows.
  static List<ParsedPortalMessageRow> parseMessageRows(String html) {
    final tableMatch = _tableStartPattern.firstMatch(html);
    if (tableMatch == null) return const [];

    final endForm = html.indexOf('</form>', tableMatch.end);
    final gridSlice = endForm > tableMatch.end
        ? html.substring(tableMatch.end, endForm)
        : html.substring(tableMatch.end);

    final out = <ParsedPortalMessageRow>[];
    for (final rowMatch in _trPattern.allMatches(gridSlice)) {
      final rawRow = rowMatch.group(1)!;
      final rawCells = _tdPattern
          .allMatches(rawRow)
          .map((m) => m.group(1)!)
          .toList();
      if (rawCells.length < 8) continue;

      final buttonName = _extractMessageButtonName(rawCells[2]);
      if (buttonName == null || buttonName.isEmpty) continue;

      final title = _cleanPlainText(rawCells[1]);
      final sentDate = _cleanPlainText(rawCells[3]);
      final sentTime = _cleanPlainText(rawCells[4]);
      final statusHtml = rawCells[5];
      final readDate = _cleanPlainText(rawCells[6]);
      final readTime = _cleanPlainText(rawCells[7]);

      final lowerStatus = statusHtml.toLowerCase();
      final hasImg = lowerStatus.contains('<img');
      final hasOpenIcon = lowerStatus.contains('msgopen');
      final hasReadStamp =
          _hasConcreteStamp(readDate) || _hasConcreteStamp(readTime);
      final isUnread = !hasReadStamp || (hasImg && !hasOpenIcon);

      out.add(
        ParsedPortalMessageRow(
          title: title,
          buttonName: buttonName,
          sentDate: sentDate,
          sentTime: sentTime,
          readDate: readDate,
          readTime: readTime,
          isUnread: isUnread,
        ),
      );
    }
    return out;
  }

  /// Extracts and formats the full announcement text from `<p id="cphMain_pMessage">`.
  ///
  /// Preserves paragraph and `<br/>` line breaks instead of collapsing them.
  static String? parseMessageBody(String html) {
    final pMatch = _pMessagePattern.firstMatch(html);
    final primary = pMatch == null ? '' : _cleanMultilineHtml(pMatch.group(1)!);
    if (primary.isNotEmpty) return primary;

    final dialogMatch = _dialogMessagePattern.firstMatch(html);
    if (dialogMatch == null) return null;
    final fallback = _cleanMultilineHtml(dialogMatch.group(1)!);
    return fallback.isEmpty ? null : fallback;
  }

  /// Extracts WebForms pager postback targets (e.g. `Page$2`) from [html].
  static List<({String eventTarget, String eventArgument})> parsePagerLinks(
    String html,
  ) {
    final links = <({String eventTarget, String eventArgument})>[];
    final seen = <String>{};
    for (final match in _pagerLinkPattern.allMatches(html)) {
      final target = match.group(1)!.trim();
      final argument = match.group(2)!.trim();
      if (argument == r'Page$1') continue;
      if (seen.add(argument)) {
        links.add((eventTarget: target, eventArgument: argument));
      }
    }
    return links;
  }

  /// Convenience wrapper returning only the pager arguments (`Page$2`, ...).
  static List<String> parsePagerTargets(String html) =>
      parsePagerLinks(html).map((l) => l.eventArgument).toList();

  /// Whether the master-page navigation sidebar has been restored (unlocked).
  ///
  /// When locked to `MyMessage.aspx` due to unread mandatory notices, the
  /// portal hides the normal navigation menu links such as `Reservation.aspx`.
  static bool hasUnlockedMenu(String html) =>
      html.toLowerCase().contains('reservation.aspx');

  /// Fetches `/MyCullinan/MyMessage.aspx` and acknowledges any unread rows.
  Future<List<PortalMessage>> acknowledgeUnreadMessages(Session session) async {
    applySession(session);
    final initial = await transport.get(
      session.account,
      CullinanPaths.messages,
    );
    if (initial.looksLikeLoginPage) {
      throw const LoginRejectedException('نشست منقضی شده است.');
    }
    return acknowledgeUnreadFromHtml(session, initial.body);
  }

  /// Walks unread rows starting from an already-fetched `MyMessage.aspx`
  /// [initialHtml], opens each one to read its body and mark it read on the
  /// server, and reloads `MyMessage.aspx` between rows so ASP.NET updates state.
  Future<List<PortalMessage>> acknowledgeUnreadFromHtml(
    Session session,
    String initialHtml,
  ) async {
    applySession(session);

    final readMessages = <PortalMessage>[];
    final attemptedRows = <String>{};
    final exhaustedPages = <String>{};
    var currentPageArg = r'Page$1';
    var pageTurnCount = 0;
    var currentHtml = initialHtml;

    while (readMessages.length < _maxMessagesPerUnlock) {
      final rows = parseMessageRows(currentHtml);
      ParsedPortalMessageRow? nextUnread;
      for (final row in rows) {
        if (row.isUnread && !attemptedRows.contains(row.rowKey)) {
          nextUnread = row;
          break;
        }
      }

      if (nextUnread != null) {
        attemptedRows.add(nextUnread.rowKey);
        final opened = await _openRow(session, currentHtml, nextUnread);
        readMessages.add(opened.message);
        currentHtml = opened.refreshedHtml;
        currentPageArg = r'Page$1';
        continue;
      }

      exhaustedPages.add(currentPageArg);

      if (hasUnlockedMenu(currentHtml) ||
          pageTurnCount >= _maxPagesPerUnlock) {
        break;
      }

      final links = parsePagerLinks(currentHtml);
      ({String eventTarget, String eventArgument})? nextPage;
      for (final link in links) {
        if (!exhaustedPages.contains(link.eventArgument)) {
          nextPage = link;
          break;
        }
      }
      if (nextPage == null) break;

      currentPageArg = nextPage.eventArgument;
      pageTurnCount++;

      final pageBody = CullinanParser.extractAllFormFields(currentHtml)
        ..['__EVENTTARGET'] = nextPage.eventTarget
        ..['__EVENTARGUMENT'] = nextPage.eventArgument;

      final pageResp = await transport.post(
        session.account,
        CullinanPaths.messages,
        body: pageBody,
      );
      if (pageResp.looksLikeLoginPage) {
        throw const LoginRejectedException('نشست منقضی شده است.');
      }
      currentHtml = pageResp.body;
    }

    return readMessages;
  }

  Future<({PortalMessage message, String refreshedHtml})> _openRow(
    Session session,
    String pageHtml,
    ParsedPortalMessageRow row,
  ) async {
    final postBody = CullinanParser.extractAllFormFields(pageHtml)
      ..['${row.buttonName}.x'] = '10'
      ..['${row.buttonName}.y'] = '10'
      ..['__EVENTTARGET'] = ''
      ..['__EVENTARGUMENT'] = '';

    final postResp = await transport.post(
      session.account,
      CullinanPaths.messages,
      body: postBody,
    );
    if (postResp.looksLikeLoginPage) {
      throw const LoginRejectedException('نشست منقضی شده است.');
    }

    final parsedBody = parseMessageBody(postResp.body);
    final resolvedBody = (parsedBody != null && parsedBody.isNotEmpty)
        ? parsedBody
        : (row.title.isNotEmpty ? row.title : 'اطلاعیه سامانه');

    final message = PortalMessage(
      accountId: session.account,
      title: row.title,
      body: resolvedBody,
      sentDate: row.sentDate,
      sentTime: row.sentTime,
    );

    // Mirror showMessage()'s window.location.reload() so ASP.NET re-binds the
    // message grid and master-page menu with up-to-date read states.
    final refreshed = await transport.get(
      session.account,
      CullinanPaths.messages,
    );
    if (refreshed.looksLikeLoginPage) {
      throw const LoginRejectedException('نشست منقضی شده است.');
    }

    return (message: message, refreshedHtml: refreshed.body);
  }

  static String? _extractMessageButtonName(String cellHtml) {
    final tagMatch =
        _messageButtonTagPattern.firstMatch(cellHtml) ??
        _imageInputTagPattern.firstMatch(cellHtml);
    if (tagMatch == null) return null;
    final nameMatch = _nameAttrPattern.firstMatch(tagMatch.group(0)!);
    return nameMatch?.group(1) ?? nameMatch?.group(2);
  }

  static bool _hasConcreteStamp(String value) {
    final cleaned = value.trim();
    return cleaned.isNotEmpty &&
        cleaned != '-' &&
        cleaned != '—' &&
        cleaned != '–';
  }

  static String _cleanPlainText(String html) =>
      _decodeEntities(stripTags(html)).replaceAll(RegExp(r'\s+'), ' ').trim();

  static String _cleanMultilineHtml(String rawHtml) {
    final hasExplicitBreaks =
        _brPattern.hasMatch(rawHtml) || _blockClosePattern.hasMatch(rawHtml);
    var text = rawHtml.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (hasExplicitBreaks) {
      // Collapse source indentation/newlines inside <p> before re-inserting
      // intentional <br/> and block boundaries.
      text = text.replaceAll(RegExp(r'[ \t]*\n[ \t]*'), ' ');
    }
    text = text
        .replaceAll(_brPattern, '\n')
        .replaceAll(_blockClosePattern, '\n')
        .replaceAll(_cellClosePattern, ' ')
        .replaceAll(_tagPattern, '');
    text = _decodeEntities(text);

    final lines = text
        .split('\n')
        .map((line) => line.replaceAll(RegExp(r'[ \t\u00a0]+'), ' ').trim())
        .toList();

    final buffer = StringBuffer();
    var emptyRun = 0;
    for (final line in lines) {
      if (line.isEmpty) {
        if (buffer.isNotEmpty) emptyRun++;
      } else {
        if (buffer.isNotEmpty) {
          buffer.write(emptyRun > 0 ? '\n\n' : '\n');
        }
        emptyRun = 0;
        buffer.write(line);
      }
    }
    return buffer.toString().trim();
  }

  static String _decodeEntities(String input) {
    var out = input
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&zwnj;', '\u200c')
        .replaceAll('&rlm;', '\u200f')
        .replaceAll('&lrm;', '\u200e')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&laquo;', '«')
        .replaceAll('&raquo;', '»')
        .replaceAll('&ndash;', '–')
        .replaceAll('&mdash;', '—')
        .replaceAll('&amp;', '&');

    out = out.replaceAllMapped(_numericDecEntityPattern, (m) {
      final code = int.tryParse(m.group(1)!);
      return code == null ? m.group(0)! : String.fromCharCode(code);
    });
    out = out.replaceAllMapped(_numericHexEntityPattern, (m) {
      final code = int.tryParse(m.group(1)!, radix: 16);
      return code == null ? m.group(0)! : String.fromCharCode(code);
    });
    return out;
  }
}
