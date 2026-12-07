/// HTML parsing helpers for the Cullinan portal.
///
/// Backed by `package:html` (HTML5 DOM parser) with a tiny bounded `identical`
/// DOM cache so multi-pass extraction over the same page or table row pays the
/// parse cost only once while staying immune to regex attribute-order/quoting
/// quirks.
library;

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// A parsed `<select>`.
class ParsedSelect {
  const ParsedSelect({
    required this.name,
    required this.options,
    this.selectedValue,
  });

  final String name;
  final List<ParsedOption> options;

  /// The value of the option marked `selected`, when there is one.
  final String? selectedValue;

  /// The option with the given value, or null.
  ParsedOption? optionWithValue(String value) {
    for (final option in options) {
      if (option.value == value) return option;
    }
    return null;
  }

  /// The selected option, or `null` when none is explicitly marked selected.
  ParsedOption? get selected =>
      selectedValue != null ? optionWithValue(selectedValue!) : null;
}

class ParsedOption {
  const ParsedOption({required this.value, required this.text});

  final String value;
  final String text;
}

/// A parsed `<tr>`.
class ParsedRow {
  const ParsedRow({required this.cells, required this.raw});

  final List<String> cells;
  final String raw;

  /// Cell [index], or an empty string when the row is short.
  String cell(int index) => index < cells.length ? cells[index] : '';
}

/// The status the portal renders in a grid row's status cell.
///
/// The grid's last column carries a small icon whose `src` says what the row
/// is. Four are in use, and the distinction matters because a checked
/// checkbox is NOT the same as a held meal: the portal echoes back the
/// checkbox state it was posted, so a row can render `checked` while
/// carrying no reservation at all (F13).
///
/// | icon | meaning | held? |
/// |---|---|---|
/// | `AcceptGreen16` | «رزرو شده» — reserved | yes |
/// | `lockAcceptGreen24` | «رزرو شده، خورده نشده، غیرفعال» — reserved, and locked | yes |
/// | `Token_Eating20` | «خورده شده» — the meal was **eaten** | yes |
/// | `Eating16` | «خورده شده» — the meal was **eaten** | yes |
/// | `lock24` | «غیرفعال» — locked, and not reserved | no |
///
/// An eaten meal **is** held: it was charged, and the money moved. The
/// portal renders it with a different icon, but it is the same commitment.
class RowStatus {
  const RowStatus({
    this.held = false,
    this.locked = false,
    this.consumed = false,
  });

  /// The row carries no status icon, or one that means nothing to us.
  static const RowStatus none = RowStatus();

  /// The row is a genuine reservation.
  final bool held;

  /// The row's date is past its cutoff, so it cannot be changed.
  final bool locked;

  /// The meal has been collected / eaten at the cafeteria turns.
  final bool consumed;
}

final RegExp _whitespacePattern = RegExp(r'[\s\u00A0]+');
final RegExp _hasTablePattern = RegExp(r'<table\b', caseSensitive: false);
final RegExp _hasTrPattern = RegExp(r'<tr\b', caseSensitive: false);
final RegExp _hasCellPattern = RegExp(r'<t[dh]\b', caseSensitive: false);
final RegExp _hasSelectPattern = RegExp(r'<select\b', caseSensitive: false);
final RegExp _hasOptionPattern = RegExp(r'<option\b', caseSensitive: false);

final RegExp _amountPattern = RegExp(r'([-−]?[\d۰-۹][\d۰-۹\s٬,]*)\s*ریال');
final RegExp _digitsPattern = RegExp(r'[-−]?[\d۰-۹][\d۰-۹\s٬,]*');
final RegExp _trailingPunctPattern = RegExp(r'[\s٬,]+$');

const int _maxDomCacheEntries = 32;

class _DomCacheEntry {
  const _DomCacheEntry(this.html, this.root);

  final String html;
  final dom.Element root;
}

final List<_DomCacheEntry> _domCache = <_DomCacheEntry>[];

dom.Element _domRoot(String html) {
  if (html.trimLeft().isEmpty) return dom.Element.tag('div');
  for (var i = _domCache.length - 1; i >= 0; i--) {
    if (identical(_domCache[i].html, html)) {
      return _domCache[i].root;
    }
  }
  final parsed = _parseRoot(html);
  _primeCache(html, parsed);
  return parsed;
}

void _primeCache(String html, dom.Element root) {
  if (html.isEmpty) return;
  for (var i = _domCache.length - 1; i >= 0; i--) {
    if (identical(_domCache[i].html, html)) return;
  }
  if (_domCache.length >= _maxDomCacheEntries) {
    _domCache.removeAt(0);
  }
  _domCache.add(_DomCacheEntry(html, root));
}

