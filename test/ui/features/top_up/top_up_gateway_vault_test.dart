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
    Future<void> Function(SavedBankCard)? onSaveCard,
    Future<void> Function(String)? onDeleteCard,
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
        onSaveCard: onSaveCard,
        onDeleteCard: onDeleteCard,
        onReturned: onReturned,
      ),
    );
  }

  group('TopUpGatewayScreen Card Vault & Security', () {
    testWidgets('displays saved cards and allows toggling manual entry mode', (
      tester,
    ) async {
      await tester.pumpWidget(createTestWidget());
      await tester.pumpAndSettle();

      // Verify cards bar header and card chip exist
      expect(
        find.text('کارت‌های ذخیره‌شده (با احراز هویت بیومتریک):'),
        findsOneWidget,
      );
      expect(find.byType(InputChip), findsOneWidget);
      expect(find.text('ورود دستی'), findsOneWidget);

      // Tap "ورود دستی" (manual entry)
      await tester.tap(find.text('ورود دستی'));
      await tester.pumpAndSettle();

      // Cards bar should now be collapsed and manual entry status shown
      expect(find.text('حالت ورود دستی اطلاعات فعال است'), findsOneWidget);
      expect(find.text('نمایش کارت‌ها'), findsOneWidget);
      expect(
        find.text('کارت‌های ذخیره‌شده (با احراز هویت بیومتریک):'),
        findsNothing,
      );

      // Tap "نمایش کارت‌ها" to expand back
      await tester.tap(find.text('نمایش کارت‌ها'));
      await tester.pumpAndSettle();

      expect(
        find.text('کارت‌های ذخیره‌شده (با احراز هویت بیومتریک):'),
        findsOneWidget,
      );
      expect(find.byType(InputChip), findsOneWidget);
    });

    testWidgets(
      'biometric gate blocks autofill if authentication fails or is cancelled',
      (tester) async {
        var biometricPrompted = false;

        await tester.pumpWidget(
          createTestWidget(
            onAuthenticateBiometric: () async {
              biometricPrompted = true;
              return false; // Authentication failed / cancelled
            },
          ),
        );
        await tester.pumpAndSettle();

        // Tap the card chip
        await tester.tap(find.byType(InputChip));
        await tester.pumpAndSettle();

        expect(biometricPrompted, isTrue);
        // SnackBar should warn about failed biometric auth
        expect(
          find.text('احراز هویت بیومتریک انجام نشد. اطلاعات کارت درج نگردید.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'biometric gate approves autofill when authentication succeeds',
      (tester) async {
        var biometricPrompted = false;

        await tester.pumpWidget(
          createTestWidget(
            onAuthenticateBiometric: () async {
              biometricPrompted = true;
              return true; // Authentication succeeded
            },
          ),
        );
        await tester.pumpAndSettle();

        // Tap the card chip
        await tester.tap(find.byType(InputChip));
        await tester.pumpAndSettle();

        expect(biometricPrompted, isTrue);
        expect(
          find.text('احراز هویت بیومتریک انجام نشد. اطلاعات کارت درج نگردید.'),
          findsNothing,
        );
      },
    );

    testWidgets('deleting card from vault invokes onDeleteCard callback', (
      tester,
    ) async {
      String? deletedCardId;

      await tester.pumpWidget(
        createTestWidget(
          onDeleteCard: (id) async {
            deletedCardId = id;
          },
        ),
      );
      await tester.pumpAndSettle();

      // Tap the delete icon on the chip
      await tester.tap(
        find.descendant(
          of: find.byType(InputChip),
          matching: find.byIcon(Icons.close),
        ),
      );
      await tester.pumpAndSettle();

      expect(deletedCardId, equals('c1'));
    });

    testWidgets('cancelling without payment does NOT show card save dialog', (
      tester,
    ) async {
      var returned = false;

      await tester.pumpWidget(
        createTestWidget(onReturned: () => returned = true),
      );
      await tester.pumpAndSettle();

      // Tap back button
      await tester.tap(find.byTooltip('بازگشت به برنامه'));
      await tester.pumpAndSettle();

      // Card save dialog must NOT appear
      expect(find.text('ذخیره امن در گاوصندوق کارت‌ها'), findsNothing);
      expect(returned, isTrue);
    });
  });

  group('JavaScript autofill escaping', () {
    test('escapes quotes, newlines, and JS line separators in card and OTP scripts', () {
      const hostileCard = SavedBankCard(
        id: 'c_evil',
        pan: '6219861012343769',
        cvv2: "123'; alert(1); //",
        expMonth: '08"\nconsole.log(1)',
        expYear: '05\u2028\u202999',
      );
      final cardScript = buildAutoFillCardScript(hostileCard);

      expect(cardScript, contains(r'''const cvv2 = "123'; alert(1); //";'''));
      expect(cardScript, contains(r'const expMonth = "08\"\nconsole.log(1)";'));
      expect(cardScript, contains(r'const expYear = "05\u2028\u202999";'));
      expect(cardScript.contains("const cvv2 = '"), isFalse);

      final otpScript = buildAutoFillOtpScript("9876'; alert('xss');//\u2028");
      expect(otpScript, contains(r'''const otp = "9876'; alert('xss');//\u2028";'''));
      expect(otpScript.contains("const otp = '"), isFalse);
    });
  });

  group('showSaveBankCardDialog CVV2 opt-in policy', () {
    Future<SavedBankCard?> pumpDialogHost(
      WidgetTester tester,
      SavedBankCard card, {
      required void Function(SavedBankCard? result) onResult,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fa', 'IR'),
          supportedLocales: const [Locale('fa', 'IR')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  final res = await showSaveBankCardDialog(context, card);
                  onResult(res);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return null;
    }

    testWidgets('CVV2 is unchecked by default and omitted when saved unchecked', (
      tester,
    ) async {
      SavedBankCard? saved;
      var resolved = false;
      await pumpDialogHost(
        tester,
        card1,
        onResult: (res) {
          saved = res;
          resolved = true;
        },
      );

      final checkboxFinder = find.byType(CheckboxListTile);
      expect(checkboxFinder, findsOneWidget);
      expect(tester.widget<CheckboxListTile>(checkboxFinder).value, isFalse);

      await tester.enterText(find.byType(TextField), 'کارت شخصی');
      await tester.tap(find.text('ذخیره امن کارت'));
      await tester.pumpAndSettle();

      expect(resolved, isTrue);
      expect(saved, isNotNull);
      expect(saved!.title, 'کارت شخصی');
      expect(saved!.cvv2, isNull);
    });

    testWidgets('CVV2 is preserved when user explicitly checks opt-in', (
      tester,
    ) async {
      SavedBankCard? saved;
      await pumpDialogHost(tester, card1, onResult: (res) => saved = res);

      final checkboxFinder = find.byType(CheckboxListTile);
      await tester.ensureVisible(checkboxFinder);
      await tester.tap(checkboxFinder);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(checkboxFinder).value, isTrue);
      expect(find.textContaining('CVV2: ذخیره می‌شود'), findsOneWidget);

      await tester.tap(find.text('ذخیره امن کارت'));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!.cvv2, '321');
    });

    testWidgets('omits CVV2 checkbox when card has no CVV2 and returns null on cancel', (
      tester,
    ) async {
      const noCvvCard = SavedBankCard(
        id: 'c2',
        pan: '6037991122334455',
        expMonth: '10',
        expYear: '06',
      );
      SavedBankCard? saved = card1;
      var resolved = false;

      await pumpDialogHost(
        tester,
        noCvvCard,
        onResult: (res) {
          saved = res;
          resolved = true;
        },
      );

      expect(find.byType(CheckboxListTile), findsNothing);
      await tester.tap(find.text('انصراف'));
      await tester.pumpAndSettle();

      expect(resolved, isTrue);
      expect(saved, isNull);
    });
  });
}
