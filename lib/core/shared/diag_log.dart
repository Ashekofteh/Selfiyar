/// Pure-Dart, zero-PII diagnostic ring buffer for troubleshooting failures.
///
/// Kept in `lib/core` with zero Flutter or `dart:io` dependencies so domain and
/// platform services can record structured error codes without adding overhead
/// on normal execution paths or leaking sensitive student/payment data.
library;

import 'dart:collection';

/// One structured diagnostic event stored in [DiagLog].
class DiagEntry {
  const DiagEntry({
    required this.atUtc,
    required this.area,
    required this.code,
    this.detail,
  });

  final DateTime atUtc;
  final String area;
  final String code;
  final String? detail;

  /// Formats this entry as a single plain-text diagnostic line.
  String formatLine() {
    final base = '[${atUtc.toUtc().toIso8601String()}] $area/$code';
    final d = detail;
    if (d == null || d.isEmpty) return base;
    return '$base ($d)';
  }
}

/// Fixed-capacity in-memory ring buffer of sanitized diagnostic events.
class DiagLog {
  DiagLog({this.maxEntries = 200, DateTime Function()? now})
    : assert(maxEntries > 0, 'maxEntries must be positive'),
      _now = now ?? (() => DateTime.now().toUtc());

  /// Maximum retained events before the oldest entry is evicted.
  final int maxEntries;

  final DateTime Function() _now;
  final Queue<DiagEntry> _entries = Queue<DiagEntry>();

  static final RegExp _authHeaderPattern = RegExp(
    r'\b(?:set-cookie|cookie|authorization)\s*[:=]\s*(?:(?:bearer|basic)\s+)?[^\s;,]+',
    caseSensitive: false,
  );
  static final RegExp _aspNetTokenPattern = RegExp(
    r'\b(?:asp\.net_sessionid|__antixsrftoken|__viewstate|__eventvalidation)\s*=\s*[^\s;&,"'
    "'"
    r']+',
    caseSensitive: false,
  );
  static final RegExp _secretFieldPattern = RegExp(
    r'\b(?:password|passwd|pwd|pass|cvv2?|pin2?|otp|secret|token|studentid|username)\s*[:=]\s*[^\s;,&,"'
    "'"
    r']+',
    caseSensitive: false,
  );
  static final RegExp _panPattern = RegExp(
    r'(?<![0-9A-Fa-f:])(?:\d{4}[ -]?){3}\d{4}(?![0-9A-Fa-f:])',
  );
  static final RegExp _longDigitsPattern = RegExp(
    r'(?<![0-9A-Fa-f:-])\d{8,15}(?![0-9A-Fa-f:-])',
  );

  /// Current number of buffered entries.
  int get length => _entries.length;

  /// Whether no entries have been recorded yet.
  bool get isEmpty => _entries.isEmpty;

  /// Unmodifiable snapshot of buffered entries, oldest first.
  List<DiagEntry> get entries => List.unmodifiable(_entries);

  /// Removes all buffered entries.
  void clear() => _entries.clear();

  /// Records a diagnostic event, evicting the oldest entry if full.
  void record({required String area, required String code, String? detail}) {
    final normalizedArea = area.trim().isEmpty ? 'unknown' : area.trim();
    final normalizedCode = code.trim().isEmpty ? 'unknown' : code.trim();
    String? sanitized;
    if (detail != null) {
      final cleaned = sanitizeDetail(detail, maxLength: 360);
      if (cleaned.isNotEmpty) {
        sanitized = cleaned;
      }
    }

    while (_entries.length >= maxEntries) {
      _entries.removeFirst();
    }
    _entries.addLast(
      DiagEntry(
        atUtc: _now().toUtc(),
        area: normalizedArea,
        code: normalizedCode,
        detail: sanitized,
      ),
    );
  }

  /// Collapses whitespace, redacts credentials/tokens/PANs/IDs, and caps length.
  static String sanitizeDetail(String raw, {int maxLength = 360}) {
    var cleaned = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isEmpty || maxLength <= 0) return '';

    cleaned = cleaned.replaceAll(_authHeaderPattern, '[REDACTED_AUTH]');
    cleaned = cleaned.replaceAll(_aspNetTokenPattern, '[REDACTED_TOKEN]');
    cleaned = cleaned.replaceAll(_secretFieldPattern, '[REDACTED_SECRET]');
    cleaned = cleaned.replaceAll(_panPattern, '[REDACTED_PAN]');
    cleaned = cleaned.replaceAll(_longDigitsPattern, '[REDACTED_ID]');

    if (cleaned.length > maxLength) {
      return maxLength == 1 ? '…' : '${cleaned.substring(0, maxLength - 1)}…';
    }
    return cleaned;
  }

  /// Formats a PII-free multi-line report suitable for bug reports.
  String formatReport({
    required String appVersion,
    required int buildNumber,
    String? platform,
    String? tlsSummary,
  }) {
    final normalizedPlatform = (platform == null || platform.trim().isEmpty)
        ? 'unknown'
        : platform.trim();
    final normalizedTls = (tlsSummary == null || tlsSummary.trim().isEmpty)
        ? 'none'
        : sanitizeDetail(tlsSummary, maxLength: 500);

    final buf = StringBuffer()
      ..writeln('Selfiyar Diagnostic Report (No PII)')
      ..writeln('App: $appVersion+$buildNumber')
      ..writeln('Platform: $normalizedPlatform')
      ..writeln('Generated (UTC): ${_now().toUtc().toIso8601String()}')
      ..writeln('TLS: $normalizedTls')
      ..writeln('Events (${_entries.length}/$maxEntries):');

    if (_entries.isEmpty) {
      buf.write('- (no diagnostic events recorded)');
    } else {
      final list = _entries.toList(growable: false);
      for (var i = 0; i < list.length; i++) {
        if (i > 0) buf.writeln();
        buf.write('- ${list[i].formatLine()}');
      }
    }
    return buf.toString();
  }
}
