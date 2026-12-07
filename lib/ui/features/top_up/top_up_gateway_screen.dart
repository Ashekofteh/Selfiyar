/// The payment gateway: the bank's own page, inside the app.
///
/// ## Why a WebView and not the app's HTTP client
///
/// The bank gateway is **not reachable from the app's transport**. Every
/// attempt to follow the portal's redirect to `sadad.shaparak.ir` fails the
/// TLS handshake — from Dart's `HttpClient`, from `curl`, and from Python
/// alike, on all three Shaparak hosts (F55). It is a network path, not a
/// client bug, and no amount of retrying in Dart would fix it.
///
/// And even if it were reachable, a card-entry page needs a browser: it is
/// a form-posting page with the bank's own scripts, and it is the only
/// thing on Android with a browser engine. So the gateway is opened in a
/// WebView, and the app keeps everything else — the amount, the token, the
/// confirmation — in its own tested transport.
///
/// ## Why the session cookies are injected
///
/// The gateway's return posts back to the portal, and the portal credits the
/// account that **started** the payment. So the WebView has to carry the
/// portal's session cookies, or the return would credit nobody.
///
/// ## How the app knows the payment is done
///
/// The gateway returns to the portal, so a navigation back to the portal's
/// host is the signal. The app then **re-reads** the portal's payment list,
/// which is the authority on what happened (F58) — the balance alone cannot
/// say, because the credit is applied asynchronously.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:flutter/material.dart';

import '../../theme/theme.dart';

import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../../core/finance/bank_card.dart';
import '../../../core/auth/otp_extractor.dart';
import '../../../core/shared/persian.dart';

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

/// The screen that hosts the bank's payment page.
class TopUpGatewayScreen extends StatefulWidget {
  const TopUpGatewayScreen({
    super.key,
    required this.gateway,
    required this.cookies,
    required this.portalHost,
    this.savedCards = const [],
    this.autoLaunchBrowser = true,
    this.onLaunchExternalBrowser,
    this.onSaveCard,
    this.onDeleteCard,
    this.onAuthenticateBiometric,
    this.onReturned,
    this.onStartSmsUserConsent,
    this.onRestartSmsUserConsent,
    this.onListenOtpSms,
    this.onListenSmsConsentEnded,
    this.onStopSmsUserConsent,
    this.onSetWebViewCookies,
    this.onProtectWebViewRenderer,
    this.onCleanupPaymentWebView,
    this.onListenWebViewRendererGone,
  });

  /// The bank's gateway URL, with the token the portal minted.
  final Uri gateway;

  /// The portal's session cookies, so the return credits the right account.
  final Map<String, String> cookies;

  /// The portal's host — the signal that the payment is finished.
  final String portalHost;

  /// The list of saved bank cards available for auto-filling.
  final List<SavedBankCard> savedCards;

  /// Whether to automatically launch the payment URL in the system browser on desktop.
  final bool autoLaunchBrowser;

  /// Optional override for launching the external browser (useful for testing).
  final Future<void> Function(Uri uri)? onLaunchExternalBrowser;

  /// Invoked when the user confirms saving a new card.
  final Future<void> Function(SavedBankCard card)? onSaveCard;

  /// Invoked when the user deletes a saved card.
  final Future<void> Function(String id)? onDeleteCard;

  /// Optional biometric/screen lock authentication callback prior to decrypting/autofilling card data.
  final Future<bool> Function()? onAuthenticateBiometric;

  /// Called when the gateway returns to the portal.
  final FutureOr<void> Function()? onReturned;

  /// Starts listening for SMS User Consent on Android.
  final Future<bool> Function()? onStartSmsUserConsent;

  /// Restarts SMS User Consent with `force = true` when re-arming mid-payment.
  final Future<bool> Function()? onRestartSmsUserConsent;

  /// Registers listener for OTP SMS received via SMS User Consent, or null to clear.
  final void Function(void Function(String message)? handler)? onListenOtpSms;

  /// Registers listener invoked when SMS User Consent ends without yielding an SMS.
  final void Function(void Function(String reason)? handler)?
  onListenSmsConsentEnded;

  /// Stops SMS User Consent listening.
  final Future<void> Function()? onStopSmsUserConsent;

  /// Injects cookies into the native WebView cookie store with SameSite=None; Secure.
  final Future<bool> Function({
    required String url,
    required Map<String, String> cookies,
    bool clearFirst,
  })?
  onSetWebViewCookies;

  /// Wraps attached payment WebViews with native renderer-crash protection.
  final Future<bool> Function()? onProtectWebViewRenderer;

  /// Cleans up active payment WebView autofill/IME sessions on teardown.
  final Future<void> Function()? onCleanupPaymentWebView;

  /// Registers listener invoked if the Android WebView renderer exits unexpectedly.
  final void Function(void Function(bool didCrash)? handler)?
  onListenWebViewRendererGone;

  @override
  State<TopUpGatewayScreen> createState() => _TopUpGatewayScreenState();
}

class _TopUpGatewayScreenState extends State<TopUpGatewayScreen> {
  WebViewController? _controller;
  bool _isDesktop = false;

  int _progress = 0;
  String? _error;
  bool _returned = false;
  bool _paymentSuccessDetected = false;
  bool _portalReturnCompleted = false;
  bool _portalReturnFailed = false;
  bool _isReturningToPortal = false;
  bool _isBridgingSekaad = false;
  bool _hasVisitedBank = false;
  bool _portalPageStarted = false;
  bool _smsConsentStarted = false;
  bool _smsConsentArmedForBankPage = false;
  bool _smsConsentStopped = false;
  int _smsConsentAutoRearmCount = 0;
  static const int _maxSmsAutoRearms = 6;
  bool _rendererGone = false;
  bool _disposed = false;
  bool _showSavedCardsBar = true;
  bool _hasPromptedSaveCard = false;
  bool _isFinishing = false;
  String? _receivedOtp;
  SavedBankCard? _pendingCardToSave;
  late List<SavedBankCard> _cards;
  Timer? _portalFallbackTimer;
  Timer? _sekaadBridgeTimer;
  Timer? _smsRearmTimer;

  @override
  void initState() {
    super.initState();
    _cards = List.of(widget.savedCards);
    _isDesktop =
        !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    _isBridgingSekaad =
        !_isDesktop && isSekaadGatewayUrl(widget.gateway.toString());

    unawaited(_ensureSmsUserConsentStarted());
    widget.onListenOtpSms?.call(_handleIncomingSms);
    widget.onListenSmsConsentEnded?.call(_handleSmsConsentEnded);
    widget.onListenWebViewRendererGone?.call(_handleWebViewRendererGone);

    if (_isDesktop) {
      unawaited(_openInExternalBrowser());
      return;
    }

    if (_isBridgingSekaad) {
      _armSekaadBridgeTimer();
    }
    unawaited(_initializeAndLoad());
  }

  Future<void> _ensureSmsUserConsentStarted({bool force = false}) async {
    if ((!force && _smsConsentStarted) ||
        _disposed ||
        !mounted ||
        _paymentSuccessDetected ||
        _isReturningToPortal ||
        _portalReturnCompleted) {
      return;
    }
    _smsConsentStarted = true;
    _smsConsentStopped = false;
    try {
      final starter = force
          ? (widget.onRestartSmsUserConsent ?? widget.onStartSmsUserConsent)
          : widget.onStartSmsUserConsent;
      final started = await starter?.call();
      if (started == false && !_disposed && mounted) {
        _smsConsentStarted = false;
      }
    } catch (_) {
      if (!_disposed && mounted) {
        _smsConsentStarted = false;
      }
    }
  }

  void _stopSmsConsentForCompletedPayment() {
    _smsRearmTimer?.cancel();
    _smsRearmTimer = null;
    _smsConsentStarted = false;
    if (_smsConsentStopped) return;
    _smsConsentStopped = true;
    unawaited(widget.onStopSmsUserConsent?.call());
  }

  void _scheduleSmsConsentAutoRearm({required Duration delay}) {
    if (_disposed ||
        !mounted ||
        _paymentSuccessDetected ||
        _isReturningToPortal ||
        _portalReturnCompleted ||
        _receivedOtp != null) {
      return;
    }
    if (_smsConsentAutoRearmCount >= _maxSmsAutoRearms) return;
    _smsConsentAutoRearmCount += 1;
    _smsRearmTimer?.cancel();
    _smsRearmTimer = Timer(delay, () {
      if (_disposed ||
          !mounted ||
          _paymentSuccessDetected ||
          _isReturningToPortal ||
          _portalReturnCompleted ||
          _receivedOtp != null) {
        return;
      }
      unawaited(_ensureSmsUserConsentStarted(force: true));
    });
  }

  void _handleSmsConsentEnded(String reason) {
    if (_disposed ||
        !mounted ||
        _paymentSuccessDetected ||
        _isReturningToPortal ||
        _portalReturnCompleted ||
        _receivedOtp != null) {
      return;
    }
    final delay = reason == 'timeout'
        ? const Duration(milliseconds: 200)
        : const Duration(milliseconds: 600);
    _scheduleSmsConsentAutoRearm(delay: delay);
  }

  void _armSekaadBridgeTimer() {
    _sekaadBridgeTimer?.cancel();
    _sekaadBridgeTimer = Timer(const Duration(seconds: 18), () {
      if (_disposed || !mounted) return;
      if (_isBridgingSekaad && !_hasVisitedBank && !_isReturningToPortal) {
        setState(() => _isBridgingSekaad = false);
      }
    });
  }

