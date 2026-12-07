/// Safe validation and process-level launching of external HTTP/HTTPS URLs.
///
/// Never invokes `cmd.exe` on Windows, eliminating shell metacharacter
/// injection risks (`&`, `|`, `^`, `%`, quotes).
library;

import 'dart:io';

typedef ExternalProcessRunner =
    Future<void> Function(String executable, List<String> arguments);

final RegExp _forbiddenUrlChars = RegExp(r'''[\x00-\x20\x7F"'`\\<>|^]''');

/// Validates an external URL and returns the parsed [Uri] if safe, else `null`.
///
/// Only `http` and `https` schemes with a non-empty host, no userinfo (`@`),
/// and no whitespace, control characters, or shell-breaking characters are
/// permitted.
Uri? validateExternalUrl(String rawUrl) {
  if (rawUrl.isEmpty) return null;
  if (_forbiddenUrlChars.hasMatch(rawUrl)) return null;

  final uri = Uri.tryParse(rawUrl);
  if (uri == null) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  if (uri.userInfo.isNotEmpty) return null;
  return uri;
}

/// Builds the OS-specific process command and argument list for opening [uri].
({String executable, List<String> arguments})? buildExternalUrlCommand(
  Uri uri, {
  String? operatingSystem,
}) {
  final os = operatingSystem ?? Platform.operatingSystem;
  final url = uri.toString();
  switch (os) {
    case 'windows':
      return (
        executable: 'rundll32.exe',
        arguments: ['url.dll,FileProtocolHandler', url],
      );
    case 'macos':
      return (executable: 'open', arguments: [url]);
    case 'linux':
      return (executable: 'xdg-open', arguments: [url]);
    default:
      return null;
  }
}

/// Validates [rawUrl] and launches it via a shell-free OS command.
Future<bool> launchExternalUrl(
  String rawUrl, {
  String? operatingSystem,
  ExternalProcessRunner? runner,
}) async {
  final uri = validateExternalUrl(rawUrl);
  if (uri == null) return false;
  final cmd = buildExternalUrlCommand(uri, operatingSystem: operatingSystem);
  if (cmd == null) return false;

  try {
    if (runner != null) {
      await runner(cmd.executable, cmd.arguments);
    } else {
      await Process.start(
        cmd.executable,
        cmd.arguments,
        mode: ProcessStartMode.detached,
      );
    }
    return true;
  } catch (_) {
    return false;
  }
}
