import 'package:bahonar_nut/adapter/cullinan/cullinan_parser.dart';
import 'package:bahonar_nut/transport/html_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

String _buildRealisticFoodBasketBuyHtml() {
  final viewState = 'A' * 36000;
  final rows = StringBuffer();
  for (var i = 2; i <= 7; i++) {
    final ctl = 'ctl0$i';
    final date = '1405/08/${10 + i}';
    final hallOptions = List.generate(
      4,
      (h) => '<option ${h == 0 ? 'selected="selected"' : ''} value="h$h">سلف شماره $h</option>',
    ).join();
    final foodOptions = List.generate(
      5,
      (f) =>
          '<option value="${62700 + i * 10 + f}">چلوکباب کوبیده ویژه $f - ${(180000 + f * 25000)} ریال</option>',
    ).join();
    rows.write('''
      <tr>
        <td><input id="cphMain_grdFoodBasketReservation_${ctl}_chkReserve" type="checkbox" name="ctl00\$cphMain\$grdFoodBasketReservation\$$ctl\$chkReserve" /></td>
        <td>ناهار</td>
        <td><select name="ctl00\$cphMain\$grdFoodBasketReservation\$$ctl\$drpSelf">$hallOptions</select></td>
        <td><select name="ctl00\$cphMain\$grdFoodBasketReservation\$$ctl\$drpFood">$foodOptions</select></td>
        <td>$date</td>
        <td>1</td>
        <td>0 ریال</td>
        <td><img id="cphMain_grdFoodBasketReservation_${ctl}_imgStaus" src="Images/empty.png" /></td>
      </tr>
    ''');
  }

  return '''
    <!DOCTYPE html>
    <html dir="rtl">
      <body>
        <form method="post" action="./FoodBasketBuy.aspx">
          <input type="hidden" name="__VIEWSTATE" id="__VIEWSTATE" value="$viewState" />
          <input type="hidden" name="__EVENTVALIDATION" id="__EVENTVALIDATION" value="${'B' * 4000}" />
          <input name="ctl00\$cphMain\$txtDate" id="cphMain_txtDate" type="text" value="1405/08/16" />
          <label id="cphMain_titleBoxValue">مهدی کریمی (موجودی: ۱۲۵,۰۰۰ ریال)</label>
          <table id="cphMain_grdFoodBasketReservation">
            <tr><th>انتخاب</th><th>روز</th><th>تاریخ</th><th>وعده</th><th>سلف</th><th>غذا</th><th>مبلغ</th><th>وضعیت</th></tr>
            ${rows.toString()}
          </table>
        </form>
      </body>
    </html>
  ''';
}