  Future<void> _initializeAndLoad() async {
    try {
      final controller = WebViewController();
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (_disposed || !mounted) {
        _teardownController(controller);
        return;
      }
      await controller.addJavaScriptChannel(
        'BankCardCaptureChannel',
        onMessageReceived: _handleChannelMessage,
      );
      if (_disposed || !mounted) {
        _teardownController(controller);
        return;
      }
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) => _onPageStarted(url),
          onProgress: (progress) {
            if (!_disposed && mounted) setState(() => _progress = progress);
          },
          onUrlChange: (change) {
            final url = change.url;
            if (url != null) _checkUrl(url);
          },
          onPageFinished: (url) {
            unawaited(_injectGatewayScript());
            _onPageFinished(url);
          },
          onSslAuthError: (request) async {
            try {
              final platform = request.platform;
              String? failingUrl;
              if (platform is AndroidSslAuthError) {
                failingUrl = platform.url;
              }
              final host = failingUrl != null
                  ? Uri.tryParse(failingUrl)?.host
                  : null;
              if (host != null &&
                  (host == widget.portalHost ||
                      host.endsWith('.uk.ac.ir') ||
                      host == 'uk.ac.ir')) {
                await request.proceed();
              } else {
                await request.cancel();
              }
            } catch (_) {}
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true) {
              if (!_disposed && mounted) {
                // If payment already succeeded at the bank or we're returning to portal,
                // a main frame network error means the portal web server is slow/overloaded.
                // Settle via the app's verified transport immediately!
                if (_paymentSuccessDetected || _isReturningToPortal) {
                  if (!_returned) {
                    _returned = true;
                    unawaited(_finishAndReturn());
                  }
                } else {
                  setState(() {
                    _isBridgingSekaad = false;
                    _error = 'صفحه درگاه پرداخت باز نشد.';
                  });
                }
              }
            }
          },
        ),
      );
      if (_disposed || !mounted) {
        _teardownController(controller);
        return;
      }
      setState(() => _controller = controller);
      await _load();
    } catch (_) {
      if (_disposed || !mounted) return;
      setState(() {
        _isBridgingSekaad = false;
        _isDesktop = true;
      });
      unawaited(_openInExternalBrowser());
    }
  }

  Future<void> _openInExternalBrowser({bool force = false}) async {
    if (!force && !widget.autoLaunchBrowser) return;
    if (widget.onLaunchExternalBrowser != null) {
      try {
        await widget.onLaunchExternalBrowser!(widget.gateway);
      } catch (_) {
        // Best-effort: a browser that cannot be opened must not break the
        // payment screen, and tests may inject a launcher that throws.
      }
      return;
    }
    // `flutter test` runs on the host desktop, so `Platform.isWindows` is true
    // inside a widget test even though no user is watching. Starting the real
    // browser there leaves a stray tab behind on every test run; the injected
    // callback above is the seam tests use when they want to observe a launch.
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    final uriStr = widget.gateway.toString();
    try {
      if (Platform.isWindows) {
        await Process.start('cmd', [
          '/c',
          'start',
          '',
          uriStr,
        ], mode: ProcessStartMode.detached);
      } else if (Platform.isMacOS) {
        await Process.start('open', [uriStr], mode: ProcessStartMode.detached);
      } else if (Platform.isLinux) {
        await Process.start('xdg-open', [
          uriStr,
        ], mode: ProcessStartMode.detached);
      }
    } catch (_) {}
  }

  void _handleChannelMessage(JavaScriptMessage message) {
    try {
      final data = jsonDecode(message.message) as Map<String, dynamic>;
      final type = data['type'] as String?;

      if (type == 'card_input') {
        final pan = (data['pan'] as String? ?? '').replaceAll(
          RegExp(r'\D'),
          '',
        );
        if (pan.length == 16) {
          final cvv2 = data['cvv2'] as String?;
          final expMonth = data['expMonth'] as String?;
          final expYear = data['expYear'] as String?;
          final bank = detectBankName(pan);

          final isAlreadySaved = _cards.any((c) => c.cleanPan == pan);
          if (!isAlreadySaved) {
            final prev = _pendingCardToSave;
            final isSameCard = prev != null && prev.cleanPan == pan;
            _pendingCardToSave = SavedBankCard(
              id: isSameCard
                  ? prev.id
                  : DateTime.now().millisecondsSinceEpoch.toString(),
              pan: pan,
              cvv2: cvv2?.isNotEmpty == true
                  ? cvv2
                  : (isSameCard ? prev.cvv2 : null),
              expMonth: expMonth?.isNotEmpty == true
                  ? expMonth
                  : (isSameCard ? prev.expMonth : null),
              expYear: expYear?.isNotEmpty == true
                  ? expYear
                  : (isSameCard ? prev.expYear : null),
              bankName: bank,
              title: bank,
              savedAt: isSameCard ? prev.savedAt : DateTime.now(),
            );
          }
        }
      } else if (type == 'otp_requested') {
        unawaited(_ensureSmsUserConsentStarted(force: true));
      } else if (type == 'sekaad_error') {
        _sekaadBridgeTimer?.cancel();
        if (!_disposed && mounted && _isBridgingSekaad) {
          setState(() => _isBridgingSekaad = false);
        }
      } else if (type == 'payment_success' || type == 'portal_return_success') {
        _stopSmsConsentForCompletedPayment();
        if (type == 'payment_success') {
          if (mounted && !_paymentSuccessDetected) {
            setState(() => _paymentSuccessDetected = true);
          }
        }
        if (type == 'portal_return_success') {
          if (mounted) {
            setState(() {
              _portalReturnCompleted = true;
              _portalReturnFailed = false;
              _paymentSuccessDetected = true;
              _isReturningToPortal = true;
            });
          }
          if (!_returned) {
            _returned = true;
            unawaited(
              Future.delayed(const Duration(milliseconds: 1200), () {
                if (mounted) unawaited(_finishAndReturn());
              }),
            );
          }
        }
      } else if (type == 'portal_return_failure') {
        _stopSmsConsentForCompletedPayment();
        if (mounted) {
          setState(() {
            _portalReturnCompleted = true;
            _portalReturnFailed = true;
            _isReturningToPortal = true;
          });
        }
        if (!_returned) {
          _returned = true;
          unawaited(
            Future.delayed(const Duration(milliseconds: 1800), () {
              if (mounted) unawaited(_finishAndReturn());
            }),
          );
        }
      }
    } catch (_) {}
  }

  Future<void> _injectGatewayScript() async {
    const script = r'''
(function() {
  function toEngDigits(str) {
    if (!str) return '';
    const fa = ['۰','۱','۲','۳','۴','۵','۶','۷','۸','۹'];
    const ar = ['٠','١','٢','٣','٤','٥','٦','٧','٨','٩'];
    let res = str.toString();
    for (let i = 0; i < 10; i++) {
      res = res.replaceAll(fa[i], i.toString()).replaceAll(ar[i], i.toString());
    }
    return res;
  }

  function cleanDigits(val) {
    return toEngDigits(val).replace(/\D/g, '');
  }

  function captureFormValues() {
    let pan = '';
    const allPanMatches = Array.from(document.querySelectorAll(
      'input:not([type="hidden"])[id*="pan" i], input:not([type="hidden"])[name*="pan" i], input:not([type="hidden"])[id*="card" i], input:not([type="hidden"])[name*="card" i]'
    )).filter(el => {
      const style = window.getComputedStyle ? window.getComputedStyle(el) : null;
      return style ? (style.display !== 'none' && style.visibility !== 'hidden') : true;
    });

    if (allPanMatches.length === 4) {
      let combined = '';
      for (let i = 0; i < 4; i++) {
        combined += cleanDigits(allPanMatches[i].value);
      }
      if (combined.length === 16) {
        pan = combined;
      }
    }

    if (pan.length !== 16) {
      const panSelectors = [
        '#CardNumber', '#cardNumber', '#cardnumber', '#pan', '#pan-input', '#txtCardNo', '#card_number',
        'input[autocomplete="cc-number"]',
        'input[name="CardNumber"]', 'input[name="cardNumber"]', 'input[name="pan"]', 'input[name="txtCardNo"]',
        'input[id*="card" i]:not([id*="pass" i]):not([id*="cvv" i]):not([id*="exp" i]):not([id*="pin" i])',
        'input[name*="card" i]:not([name*="pass" i]):not([name*="cvv" i]):not([name*="exp" i]):not([name*="pin" i])',
        'input[id*="pan" i]', 'input[name*="pan" i]',
        'input[placeholder*="کارت"]'
      ];
      for (const s of panSelectors) {
        const el = document.querySelector(s);
        if (el && el.type !== 'hidden') {
          const val = cleanDigits(el.value);
          if (val.length === 16) {
            pan = val;
            break;
          }
        }
      }
    }

    let cvv2 = '';
    const cvvSelectors = [
      '#Cvv2', '#cvv2', '#cvv', '#txtCVV2', '#txtCvv2', '#cv2',
      'input[autocomplete="cc-csc"]',
      'input[id*="cvv" i]', 'input[name*="cvv" i]', 'input[id*="cv2" i]', 'input[name*="cv2" i]',
      'input[placeholder*="cvv" i]', 'input[placeholder*="CVV" i]', 'input[placeholder*="شناسایی"]'
    ];
    for (const s of cvvSelectors) {
      const el = document.querySelector(s);
      if (el && el.type !== 'hidden') {
        const val = cleanDigits(el.value);
        if (val.length >= 3 && val.length <= 4) {
          cvv2 = val;
          break;
        }
      }
    }

    let expMonth = '';
    const mSelectors = [
      '#ExpireMonth', '#expMonth', '#month', '#txtExpMonth', '#txtMonth',
      'select[id*="month" i]', 'input[id*="month" i]', 'input[name*="month" i]', 'select[name*="month" i]',
      'input[placeholder*="ماه"]', 'select[id*="mah" i]', 'input[id*="mah" i]', 'input[name*="mah" i]'
    ];
    for (const s of mSelectors) {
      const el = document.querySelector(s);
      if (el) {
        const val = cleanDigits(el.value);
        if (val.length === 1 || val.length === 2) {
          expMonth = val.padStart(2, '0');
          break;
        }
      }
    }

    let expYear = '';
    const ySelectors = [
      '#ExpireYear', '#expYear', '#year', '#txtExpYear', '#txtYear',
      'select[id*="year" i]', 'input[id*="year" i]', 'input[name*="year" i]', 'select[name*="year" i]',
      'input[placeholder*="سال"]', 'select[id*="sal" i]', 'input[id*="sal" i]', 'input[name*="sal" i]'
    ];
    for (const s of ySelectors) {
      const el = document.querySelector(s);
      if (el) {
        let val = cleanDigits(el.value);
        if (val.length === 4 && val.startsWith('14')) val = val.substring(2);
        if (val.length === 2) {
          expYear = val;
          break;
        }
      }
    }

    if (pan.length === 16) {
      if (window.BankCardCaptureChannel) {
        window.BankCardCaptureChannel.postMessage(JSON.stringify({
          type: 'card_input',
          pan: pan,
          cvv2: cvv2,
          expMonth: expMonth,
          expYear: expYear
        }));
      }
    }
  }

  function attachListeners() {
    document.querySelectorAll('input, select').forEach(el => {
      el.removeEventListener('change', captureFormValues);
      el.removeEventListener('blur', captureFormValues);
      el.addEventListener('change', captureFormValues);
      el.addEventListener('blur', captureFormValues);
    });

    document.querySelectorAll('form').forEach(form => {
      form.removeEventListener('submit', captureFormValues);
      form.addEventListener('submit', captureFormValues);
    });

    document.querySelectorAll('button, input[type="submit"], input[type="button"], a').forEach(btn => {
      btn.removeEventListener('click', captureFormValues);
      btn.addEventListener('click', captureFormValues);
    });

    document.querySelectorAll('button, input[type="button"], a, .btn, span').forEach(btn => {
      if (looksLikeOtpRequestControl(btn)) {
        btn.removeEventListener('click', notifyOtpRequested);
        btn.addEventListener('click', notifyOtpRequested);
      }
    });

    if (!window.__otpDelegationAttached) {
      window.__otpDelegationAttached = true;
      document.addEventListener('click', function(e) {
        try {
          const t = e.target;
          const candidate = (t && t.closest)
            ? t.closest('button, input, a, [role="button"], .btn, label, div, span')
            : t;
          if (looksLikeOtpRequestControl(candidate) || looksLikeOtpRequestControl(t)) {
            notifyOtpRequested();
          }
        } catch (_) {}
      }, true);
      document.addEventListener('focusin', function(e) {
        try {
          if (looksLikeOtpInput(e.target)) {
            notifyOtpRequested();
          }
        } catch (_) {}
      }, true);
    }
  }

  function normalizePersianText(str) {
    return (str || '')
      .toString()
      .replace(/ي/g, 'ی')
      .replace(/ك/g, 'ک')
      .replace(/\u200c/g, ' ')
      .toLowerCase();
  }

  function looksLikeOtpRequestControl(el) {
    if (!el) return false;
    const rawText = el.innerText || el.textContent || el.value ||
      (el.getAttribute ? (el.getAttribute('aria-label') || el.getAttribute('title') || '') : '');
    const normText = normalizePersianText(rawText);
    if (
      normText.includes('رمز پویا') ||
      normText.includes('درخواست رمز') ||
      normText.includes('دریافت رمز') ||
      normText.includes('ارسال رمز') ||
      normText.includes('رمز دوم') ||
      normText.includes('رمز یکبار') ||
      normText.includes('یکبار مصرف') ||
      normText.includes('otp') ||
      normText.includes('dynamic')
    ) {
      return true;
    }
    const meta = [
      el.id || '',
      el.getAttribute ? (el.getAttribute('name') || '') : '',
      typeof el.className === 'string' ? el.className : '',
      el.getAttribute ? (el.getAttribute('onclick') || '') : '',
    ].join(' ').toLowerCase();
    return (
      meta.includes('otp') ||
      meta.includes('harim') ||
      meta.includes('dynamicpass') ||
      meta.includes('secondpass') ||
      meta.includes('sendpin') ||
      meta.includes('requestpin') ||
      (meta.includes('pin2') && (meta.includes('req') || meta.includes('send') || meta.includes('btn')))
    );
  }

  function looksLikeOtpInput(el) {
    if (!el || !el.tagName || el.tagName.toLowerCase() !== 'input') return false;
    if (el.type === 'hidden') return false;
    const ac = (el.getAttribute && el.getAttribute('autocomplete')) || '';
    if (ac.toLowerCase() === 'one-time-code') return true;
    const meta = [
      el.id || '',
      el.getAttribute ? (el.getAttribute('name') || '') : '',
      el.getAttribute ? (el.getAttribute('placeholder') || '') : '',
      el.getAttribute ? (el.getAttribute('aria-label') || '') : '',
    ].join(' ');
    const norm = normalizePersianText(meta);
    return (
      norm.includes('pin2') ||
      norm.includes('otp') ||
      norm.includes('secondpass') ||
      norm.includes('secondpin') ||
      norm.includes('رمز دوم') ||
      norm.includes('رمز پویا') ||
      norm.includes('رمز اینترنتی')
    );
  }

  function notifyOtpRequested() {
    const now = Date.now();
    if (window.__lastOtpNotifyAt && (now - window.__lastOtpNotifyAt) < 3000) {
      return;
    }
    window.__lastOtpNotifyAt = now;
    if (window.BankCardCaptureChannel) {
      window.BankCardCaptureChannel.postMessage(JSON.stringify({
        type: 'otp_requested'
      }));
    }
  }

  try {
    window.open = function(url) {
      if (url) window.location.href = url;
      return window;
    };
  } catch(e) {}
  document.querySelectorAll('form[target], a[target]').forEach(el => {
    if (el.target === '_blank' || el.target === '_parent') el.target = '_self';
  });

  function handleSekaadBridge() {
    const host = (window.location.hostname || '').toLowerCase();
    const isSekaadHost = host === 'sekaad.ir' || host.endsWith('.sekaad.ir');
    if (!isSekaadHost) return false;

    function isCancelElement(el) {
      if (!el) return false;
      const combined = [
        el.id || '',
        el.getAttribute ? (el.getAttribute('name') || '') : '',
        typeof el.className === 'string' ? el.className : '',
        el.getAttribute ? (el.getAttribute('href') || '') : '',
        el.innerText || '',
        el.value || '',
      ].join(' ').toLowerCase();
      return combined.includes('cancel') ||
             combined.includes('انصراف') ||
             combined.includes('لغو');
    }

    function isVisible(el) {
      if (!el || el.hidden) return false;
      if (el.offsetParent !== null) return true;
      try {
        const style = window.getComputedStyle(el);
        return style.display !== 'none' && style.visibility !== 'hidden';
      } catch(e) {
        return false;
      }
    }

    const path = (window.location.pathname || '').toLowerCase();
    const search = (window.location.search || '').toLowerCase();
    const isReturnPage = path.includes('/callback') || search.includes('resume=');
    const isTerminalPage = path.includes('/terminal');

    if (isReturnPage) {
      const candidates = search.includes('resume=')
        ? document.querySelectorAll('a#merchant-return-link, a[href*="resume="], a[href*="uk.ac.ir" i]')
        : document.querySelectorAll('a#merchant-return-link, a[href*="resume="]');
      for (const link of candidates) {
        if (isCancelElement(link)) continue;
        if (search.includes('resume=') && link.id !== 'merchant-return-link' && !isVisible(link)) {
          continue;
        }
        const href = link.href || '';
        if (href && href.startsWith('http')) {
          if (!window.__sekaadClickedMerchantReturn) {
            window.__sekaadClickedMerchantReturn = true;
            try { link.click(); } catch(e) {
              window.location.href = href;
            }
          }
          return true;
        }
      }

      const forms = document.querySelectorAll(
        'form[action*="services.sekaad.ir/pay" i], form[action*="uk.ac.ir" i], form[action*="ePay_CallBack" i]'
      );
      for (const form of forms) {
        const action = (form.getAttribute('action') || '').toLowerCase();
        const formId = (form.id || '').toLowerCase();
        if (action.includes('cancel') || formId.includes('cancel')) continue;
        if (!window.__sekaadSubmittedReturnForm) {
          window.__sekaadSubmittedReturnForm = true;
          try { form.submit(); } catch(e) {}
        }
        return true;
      }
      return true;
    }

    if (isTerminalPage) {
      const terminalForm = document.querySelector('form[action*="shaparak" i]');
      if (terminalForm && !window.__sekaadSubmittedTerminalForm) {
        window.__sekaadSubmittedTerminalForm = true;
        const delayMs = search.includes('autosubmit') ? 2500 : 300;
        setTimeout(() => {
          try {
            const curHost = (window.location.hostname || '').toLowerCase();
            if (curHost === 'sekaad.ir' || curHost.endsWith('.sekaad.ir')) {
              terminalForm.submit();
            }
          } catch(e) {}
        }, delayMs);
      }
      return true;
    }

    const bankLinks = document.querySelectorAll(
      'a#bank-link, a[href*="pay.sekaad.ir/payments/"][href*="/terminal"]'
    );
    for (const bankLink of bankLinks) {
      if (isCancelElement(bankLink) || !isVisible(bankLink)) continue;
      const href = bankLink.href || '';
      if (href && href.startsWith('http') && href.toLowerCase().includes('/terminal')) {
        if (!window.__sekaadClickedBankLink) {
          window.__sekaadClickedBankLink = true;
          try { bankLink.click(); } catch(e) {
            window.location.href = href;
          }
        }
        return true;
      }
    }

    const payBtn = document.querySelector('#pay, button#pay, button[data-action="pay"]');
    if (payBtn && !payBtn.disabled && !isCancelElement(payBtn)) {
      if (!window.__sekaadClickedPay) {
        window.__sekaadClickedPay = true;
        try {
          payBtn.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
          payBtn.dispatchEvent(new MouseEvent('mouseup', { bubbles: true }));
          payBtn.click();
        } catch(e) {}
      }
      return true;
    }

    const hasActionControl = document.querySelector('#pay, button#pay, button[data-action="pay"], a#bank-link');
    if (!hasActionControl) {
      const bodyText = document.body ? (document.body.innerText || '') : '';
      const looksErrored = bodyText.includes('نامعتبر') ||
                           bodyText.includes('منقضی') ||
                           bodyText.includes('خطا در ایجاد');
      if (looksErrored && !window.__sekaadReportedError) {
        window.__sekaadReportedError = true;
        if (window.BankCardCaptureChannel) {
          window.BankCardCaptureChannel.postMessage(JSON.stringify({
            type: 'sekaad_error'
          }));
        }
      }
    }
    return true;
  }

  function checkSuccessAndAutoReturn() {
    if (window.__isSubmittingReturn) return;

    const pageText = document.body ? (document.body.innerText || '') : '';
    const isPortal = window.location.hostname.includes('uk.ac.ir');

    if (isPortal) {
      const isPortalFailure = pageText.includes('خطا در پرداخت') || 
                              pageText.includes('ناموفق') || 
                              pageText.includes('خطا در دریافت اطلاعات از بانک') ||
                              pageText.includes('تراکنش ناموفق');

      const isPortalSuccess = !isPortalFailure && (
        pageText.includes('پرداخت اینترنتی با موفقیت') || 
        pageText.includes('با موفقیت انجام شد') || 
        (pageText.includes('موفق') && pageText.includes('کد پیگیری'))
      );

      if (isPortalSuccess) {
        window.__isSubmittingReturn = true;
        if (window.__bankCaptureInterval) {
          clearInterval(window.__bankCaptureInterval);
          window.__bankCaptureInterval = null;
        }
        if (window.BankCardCaptureChannel) {
          window.BankCardCaptureChannel.postMessage(JSON.stringify({
            type: 'portal_return_success'
          }));
        }
        return;
      }

      if (isPortalFailure) {
        window.__isSubmittingReturn = true;
        if (window.__bankCaptureInterval) {
          clearInterval(window.__bankCaptureInterval);
          window.__bankCaptureInterval = null;
        }
        if (window.BankCardCaptureChannel) {
          window.BankCardCaptureChannel.postMessage(JSON.stringify({
            type: 'portal_return_failure'
          }));
        }
        return;
      }
    }

    const hasSuccessText = pageText.includes('پرداخت با موفقیت انجام شد') || 
                           pageText.includes('پرداخت اینترنتی با موفقیت') || 
                           pageText.includes('تراکنش با موفقیت') || 
                           pageText.includes('عملیات پرداخت با موفقیت') ||
                           pageText.includes('برداشت از کارت شما با موفقیت انجام گردید') ||
                           pageText.includes('پرداخت موفق') ||
                           pageText.includes('تراکنش موفق') ||
                           (pageText.includes('موفق') && pageText.includes('پیگیری')) ||
                           pageText.includes('تکمیل فرآیند خرید');

    if (hasSuccessText) {
      if (!window.__hasReportedSuccess) {
        window.__hasReportedSuccess = true;
        if (window.BankCardCaptureChannel) {
          window.BankCardCaptureChannel.postMessage(JSON.stringify({
            type: 'payment_success'
          }));
        }
      }

      // Explicitly check for Sadad or other bank confirm/completion buttons first
      // so clicking submits the button's name/value and any form onsubmit handler.
      const confirmBtn = document.querySelector(
        '#ConfirmBtn, input[name="ConfirmBtn"], input[value*="تکمیل فرآیند خرید"], button[name*="Confirm" i]'
      );
      if (confirmBtn) {
        window.__isSubmittingReturn = true;
        if (window.__bankCaptureInterval) {
          clearInterval(window.__bankCaptureInterval);
          window.__bankCaptureInterval = null;
        }
        setTimeout(() => {
          try {
            confirmBtn.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
            confirmBtn.dispatchEvent(new MouseEvent('mouseup', { bubbles: true }));
            confirmBtn.click();
          } catch(e) {}
        }, 300);
        return;
      }

      // Fallback: submit intermediate auto-post forms pointing to the university portal callback
      const portalDirectForm = document.querySelector('form[action*="uk.ac.ir" i], form[action*="ePay_CallBack" i]');
      if (portalDirectForm) {
        window.__isSubmittingReturn = true;
        if (window.__bankCaptureInterval) {
          clearInterval(window.__bankCaptureInterval);
          window.__bankCaptureInterval = null;
        }
        setTimeout(() => {
          try { portalDirectForm.submit(); } catch(e) {}
        }, 300);
        return;
      }

      const elements = document.querySelectorAll(
        'button, input[type="submit"], input[type="button"], a, div[role="button"], span[role="button"], .btn'
      );
      for (const el of elements) {
        const text = (el.innerText || el.value || '').trim();
        const onclickAttr = (el.getAttribute('onclick') || '').toLowerCase();
        const idAttr = (el.id || '').toLowerCase();
        const nameAttr = (el.getAttribute('name') || '').toLowerCase();

        // 1. Strict skip of any Cancel / Abort / Return-to-previous button:
        // In Sadad, id="ReturnBtn" with value="بازگشت " and onclick="Cancel();" is the abort button!
        if (text === 'بازگشت' ||
            text === 'انصراف' ||
            text.includes('انصراف') ||
            text.includes('لغو') ||
            onclickAttr.includes('cancel') ||
            idAttr.includes('cancel') ||
            nameAttr.includes('cancel') ||
            idAttr.includes('returnbtn') ||
            nameAttr.includes('returnbtn')) {
          continue;
        }

        // 2. Only match positive completion/return-to-merchant actions:
        const isSuccessReturn = 
            idAttr === 'confirmbtn' ||
            nameAttr === 'confirmbtn' ||
            text.includes('تکمیل فرآیند خرید') ||
            text.includes('تکمیل خرید') ||
            text.includes('بازگشت به سایت پذیرنده') ||
            text.includes('بازگشت به پذیرنده') ||
            text.includes('انتقال به پذیرنده') ||
            text.includes('انتقال به سایت مبدا') ||
            text.includes('بازگشت به برنامه') ||
            text.includes('تایید و بازگشت به پذیرنده') ||
            text.includes('تایید و بازگشت به سایت') ||
            text.includes('تایید و بازگشت') ||
            text.includes('تایید و ادامه');

        if (isSuccessReturn) {
          window.__isSubmittingReturn = true;
          if (window.__bankCaptureInterval) {
            clearInterval(window.__bankCaptureInterval);
            window.__bankCaptureInterval = null;
          }
          setTimeout(() => {
            try {
              el.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
              el.dispatchEvent(new MouseEvent('mouseup', { bubbles: true }));
              el.click();
            } catch(e) {}
          }, 300);
          break;
        }
      }
    }
  }

  if (handleSekaadBridge()) {
    if (!window.__sekaadObserver && document.body) {
      try {
        window.__sekaadObserver = new MutationObserver(() => {
          handleSekaadBridge();
        });
        window.__sekaadObserver.observe(document.body, {
          childList: true,
          subtree: true,
          attributes: true,
        });
      } catch(e) {}
    }
    if (!window.__sekaadInterval) {
      window.__sekaadInterval = setInterval(() => {
        handleSekaadBridge();
      }, 250);
    }
    return;
  }

  attachListeners();
  checkSuccessAndAutoReturn();
  if (!window.__bankCaptureInterval) {
    window.__bankCaptureInterval = setInterval(() => {
      captureFormValues();
      checkSuccessAndAutoReturn();
    }, 1200);
  }
})();
''';
    try {
      if (_disposed || _controller == null) return;
      await _controller!.runJavaScript(script);
    } catch (_) {}
  }

  Future<void> _autoFillCard(SavedBankCard card) async {
    final pan = card.cleanPan;
    final cvv2 = card.cvv2 ?? '';
    final expMonth = card.expMonth ?? '';
    final expYear = card.expYear ?? '';

    final script =
        '''
(function() {
  const pan = '$pan';
  const cvv2 = '$cvv2';
  const expMonth = '$expMonth';
  const expYear = '$expYear';

  function setVal(el, val) {
    if (!el || val === undefined || val === null) return false;
    // Never focus() or dispatch synthetic blur here. Raising the IME inside the
    // Flutter platform view while the consent dialog is dismissing races OEM
    // InputMethodManager implementations (Samsung/Xiaomi) and crashes the app.
    try {
      const proto = el instanceof HTMLSelectElement
          ? window.HTMLSelectElement.prototype
          : window.HTMLInputElement.prototype;
      const setter = Object.getOwnPropertyDescriptor(proto, 'value')?.set;
      if (setter) {
        setter.call(el, val);
      } else {
        el.value = val;
      }
    } catch (_) {
      el.value = val;
    }
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
    return true;
  }

  function isVisible(el, doc) {
    try {
      const view = (doc && doc.defaultView) || window;
      const style = view && view.getComputedStyle ? view.getComputedStyle(el) : null;
      return style
          ? (style.display !== 'none' && style.visibility !== 'hidden' && !el.disabled)
          : !el.disabled;
    } catch (_) {
      return !el.disabled;
    }
  }

  let panFilled = false;
  const allPanMatches = Array.from(document.querySelectorAll(
    'input:not([type="hidden"])[id*="pan" i], input:not([type="hidden"])[name*="pan" i], input:not([type="hidden"])[id*="card" i], input:not([type="hidden"])[name*="card" i]'
  )).filter(el => isVisible(el, document));

  if (allPanMatches.length === 4) {
    for (let i = 0; i < 4; i++) {
      setVal(allPanMatches[i], pan.substring(i * 4, (i + 1) * 4));
    }
    panFilled = true;
  }

  if (!panFilled) {
    const panSelectors = [
      '#CardNumber', '#cardNumber', '#cardnumber', '#pan', '#pan-input', '#txtCardNo', '#card_number',
      'input[autocomplete="cc-number"]',
      'input[name="CardNumber"]', 'input[name="cardNumber"]', 'input[name="pan"]', 'input[name="txtCardNo"]',
      'input[id*="card" i]:not([id*="pass" i]):not([id*="cvv" i]):not([id*="exp" i]):not([id*="pin" i])',
      'input[name*="card" i]:not([name*="pass" i]):not([name*="cvv" i]):not([name*="exp" i]):not([name*="pin" i])',
      'input[id*="pan" i]', 'input[name*="pan" i]',
      'input[placeholder*="کارت"]'
    ];
    for (const s of panSelectors) {
      const el = document.querySelector(s);
      if (el && el.type !== 'hidden' && !el.disabled) {
        setVal(el, pan);
        panFilled = true;
        break;
      }
    }
  }

  if (cvv2) {
    const cvvSelectors = [
      '#Cvv2', '#cvv2', '#cvv', '#txtCVV2', '#txtCvv2', '#cv2',
      'input[autocomplete="cc-csc"]',
      'input[id*="cvv" i]', 'input[name*="cvv" i]', 'input[id*="cv2" i]', 'input[name*="cv2" i]',
      'input[placeholder*="cvv" i]', 'input[placeholder*="CVV" i]', 'input[placeholder*="شناسایی"]'
    ];
    for (const s of cvvSelectors) {
      const el = document.querySelector(s);
      if (el && el.type !== 'hidden' && !el.disabled) {
        setVal(el, cvv2);
        break;
      }
    }
  }

  if (expMonth) {
    const mSelectors = [
      '#ExpireMonth', '#expMonth', '#month', '#txtExpMonth', '#txtMonth',
      'select[id*="month" i]', 'input[id*="month" i]', 'input[name*="month" i]', 'select[name*="month" i]',
      'input[placeholder*="ماه"]', 'select[id*="mah" i]', 'input[id*="mah" i]', 'input[name*="mah" i]'
    ];
    for (const s of mSelectors) {
      const el = document.querySelector(s);
      if (el && !el.disabled) {
        setVal(el, expMonth);
        break;
      }
    }
  }
  if (expYear) {
    const ySelectors = [
      '#ExpireYear', '#expYear', '#year', '#txtExpYear', '#txtYear',
      'select[id*="year" i]', 'input[id*="year" i]', 'input[name*="year" i]', 'select[name*="year" i]',
      'input[placeholder*="سال"]', 'select[id*="sal" i]', 'input[id*="sal" i]', 'input[name*="sal" i]'
    ];
    for (const s of ySelectors) {
      const el = document.querySelector(s);
      if (el && !el.disabled) {
        setVal(el, expYear);
        break;
      }
    }
  }
})();
''';
    try {
      if (_controller == null) return;
      await _controller!
          .runJavaScript(script)
          .timeout(const Duration(seconds: 2));
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            'اطلاعات کارت ${card.displayName} در فرم درگاه قرار گرفت.',
          ),
          duration: const Duration(seconds: 2),
          backgroundColor: Colors.indigo.shade700,
        ),
      );
    } catch (_) {}
  }

  Future<void> _handleCardTap(SavedBankCard card) async {
    if (widget.onAuthenticateBiometric != null) {
      final authenticated = await widget.onAuthenticateBiometric!();
      if (!authenticated) {
        if (mounted) {
          final messenger = ScaffoldMessenger.maybeOf(context);
          messenger?.showSnackBar(
            SnackBar(
              content: const Text(
                'احراز هویت بیومتریک انجام نشد. اطلاعات کارت درج نگردید.',
              ),
              backgroundColor: Colors.red.shade800,
              duration: const Duration(seconds: 3),
            ),
          );
        }
        return;
      }
    }
    await _autoFillCard(card);
    if (!_disposed &&
        mounted &&
        _receivedOtp == null &&
        !_paymentSuccessDetected &&
        !_isReturningToPortal &&
        !_portalReturnCompleted) {
      unawaited(_ensureSmsUserConsentStarted(force: true));
    }
  }

  Future<void> _promptSaveCardIfPending() async {
    final card = _pendingCardToSave;
    if (card == null || _hasPromptedSaveCard) return;
    if (_cards.any((c) => c.cleanPan == card.cleanPan)) return;
    _hasPromptedSaveCard = true;

    final nameController = TextEditingController(
      text: card.title ?? card.bankName ?? 'کارت من',
    );

    final shouldSave = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.shield_outlined, color: Colors.teal),
            SizedBox(width: 8),
            Text('ذخیره امن در گاوصندوق کارت‌ها'),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'آیا مایلید اطلاعات این کارت (شماره، تاریخ انقضا و CVV2) در گاوصندوق امن سخت‌افزاری دستگاه ذخیره شود؟',
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.fingerprint, size: 16, color: Colors.teal),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'استفاده از کارت نیازمند تأیید اثر انگشت یا قفل گوشی خواهد بود.',
                      style: Theme.of(dialogCtx).textTheme.bodySmall?.copyWith(
                        color: Colors.teal.shade800,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(dialogCtx).colorScheme.primaryContainer
                      .withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Theme.of(dialogCtx).colorScheme.primary
                        .withValues(alpha: 0.4),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          card.bankName ?? 'کارت شتاب',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const Icon(Icons.payment, size: 20),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        toPersianDigits(card.maskedPan),
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 16,
                          letterSpacing: 1.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (card.expMonth != null && card.expYear != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        'انقضا: ${toPersianDigits(card.expYear!)}/${toPersianDigits(card.expMonth!)}${card.cvv2 != null ? ' | CVV2: ذخیره امن' : ''}',
                        style: Theme.of(dialogCtx).textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: nameController,
                decoration: const InputDecoration(
                  labelText: 'نام دلخواه کارت',
                  hintText: 'مثلاً: کارت سامان، کارت اصلی',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('انصراف'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            icon: const Icon(Icons.security),
            label: const Text('ذخیره امن کارت'),
          ),
        ],
      ),
    );

    if (shouldSave == true) {
      final title = nameController.text.trim();
      final toSave = card.copyWith(
        title: title.isNotEmpty ? title : (card.bankName ?? 'کارت من'),
      );
      await widget.onSaveCard?.call(toSave);
      if (mounted) {
        setState(() {
          _cards.removeWhere((c) => c.cleanPan == toSave.cleanPan);
          _cards.insert(0, toSave);
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'کارت ${toSave.displayName} با موفقیت در گاوصندوق امن ذخیره شد.',
            ),
            backgroundColor: Colors.green.shade700,
          ),
        );
      }
    }
  }

  Future<void> _finishAndReturn() async {
    if (_isFinishing) return;
    _isFinishing = true;
    _stopSmsConsentForCompletedPayment();
    _portalFallbackTimer?.cancel();
    _sekaadBridgeTimer?.cancel();
    if (!_disposed && mounted) setState(() {});

    // Only prompt to save card if a payment succeeded, not when payment failed/aborted
    if ((_paymentSuccessDetected ||
            (_portalReturnCompleted && !_portalReturnFailed)) &&
        _pendingCardToSave != null &&
        !_hasPromptedSaveCard) {
      await _promptSaveCardIfPending();
    }

    if (!_disposed && mounted) {
      Navigator.of(context).pop();
    }

    if (widget.onReturned != null) {
      try {
        await widget.onReturned!();
      } catch (_) {}
    }
  }

  /// Puts the portal's cookies in place, then opens the gateway.
  Future<void> _load() async {
    try {
      if (_disposed || !mounted || _controller == null) return;
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        final platformController = _controller?.platform;
        if (platformController is AndroidWebViewController) {
          try {
            await AndroidWebViewCookieManager(
              const PlatformWebViewCookieManagerCreationParams(),
            ).setAcceptThirdPartyCookies(platformController, true);
          } catch (_) {}
        }
      }

      if (_disposed || !mounted || _controller == null) return;
      final portalUrl = 'https://${widget.portalHost}';
      bool injectedNatively = false;
      if (widget.onSetWebViewCookies != null) {
        try {
          injectedNatively = await widget.onSetWebViewCookies!(
            url: portalUrl,
            cookies: widget.cookies,
            clearFirst: true,
          );
        } catch (_) {
          injectedNatively = false;
        }
      }

      if (_disposed || !mounted || _controller == null) return;
      if (!injectedNatively) {
        final manager = WebViewCookieManager();
        await manager.clearCookies();
        for (final entry in widget.cookies.entries) {
          try {
            await manager.setCookie(
              WebViewCookie(
                name: entry.key,
                value: entry.value,
                domain: portalUrl,
                path: '/',
              ),
            );
          } catch (_) {}
        }
      }

      if (_disposed || !mounted || _controller == null) return;
      await _controller!.loadRequest(widget.gateway);
      if (!_disposed && mounted) {
        unawaited(widget.onProtectWebViewRenderer?.call());
      }
    } catch (e) {
      if (!_disposed && mounted) {
        setState(() {
          _isBridgingSekaad = false;
          _error = 'خطا در بارگذاری درگاه پرداخت: $e';
        });
      }
    }
  }

  bool _isPortalUrl(String url) =>
      isPortalCallbackUrl(url, portalHost: widget.portalHost);

  void _updateUrlTransitionState(
    String url, {
    required bool isPageStart,
    required bool isPageFinish,
  }) {
    if (_disposed) return;

    if (_isPortalUrl(url)) {
      _stopSmsConsentForCompletedPayment();
      _sekaadBridgeTimer?.cancel();
      if (isPageStart) {
        _portalPageStarted = true;
      }
      if ((!_isReturningToPortal || _isBridgingSekaad) && mounted) {
        setState(() {
          _isBridgingSekaad = false;
          _isReturningToPortal = true;
        });
      } else {
        _isBridgingSekaad = false;
        _isReturningToPortal = true;
      }
      return;
    }

    if (isSekaadReturnUrl(url)) {
      _stopSmsConsentForCompletedPayment();
      _sekaadBridgeTimer?.cancel();
      if ((!_isReturningToPortal || _isBridgingSekaad) && mounted) {
        setState(() {
          _isBridgingSekaad = false;
          _isReturningToPortal = true;
        });
      } else {
        _isBridgingSekaad = false;
        _isReturningToPortal = true;
      }
      return;
    }

    if (isSekaadGatewayUrl(url)) {
      final isTerminal =
          Uri.tryParse(url.trim())?.path.toLowerCase().contains('/terminal') ??
          false;
      if (_hasVisitedBank && !isTerminal) {
        _stopSmsConsentForCompletedPayment();
        _sekaadBridgeTimer?.cancel();
        if ((!_isReturningToPortal || _isBridgingSekaad) && mounted) {
          setState(() {
            _isBridgingSekaad = false;
            _isReturningToPortal = true;
          });
        } else {
          _isBridgingSekaad = false;
          _isReturningToPortal = true;
        }
      } else if (!_hasVisitedBank && !_isReturningToPortal && !_rendererGone) {
        if (!_isBridgingSekaad && mounted) {
          setState(() => _isBridgingSekaad = true);
        } else {
          _isBridgingSekaad = true;
        }
        if (_sekaadBridgeTimer == null || !(_sekaadBridgeTimer!.isActive)) {
          _armSekaadBridgeTimer();
        }
      }
      return;
    }

    if (isBankPaymentPageUrl(url, portalHost: widget.portalHost)) {
      if (isPageStart || isPageFinish) {
        _hasVisitedBank = true;
      }
      _sekaadBridgeTimer?.cancel();
      if (_isBridgingSekaad && mounted) {
        setState(() => _isBridgingSekaad = false);
      } else {
        _isBridgingSekaad = false;
      }
      unawaited(widget.onProtectWebViewRenderer?.call());
      if (isPageFinish &&
          !_smsConsentArmedForBankPage &&
          _receivedOtp == null &&
          !_paymentSuccessDetected &&
          !_isReturningToPortal &&
          !_portalReturnCompleted) {
        _smsConsentArmedForBankPage = true;
        unawaited(_ensureSmsUserConsentStarted(force: true));
      }
    }
  }

  void _onPageStarted(String url) {
    _portalFallbackTimer?.cancel();
    _updateUrlTransitionState(url, isPageStart: true, isPageFinish: false);
    unawaited(widget.onProtectWebViewRenderer?.call());
    if (_isPortalUrl(url)) {
      // Resilient fallback timer: if portal callback is slow or hangs, settle via app transport
      _portalFallbackTimer = Timer(const Duration(seconds: 15), () {
        if (!_disposed && mounted && !_returned) {
          _returned = true;
          unawaited(_finishAndReturn());
        }
      });
    }
  }

  void _checkUrl(String url) {
    _updateUrlTransitionState(url, isPageStart: false, isPageFinish: false);
  }

  void _onPageFinished(String url) {
    _updateUrlTransitionState(url, isPageStart: false, isPageFinish: true);
    if (_isPortalUrl(url)) {
      // Re-inject script to inspect return receipt on the portal
      unawaited(_injectGatewayScript());

      // Arm the short 3500ms fallback only when we actually observed onPageStarted for the portal
      // callback; WebViewClient can fire a spurious pre-navigation onPageFinished beforehand.
      final timeout = _portalPageStarted
          ? const Duration(milliseconds: 3500)
          : const Duration(seconds: 15);
      _portalFallbackTimer?.cancel();
      _portalFallbackTimer = Timer(timeout, () {
        if (!_disposed && mounted && !_returned) {
          _returned = true;
          unawaited(_finishAndReturn());
        }
      });
    }
  }

  static Future<void> _copyQuietly(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      // Fails on Android 10+ when the window loses focus during system transitions.
    }
  }

  void _handleIncomingSms(String sms) {
    if (!mounted || _disposed) return;
    final code = extractOtpCode(sms);
    if (code == null || code.isEmpty) {
      // A non-OTP SMS (e.g. a delayed debit alert from a prior payment)
      // consumes Play Services' one-shot User Consent session; re-arm
      // automatically so the incoming OTP SMS can still show the popup.
      _scheduleSmsConsentAutoRearm(delay: const Duration(milliseconds: 600));
      return;
    }
    _smsRearmTimer?.cancel();
    setState(() {
      _receivedOtp = code;
    });
    // Clipboard writes can fail on Android 10+ while the consent dialog is
    // dismissing (window has no focus yet). Handled quietly.
    unawaited(_copyQuietly(code));
    unawaited(_applyIncomingOtp(code));
  }

  Future<void> _applyIncomingOtp(String code) async {
    final filled = await _autoFillOtp(code);
    if (!mounted || _disposed) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger != null && mounted && !_disposed) {
      final msg = filled
          ? 'رمز دوم پویا (${toPersianDigits(code)}) با موفقیت در فیلد مربوطه درج شد.'
          : 'رمز دوم پویا (${toPersianDigits(code)}) دریافت شد.';
      messenger.showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: Colors.teal.shade800,
          duration: const Duration(seconds: 4),
          action: SnackBarAction(
            label: 'درج مجدد',
            textColor: Colors.white,
            onPressed: () {
              if (!_disposed && mounted && _controller != null) {
                unawaited(_autoFillOtp(code));
              }
            },
          ),
        ),
      );
    }
  }

  Future<bool> _autoFillOtp(String otp) async {
    final script =
        '''
(function() {
  const otp = '$otp';
  function setVal(el, val) {
    if (!el || !val) return false;
    // No focus() and no synthetic blur: focusing would raise the keyboard right as
    // the SMS consent dialog closes, which crashes the IME on some OEM builds.
    // A direct property write plus input/change events is enough for the bank form.
    try {
      const proto = window.HTMLInputElement.prototype;
      const setter = Object.getOwnPropertyDescriptor(proto, 'value')?.set;
      if (setter) {
        setter.call(el, val);
      } else {
        el.value = val;
      }
    } catch (_) {
      el.value = val;
    }
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
    return true;
  }

  function isVisible(el, doc) {
    try {
      const view = (doc && doc.defaultView) || window;
      const style = view && view.getComputedStyle ? view.getComputedStyle(el) : null;
      return style
          ? (style.display !== 'none' && style.visibility !== 'hidden' && !el.disabled)
          : !el.disabled;
    } catch (_) {
      return !el.disabled;
    }
  }

  const selectors = [
    '#pin2', '#txtPin2', '#txtCardPin2', '#secondPassword', '#SecondPassword',
    '#pin', '#txtPassword', '#txtPin', '#otp', '#txtOtp', '#input-pin2',
    'input[autocomplete="one-time-code"]',
    'input[name="pin2" i]', 'input[id="pin2" i]',
    'input[name*="pin2" i]', 'input[id*="pin2" i]',
    'input[name*="otp" i]', 'input[id*="otp" i]',
    'input[name*="secondpass" i]', 'input[id*="secondpass" i]',
    'input[name*="secondpin" i]', 'input[id*="secondpin" i]',
    'input[placeholder*="رمز دوم" i]', 'input[placeholder*="رمز پویا" i]', 'input[placeholder*="رمز اینترنتی" i]',
    'input[aria-label*="رمز دوم" i]', 'input[aria-label*="رمز پویا" i]',
    'input[placeholder*="رمز" i]:not([placeholder*="کارت" i]):not([placeholder*="cvv" i]):not([placeholder*="تاریخ" i])'
  ];

  // Bounded recursion: 4 is the deepest real-world bank iframe nesting observed
  // in Iranian gateways.
  function fillInDoc(doc, depth) {
    if (!doc || depth > 4) return false;
    for (const s of selectors) {
      try {
        const el = doc.querySelector(s);
        if (!el || el.type === 'hidden' || el.disabled) continue;
        if (!isVisible(el, doc)) continue;
        setVal(el, otp);
        return true;
      } catch(_) {}
    }
    let iframes = [];
    try {
      iframes = doc.querySelectorAll('iframe');
    } catch(_) {
      return false;
    }
    for (const ifr of iframes) {
      // Cross-origin frames throw on contentDocument/contentWindow access; that is
      // expected and must never escape this function.
      try {
        const subDoc = ifr.contentDocument || (ifr.contentWindow && ifr.contentWindow.document);
        if (subDoc && fillInDoc(subDoc, depth + 1)) return true;
      } catch(_) {}
    }
    return false;
  }

  return fillInDoc(document, 0);
})();
''';
    try {
      if (_controller == null) return false;
      final result = await _controller!
          .runJavaScriptReturningResult(script)
          .timeout(const Duration(seconds: 2));
      return result == true || result == 'true' || result == 1;
    } catch (_) {
      return false;
    }
  }

  void _handleWebViewRendererGone(bool didCrash) {
    if (_disposed || !mounted) return;
    _portalFallbackTimer?.cancel();
    _sekaadBridgeTimer?.cancel();
    if (_paymentSuccessDetected || _isReturningToPortal) {
      if (!_returned) {
        _returned = true;
        unawaited(_finishAndReturn());
      }
      return;
    }
    setState(() {
      _rendererGone = true;
      _isBridgingSekaad = false;
      _controller = null;
    });
  }

  void _recoverFromRendererGone() {
    if (_disposed || !mounted) return;
    setState(() {
      _rendererGone = false;
      _error = null;
      _hasVisitedBank = false;
      _portalPageStarted = false;
      _smsConsentArmedForBankPage = false;
      _smsConsentAutoRearmCount = 0;
      _isBridgingSekaad = isSekaadGatewayUrl(widget.gateway.toString());
    });
    unawaited(_ensureSmsUserConsentStarted(force: true));
    if (_isBridgingSekaad) {
      _armSekaadBridgeTimer();
    }
    unawaited(_initializeAndLoad());
  }

  void _teardownController(WebViewController? controller) {
    if (controller == null) return;
    unawaited(
      controller
          .runJavaScript(
            'try{if(window.__bankCaptureInterval){clearInterval(window.__bankCaptureInterval);window.__bankCaptureInterval=null;}if(window.__sekaadInterval){clearInterval(window.__sekaadInterval);window.__sekaadInterval=null;}if(window.__sekaadObserver){window.__sekaadObserver.disconnect();window.__sekaadObserver=null;}}catch(e){}',
          )
          .catchError((_) {}),
    );
    unawaited(
      controller
          .removeJavaScriptChannel('BankCardCaptureChannel')
          .catchError((_) {}),
    );
    unawaited(
      controller.loadRequest(Uri.parse('about:blank')).catchError((_) {}),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _portalFallbackTimer?.cancel();
    _sekaadBridgeTimer?.cancel();
    _smsRearmTimer?.cancel();
    _stopSmsConsentForCompletedPayment();
    widget.onListenOtpSms?.call(null);
    widget.onListenSmsConsentEnded?.call(null);
    widget.onListenWebViewRendererGone?.call(null);
    unawaited(widget.onCleanupPaymentWebView?.call());
    final controller = _controller;
    // Any pending SnackBar action or banner tap must not touch a disposed controller.
    _controller = null;
    _receivedOtp = null;
    _teardownController(controller);
    super.dispose();
  }

  Future<void> _handleExitRequested() async {
    if (_paymentSuccessDetected &&
        !_isReturningToPortal &&
        !_portalReturnCompleted &&
        !_isDesktop) {
      final leaveNow = await showDialog<bool>(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          title: const Text('انتقال به سامانه دانشگاه در حال انجام است'),
          content: const Text(
            'پرداخت بانکی انجام شده اما درگاه هنوز اطلاعات تراکنش را به سامانه دانشگاه تحویل نداده است. لطفاً چند ثانیه صبر کنید تا صفحه به طور خودکار بسته شود.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: const Text('صبر می‌کنم'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: const Text('بستن به هر حال'),
            ),
          ],
        ),
      );
      if (leaveNow != true || !mounted) return;
    }
    await _finishAndReturn();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        await _handleExitRequested();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت به برنامه',
            onPressed: _handleExitRequested,
          ),
          title: const Text('پرداخت اینترنتی'),
          actions: [
            FilledButton.tonalIcon(
              onPressed: _handleExitRequested,
              icon: Icon(
                Icons.check_circle_outline,
                color: _paymentSuccessDetected
                    ? AppColors.heldOf(context)
                    : null,
              ),
              label: Text(
                'تکمیل و بازگشت',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: _paymentSuccessDetected
                      ? AppColors.heldOf(context)
                      : null,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          bottom: _isDesktop || _progress >= 100
              ? null
              : PreferredSize(
                  preferredSize: const Size.fromHeight(3),
                  child: LinearProgressIndicator(value: _progress / 100),
                ),
        ),
        body: Column(
          children: [
            if (_error != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.all(12),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: theme.colorScheme.errorContainer,
                ),
                child: Text(
                  _error!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onErrorContainer,
                  ),
                ),
              ),
            if (_portalReturnCompleted)
              Container(
                width: double.infinity,
                color: Colors.teal.shade800,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    const Icon(Icons.verified, color: Colors.white, size: 22),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'تراکنش با موفقیت در سامانه دانشگاه ثبت شد. در حال بازگشت به برنامه...',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.teal.shade900,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                      ),
                      onPressed: _finishAndReturn,
                      child: const Text(
                        'تکمیل و بازگشت',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              )
            else if (_paymentSuccessDetected)
              Container(
                width: double.infinity,
                color: Colors.green.shade800,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: const Row(
                  children: [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.white,
                      ),
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'پرداخت با موفقیت انجام شد! در حال انتقال خودکار به سامانه دانشگاه؛ لطفاً صفحه را نبندید...',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (!_isReturningToPortal &&
                !_portalReturnCompleted &&
                !_isBridgingSekaad &&
                !_rendererGone) ...[
              if (_receivedOtp != null)
                Container(
                  width: double.infinity,
                  color: Colors.teal.shade50,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.mark_email_read,
                        color: Colors.teal,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'رمز دوم پویا: ${toPersianDigits(_receivedOtp!)}',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Colors.teal.shade900,
                          ),
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () {
                          final otp = _receivedOtp;
                          if (mounted && _controller != null && otp != null) {
                            unawaited(_autoFillOtp(otp));
                          }
                        },
                        icon: const Icon(Icons.paste, size: 16),
                        label: const Text('درج در درگاه'),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (_cards.isNotEmpty && _showSavedCardsBar)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withValues(
                      alpha: 0.5,
                    ),
                    border: Border(
                      bottom: BorderSide(
                        color: theme.dividerColor.withValues(alpha: 0.3),
                      ),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.shield_outlined,
                            size: 16,
                            color: Colors.teal,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'کارت‌های ذخیره‌شده (با احراز هویت بیومتریک):',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const Spacer(),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                            ),
                            onPressed: () =>
                                setState(() => _showSavedCardsBar = false),
                            icon: const Icon(Icons.keyboard, size: 16),
                            label: const Text(
                              'ورود دستی',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final card in _cards)
                              Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: InputChip(
                                  avatar: const Icon(Icons.payment, size: 16),
                                  label: Text(
                                    '${card.displayName} (${toPersianDigits(card.lastFourDigits)})',
                                  ),
                                  tooltip:
                                      'درج خودکار امن اطلاعات ${card.displayName}',
                                  onPressed: () => _handleCardTap(card),
                                  onDeleted: widget.onDeleteCard != null
                                      ? () async {
                                          await widget.onDeleteCard!(card.id);
                                          if (mounted) {
                                            setState(
                                              () => _cards.removeWhere(
                                                (c) => c.id == card.id,
                                              ),
                                            );
                                          }
                                        }
                                      : null,
                                  deleteIcon: const Icon(Icons.close, size: 14),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              else if (_cards.isNotEmpty && !_showSavedCardsBar)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.3,
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.keyboard, size: 16),
                      const SizedBox(width: 8),
                      const Text(
                        'حالت ورود دستی اطلاعات فعال است',
                        style: TextStyle(fontSize: 12),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: () =>
                            setState(() => _showSavedCardsBar = true),
                        icon: const Icon(Icons.credit_card, size: 16),
                        label: const Text(
                          'نمایش کارت‌ها',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            Expanded(
              child: _isDesktop
                  ? _buildDesktopView(theme)
                  : Stack(
                      children: [
                        Offstage(
                          offstage:
                              _isReturningToPortal ||
                              _portalReturnCompleted ||
                              _isBridgingSekaad ||
                              _rendererGone,
                          child: _controller != null
                              ? WebViewWidget(controller: _controller!)
                              : const Center(
                                  child: CircularProgressIndicator(),
                                ),
                        ),
                        if (_isBridgingSekaad &&
                            !_isReturningToPortal &&
                            !_portalReturnCompleted &&
                            !_rendererGone)
                          _buildSekaadBridgingView(theme),
                        if (_rendererGone) _buildRendererRecoveryView(theme),
                        if (_isReturningToPortal || _portalReturnCompleted)
                          _buildPortalReturnLoadingView(theme),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSekaadBridgingView(ThemeData theme) {
    return Container(
      width: double.infinity,
      color: theme.colorScheme.surface,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer.withValues(
                  alpha: 0.3,
                ),
                shape: BoxShape.circle,
              ),
              child: CircularProgressIndicator(
                strokeWidth: 3.5,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'در حال اتصال مستقیم به درگاه پرداخت بانکی...',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Text(
              'لطفاً چند لحظه صبر کنید تا صفحه پرداخت بانک بارگذاری شود.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRendererRecoveryView(ThemeData theme) {
    return Container(
      width: double.infinity,
      color: theme.colorScheme.surface,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.refresh_rounded,
              size: 56,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 20),
            Text(
              'صفحه درگاه بانکی متوقف شد',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Text(
              'برای ادامه پرداخت می‌توانید درگاه را مجدداً بارگذاری کنید یا به برنامه بازگردید.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _recoverFromRendererGone,
              icon: const Icon(Icons.refresh),
              label: const Text('تلاش مجدد'),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () {
                if (mounted) {
                  Navigator.of(context).pop();
                }
              },
              child: const Text('بازگشت به برنامه'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPortalReturnLoadingView(ThemeData theme) {
    return Container(
      width: double.infinity,
      color: theme.colorScheme.surface,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 400),
                child: _portalReturnCompleted
                    ? (_portalReturnFailed
                          ? Container(
                              key: const ValueKey('failed'),
                              width: 80,
                              height: 80,
                              decoration: BoxDecoration(
                                color: Colors.red.shade50,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.cancel_rounded,
                                size: 64,
                                color: Colors.red.shade700,
                              ),
                            )
                          : Container(
                              key: const ValueKey('done'),
                              width: 80,
                              height: 80,
                              decoration: BoxDecoration(
                                color: Colors.green.shade50,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.check_circle_rounded,
                                size: 64,
                                color: Colors.green.shade700,
                              ),
                            ))
                    : Container(
                        key: const ValueKey('loading'),
                        width: 80,
                        height: 80,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer.withValues(
                            alpha: 0.3,
                          ),
                          shape: BoxShape.circle,
                        ),
                        child: CircularProgressIndicator(
                          strokeWidth: 3.5,
                          color: theme.colorScheme.primary,
                        ),
                      ),
              ),
              const SizedBox(height: 24),
              Text(
                _portalReturnCompleted
                    ? (_portalReturnFailed
                          ? (_paymentSuccessDetected
                                ? 'پرداخت بانکی موفق؛ در حال استعلام و شارژ حساب'
                                : 'تراکنش در سامانه دانشگاه ثبت نشد')
                          : 'پرداخت با موفقیت انجام شد')
                    : 'در حال ثبت نهایی در سامانه دانشگاه',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: (_portalReturnFailed && !_paymentSuccessDetected)
                      ? Colors.red.shade700
                      : null,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                _portalReturnCompleted
                    ? (_portalReturnFailed
                          ? (_paymentSuccessDetected
                                ? 'مبلغ از کارت بانکی کسر شد اما سامانه دانشگاه در ثبت خودکار با تأخیر مواجه گردید. برنامه در حال استعلام و تکمیل فرآیند است...'
                                : 'اطلاعات تراکنش در سامانه دانشگاه تأیید نشد. در صورت کسر وجه، مبلغ توسط بانک عودت خواهد شد.')
                          : 'در حال انتقال به برنامه و به‌روزرسانی موجودی...')
                    : 'ارتباط با سرور دانشگاه جهت تأیید تراکنش بانکی و افزایش اعتبار برقرار است. لطفاً شکیبا باشید...',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.6,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 32),
              FilledButton.tonal(
                onPressed: _isFinishing ? null : _finishAndReturn,
                child: _isFinishing
                    ? const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          SizedBox(width: 8),
                          Text('در حال به‌روزرسانی موجودی...'),
                        ],
                      )
                    : const Text('بازگشت به برنامه'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopView(ThemeData theme) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    Icons.payment_outlined,
                    size: 64,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'انتقال به درگاه رسمی پرداخت شاپرک',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'در نسخه ویندوز و مک، جهت حفظ بالاترین سطح امنیت بانکی، درگاه پرداخت شاپرک در مرورگر اصلی سیستم شما باز می‌شود.\n'
                    'پس از تکمیل تراکنش در مرورگر، روی دکمه «تکمیل و ثبت نهایی در برنامه» کلیک کنید تا موجودی حساب شما به‌روزرسانی شود.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.7,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        onPressed: _finishAndReturn,
                        icon: const Icon(Icons.check_circle_outline),
                        label: const Text('تکمیل و ثبت نهایی در برنامه'),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _openInExternalBrowser(force: true),
                        icon: const Icon(Icons.open_in_browser),
                        label: const Text('باز کردن مجدد درگاه'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_cards.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    const Divider(),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        const Icon(Icons.credit_card, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'کپی سریع اطلاعات کارت‌های بانکی ذخیره‌شده:',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    for (final card in _cards)
                      _DesktopCardTile(
                        card: card,
                        onAuthenticateBiometric: widget.onAuthenticateBiometric,
                        onDelete: widget.onDeleteCard != null
                            ? () async {
                                await widget.onDeleteCard!(card.id);
                                if (mounted) {
                                  setState(
                                    () => _cards.removeWhere(
                                      (c) => c.id == card.id,
                                    ),
                                  );
                                }
                              }
                            : null,
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopCardTile extends StatelessWidget {
  const _DesktopCardTile({
    required this.card,
    this.onAuthenticateBiometric,
    this.onDelete,
  });

  final SavedBankCard card;
  final Future<bool> Function()? onAuthenticateBiometric;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pan = card.cleanPan;
    final formattedPan = pan.length == 16
        ? '${pan.substring(0, 4)} - ${pan.substring(4, 8)} - ${pan.substring(8, 12)} - ${pan.substring(12, 16)}'
        : pan;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.payment, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  card.displayName,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  toPersianDigits(formattedPan),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontFamily: 'monospace',
                  ),
                  textDirection: TextDirection.ltr,
                ),
                if (card.expMonth != null && card.expYear != null)
                  Text(
                    'انقضا: ${toPersianDigits(card.expYear!)}/${toPersianDigits(card.expMonth!)}${card.cvv2 != null ? ' | CVV2: ذخیره امن' : ''}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.copy, size: 18),
            tooltip: 'کپی شماره کارت',
            onPressed: () {
              unawaited(_TopUpGatewayScreenState._copyQuietly(pan));
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    'شماره کارت ${card.displayName} در کلیپ‌بورد کپی شد.',
                  ),
                  duration: const Duration(seconds: 2),
                ),
              );
            },
          ),
          if (card.expMonth != null && card.expYear != null)
            IconButton(
              icon: const Icon(Icons.calendar_today, size: 18),
              tooltip: 'کپی تاریخ انقضا',
              onPressed: () {
                final exp = '${card.expYear}/${card.expMonth}';
                unawaited(_TopUpGatewayScreenState._copyQuietly(exp));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('تاریخ انقضا ($exp) در کلیپ‌بورد کپی شد.'),
                    duration: const Duration(seconds: 2),
                  ),
                );
              },
            ),
          if (card.cvv2 != null && card.cvv2!.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.password, size: 18),
              tooltip: 'کپی کد CVV2',
              onPressed: () async {
                if (onAuthenticateBiometric != null) {
                  final ok = await onAuthenticateBiometric!();
                  if (!ok) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'احراز هویت انجام نشد. کد CVV2 کپی نشد.',
                          ),
                          backgroundColor: Colors.red,
                        ),
                      );
                    }
                    return;
                  }
                }
                await _TopUpGatewayScreenState._copyQuietly(card.cvv2!);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('کد CVV2 در کلیپ‌بورد کپی شد.'),
                      duration: Duration(seconds: 2),
                    ),
                  );
                }
              },
            ),
          if (onDelete != null)
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 18),
              tooltip: 'حذف کارت',
              onPressed: onDelete,
            ),
        ],
      ),
    );
  }
}
