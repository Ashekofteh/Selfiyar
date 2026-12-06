import 'package:bahonar_nut/ui/features/top_up/top_up_gateway_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Sekaad URL classification', () {
    test('identifies Sekaad gateway domains case-insensitively', () {
      expect(isSekaadGatewayHost('services.sekaad.ir'), isTrue);
      expect(isSekaadGatewayHost('pay.sekaad.ir'), isTrue);
      expect(isSekaadGatewayHost('SEKAAD.IR '), isTrue);

      expect(isSekaadGatewayHost('sep.shaparak.ir'), isFalse);
      expect(isSekaadGatewayHost('nut.uk.ac.ir'), isFalse);
      expect(isSekaadGatewayHost('notsekaad.ir'), isFalse);

      expect(
        isSekaadGatewayUrl('https://services.sekaad.ir/pay/tok_123'),
        isTrue,
      );
      expect(
        isSekaadGatewayUrl(
          'https://pay.sekaad.ir/payments/tok_123/terminal?autoSubmit=true',
        ),
        isTrue,
      );
      expect(
        isSekaadGatewayUrl('https://pay.sekaad.ir/payments/callback'),
        isTrue,
      );
      expect(
        isSekaadGatewayUrl(
          'https://services.sekaad.ir/pay/tok?redirect=https://nut.uk.ac.ir/ePay/ePay_CallBack.aspx',
        ),
        isTrue,
      );
      expect(isSekaadGatewayUrl('about:blank'), isFalse);

      expect(
        isSekaadReturnUrl('https://pay.sekaad.ir/payments/callback'),
        isTrue,
      );
      expect(
        isSekaadReturnUrl('https://services.sekaad.ir/pay/tok_123?resume=1'),
        isTrue,
      );
      expect(
        isSekaadReturnUrl('https://services.sekaad.ir/pay/tok_123'),
        isFalse,
      );
      expect(
        isSekaadReturnUrl(
          'https://pay.sekaad.ir/payments/tok_123/terminal?autoSubmit=1',
        ),
        isFalse,
      );
      expect(
        isSekaadReturnUrl('https://sep.shaparak.ir/OnlinePG/OnlinePG'),
        isFalse,
      );
      expect(
        isSekaadReturnUrl('https://nut.uk.ac.ir/ePay/ePay_CallBack.aspx'),
        isFalse,
      );
    });

    test('distinguishes portal callback URLs from Sekaad query redirects', () {
      expect(
        isPortalCallbackUrl(
          'https://nut.uk.ac.ir/ePay/ePay_CallBack.aspx',
          portalHost: 'nut.uk.ac.ir',
        ),
        isTrue,
      );
      expect(
        isPortalCallbackUrl(
          'https://nut.uk.ac.ir/Refah/MyePay.aspx',
          portalHost: 'nut.uk.ac.ir',
        ),
        isTrue,
      );
      expect(
        isPortalCallbackUrl(
          'https://pay.sekaad.ir/payments/callback?return=https://nut.uk.ac.ir/ePay/ePay_CallBack.aspx',
          portalHost: 'nut.uk.ac.ir',
        ),
        isFalse,
      );
      expect(
        isPortalCallbackUrl(
          'https://sep.shaparak.ir/OnlinePG/OnlinePG',
          portalHost: 'nut.uk.ac.ir',
        ),
        isFalse,
      );
    });

    test('classifies only real bank payment pages as bank URLs', () {
      expect(
        isBankPaymentPageUrl(
          'https://sep.shaparak.ir/OnlinePG/OnlinePG',
          portalHost: 'nut.uk.ac.ir',
        ),
        isTrue,
      );
      expect(
        isBankPaymentPageUrl(
          'https://sadad.shaparak.ir/VPG/Purchase',
          portalHost: 'nut.uk.ac.ir',
        ),
        isTrue,
      );
      expect(
        isBankPaymentPageUrl(
          'https://services.sekaad.ir/pay/tok_123',
          portalHost: 'nut.uk.ac.ir',
        ),
        isFalse,
      );
      expect(
        isBankPaymentPageUrl(
          'https://pay.sekaad.ir/payments/callback',
          portalHost: 'nut.uk.ac.ir',
        ),
        isFalse,
      );
      expect(
        isBankPaymentPageUrl(
          'https://nut.uk.ac.ir/ePay/ePay_CallBack.aspx',
          portalHost: 'nut.uk.ac.ir',
        ),
        isFalse,
      );
      expect(
        isBankPaymentPageUrl('about:blank', portalHost: 'nut.uk.ac.ir'),
        isFalse,
      );
      expect(
        isBankPaymentPageUrl('javascript:void(0)', portalHost: 'nut.uk.ac.ir'),
        isFalse,
      );
    });
  });

  group('TopUpGatewayScreen lifecycle and renderer cleanup hooks', () {
    testWidgets(
      'registers and cleans up OTP, renderer listener, and payment cleanup across consecutive sessions',
      (tester) async {
        final smsListeners = <void Function(String)? >[];
        final rendererListeners = <void Function(bool)? >[];
        var startConsentCalls = 0;
        var stopConsentCalls = 0;
        var cleanupCalls = 0;

        Future<void> pumpGatewaySession() async {
          await tester.pumpWidget(
            MaterialApp(
              home: TopUpGatewayScreen(
                gateway: Uri.parse('https://services.sekaad.ir/pay/test_tok'),
                cookies: const {'ASP.NET_SessionId': 'abc'},
                portalHost: 'nut.uk.ac.ir',
                autoLaunchBrowser: false,
                onStartSmsUserConsent: () async {
                  startConsentCalls += 1;
                  return true;
                },
                onListenOtpSms: smsListeners.add,
                onStopSmsUserConsent: () async {
                  stopConsentCalls += 1;
                },
                onListenWebViewRendererGone: rendererListeners.add,
                onCleanupPaymentWebView: () async {
                  cleanupCalls += 1;
                },
              ),
            ),
          );
          await tester.pump();
        }

        await pumpGatewaySession();
        expect(startConsentCalls, 1);
        expect(smsListeners.length, 1);
        expect(smsListeners.last, isNotNull);
        expect(rendererListeners.length, 1);
        expect(rendererListeners.last, isNotNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(stopConsentCalls, 1);
        expect(cleanupCalls, 1);
        expect(smsListeners.last, isNull);
        expect(rendererListeners.last, isNull);

        await pumpGatewaySession();
        expect(startConsentCalls, 2);
        expect(smsListeners.last, isNotNull);
        expect(rendererListeners.last, isNotNull);

        smsListeners.last!.call('رمز پویا: 741852');
        await tester.pump();
        expect(find.textContaining('رمز دوم پویا: ۷۴۱۸۵۲'), findsOneWidget);
        expect(find.textContaining('رمز دوم پویا (۷۴۱۸۵۲) دریافت شد.'), findsOneWidget);

        rendererListeners.last!.call(true);
        await tester.pump();

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(stopConsentCalls, 2);
        expect(cleanupCalls, 2);
        expect(smsListeners.last, isNull);
        expect(rendererListeners.last, isNull);
      },
    );
  });
}