/// Tests for [html_parsing] backed by `package:html`.
void main() {
  group('textareaValue', () {
    test('reads a textarea by id', () {
      const html = '<textarea id="publicKeytxt" name="other">abc</textarea>';
      expect(textareaValue(html, 'publicKeytxt'), 'abc');
    });

    test('reads a textarea by name', () {
      const html = '<textarea name="loginSecurtxt" id="other">True</textarea>';
      expect(textareaValue(html, 'loginSecurtxt'), 'True');
    });

    test('reads a textarea that carries both id and name', () {
      const html =
          '<textarea name="loginSecurtxt" id="loginSecurtxt">True</textarea>';
      expect(textareaValue(html, 'loginSecurtxt'), 'True');
    });

    test('prefers the id when two textareas share the name', () {
      const html =
          '<textarea id="loginSecurtxt">True</textarea>'
          '<textarea name="loginSecurtxt">False</textarea>';
      expect(textareaValue(html, 'loginSecurtxt'), 'True');
    });

    test('reads multiline PEM content', () {
      const pem =
          '-----BEGIN PUBLIC KEY-----\n'
          'MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA\n'
          'AQAB\n'
          '-----END PUBLIC KEY-----';
      final html =
          '<textarea name="publicKeytxt" id="publicKeytxt">$pem</textarea>';
      expect(textareaValue(html, 'publicKeytxt'), pem);
    });

    test('returns an empty string when the textarea is absent', () {
      expect(textareaValue('<html><body></body></html>', 'publicKeytxt'), '');
    });

    test('does not read an input with the same name', () {
      const html = '<input type="hidden" name="publicKeytxt" value="abc" />';
      expect(textareaValue(html, 'publicKeytxt'), '');
    });
  });

  group('HTML5 attribute, entity, and fragment resilience', () {
    test('handles single-quoted attributes, boolean flags, and reversed order', () {
      const html = '''
        <form>
          <input value='tok&amp;1' id='__VIEWSTATE' type='hidden'>
          <input disabled checked name="ctl00\$chkReserve" type='checkbox' value='on'>
          <select name='ctl00\$drpSelf'>
            <option value='1'>مرکزی</option>
            <option value='2' selected>فنی&nbsp;&amp;&nbsp;مهندسی</option>
          </select>
        </form>
      ''';

      expect(hiddenFieldValue(html, '__VIEWSTATE'), 'tok&1');
      final chk = inputBySuffix(html, 'chkReserve');
      expect(chk, isNotNull);
      expect(chk!.checked, isTrue);
      expect(chk.disabled, isTrue);

      final sel = selectBySuffix(html, 'drpSelf');
      expect(sel, isNotNull);
      expect(sel!.selectedValue, '2');
      expect(sel.selected?.text, 'فنی & مهندسی');
    });

    test('decodes HTML entities including ZWNJ and separates block/br tags', () {
      expect(
        stripTags('<span>قورمه&#x200c;سبزی<br/>با&nbsp;برنج &quot;ایرانی&quot;</span>'),
        'قورمه‌سبزی با برنج "ایرانی"',
      );
    });

    test('parses bare cell/row fragments cleanly', () {
      const rowFrag =
          '<td>ردیف ۱</td><td><select name="drpFood"><option value="10">عدس پلو</option></select></td>';
      expect(selectBySuffix(rowFrag, 'drpFood')?.options.single.value, '10');
      expect(
        rowStatus('<td><img id="cphMain_imgStaus" src="Images/AcceptGreen16.png" title="رزرو شده"></td>').held,
        isTrue,
      );
      expect(
        rowStatus('<img id="cphMain_imgStaus" title="رزرو شده، خورده نشده، غیرفعال" src="lockAcceptGreen24.png">').consumed,
        isFalse,
      );
      expect(
        rowStatus('<img id="cphMain_imgStaus" src="Images/Token_Eating20.png" title="خورده شده">').consumed,
        isTrue,
      );
      expect(
        rowStatus('<img id="cphMain_imgStaus" src="Images/lock24.png">').locked,
        isTrue,
      );
    });

    test('tableRows excludes nested child tables from outer table rows', () {
      const html = '''
        <table id="outerGrid">
          <tr>
            <td>outer-1</td>
            <td>
              <table id="innerGrid">
                <tr><td>inner-a</td><td>inner-b</td></tr>
              </table>
            </td>
          </tr>
        </table>
      ''';
      final outer = tableRows(html, 'outerGrid');
      expect(outer.length, 1);
      expect(outer.single.cell(0), 'outer-1');
    });
  });

  group('FoodBasketBuy.aspx DOM benchmark', () {
    test('parses ~50 KB FoodBasketBuy HTML well under 15 ms per iteration', () {
      final sample = _buildRealisticFoodBasketBuyHtml();
      expect(sample.length, greaterThan(40000));

      // Warm up JIT
      for (var i = 0; i < 5; i++) {
        // Append trailing space dynamically? Keep fresh string to avoid identical() cache shortcut in benchmark!
        final uncached = String.fromCharCodes(sample.codeUnits);
        final listings = CullinanParser.parseBasket(
          uncached,
          DateTime.utc(2026, 11, 7),
        );
        expect(listings.length, 30);
      }

      const iterations = 50;
      final sw = Stopwatch()..start();
      for (var i = 0; i < iterations; i++) {
        final uncached = String.fromCharCodes(sample.codeUnits);
        final listings = CullinanParser.parseBasket(
          uncached,
          DateTime.utc(2026, 11, 7),
        );
        expect(listings.length, 30);
      }
      sw.stop();

      final avgMs = sw.elapsedMicroseconds / (iterations * 1000.0);
      debugPrint(
        'FoodBasketBuy (~${(sample.length / 1024).toStringAsFixed(1)} KB) '
        'parseBasket avg: ${avgMs.toStringAsFixed(3)} ms/iter over $iterations runs',
      );
      expect(avgMs, lessThan(15.0));
    });
  });
}
