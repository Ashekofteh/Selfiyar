/// Host and callback URL classification helpers for Sekaad, Shaparak banks,
/// and the university ePay portal.
library;

/// Returns true when [host] belongs to Sekaad's intermediary gateway domain.
bool isSekaadGatewayHost(String host) {
  final normalized = host.trim().toLowerCase();
  return normalized == 'sekaad.ir' || normalized.endsWith('.sekaad.ir');
}

/// Returns true when [url] points to a Sekaad intermediary gateway page.
bool isSekaadGatewayUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.host.isEmpty) return false;
  return isSekaadGatewayHost(uri.host);
}

/// Returns true when [url] is a Sekaad post-bank callback or resume page.
bool isSekaadReturnUrl(String url) {
  if (!isSekaadGatewayUrl(url)) return false;
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return false;
  final path = uri.path.toLowerCase();
  return path.contains('/callback') || uri.queryParameters.containsKey('resume');
}

/// Returns true when [url] points back to the university portal callback/host.
bool isPortalCallbackUrl(String url, {required String portalHost}) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return false;
  final host = uri.host.toLowerCase();
  final normalizedPortalHost = portalHost.trim().toLowerCase();
  final path = uri.path.toLowerCase();
  return (normalizedPortalHost.isNotEmpty && host == normalizedPortalHost) ||
      host.endsWith('.uk.ac.ir') ||
      host == 'uk.ac.ir' ||
      path.contains('epay_callback') ||
      path.contains('myepay');
}

/// Returns true when [url] is a bank payment page rather than Sekaad or portal.
bool isBankPaymentPageUrl(String url, {required String portalHost}) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return false;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return false;
  final host = uri.host.toLowerCase();
  if (host.isEmpty) return false;
  if (isSekaadGatewayHost(host)) return false;
  if (isPortalCallbackUrl(trimmed, portalHost: portalHost)) return false;
  return true;
}
