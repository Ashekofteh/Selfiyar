import 'package:bahonar_nut/adapter/cullinan/parsers/basket_buy_parser.dart';
import 'package:bahonar_nut/adapter/cullinan/parsers/basket_sale_parser.dart';
import 'package:bahonar_nut/adapter/cullinan/parsers/finance_profile_parser.dart';
import 'package:bahonar_nut/adapter/cullinan/parsers/receipt_parser.dart';
import 'package:bahonar_nut/adapter/cullinan/parsers/reservation_parser.dart';
import 'package:bahonar_nut/core/meal/models.dart';
import 'package:test/test.dart';

void main() {
  group('Page-specific Cullinan parser modules', () {
    test('expose all page parsers directly', () {
      expect(
        CullinanReservationParser.gridIdFor(MealSlot.lunch),
        'grdReservationLunch',
      );
      expect(
        CullinanReservationParser.dishName('قورمه سبزی 250000 ریال'),
        'قورمه سبزی',
      );
      expect(CullinanBasketBuyParser.buyPageDate('<html></html>'), isNull);
      expect(
        CullinanBasketSaleParser.parseSaleReloadButton('<html></html>').name,
        r'ctl00$cphMain$btnFoodReload',
      );
      expect(
        CullinanReceiptParser.parseForgotReceiptAgreeButton('<html></html>'),
        isNull,
      );
      expect(
        CullinanFinanceProfileParser.extractStudentName('کاربر: علی رضایی - 401'),
        'علی رضایی',
      );
    });
  });
}
