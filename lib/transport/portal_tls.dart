/// TLS configuration and zero-overhead failure diagnostics for portal HTTP.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Certum DV TLS G2 R39 CA intermediate certificate (valid 2024-06-18..2039-06-05).
/// SHA-256: 83:C0:A5:A7:68:44:C8:40:DF:AF:82:0F:FD:02:AD:F6:57:3A:26:82:3E:F6:AF:75:8A:33:84:A0:AC:04:40:83
const String kCertumIntermediateG2R39Pem = '''-----BEGIN CERTIFICATE-----
MIIGnTCCBIWgAwIBAgIRAKgt2eXcr98TIF5wBD5rlagwDQYJKoZIhvcNAQENBQAwejELMAkGA1UE
BhMCUEwxITAfBgNVBAoTGEFzc2VjbyBEYXRhIFN5c3RlbXMgUy5BLjEnMCUGA1UECxMeQ2VydHVt
IENlcnRpZmljYXRpb24gQXV0aG9yaXR5MR8wHQYDVQQDExZDZXJ0dW0gVHJ1c3RlZCBSb290IENB
MB4XDTI0MDYxODA3NDEyMloXDTM5MDYwNTA3NDEyMlowUjELMAkGA1UEBhMCUEwxITAfBgNVBAoM
GEFzc2VjbyBEYXRhIFN5c3RlbXMgUy5BLjEgMB4GA1UEAwwXQ2VydHVtIERWIFRMUyBHMiBSMzkg
Q0EwggIiMA0GCSqGSIb3DQEBAQUAA4ICDwAwggIKAoICAQCo52NXEXWoO2w6zQeBtNerd5ahhe8R
gM8XVpwGEFoovjHc4K+Cp3auUWVlt7/ARthJoxOttF+jaSrlSve9mWnmTJOo1QLuoOTWuZ9XUkMj
DG1ztTbFsgRqQyOtZsDqniHD79wqD49DQW4geVslp9/LiTQKUpPawtAwpBeoaRXL8RJ8xjNA+2bE
r6vesz2MEvvhpWBSWNAIR5O5YbiLztQ9KdOuBYS0CW59ptuCjg3AuLcp8aOjk9z/kJc8xKkO48hL
Tp+HpdHkuI+iFWZn0aCLlM/ngpdoBw+NGs6TMC8B6BcK7y/zl8FsNC4gE86Kfd8J9zWhCA7umHnB
XCSYCKRxH5o7DtoGiWXvcRKYpGtWt9czdUa1edSk5mTrwZGEXLAkX1ECiAq4GS5vEGjrEQ1ux8ma
g2LDh7ZnXdcyzkKZKGsx7uExe3Nx5gWWZMXFrZ5v+uxynKogHUY2vdIMB3dn9qRYwpzvn3msfBbk
RTAcS9eis1AY0Xxqlt3aXkVyqfKhdJxOPpzATM+Ve4jZSd1nLzEj+kFuHnv2jyOY3Vb35n3EmW8y
AwG1OWX/QnemMA5s2fZ+ZydHOTG4DkwXnaTrR/vUhM+FNywNUlvzYjcM6zt3Ysf9M1hK5PjUEKzs
Pf5BrIp0fs1zhlVC+cgBN2+JPtYwxP1nNpxwBgtIPoTk6wIDAQABo4IBRDCCAUAwcQYIKwYBBQUH
AQEEZTBjMDcGCCsGAQUFBzAChitodHRwOi8vc3ViY2EucmVwb3NpdG9yeS5jZXJ0dW0ucGwvY3Ry
Y2EuY2VyMCgGCCsGAQUFBzABhhxodHRwOi8vc3ViY2Eub2NzcC1jZXJ0dW0uY29tMB8GA1UdIwQY
MBaAFIz7HHW8AtOfTi5I2flgVKrEs0/6MBIGA1UdEwEB/wQIMAYBAf8CAQAwNQYDVR0fBC4wLDAq
oCigJoYkaHR0cDovL3N1YmNhLmNybC5jZXJ0dW0ucGwvY3RyY2EuY3JsMB0GA1UdJQQWMBQGCCsG
AQUFBwMCBggrBgEFBQcDATAOBgNVHQ8BAf8EBAMCAQYwEQYDVR0gBAowCDAGBgRVHSAAMB0GA1Ud
DgQWBBQzqHe3AThvXx8kJKIebBTjbiID3zANBgkqhkiG9w0BAQ0FAAOCAgEACDQ1ggBelZZ/NYs1
nFKWHnDrA8Y4pv0lvxLzSAC4ejGavMXqPTXHA+DEh9kHNd8tVlo24+6YN96Gspb1kMXRuuql23/6
R6Fpqg49dkQ1/DobsWvAHoYeZvsaAgaKRD3bvsAcB0JBhyBVT/88S9guDnS5YKMldiLMkVW1Nosk
d4dHEJ2mkJcVzJIJ0Y4johA1lC1JnZMjkB8ZTNIblkgJK6PqlhYkeMOkx+XbmUuUgh29T0sPne7/
V6PHnbEJIxUs40+iLCF0HrdqZypjvWQqpSmHRHI3UWVERDeERca0uJ3I+a5ER9vUL9u5ilGG4afy
x7QwzitBG+1rU3nRsHyZg6osILL/MWc0AbWJMyKzQ9Guj+uwq47h6BC9BsWF34pJeDC8EuN3HNxP
lSWSII9lOmwtipvq0EL1iocJhXdlsG+jIUVs/Sl/Um9JiZV+h/MoytnrPrWMIj+0zz6BdaPP2sT6
wcLzpnwYcE9FWSbQrzNpL283EOUkObjc8AIxICzPHGusF0IqsO+sj9XzvLThTjKfFlzx4NR8gbK7
m8sXq6cgP4UAtyvDswebFIRQiuhjqOT9G7+56+4zC0RaEZx/LwoFE+ObVXxX674szQvIc+7WPCoo
VsUbwZIikzJqZb4gJQ1OQx23CgyyYlsPHIDN8FpPkganuCwy++7umTkM7+Q=
-----END CERTIFICATE-----''';