dom.Element _parseRoot(String html) {
  if (html.trimLeft().isEmpty) return dom.Element.tag('div');

  if (_hasCellPattern.hasMatch(html) &&
      !_hasTrPattern.hasMatch(html) &&
      !_hasTablePattern.hasMatch(html)) {
    final fragment = html_parser.parseFragment(html, container: 'tr');
    final tr = dom.Element.tag('tr');
    tr.nodes.addAll(fragment.nodes.toList(growable: false));
    return tr;
  }

  if (_hasTrPattern.hasMatch(html) && !_hasTablePattern.hasMatch(html)) {
    final fragment = html_parser.parseFragment(html, container: 'tbody');
    final tbody = dom.Element.tag('tbody');
    tbody.nodes.addAll(fragment.nodes.toList(growable: false));
    return tbody;
  }

  if (_hasOptionPattern.hasMatch(html) && !_hasSelectPattern.hasMatch(html)) {
    final fragment = html_parser.parseFragment(html, container: 'select');
    final select = dom.Element.tag('select');
    select.nodes.addAll(fragment.nodes.toList(growable: false));
    return select;
  }

  return html_parser.parse(html).documentElement ?? dom.Element.tag('div');
}

String _normalizedText(dom.Node node) {
  final buffer = StringBuffer();
  _collectNormalizedText(node, buffer);
  return buffer.toString().replaceAll(_whitespacePattern, ' ').trim();
}

void _collectNormalizedText(dom.Node node, StringBuffer buffer) {
  for (final child in node.nodes) {
    if (child is dom.Text) {
      buffer.write(child.data);
    } else if (child is dom.Element) {
      buffer.write(' ');
      _collectNormalizedText(child, buffer);
      buffer.write(' ');
    }
  }
}

Iterable<dom.Element> _directTableRows(dom.Element table) sync* {
  for (final child in table.children) {
    final tag = child.localName;
    if (tag == 'tr') {
      yield child;
    } else if (tag == 'tbody' || tag == 'thead' || tag == 'tfoot') {
      for (final row in child.children) {
        if (row.localName == 'tr') {
          yield row;
        }
      }
    }
  }
}

/// The status of a grid row, read from its status icon.
///
/// Returns [RowStatus.none] when the row carries no status icon, which is
/// what an ordinary, unbooked row looks like.
RowStatus rowStatus(String rowHtml) {
  final root = _domRoot(rowHtml);
  dom.Element? statusImg;
  for (final img in root.querySelectorAll('img')) {
    if (img.id.contains('imgStaus')) {
      statusImg = img;
      break;
    }
  }
  if (statusImg == null) return RowStatus.none;

  final meta = statusImg.attributes.values.join(' ');
  if (meta.contains('Token_Eating20') ||
      meta.contains('Eating16') ||
      (meta.contains('خورده شده') && !meta.contains('خورده نشده'))) {
    // Eaten / Consumed — charged, locked, and collected.
    return const RowStatus(held: true, locked: true, consumed: true);
  }
  if (meta.contains('lockAcceptGreen24')) {
    return const RowStatus(held: true, locked: true);
  }
  if (meta.contains('AcceptGreen') || meta.contains('رزرو شده')) {
    return const RowStatus(held: true);
  }
  if (meta.contains('lock24')) {
    return const RowStatus(locked: true);
  }
  return RowStatus.none;
}

/// A parsed `<input>`.
class ParsedInput {
  const ParsedInput({
    required this.name,
    required this.id,
    required this.type,
    required this.value,
    required this.checked,
    required this.disabled,
  });

  final String name;
  final String id;
  final String type;
  final String value;
  final bool checked;
  final bool disabled;
}

/// Extracts the value of an input by id or name.
String hiddenFieldValue(String html, String nameOrId) {
  final allInputs = _domRoot(html).querySelectorAll('input');
  for (final input in allInputs) {
    if (input.id == nameOrId) {
      return input.attributes['value'] ?? '';
    }
  }
  for (final input in allInputs) {
    if (input.attributes['name'] == nameOrId) {
      return input.attributes['value'] ?? '';
    }
  }
  return '';
}

/// Extracts the text of a `<textarea>` by id or name.
String textareaValue(String html, String nameOrId) {
  final textareas = _domRoot(html).querySelectorAll('textarea');
  for (final textarea in textareas) {
    if (textarea.id == nameOrId) {
      return textarea.text.trim();
    }
  }
  for (final textarea in textareas) {
    if (textarea.attributes['name'] == nameOrId) {
      return textarea.text.trim();
    }
  }
  return '';
}

/// Extracts the text of a `<label>` by id.
String? labelText(String html, String id) {
  for (final label in _domRoot(html).querySelectorAll('label')) {
    if (label.id == id) {
      final text = _normalizedText(label);
      return text.isEmpty ? null : text;
    }
  }
  return null;
}

/// Extracts the text of any label/span/div/td element whose id ends with [id].
String? elementText(String html, String id) {
  for (final element in _domRoot(html).querySelectorAll('label, span, div, td')) {
    if (element.id.endsWith(id)) {
      final text = _normalizedText(element);
      return text.isEmpty ? null : text;
    }
  }
  return null;
}

