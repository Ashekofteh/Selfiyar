import 'package:bahonar_nut/core/finance/bank_card.dart';
import 'package:bahonar_nut/ui/features/top_up/top_up_gateway_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const card1 = SavedBankCard(
    id: 'c1',
    pan: '6219861012343769',
    title: 'کارت اصلی سامان',
    bankName: 'بانک سامان',
    expMonth: '08',
    expYear: '05',
    cvv2: '321',
  );

  Widget createTestWidget({
    List<SavedBankCard> savedCards = const [card1],
    Future<bool> Function()? onAuthenticateBiometric,
    Future<bool> Function()? onStartSmsUserConsent,
    Future<bool> Function()? onRestartSmsUserConsent,
    void Function(void Function(String message)? handler)? onListenOtpSms,
    void Function(void Function(String reason)? handler)? onListenSmsConsentEnded,
    Future<void> Function()? onStopSmsUserConsent,
    Future<void> Function()? onCleanupPaymentWebView,
    void Function(void Function(bool didCrash)? handler)?
    onListenWebViewRendererGone,
    void Function()? onReturned,
  }) {
    return MaterialApp(
      locale: const Locale('fa', 'IR'),
      supportedLocales: const [Locale('fa', 'IR')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: TopUpGatewayScreen(
        gateway: Uri.parse('https://sep.shaparak.ir/OnlinePayment/test'),
        cookies: const {'ASP.NET_SessionId': 'session123'},
        portalHost: 'nut.uk.ac.ir',
        savedCards: savedCards,
        autoLaunchBrowser: false,
        onAuthenticateBiometric: onAuthenticateBiometric,
        onStartSmsUserConsent: onStartSmsUserConsent,
        onRestartSmsUserConsent: onRestartSmsUserConsent,
        onListenOtpSms: onListenOtpSms,
        onListenSmsConsentEnded: onListenSmsConsentEnded,
        onStopSmsUserConsent: onStopSmsUserConsent,
        onCleanupPaymentWebView: onCleanupPaymentWebView,
        onListenWebViewRendererGone: onListenWebViewRendererGone,
        onReturned: onReturned,
      ),
    );
  }

  group('TopUpGatewayScreen OTP Autofill & UI Integration', () {
    testWidgets('starts SMS user consent and receives OTP correctly', (
      tester,
    ) async {
      var smsStarted = false;
      void Function(String message)? smsCallback;

      await tester.pumpWidget(
        createTestWidget(
          onStartSmsUserConsent: () async {
            smsStarted = true;
            return true;
          },
          onListenOtpSms: (callback) {
            smsCallback = callback;
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(smsStarted, isTrue);
      expect(smsCallback, isNotNull);

      // Initially, no OTP chip is shown
      expect(find.textContaining('رمز دوم پویا:'), findsNothing);

      // Simulate incoming SMS from bank
      smsCallback!('بانک سامان\nرمز دوم پویا: 749215 برای خرید اینترنتی');
      await tester.pumpAndSettle();

      // OTP chip should now be visible with Persian digits
      expect(find.textContaining('رمز دوم پویا: ۷۴۹۲۱۵'), findsOneWidget);
      expect(find.text('درج در درگاه'), findsOneWidget);

      // SnackBar should confirm OTP receipt (truthful status: received, manual insertion available)
      expect(
        find.textContaining('رمز دوم پویا (۷۴۹۲۱۵) دریافت شد.'),
        findsOneWidget,
      );

      // Tap "درج در درگاه" chip button
      await tester.tap(find.text('درج در درگاه'));
      await tester.pumpAndSettle();
    });

    testWidgets('calls onReturned when clicking تکمیل و بازگشت', (
      tester,
    ) async {
      var returnedCalled = false;

      await tester.pumpWidget(
        createTestWidget(
          onReturned: () {
            returnedCalled = true;
          },
        ),
      );
      await tester.pumpAndSettle();

      // Tap "تکمیل و بازگشت" on AppBar
      await tester.tap(find.text('تکمیل و بازگشت'));
      await tester.pumpAndSettle();

      expect(returnedCalled, isTrue);
    });

    testWidgets(
      'handles consecutive payment sessions cleanly without stale callback leaks',
      (tester) async {
        void Function(String message)? currentSmsCallback;
        var startCount = 0;
        var stopCount = 0;

        // Session 1: First payment
        await tester.pumpWidget(
          createTestWidget(
            onStartSmsUserConsent: () async {
              startCount++;
              return true;
            },
            onStopSmsUserConsent: () async {
              stopCount++;
            },
            onListenOtpSms: (callback) {
              currentSmsCallback = callback;
            },
          ),
        );
        await tester.pumpAndSettle();

        expect(startCount, equals(1));
        final firstCallback = currentSmsCallback;
        expect(firstCallback, isNotNull);

        // Receive SMS in Session 1
        firstCallback!('بانک ملت: رمز دوم پویا: 554433');
        await tester.pumpAndSettle();
        expect(find.textContaining('رمز دوم پویا: ۵۵۴۴۳۳'), findsOneWidget);

        // Exit / Dispose Session 1
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(stopCount, equals(1));

        // Attempting to send an SMS to the disposed callback must NOT throw or crash
        expect(
          () => firstCallback('بانک ملت: رمز دوم پویا: 998877'),
          returnsNormally,
        );

        // Session 2: Second payment in same app lifecycle
        await tester.pumpWidget(
          createTestWidget(
            onStartSmsUserConsent: () async {
              startCount++;
              return true;
            },
            onStopSmsUserConsent: () async {
              stopCount++;
            },
            onListenOtpSms: (callback) {
              currentSmsCallback = callback;
            },
          ),
        );
        await tester.pumpAndSettle();

        expect(startCount, equals(2));
        final secondCallback = currentSmsCallback;
        expect(secondCallback, isNotNull);

        // Receive SMS in Session 2
        secondCallback!('بانک ملی: رمز دوم یکبار مصرف: 112233');
        await tester.pumpAndSettle();

        expect(find.textContaining('رمز دوم پویا: ۱۱۲۲۳۳'), findsOneWidget);
        expect(
          find.textContaining('رمز دوم پویا (۱۱۲۲۳۳) دریافت شد.'),
          findsOneWidget,
        );

        // Dispose Session 2
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(stopCount, equals(2));
      },
    );

    testWidgets(
      'registers and cleans up renderer-gone and payment cleanup across consecutive sessions',
      (tester) async {
        void Function(bool didCrash)? currentRendererCallback;
        var cleanupCount = 0;

        await tester.pumpWidget(
          createTestWidget(
            onCleanupPaymentWebView: () async {
              cleanupCount++;
            },
            onListenWebViewRendererGone: (callback) {
              currentRendererCallback = callback;
            },
          ),
        );
        await tester.pumpAndSettle();

        final firstRendererCallback = currentRendererCallback;
        expect(firstRendererCallback, isNotNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(cleanupCount, equals(1));
        expect(currentRendererCallback, isNull);
        expect(() => firstRendererCallback!(true), returnsNormally);

        await tester.pumpWidget(
          createTestWidget(
            onCleanupPaymentWebView: () async {
              cleanupCount++;
            },
            onListenWebViewRendererGone: (callback) {
              currentRendererCallback = callback;
            },
          ),
        );
        await tester.pumpAndSettle();

        final secondRendererCallback = currentRendererCallback;
        expect(secondRendererCallback, isNotNull);
        expect(() => secondRendererCallback!(false), returnsNormally);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(cleanupCount, equals(2));
        expect(currentRendererCallback, isNull);
      },
    );

    testWidgets(
      'auto-rearms SMS User Consent after non-OTP debit SMS and ended sessions',
      (tester) async {
        void Function(String message)? smsCallback;
        void Function(String reason)? endedCallback;
        var initialStartCount = 0;
        var forceRestartCount = 0;

        await tester.pumpWidget(
          createTestWidget(
            onStartSmsUserConsent: () async {
              initialStartCount++;
              return true;
            },
            onRestartSmsUserConsent: () async {
              forceRestartCount++;
              return true;
            },
            onListenOtpSms: (callback) => smsCallback = callback,
            onListenSmsConsentEnded: (callback) => endedCallback = callback,
          ),
        );
        await tester.pumpAndSettle();

        expect(initialStartCount, equals(1));
        expect(forceRestartCount, equals(0));

        // Simulate a delayed debit alert SMS from a previous payment (no OTP code).
        smsCallback!('بانک سامان: برداشت وجه مبلغ ۱۵٬۰۰۰ تومان با موفقیت انجام شد.');
        await tester.pump(const Duration(milliseconds: 700));
        expect(forceRestartCount, equals(1));
        expect(find.textContaining('رمز دوم پویا:'), findsNothing);

        // Simulate user cancelling or Play Services timing out before OTP arrives.
        endedCallback!('cancelled');
        await tester.pump(const Duration(milliseconds: 700));
        expect(forceRestartCount, equals(2));

        endedCallback!('timeout');
        await tester.pump(const Duration(milliseconds: 300));
        expect(forceRestartCount, equals(3));

        // Now the real OTP SMS arrives.
        smsCallback!('بانک سامان: رمز پویا 314159');
        await tester.pumpAndSettle();
        expect(find.textContaining('رمز دوم پویا: ۳۱۴۱۵۹'), findsOneWidget);

        // Once OTP has been received, ended notifications must not re-arm.
        endedCallback!('cancelled');
        await tester.pump(const Duration(milliseconds: 700));
        expect(forceRestartCount, equals(3));
      },
    );

    testWidgets(
      'ensures SMS User Consent without forcing duplicate GMS entries on saved card autofill and re-arms after prior OTP',
      (tester) async {
        void Function(String message)? smsCallback;
        void Function(String reason)? endedCallback;
        var startCount = 0;
        var forceRestartCount = 0;

        await tester.pumpWidget(
          createTestWidget(
            onAuthenticateBiometric: () async => true,
            onStartSmsUserConsent: () async {
              startCount++;
              return true;
            },
            onRestartSmsUserConsent: () async {
              forceRestartCount++;
              return true;
            },
            onListenOtpSms: (callback) => smsCallback = callback,
            onListenSmsConsentEnded: (callback) => endedCallback = callback,
          ),
        );
        await tester.pumpAndSettle();

        expect(startCount, equals(1));
        expect(forceRestartCount, equals(0));

        // First card tap calls non-force start so native reuses the fresh GMS listener
        // instead of appending an orphaned duplicate request.
        await tester.tap(find.text('کارت اصلی سامان (۳۷۶۹)'));
        await tester.pumpAndSettle();

        expect(startCount, equals(2));
        expect(forceRestartCount, equals(0));

        // Receive OTP #1; ended notifications stay quiet while not awaiting a new OTP.
        smsCallback!('بانک سامان: رمز پویا 111222');
        await tester.pumpAndSettle();
        expect(find.textContaining('رمز دوم پویا: ۱۱۱۲۲۲'), findsOneWidget);

        endedCallback!('timeout');
        await tester.pump(const Duration(milliseconds: 300));
        expect(forceRestartCount, equals(0));

        // User retries payment inside the same gateway screen by tapping a saved card:
        // consent is re-checked and auto-rearm is re-enabled for OTP #2.
        await tester.tap(find.text('کارت اصلی سامان (۳۷۶۹)'));
        await tester.pumpAndSettle();
        expect(startCount, equals(3));

        endedCallback!('cancelled');
        await tester.pump(const Duration(milliseconds: 700));
        expect(forceRestartCount, equals(1));

        smsCallback!('بانک سامان: رمز پویا 998877');
        await tester.pumpAndSettle();
        expect(find.textContaining('رمز دوم پویا: ۹۹۸۸۷۷'), findsOneWidget);
      },
    );

    testWidgets(
      'checks SMS User Consent on app resume only while awaiting an OTP',
      (tester) async {
        void Function(String message)? smsCallback;
        var startCount = 0;
        var forceRestartCount = 0;

        await tester.pumpWidget(
          createTestWidget(
            onStartSmsUserConsent: () async {
              startCount++;
              return true;
            },
            onRestartSmsUserConsent: () async {
              forceRestartCount++;
              return true;
            },
            onListenOtpSms: (callback) => smsCallback = callback,
          ),
        );
        await tester.pumpAndSettle();
        expect(startCount, equals(1));

        // Returning from background while waiting for OTP triggers non-force check.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        expect(startCount, equals(2));
        expect(forceRestartCount, equals(0));

        // After OTP is received, resuming must NOT re-arm (avoids debit SMS popups).
        smsCallback!('بانک ملت: رمز پویا 445566');
        await tester.pumpAndSettle();

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        expect(startCount, equals(2));
        expect(forceRestartCount, equals(0));
      },
    );
  });
}