/// Certum Trusted Root CA (valid 2018-03-16..2043-03-16).
/// SHA-256: FE:76:96:57:38:55:77:3E:37:A9:5E:7A:D4:D9:CC:96:C3:01:57:C1:5D:31:76:5B:A9:B1:57:04:E1:AE:78:FD
const String kCertumTrustedRootPem = '''-----BEGIN CERTIFICATE-----
MIIFwDCCA6igAwIBAgIQHr9ZULjJgDdMBvfrVU+17TANBgkqhkiG9w0BAQ0FADB6MQswCQYDVQQG
EwJQTDEhMB8GA1UEChMYQXNzZWNvIERhdGEgU3lzdGVtcyBTLkEuMScwJQYDVQQLEx5DZXJ0dW0g
Q2VydGlmaWNhdGlvbiBBdXRob3JpdHkxHzAdBgNVBAMTFkNlcnR1bSBUcnVzdGVkIFJvb3QgQ0Ew
HhcNMTgwMzE2MTIxMDEzWhcNNDMwMzE2MTIxMDEzWjB6MQswCQYDVQQGEwJQTDEhMB8GA1UEChMY
QXNzZWNvIERhdGEgU3lzdGVtcyBTLkEuMScwJQYDVQQLEx5DZXJ0dW0gQ2VydGlmaWNhdGlvbiBB
dXRob3JpdHkxHzAdBgNVBAMTFkNlcnR1bSBUcnVzdGVkIFJvb3QgQ0EwggIiMA0GCSqGSIb3DQEB
AQUAA4ICDwAwggIKAoICAQDRLY67tzbqbTeRn06TpwXkKQMlzhyC93yZn0EGze2jusDbCSzBfN8p
fktlL5On1AFrAygYo9idBcEq2EXxkd7fO9CAAozPOA/qp1x4EaTByIVcJdPTsuclzxFUl6s1wB52
HO8AU5853BSlLCIls3Jy/I2z5T4IHhQqNwuIPMqw9MjCoa68wb4pZ1Xi/K1ZXP69VyywkI3C7Te2
fJmItdUDmj0VDT06qKhF8JVOJVkdzZhpu9PMMsmN74H+rX2Ju7pgE8pllWeg8xn2A1bUatMn4qGt
g/BKEiJ3HAVz4hlxQsDsdUaakFjgao4rpUYwBI4Zshfjvqm6f1bxJAPXsiEodg42MEx51UGamqi4
NboMOvJEGyCI98Ul1z3G4z5D3Yf+xOr1Uz5MZf87Sst4WmsXXw3Hw09Omiqi7VdNIuJGmj8PkTQk
fVXjjJU30xrwCSss0smNtA0Aq2cpKNgB9RkEth2+dv5yXMSFytKAQd8FqKPVhJBPC/PgP5sZ0jeJ
P/J7UhyM9uH3PAeXjA6iWYEMspA90+NZRu0PqafegGtaqge2Gcu8V/OXIXoMsSt0Puvap2ctTMSY
njYJdmZm/Bo/6khUHL4wvYBQv3y1zgD2DGHZ5yQD4OMBgQ692IU0iL2yNqh7XAjlRICMb/gv1SHK
HRzQ+8S1h9E6Tsd2tTVItQIDAQABo0IwQDAPBgNVHRMBAf8EBTADAQH/MB0GA1UdDgQWBBSM+xx1
vALTn04uSNn5YFSqxLNP+jAOBgNVHQ8BAf8EBAMCAQYwDQYJKoZIhvcNAQENBQADggIBAEii1QAL
LtA/vBzVtVRJHlpr9OTy4EA34MwUe7nJ+jW1dReTagVphZzNTxl4WxmB82M+w85bj/UvXgF2Ez8s
ALnNllI5SW0ETsXpD4YN4fqzX4IS8TrOZgYkNCvozMrnadyHncI013nR03e4qllY/p0m+jiGPp2K
h2RX5Rc64vmNueMzeMGQ2Ljdt4NR5MTMI9UGfOZR0800McD2RrsLrfw9EAUqO0qRJe6M1ISHgCq8
CYyqOhNf6DR5UMEQGfnTKB7U0VEwKbOukGfWHwpjscWpxkIxYxeU72nLL/qMFH3EQxiJ2fAyQOaA
4kZf5ePBAFmo+eggvIksDkc0C+pXwlM2/KfUrzHN/gLldfq5Jwn58/U7yn2fqSLLiMmq0Uc9Nneo
WWRrJ8/vJ8HjJLWG965+Mk2weWjROeiQWMODvA8s1pfrzgzhIMfatz7DP78v3DSk+yshzWePS/Tj
6tQ/50+6uaWTRRxmHyH6ZF5v4HaUMst19W7l9o/HuKTMqJZ9ZPskWkoDbGs4xugDQ5r3V7mzKWmT
OPQD8rv7gmsHINFSH5pkAnuYZttcTVoP0ISVoDwUQwbKytu4QTbaakRnh6+v40URFWkIsr4WOZck
bxJF0WddCajJFdr60qZfE2Efv4WstK2tBZQIgx51F9NxO5NQI1mg7TyRVJ12AMXDuDjb
-----END CERTIFICATE-----''';

