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
import 'package:flutter/material.dart';

import '../../theme/theme.dart';

import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../../core/finance/bank_card.dart';
import '../../../core/auth/otp_extractor.dart';
import '../../../core/shared/diag_log.dart';
import '../../../core/shared/persian.dart';
import '../../../platform/url_launcher.dart';
import 'bank_card_vault_sheet.dart';
import 'gateway_js_scripts.dart';
import 'gateway_url_rules.dart';

export 'bank_card_vault_sheet.dart' show showSaveBankCardDialog;
export 'gateway_js_scripts.dart';
export 'gateway_url_rules.dart';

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
    this.diagLog,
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

  /// Optional diagnostic ring buffer for recording gateway/TLS errors without PII.
  final DiagLog? diagLog;

  @override
  State<TopUpGatewayScreen> createState() => _TopUpGatewayScreenState();
}

class _TopUpGatewayScreenState extends State<TopUpGatewayScreen>
    with WidgetsBindingObserver {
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
  bool _awaitingOtp = true;
  bool _smsStartInFlight = false;
  bool _smsForcePending = false;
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
    WidgetsBinding.instance.addObserver(this);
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

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _awaitingOtp &&
        !_disposed &&
        mounted &&
        !_paymentSuccessDetected &&
        !_isReturningToPortal &&
        !_portalReturnCompleted) {
      // Non-force check lets Android reuse a fresh in-flight GMS session (no
      // duplicate queue entry), preserve any deferred consent intent or pending
      // OTP, and arm a fresh request if the previous window aged out.
      unawaited(_ensureSmsUserConsentStarted());
    }
  }

  Future<void> _ensureSmsUserConsentStarted({
    bool force = false,
    bool resetRearmBudget = false,
  }) async {
    if (_disposed ||
        !mounted ||
        _paymentSuccessDetected ||
        _isReturningToPortal ||
        _portalReturnCompleted) {
      return;
    }
    if (resetRearmBudget) {
      _smsConsentAutoRearmCount = 0;
    }
    _smsRearmTimer?.cancel();
    _smsRearmTimer = null;
    if (_smsStartInFlight) {
      if (force) {
        _smsForcePending = true;
      }
      return;
    }
    _smsStartInFlight = true;
    _smsConsentStopped = false;
    try {
      final starter = force
          ? (widget.onRestartSmsUserConsent ?? widget.onStartSmsUserConsent)
          : widget.onStartSmsUserConsent;
      await starter?.call();
    } catch (e) {
      widget.diagLog?.record(
        area: 'gateway',
        code: 'sms_consent_start_failed',
        detail: e.runtimeType.toString(),
      );
    } finally {
      _smsStartInFlight = false;
      if (_smsForcePending) {
        _smsForcePending = false;
        if (!_disposed &&
            mounted &&
            _awaitingOtp &&
            !_paymentSuccessDetected &&
            !_isReturningToPortal &&
            !_portalReturnCompleted) {
          unawaited(_ensureSmsUserConsentStarted(force: true));
        }
      }
    }
  }

  void _stopSmsConsentForCompletedPayment() {
    _smsRearmTimer?.cancel();
    _smsRearmTimer = null;
    _awaitingOtp = false;
    _smsForcePending = false;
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
        !_awaitingOtp) {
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
          !_awaitingOtp) {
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
        !_awaitingOtp) {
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
            widget.diagLog?.record(
              area: 'gateway_tls',
              code: 'webview_ssl_rejected',
            );
            try {
              await request.cancel();
            } catch (e) {
              // Fail-closed: never proceed on an SSL authentication error.
              widget.diagLog?.record(
                area: 'gateway_tls',
                code: 'webview_ssl_cancel_failed',
                detail: e.runtimeType.toString(),
              );
            }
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
    } catch (e) {
      widget.diagLog?.record(
        area: 'gateway',
        code: 'webview_init_fallback',
        detail: e.runtimeType.toString(),
      );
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
      } catch (e) {
        // Best-effort: a browser that cannot be opened must not break the
        // payment screen, and tests may inject a launcher that throws.
        widget.diagLog?.record(
          area: 'gateway',
          code: 'external_browser_launch_failed',
          detail: e.runtimeType.toString(),
        );
      }
      return;
    }
    // `flutter test` runs on the host desktop, so `Platform.isWindows` is true
    // inside a widget test even though no user is watching. Starting the real
    // browser there leaves a stray tab behind on every test run; the injected
    // callback above is the seam tests use when they want to observe a launch.
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    await launchExternalUrl(widget.gateway.toString());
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
      } else if (type == 'otp_requested' || type == 'payment_form_ready') {
        if (!_paymentSuccessDetected &&
            !_isReturningToPortal &&
            !_portalReturnCompleted) {
          _awaitingOtp = true;
          unawaited(_ensureSmsUserConsentStarted(resetRearmBudget: true));
        }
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
    try {
      if (_disposed || _controller == null) return;
      await _controller!.runJavaScript(kGatewayInjectionScript);
    } catch (_) {}
  }

  Future<void> _autoFillCard(SavedBankCard card) async {
    final script = buildAutoFillCardScript(card);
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
        !_paymentSuccessDetected &&
        !_isReturningToPortal &&
        !_portalReturnCompleted) {
      _awaitingOtp = true;
      unawaited(_ensureSmsUserConsentStarted(resetRearmBudget: true));
    }
  }

  Future<void> _promptSaveCardIfPending() async {
    final card = _pendingCardToSave;
    if (card == null || _hasPromptedSaveCard) return;
    if (_cards.any((c) => c.cleanPan == card.cleanPan)) return;
    _hasPromptedSaveCard = true;

    final toSave = await showSaveBankCardDialog(context, card);
    if (toSave != null) {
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
          _awaitingOtp &&
          !_paymentSuccessDetected &&
          !_isReturningToPortal &&
          !_portalReturnCompleted) {
        _smsConsentArmedForBankPage = true;
        unawaited(_ensureSmsUserConsentStarted());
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

  void _handleIncomingSms(String sms) {
    if (!mounted || _disposed) return;
    final code = extractOtpCode(sms);
    if (code == null || code.isEmpty) {
      // A non-OTP SMS (e.g. a delayed debit alert from a prior payment)
      // consumes Play Services' one-shot User Consent session; re-arm
      // automatically so the incoming OTP SMS can still show the popup.
      _awaitingOtp = true;
      _scheduleSmsConsentAutoRearm(delay: const Duration(milliseconds: 600));
      return;
    }
    _smsRearmTimer?.cancel();
    _smsRearmTimer = null;
    _awaitingOtp = false;
    _smsConsentAutoRearmCount = 0;
    setState(() {
      _receivedOtp = code;
    });
    // Clipboard writes can fail on Android 10+ while the consent dialog is
    // dismissing (window has no focus yet). Handled quietly.
    unawaited(copyGatewayValueQuietly(code));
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
    final script = buildAutoFillOtpScript(otp);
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
      _awaitingOtp = true;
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
    WidgetsBinding.instance.removeObserver(this);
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
                  ? DesktopGatewayView(
                      cards: _cards,
                      onFinish: _finishAndReturn,
                      onReopenBrowser: () =>
                          _openInExternalBrowser(force: true),
                      onAuthenticateBiometric: widget.onAuthenticateBiometric,
                      onDeleteCard: widget.onDeleteCard != null
                          ? (cardId) async {
                              await widget.onDeleteCard!(cardId);
                              if (mounted) {
                                setState(
                                  () => _cards.removeWhere(
                                    (c) => c.id == cardId,
                                  ),
                                );
                              }
                            }
                          : null,
                    )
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
                          const SekaadBridgingView(),
                        if (_rendererGone)
                          GatewayRendererRecoveryView(
                            onRetry: _recoverFromRendererGone,
                          ),
                        if (_isReturningToPortal || _portalReturnCompleted)
                          PortalReturnLoadingView(
                            portalReturnCompleted: _portalReturnCompleted,
                            portalReturnFailed: _portalReturnFailed,
                            paymentSuccessDetected: _paymentSuccessDetected,
                            isFinishing: _isFinishing,
                            onFinish: _finishAndReturn,
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
