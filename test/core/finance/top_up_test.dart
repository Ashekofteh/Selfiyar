import 'package:test/test.dart';

import 'package:bahonar_nut/core/finance/top_up.dart';

void main() {
  group('the top-up amount', () {
    test('the portal accepts 120,000 Rial and refuses less', () {
      // The lower bound was bisected live against the portal on 2026-10-21
      // and confirmed again on 1405/09/08 (2026-11-29) against 8.11.2.0: the
      // portal accepts 120,000 and refuses 119,900 and 119,999 — and refuses
      // SILENTLY, re-rendering the amount form with no message (F56). So the
      // app is the only place the student can be told.
      expect(const TopUpAmount(119900).isValid, isFalse);
      expect(const TopUpAmount(119999).isValid, isFalse);
      expect(const TopUpAmount(120000).isValid, isTrue);
    });

    test('the portal accepts 15,000,000 Rial and refuses more', () {
      // The upper bound was confirmed live on 1405/09/08 (2026-11-29)
      // against portal 8.11.2.0. The old 8.10.27.1 cap was 5,000,000.
      expect(const TopUpAmount(15000000).isValid, isTrue);
      expect(const TopUpAmount(15000001).isValid, isFalse);
    });

    test('an amount inside the range is accepted', () {
      expect(const TopUpAmount(150000).isValid, isTrue);
      expect(const TopUpAmount(350000).isValid, isTrue);
      expect(const TopUpAmount(1000000).isValid, isTrue);
    });

    test('a non-positive amount is refused', () {
      expect(const TopUpAmount(0).isValid, isFalse);
      expect(const TopUpAmount(-1).isValid, isFalse);
    });

    test('a refused amount says what is wrong, in Persian', () {
      // The portal's own refusal is silent, so this message is the only
      // warning the student gets.
      expect(const TopUpAmount(50000).problem, isNotNull);
      expect(const TopUpAmount(50000).problem, contains('کمترین'));
      expect(const TopUpAmount(16000000).problem, contains('۱٬۵۰۰٬۰۰۰'));
      expect(
        const TopUpAmount(15000001).problem,
        'بیشترین مبلغ افزایش اعتبار ۱٬۵۰۰٬۰۰۰ تومان است.',
      );
      expect(const TopUpAmount(150000).problem, isNull);
    });

    test('the accepted range is one sentence for user-facing errors', () {
      expect(TopUpAmount.rangeLabel, contains('۱۲٬۰۰۰'));
      expect(TopUpAmount.rangeLabel, contains('۱٬۵۰۰٬۰۰۰'));
      expect(TopUpAmount.rangeLabel, 'کمترین ۱۲٬۰۰۰ و بیشترین ۱٬۵۰۰٬۰۰۰ تومان');
    });

    test('the bounds are stated in Toman, the unit the student sees', () {
      // 120,000 Rial is 12,000 Toman. The student never sees Rial.
      expect(const TopUpAmount(119999).problem, contains('۱۲٬۰۰۰'));
    });

    test('the amount converts to Toman', () {
      expect(const TopUpAmount(350000).toman, 35000);
      expect(const TopUpAmount(150000).toman, 15000);
    });
  });

  group('the payment list', () {
    test('the newest payment with the amount is the one that matched', () {
      // The portal's list is newest-first, and two attempts can share an
      // amount — so the newest match is the one the student just made.
      final payments = [
        const TopUpPayment(amountRial: 120000, status: TopUpStatus.paid),
        const TopUpPayment(amountRial: 120000, status: TopUpStatus.failed),
      ];

      final matched = matchTopUpPayment(payments, 120000);
      expect(matched, isNotNull);
      expect(matched!.status, TopUpStatus.paid);
    });

    test('no match when the amount is not in the list', () {
      const payments = [
        TopUpPayment(amountRial: 120000, status: TopUpStatus.paid),
      ];
      expect(matchTopUpPayment(payments, 500000), isNull);
    });

    test('a paid status is a paid status', () {
      expect(TopUpStatus.paid.isPaid, isTrue);
      expect(TopUpStatus.failed.isPaid, isFalse);
      expect(TopUpStatus.pending.isPaid, isFalse);
      expect(TopUpStatus.unknown.isPaid, isFalse);
    });

    test('pending is its own state, not a failure', () {
      // The portal re-queries the bank after the gateway returns, so a
      // payment sits in "pending" for a while. Calling that a failure would
      // tell the student their money was lost when it was not.
      expect(TopUpStatus.pending.isPending, isTrue);
      expect(TopUpStatus.failed.isPending, isFalse);
    });
  });

  group('M3 - the gateway is chosen by identity, not position', () {
    const broken = TopUpBank(
      id: r'ctl00$cphMain$dataLstBank$ctl00$imgBankLogo',
      name: 'درگاه پرداخت',
      logoPath: 'NewMelli.jpg',
    );
    const sadad = TopUpBank(
      id: r'ctl00$cphMain$dataLstBank$ctl01$imgBankLogo',
      name: 'درگاه سداد',
      logoPath: 'Sadad.png',
    );
    const sakad = TopUpBank(
      id: r'ctl00$cphMain$dataLstBank$ctl01$imgBankLogo',
      name: 'صندوق رفاه دانشجویان (سکاد)',
      logoPath: '../Images/Logo/Swf.jpg',
    );

    test('Sakad is chosen even when it is listed second', () {
      // 8.11.2.0's configured gateway is Sakad (F57). The portal controls
      // the order, so the broken first entry must not win by position.
      final selected = workingTopUpBanks([broken, sakad]);

      expect(selected, hasLength(1));
      expect(selected.single.name, contains('سکاد'));
      expect(selected.single.id, sakad.id);
    });

    test('Sakad is recognised by logo even when its title is empty', () {
      const emptyTitleSakad = TopUpBank(
        id: 'k_logo',
        name: '',
        logoPath: '../Images/Logo/Swf.jpg',
      );

      final selected = workingTopUpBanks([broken, emptyTitleSakad]);
      expect(selected.single.id, 'k_logo');
    });

    test('Sadad is chosen even when it is listed second', () {
      // The portal controls the order. Keeping `banks.first` would offer the
      // unconfigured gateway and hide the one the confirmation page proved
      // works (F57).
      final selected = workingTopUpBanks([broken, sadad]);

      expect(selected, hasLength(1));
      expect(selected.single.name, contains('سداد'));
      expect(selected.single.id, sadad.id);
    });

    test('Sadad is recognised by logo even when its title is empty', () {
      const emptyTitleSadad = TopUpBank(
        id: 's_logo',
        name: '',
        logoPath: 'Images/Bank/Sadad.png',
      );

      final selected = workingTopUpBanks([broken, emptyTitleSadad]);
      expect(selected.single.id, 's_logo');
    });

    test('an unrecognised list falls back to the first bank', () {
      const other = TopUpBank(id: 'x', name: 'درگاه پرداخت', logoPath: null);

      expect(workingTopUpBanks([other, broken]).single.id, 'x');
    });

    test('a single bank is returned as-is', () {
      expect(workingTopUpBanks([broken]).single.id, broken.id);
      expect(workingTopUpBanks([]), isEmpty);
    });
  });
}