/// PII-free details captured only when BoringSSL rejects a server certificate.
class TlsFailureDiagnostic {
  const TlsFailureDiagnostic({
    required this.host,
    required this.port,
    required this.subject,
    required this.issuer,
    required this.sha256Fingerprint,
    required this.startValidity,
    required this.endValidity,
    required this.observedAtUtc,
  });

  final String host;
  final int port;
  final String subject;
  final String issuer;
  final String sha256Fingerprint;
  final DateTime startValidity;
  final DateTime endValidity;
  final DateTime observedAtUtc;

  /// Formats a concise diagnostic summary without sensitive data.
  String toDiagnosticSummary() =>
      'TLS_REJECTED host=$host:$port sha256=$sha256Fingerprint '
      'subject="$subject" issuer="$issuer" '
      'valid=${startValidity.toUtc().toIso8601String()}..${endValidity.toUtc().toIso8601String()}';
}

/// Computes uppercase colon-separated SHA-256 fingerprint of DER bytes.
String sha256CertFingerprint(Uint8List derBytes) {
  if (derBytes.isEmpty) return 'unavailable';
  final digest = SHA256Digest().process(derBytes);
  final buf = StringBuffer();
  for (var i = 0; i < digest.length; i++) {
    if (i > 0) buf.write(':');
    buf.write(digest[i].toRadixString(16).toUpperCase().padLeft(2, '0'));
  }
  return buf.toString();
}

/// Builds a [SecurityContext] with system roots plus the Certum CA chain used
/// by `nut.uk.ac.ir` so older devices without recent Certum anchors validate
/// the full X.509 chain without bypassing TLS verification.
SecurityContext buildPortalSecurityContext() {
  final context = SecurityContext(withTrustedRoots: true);
  for (final pem in const [
    kCertumIntermediateG2R39Pem,
    kCertumTrustedRootPem,
  ]) {
    try {
      context.setTrustedCertificatesBytes(utf8.encode(pem));
    } on TlsException catch (_) {
      // Ignore certificates already present in the OS trust store.
    }
  }
  return context;
}

/// Records zero-overhead diagnostic metadata for an already-rejected certificate
/// and always returns `false` (fail-closed).
bool handlePortalBadCertificate(
  X509Certificate cert,
  String host,
  int port, {
  void Function(TlsFailureDiagnostic diagnostic)? onTlsFailure,
  DateTime Function()? now,
}) {
  if (onTlsFailure != null) {
    String fingerprint;
    try {
      fingerprint = sha256CertFingerprint(cert.der);
    } catch (_) {
      fingerprint = 'unavailable';
    }
    onTlsFailure(
      TlsFailureDiagnostic(
        host: host,
        port: port,
        subject: cert.subject,
        issuer: cert.issuer,
        sha256Fingerprint: fingerprint,
        startValidity: cert.startValidity,
        endValidity: cert.endValidity,
        observedAtUtc: (now ?? DateTime.now)().toUtc(),
      ),
    );
  }
  return false;
}

/// Creates a hardened [HttpClient] using [buildPortalSecurityContext] and a
/// fail-closed bad-certificate observer.
HttpClient createPortalHttpClient({
  void Function(TlsFailureDiagnostic diagnostic)? onTlsFailure,
  DateTime Function()? now,
}) {
  return HttpClient(context: buildPortalSecurityContext())
    ..badCertificateCallback = (cert, host, port) => handlePortalBadCertificate(
      cert,
      host,
      port,
      onTlsFailure: onTlsFailure,
      now: now,
    );
}