/// Every `<select>` in [html].
List<ParsedSelect> selects(String html) {
  final out = <ParsedSelect>[];
  for (final select in _domRoot(html).querySelectorAll('select')) {
    final name = select.attributes['name'] ?? '';
    final options = <ParsedOption>[];
    String? selected;

    for (final option in select.querySelectorAll('option')) {
      final value = option.attributes['value'];
      final text = _normalizedText(option);
      final optionValue = value ?? text;
      options.add(ParsedOption(value: optionValue, text: text));
      if (option.attributes.containsKey('selected') && selected == null) {
        selected = optionValue;
      }
    }

    out.add(
      ParsedSelect(name: name, options: options, selectedValue: selected),
    );
  }
  return out;
}

/// The `<select>` whose name ends with [suffix].
ParsedSelect? selectBySuffix(String html, String suffix) {
  for (final select in selects(html)) {
    if (select.name.endsWith(suffix)) return select;
  }
  return null;
}

/// Every `<select>` whose name ends with [suffix].
List<ParsedSelect> selectsBySuffix(String html, String suffix) =>
    selects(html).where((s) => s.name.endsWith(suffix)).toList();

/// The rows of the `<table>` whose id ends with [tableIdSuffix].
List<ParsedRow> tableRows(String html, String tableIdSuffix) {
  dom.Element? table;
  for (final candidate in _domRoot(html).querySelectorAll('table')) {
    if (candidate.id.endsWith(tableIdSuffix)) {
      table = candidate;
      break;
    }
  }
  if (table == null) return const [];

  final rows = <ParsedRow>[];
  for (final tr in _directTableRows(table)) {
    final raw = tr.innerHtml;
    _primeCache(raw, tr);
    final cells = <String>[];
    for (final child in tr.children) {
      if (child.localName == 'td') {
        cells.add(_normalizedText(child));
      }
    }
    rows.add(ParsedRow(cells: cells, raw: raw));
  }
  return rows;
}

/// The `<input>` elements inside [html].
List<ParsedInput> inputs(String html) {
  final out = <ParsedInput>[];
  for (final input in _domRoot(html).querySelectorAll('input')) {
    final attrs = input.attributes;
    out.add(
      ParsedInput(
        name: attrs['name'] ?? '',
        id: attrs['id'] ?? '',
        type: (attrs['type'] ?? 'text').toLowerCase(),
        value: attrs['value'] ?? '',
        checked: attrs.containsKey('checked'),
        disabled: attrs.containsKey('disabled'),
      ),
    );
  }
  return out;
}

/// The first `<input>` whose name ends with [suffix].
ParsedInput? inputBySuffix(String html, String suffix) {
  for (final input in inputs(html)) {
    if (input.name.endsWith(suffix)) return input;
  }
  return null;
}

/// Strips tags, decodes entities, and collapses whitespace.
///
/// Handles the Persian text the portal serves, which is RTL and often padded
/// with non-breaking spaces.
String stripTags(String html) {
  if (!html.contains('<') && !html.contains('&')) {
    return html.replaceAll(_whitespacePattern, ' ').trim();
  }
  return _normalizedText(_domRoot(html));
}

/// Parses a Rial amount, tolerating separators and Persian digits.
///
/// The portal writes `225,000 ريال`; the value we need is the integer.
///
/// Only the *last* number in the string is the price. A dish name may carry
/// digits of its own — `تخم مرغ2عدد/نان/چای/قند 150000 ریال` — and reading
/// every digit in the string would make that dish cost 2,150,000 Rial instead
/// of 150,000. The currency word marks the amount when it is there; without
/// it, the amount is the last number the string carries.
int? parseRial(String text) {
  final source = _amountIn(text) ?? _lastNumberIn(text);
  if (source == null) return null;

  // A leading minus is a **negative** amount, not punctuation. The portal
  // shows an overdrawn balance with one, and dropping it would turn a debt
  // into a positive balance that approves a booking it cannot pay for.
  final negative = source.startsWith('-') || source.startsWith('−');

  final buffer = StringBuffer();
  for (final rune in source.runes) {
    if (rune >= 0x06F0 && rune <= 0x06F9) {
      // Persian digit -> ASCII.
      buffer.writeCharCode(rune - 0x06F0 + 0x30);
    } else if (rune >= 0x30 && rune <= 0x39) {
      buffer.writeCharCode(rune);
    }
    // Separators and the sign are dropped.
  }
  final digits = buffer.toString();
  if (digits.isEmpty) return null;
  final value = int.tryParse(digits);
  if (value == null) return null;
  return negative ? -value : value;
}

/// The number immediately before the currency word, if there is one.
///
/// The word the portal writes the price with is matched here, so the amount
/// can be told apart from the digits in a dish's own name. That is parsing
/// portal text, never displaying an amount.
String? _amountIn(String text) => _amountPattern.firstMatch(text)?.group(1);

/// The last run of digits in the string.
String? _lastNumberIn(String text) {
  final matches = _digitsPattern.allMatches(text).toList();
  if (matches.isEmpty) return null;

  final last = matches.last.group(0)!;
  // A trailing separator or space is not part of the number.
  return last.trim().replaceFirst(_trailingPunctPattern, '');
}
