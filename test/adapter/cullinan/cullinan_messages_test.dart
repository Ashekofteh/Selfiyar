import 'package:bahonar_nut/adapter/cullinan/cullinan_client.dart';
import 'package:bahonar_nut/adapter/cullinan/cullinan_forms.dart';
import 'package:bahonar_nut/adapter/cullinan/cullinan_messages.dart';
import 'package:bahonar_nut/core/auth/session.dart';
import 'package:bahonar_nut/core/auth/session_manager.dart';
import 'package:bahonar_nut/core/meal/local_meal_store.dart';
import 'package:bahonar_nut/core/meal/models.dart';
import 'package:bahonar_nut/core/portal/portal.dart';
import 'package:bahonar_nut/core/shared/time.dart';
import 'package:bahonar_nut/platform/portal_sync.dart';
import 'package:bahonar_nut/transport/http_transport.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

class _TestMessageRecord {
  _TestMessageRecord({
    required this.title,
    required this.bodyHtml,
    required this.sentDate,
    required this.sentTime,
    required this.isUnread,
    this.stickyUnread = false,
  });

  final String title;
  final String bodyHtml;
  final String sentDate;
  final String sentTime;
  bool isUnread;
  final bool stickyUnread;
  String readDate = '1405/09/09';
  String readTime = '17:39:38';
}

/// Stateful mock Cullinan HTTP server modeling `MyMessage.aspx` locking.
class _StatefulMessagePortal {
  _StatefulMessagePortal({required this.pages});

  final List<List<_TestMessageRecord>> pages;
  final int balanceRial = 650000;
  final String reservationDateJalali = '1405/09/10';
  final String reservationFood = 'چلوکباب کوبیده';
  final int reservationPriceRial = 150000;

  final List<({String method, String path, Map<String, String> body})>
  requests = [];

  int _currentPage = 1;
  String? _openDialogBodyHtml;

  bool get isLocked => pages.any((page) => page.any((m) => m.isUnread));

  MockClient get httpClient => MockClient((request) async {
    final path = request.url.path;
    final bodyMap = request.method == 'POST'
        ? Uri.splitQueryString(request.body)
        : const <String, String>{};
    requests.add((method: request.method, path: path, body: bodyMap));

    // Login POST -> 302 to MyMessage.aspx when locked, or Reservation.aspx.
    if (path == '/' && request.method == 'GET') {
      return http.Response(_loginPageHtml, 200, headers: _htmlHeaders);
    }
    if (path == '/UserControls/Captcha.ashx' && request.method == 'GET') {
      return http.Response.bytes(
        const [0x47, 0x49, 0x46, 0x38, 0x39, 0x61],
        200,
        headers: {'content-type': 'image/gif'},
      );
    }
    if (path == '/' && request.method == 'POST') {
      final target = isLocked
          ? '/MyCullinan/MyMessage.aspx'
          : '/Reservation/Reservation.aspx';
      return http.Response(
        '',
        302,
        headers: {
          'location': target,
          'set-cookie': 'ASP.NET_SessionId=new-sid; path=/',
        },
      );
    }

    // Any authenticated page other than MyMessage.aspx redirects with 302 when
    // unread mandatory announcements remain.
    if (path != '/MyCullinan/MyMessage.aspx' && isLocked) {
      return http.Response(
        '',
        302,
        headers: {'location': '/MyCullinan/MyMessage.aspx'},
      );
    }

    if (path == '/MyCullinan/MyMessage.aspx') {
      if (request.method == 'GET') {
        _currentPage = 1;
        _openDialogBodyHtml = null;
        return http.Response(_renderMessagePage(), 200, headers: _htmlHeaders);
      }

      if (request.method == 'POST') {
        final eventTarget = bodyMap['__EVENTTARGET'] ?? '';
        final eventArg = bodyMap['__EVENTARGUMENT'] ?? '';
        if (eventTarget.contains('grdContent') &&
            eventArg.startsWith(r'Page$')) {
          final parsed = int.tryParse(eventArg.substring(5)) ?? 1;
          _currentPage = parsed.clamp(1, pages.length);
          _openDialogBodyHtml = null;
          return http.Response(
            _renderMessagePage(),
            200,
            headers: _htmlHeaders,
          );
        }

        // Locate clicked imgbtnMessageText coordinate submission.
        final rows = pages[_currentPage - 1];
        for (var i = 0; i < rows.length; i++) {
          final ctlIndex = (i + 2).toString().padLeft(2, '0');
          final btnName =
              'ctl00\$cphMain\$grdContent\$ctl$ctlIndex\$imgbtnMessageText';
          if (bodyMap.containsKey('$btnName.x')) {
            final record = rows[i];
            if (!record.stickyUnread) {
              record.isUnread = false;
            }
            _openDialogBodyHtml = record.bodyHtml;
            return http.Response(
              _renderMessagePage(),
              200,
              headers: _htmlHeaders,
            );
          }
        }
        return http.Response(_renderMessagePage(), 200, headers: _htmlHeaders);
      }
    }

    if (path == '/Reservation/Reservation.aspx') {
      final isNextWeek =
          request.method == 'POST' &&
          bodyMap['__EVENTTARGET'] == r'ctl00$cphMain$imgbtnNextWeek';
      return http.Response(
        _renderReservationPage(nextWeek: isNextWeek),
        200,
        headers: _htmlHeaders,
      );
    }
    if (path == '/MyCullinan/MyTransaction.aspx') {
      return http.Response(_transactionPageHtml, 200, headers: _htmlHeaders);
    }
    if (path == '/ePay/ePay_Payment.aspx') {
      return http.Response(_renderTopUpPage(), 200, headers: _htmlHeaders);
    }
    if (path == '/FoodBasket/FoodBasketBuy.aspx') {
      return http.Response(_basketBuyPageHtml, 200, headers: _htmlHeaders);
    }
    if (path == '/FoodBasket/FoodBasketSale.aspx') {
      if (request.method == 'GET') {
        return http.Response(_basketSaleStep0Html, 200, headers: _htmlHeaders);
      }
      if (!bodyMap.containsKey(r'ctl00$cphMain$btnFoodSell')) {
        return http.Response(_basketSaleStep1Html, 200, headers: _htmlHeaders);
      }
      return http.Response(_basketSaleStep2Html, 200, headers: _htmlHeaders);
    }
    if (path == '/Reservation/ForgotReceipt.aspx') {
      if (request.method == 'GET') {
        return http.Response(_forgotGetHtml, 200, headers: _htmlHeaders);
      }
      if (!bodyMap.containsKey(r'ctl00$cphMain$btnAgree')) {
        return http.Response(_forgotStep1Html, 200, headers: _htmlHeaders);
      }
      return http.Response(_forgotStep2Html, 200, headers: _htmlHeaders);
    }

    return http.Response('Not found: $path', 404);
  });

  static const _htmlHeaders = {'content-type': 'text/html; charset=utf-8'};

  String _renderMessagePage() {
    final rows = pages[_currentPage - 1];
    final rowMarkup = StringBuffer();
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final displayIndex = ((_currentPage - 1) * 5) + i + 1;
      final ctl = (i + 2).toString().padLeft(2, '0');
      final statusImg = row.isUnread
          ? "<img src='../Images/Icon/MsgClose.png' />"
          : "<img src='../Images/Icon/MsgOpen.png' />";
      final rDate = row.isUnread ? '-' : row.readDate;
      final rTime = row.isUnread ? '-' : row.readTime;
      rowMarkup.writeln('''
      <tr>
        <td style="width:5%;">$displayIndex</td>
        <td style="width:40%;">${row.title}</td>
        <td style="width:5%;">
          <input type="image" name="ctl00\$cphMain\$grdContent\$ctl$ctl\$imgbtnMessageText" id="cphMain_grdContent_imgbtnMessageText_$i" formnovalidate="" src="../Images/Icon/MessageText.png" />
        </td>
        <td style="width:10%;">${row.sentDate}</td>
        <td style="width:10%;">${row.sentTime}</td>
        <td style="width:7%;">$statusImg</td>
        <td style="width:10%;">$rDate</td>
        <td style="width:10%;">$rTime</td>
      </tr>''');
    }

    final pagerCells = StringBuffer();
    if (pages.length > 1) {
      for (var p = 1; p <= pages.length; p++) {
        if (p == _currentPage) {
          pagerCells.write('<td><span>$p</span></td>');
        } else {
          pagerCells.write(
            '<td><a href="javascript:__doPostBack(&#39;ctl00\$cphMain\$grdContent&#39;,&#39;Page\$$p&#39;)">$p</a></td>',
          );
        }
      }
    }

    final pagerMarkup = pages.length > 1
        ? '''
      <tr class="PagerStyle">
        <td colspan="8"><table>
          <tr>$pagerCells</tr>
        </table></td>
      </tr>'''
        : '';

    final sidebarMenu = isLocked
        ? '<div id="accordion" class="menuEdit"></div>'
        : '<div id="accordion" class="menuEdit"><a href="../Reservation/Reservation.aspx">رزرو و خرید هفتگی</a></div>';

    return '''
<!DOCTYPE html>
<html lang="fa-ir">
<body>
<form method="post" action="./MyMessage.aspx" id="MainForm">
  <input type="hidden" name="__EVENTTARGET" id="__EVENTTARGET" value="" />
  <input type="hidden" name="__EVENTARGUMENT" id="__EVENTARGUMENT" value="" />
  <input type="hidden" name="__VIEWSTATE" id="__VIEWSTATE" value="MSG-VS-$_currentPage" />
  <input type="hidden" name="__VIEWSTATEGENERATOR" id="__VIEWSTATEGENERATOR" value="87AF9C2D" />
  <input type="hidden" name="__VIEWSTATEENCRYPTED" id="__VIEWSTATEENCRYPTED" value="" />
  <div id="divUsername" class="profileTitle">رضا شریفی</div>
  <label id="lblCredit">$balanceRial ريال </label>
  $sidebarMenu
  <div id="UpdatePanel1">
    <div id="dialog-message" title="متن پیام" style="display: none">
      <p id="cphMain_pMessage" style="text-align: right; direction: rtl;">
        ${_openDialogBodyHtml ?? ''}
      </p>
    </div>
    <table class="GridviewStyle" id="cphMain_grdContent">
      <tr class="HeaderStyle">
        <th>ردیف</th><th>عنوان پیام</th><th>متن پیام</th><th>تاریخ ارسال</th><th>زمان ارسال</th><th>وضعیت</th><th>تاریخ خواندن</th><th>زمان خواندن</th>
      </tr>
      $rowMarkup
      $pagerMarkup
    </table>
    <input name="ctl00\$cphMain\$hdnId" type="hidden" id="cphMain_hdnId" />
  </div>
  <input type="hidden" name="ctl00\$hfLogoutSSO" id="hfLogoutSSO" value="true" />
</form>
</body>
</html>
''';
  }

  String _renderReservationPage({bool nextWeek = false}) {
    final rowDate = nextWeek ? '1405/09/17' : reservationDateJalali;
    final lunchRow = nextWeek
        ? '''
    <tr>
      <td><input type="checkbox" name="ctl00\$cphMain\$grdReservationLunch\$ctl02\$chkReserve" /></td>
      <td>سه شنبه $rowDate</td>
      <td><select name="ctl00\$cphMain\$grdReservationLunch\$ctl02\$drpSelf">
        <option selected="selected" value="1">مرکزی برادران</option>
      </select></td>
      <td><select name="ctl00\$cphMain\$grdReservationLunch\$ctl02\$drpFood">
        <option selected="selected" value="7002">$reservationFood $reservationPriceRial ریال</option>
      </select></td>
      <td><select name="ctl00\$cphMain\$grdReservationLunch\$ctl02\$drpFoodCount">
        <option selected="selected" value="1">1</option>
      </select></td>
      <td>0</td>
      <td>0</td>
      <td></td>
    </tr>'''
        : '''
    <tr>
      <td><input type="checkbox" name="ctl00\$cphMain\$grdReservationLunch\$ctl02\$chkReserve" checked="checked" /></td>
      <td>سه شنبه $rowDate</td>
      <td><select name="ctl00\$cphMain\$grdReservationLunch\$ctl02\$drpSelf">
        <option selected="selected" value="1">مرکزی برادران</option>
      </select></td>
      <td><select name="ctl00\$cphMain\$grdReservationLunch\$ctl02\$drpFood">
        <option selected="selected" value="7001">$reservationFood $reservationPriceRial ریال</option>
      </select></td>
      <td><select name="ctl00\$cphMain\$grdReservationLunch\$ctl02\$drpFoodCount">
        <option selected="selected" value="1">1</option>
      </select></td>
      <td>$reservationPriceRial</td>
      <td>$reservationPriceRial</td>
      <td><img id="cphMain_grdReservationLunch_imgStaus_0" src="../Images/Icon/AcceptGreen16.png" /></td>
    </tr>''';
    return '''
<!DOCTYPE html>
<html lang="fa-ir">
<body>
<form method="post" action="./Reservation.aspx" id="MainForm">
  <input type="hidden" name="__VIEWSTATE" id="__VIEWSTATE" value="${nextWeek ? 'RES-VS-NEXT' : 'RES-VS'}" />
  <input type="hidden" name="__VIEWSTATEGENERATOR" id="__VIEWSTATEGENERATOR" value="RES-GEN" />
  <div id="divUsername" class="profileTitle">رضا شریفی</div>
  <label id="lblCredit">$balanceRial ريال </label>
  <table id="cphMain_grdReservationBreakfast"></table>
  <table id="cphMain_grdReservationLunch">
    $lunchRow
  </table>
  <table id="cphMain_grdReservationDinner"></table>
</form>
</body>
</html>
''';
  }

  String _renderTopUpPage() =>
      '''
<html><body>
<form method="post" action="./ePay_Payment.aspx" id="MainForm">
  <label id="lblCredit">$balanceRial ريال </label>
  <input type="image" id="cphMain_dataLstBank_imgBankLogo_0" src="NewSedad.jpg" />
  <label id="cphMain_dataLstBank_lblBankTitle_0">سداد</label>
</form>
</body></html>
''';

  static const _loginPageHtml = '''
<html><body>
<form>
  <input type="hidden" name="__VIEWSTATE" id="__VIEWSTATE" value="LOGIN-VS" />
  <input type="hidden" name="__VIEWSTATEGENERATOR" id="__VIEWSTATEGENERATOR" value="LOGIN-GEN" />
  <input name="txtUsernamePlain" type="text" id="txtUsernamePlain" />
  <input name="txtPasswordPlain" type="text" id="txtPasswordPlain" />
  <input name="txtCaptcha" type="text" id="txtCaptcha" maxlength="4" />
  <input name="btnLogin" type="submit" id="btnLogin" value="ورود سمت سرور " />
  <textarea name="loginSecurtxt" id="loginSecurtxt">False</textarea>
</form>
</body></html>
''';

  static const _transactionPageHtml = '''
<html><body>
<form method="post" action="./MyTransaction.aspx" id="MainForm">
  <table id="cphMain_grdContent">
    <tr>
      <td>رزرو غذا</td><td>چلوکباب</td><td>ناهار</td><td>سه شنبه</td><td>1405/09/10</td><td>1</td><td>150,000 ریال</td>
    </tr>
  </table>
</form>
</body></html>
''';

  static const _basketBuyPageHtml = '''
<html><body>
<form method="post" action="./FoodBasketBuy.aspx" id="MainForm">
  <input type="hidden" name="__VIEWSTATE" id="__VIEWSTATE" value="BUY-VS" />
  <input name="ctl00\$cphMain\$txtDate" id="cphMain_txtDate" value="1405/09/10" />
  <table id="cphMain_grdContent"></table>
</form>
</body></html>
''';

  static const _basketSaleStep0Html = '''
<html><body>
<form method="post" action="./FoodBasketSale.aspx" id="MainForm">
  <input type="hidden" name="__VIEWSTATE" id="__VIEWSTATE" value="SALE-VS0" />
  <input name="ctl00\$cphMain\$btnFoodReload" type="submit" value="بارگذاری غذا" />
</form>
</body></html>
''';

  static const _basketSaleStep1Html = '''
<html><body>
<form method="post" action="./FoodBasketSale.aspx" id="MainForm">
  <input type="hidden" name="__VIEWSTATE" id="__VIEWSTATE" value="SALE-VS1" />
  <input name="ctl00\$cphMain\$btnFoodSell" type="submit" value="فروش به سبد غذا" />
</form>
</body></html>
''';

  static const _basketSaleStep2Html = '''
<html><body>
<div id="cphMain_alertBox"><label id="cphMain_alertBoxValue">با موفقیت در سبد قرار گرفت</label></div>
</body></html>
''';

  static const _forgotGetHtml = '''
<html><body>
<form method="post" action="./ForgotReceipt.aspx" id="MainForm">
  <input type="hidden" name="__VIEWSTATE" id="__VIEWSTATE" value="FG-VS0" />
  <input name="ctl00\$cphMain\$btnOk" type="submit" value="تأیید" />
</form>
</body></html>
''';

  static const _forgotStep1Html = '''
<html><body>
<form method="post" action="./ForgotReceipt.aspx" id="MainForm">
  <input type="hidden" name="__VIEWSTATE" id="__VIEWSTATE" value="FG-VS1" />
  <input name="ctl00\$cphMain\$btnAgree" type="submit" value="موافقم" />
</form>
</body></html>
''';

  static const _forgotStep2Html = '''
<html><body>
<div id="cphMain_alertBox"><label id="cphMain_alertBoxValue">کد فراموشی شما: 948271</label></div>
</body></html>
''';
}

class _FixedSessionStore implements SessionStore {
  Credentials? _creds = const Credentials(studentId: '401157013', password: 'pw');
  StoredSession? _session = StoredSession(
    accountId: '401157013',
    cookies: const {'ASP.NET_SessionId': 's1'},
    establishedAt: DateTime.utc(2026, 12, 1),
  );

  @override
  Future<Credentials?> readCredentials(AccountId accountId) async => _creds;

  @override
  Future<void> writeCredentials(AccountId a, Credentials c) async => _creds = c;

  @override
  Future<StoredSession?> readSession(AccountId accountId) async => _session;

  @override
  Future<void> writeSession(StoredSession session) async => _session = session;

  @override
  Future<void> deleteSession(AccountId accountId) async => _session = null;

  @override
  Future<void> purge(AccountId accountId) async {
    _creds = null;
    _session = null;
  }
}

class _ConstSolver implements ChallengeSolver {
  @override
  Future<String?> solve(LoginChallenge challenge) async => '1234';
}

void main() {
  final session = Session(
    account: '401157013',
    cookies: const {'ASP.NET_SessionId': 's1'},
    establishedAt: DateTime.utc(2026, 12, 1),
  );

  group('MyMessage.aspx detection and parsing', () {
    test('looksLikeMessagePage matches MyMessage and rejects other grids', () {
      final portal = _StatefulMessagePortal(
        pages: [
          [
            _TestMessageRecord(
              title: 'اتصال به سامانه سکاد',
              bodyHtml: 'متن اطلاعیه',
              sentDate: '1405/09/04',
              sentTime: '12:04:35',
              isUnread: true,
            ),
          ],
        ],
      );
      expect(
        CullinanForms.looksLikeMessagePage(portal._renderMessagePage()),
        isTrue,
      );
      expect(
        CullinanForms.looksLikeMessagePage(
          _StatefulMessagePortal._transactionPageHtml,
        ),
        isFalse,
      );
      expect(
        CullinanForms.looksLikeMessagePage(portal._renderReservationPage()),
        isFalse,
      );
      expect(
        CullinanForms.looksLikeMessagePage(
          _StatefulMessagePortal._loginPageHtml,
        ),
        isFalse,
      );
      expect(
        CullinanForms.looksLikeMessagePage(
          '<html><body><h1>Server Error in \'/\' Application.</h1></body></html>',
        ),
        isFalse,
      );
    });

    test('parseMessageRows distinguishes unread vs MsgOpen.png read rows', () {
      final portal = _StatefulMessagePortal(
        pages: [
          [
            _TestMessageRecord(
              title: 'دانشجویان بین الملل',
              bodyHtml: 'قدیمی',
              sentDate: '1405/09/04',
              sentTime: '12:13:51',
              isUnread: false,
            ),
            _TestMessageRecord(
              title: 'اتصال به سامانه سکاد',
              bodyHtml: 'متن مهم',
              sentDate: '1405/09/04',
              sentTime: '12:04:35',
              isUnread: true,
            ),
          ],
          [
            _TestMessageRecord(
              title: 'صفحه دوم',
              bodyHtml: 'پیام دوم',
              sentDate: '1405/08/10',
              sentTime: '09:00:00',
              isUnread: false,
            ),
          ],
        ],
      );

      final html = portal._renderMessagePage();
      final rows = CullinanMessages.parseMessageRows(html);

      expect(rows, hasLength(2));
      expect(rows[0].title, 'دانشجویان بین الملل');
      expect(rows[0].isUnread, isFalse);
      expect(rows[1].title, 'اتصال به سامانه سکاد');
      expect(rows[1].isUnread, isTrue);
      expect(
        rows[1].buttonName,
        r'ctl00$cphMain$grdContent$ctl03$imgbtnMessageText',
      );
      expect(rows[1].sentDate, '1405/09/04');
      expect(rows[1].sentTime, '12:04:35');
      expect(CullinanMessages.parsePagerTargets(html), [r'Page$2']);
    });

    test('parseMessageBody extracts pMessage preserving breaks and entities', () {
      const html = '''
      <div id="dialog-message" title="متن پیام" style="display: none">
        <p id="cphMain_pMessage" style="text-align: right; direction: rtl;">
          دانشجوی گرامی&nbsp;&laquo;سکاد&raquo;<br />
          لطفاً شماره شبا را ثبت&#8204;نمایید.<br/><br/>
          باتشکر
        </p>
      </div>
      ''';

      expect(
        CullinanMessages.parseMessageBody(html),
        'دانشجوی گرامی «سکاد»\nلطفاً شماره شبا را ثبت\u200cنمایید.\n\nباتشکر',
      );

      const plainMultiline =
          '<p id="cphMain_pMessage">بخش اول\r\nبخش دوم\r\n\r\nپاورقی</p>';
      expect(
        CullinanMessages.parseMessageBody(plainMultiline),
        'بخش اول\nبخش دوم\n\nپاورقی',
      );
    });
  });

  group('CullinanClient auto-unlock on MyMessage.aspx', () {
    test(
      'fetchBalance & fetchReservations unlock 1 unread announcement and succeed',
      () async {
        final portal = _StatefulMessagePortal(
          pages: [
            [
              _TestMessageRecord(
                title: 'دانشجویان بین الملل',
                bodyHtml: 'قدیمی',
                sentDate: '1405/09/04',
                sentTime: '12:13:51',
                isUnread: false,
              ),
              _TestMessageRecord(
                title: 'اتصال به سامانه سکاد',
                bodyHtml:
                    'متن اطلاعیه سکاد<br/>برای پرداخت آنلاین آماده&zwnj;سازی انجام شد.',
                sentDate: '1405/09/04',
                sentTime: '12:04:35',
                isUnread: true,
              ),
            ],
          ],
        );

        final received = <List<PortalMessage>>[];
        final client = CullinanClient(
          transport: PortalTransport(
            baseUri: Uri.parse('https://nut.uk.ac.ir/'),
            httpClient: portal.httpClient,
          ),
          onPortalMessagesRead: received.add,
        );

        final balance = await client.fetchBalance(session);
        expect(balance.amountRial, 650000);
        expect(portal.isLocked, isFalse);
        expect(received, hasLength(1));
        expect(received.single.single.title, 'اتصال به سامانه سکاد');
        expect(
          received.single.single.body,
          'متن اطلاعیه سکاد\nبرای پرداخت آنلاین آماده\u200cسازی انجام شد.',
        );

        final reservations = await client.fetchReservations(session);
        expect(reservations, hasLength(1));
        expect(reservations.single.option.name, 'چلوکباب کوبیده');
      },
    );

    test('opens multiple unread announcements on Page 1 in order', () async {
      final portal = _StatefulMessagePortal(
        pages: [
          [
            _TestMessageRecord(
              title: 'اطلاعیه اول',
              bodyHtml: 'متن اول',
              sentDate: '1405/09/09',
              sentTime: '10:00:00',
              isUnread: true,
            ),
            _TestMessageRecord(
              title: 'اطلاعیه دوم',
              bodyHtml: 'متن دوم',
              sentDate: '1405/09/08',
              sentTime: '09:00:00',
              isUnread: true,
            ),
          ],
        ],
      );

      final received = <PortalMessage>[];
      final client = CullinanClient(
        transport: PortalTransport(
          baseUri: Uri.parse('https://nut.uk.ac.ir/'),
          httpClient: portal.httpClient,
        ),
        onPortalMessagesRead: received.addAll,
      );

      final reservations = await client.fetchReservations(session);
      expect(reservations, hasLength(1));
      expect(received.map((m) => m.title).toList(), [
        'اطلاعیه اول',
        'اطلاعیه دوم',
      ]);
      expect(received.map((m) => m.body).toList(), ['متن اول', 'متن دوم']);
    });

    test(
      'navigates to Page 2 and unlocks multiple unread announcements there',
      () async {
        final portal = _StatefulMessagePortal(
          pages: [
            [
              _TestMessageRecord(
                title: 'خوانده شده',
                bodyHtml: 'قدیمی',
                sentDate: '1405/09/09',
                sentTime: '10:00:00',
                isUnread: false,
              ),
            ],
            [
              _TestMessageRecord(
                title: 'اطلاعیه صفحه دو اول',
                bodyHtml: 'متن صفحه دو اول',
                sentDate: '1405/09/02',
                sentTime: '08:00:00',
                isUnread: true,
              ),
              _TestMessageRecord(
                title: 'اطلاعیه صفحه دو دوم',
                bodyHtml: 'متن صفحه دو دوم',
                sentDate: '1405/09/01',
                sentTime: '07:00:00',
                isUnread: true,
              ),
            ],
          ],
        );

        final received = <PortalMessage>[];
        final client = CullinanClient(
          transport: PortalTransport(
            baseUri: Uri.parse('https://nut.uk.ac.ir/'),
            httpClient: portal.httpClient,
          ),
          onPortalMessagesRead: received.addAll,
        );

        final balance = await client.fetchBalance(session);
        expect(balance.amountRial, 650000);
        expect(portal.isLocked, isFalse);
        expect(received.map((m) => m.title).toList(), [
          'اطلاعیه صفحه دو اول',
          'اطلاعیه صفحه دو دوم',
        ]);
      },
    );

    test(
      'infinite-loop guard clicks a sticky unread row once and fails cleanly',
      () async {
        final portal = _StatefulMessagePortal(
          pages: [
            [
              _TestMessageRecord(
                title: 'قفل دائمی',
                bodyHtml: 'متن قفل',
                sentDate: '1405/09/09',
                sentTime: '10:00:00',
                isUnread: true,
                stickyUnread: true,
              ),
            ],
          ],
        );

        final client = CullinanClient(
          transport: PortalTransport(
            baseUri: Uri.parse('https://nut.uk.ac.ir/'),
            httpClient: portal.httpClient,
          ),
        );

        await expectLater(
          client.fetchReservations(session),
          throwsA(isA<PortalUnreachableException>()),
        );

        final msgPosts = portal.requests
            .where(
              (r) =>
                  r.method == 'POST' && r.path == '/MyCullinan/MyMessage.aspx',
            )
            .toList();
        expect(msgPosts, hasLength(1));
      },
    );

    test(
      'completeLogin unlocks MyMessage.aspx 302 without re-posting login',
      () async {
        final portal = _StatefulMessagePortal(
          pages: [
            [
              _TestMessageRecord(
                title: 'خوش‌آمد و اطلاعیه',
                bodyHtml: 'متن اطلاعیه ورود',
                sentDate: '1405/09/09',
                sentTime: '11:00:00',
                isUnread: true,
              ),
            ],
          ],
        );

        final received = <PortalMessage>[];
        final client = CullinanClient(
          transport: PortalTransport(
            baseUri: Uri.parse('https://nut.uk.ac.ir/'),
            httpClient: portal.httpClient,
          ),
          onPortalMessagesRead: received.addAll,
        );

        await client.beginLogin('401157013');
        final loggedIn = await client.completeLogin(
          username: '401157013',
          password: 'pw',
          challenge: const LoginChallengeResponse(
            '1234',
            sessionId: 'login-sid',
          ),
        );

        expect(loggedIn.cookies['ASP.NET_SessionId'], 'new-sid');
        expect(portal.isLocked, isFalse);
        expect(received, hasLength(1));
        expect(received.single.body, 'متن اطلاعیه ورود');

        final loginPosts = portal.requests
            .where((r) => r.method == 'POST' && r.path == '/')
            .length;
        expect(loginPosts, 1);
      },
    );

    test(
      'transactions, top-up page, basket buy/sale, and forgot receipt recover from gate',
      () async {
        final msg = _TestMessageRecord(
          title: 'اطلاعیه تستی',
          bodyHtml: 'متن اطلاعیه',
          sentDate: '1405/09/09',
          sentTime: '12:00:00',
          isUnread: true,
        );
        final portal = _StatefulMessagePortal(pages: [[msg]]);
        final client = CullinanClient(
          transport: PortalTransport(
            baseUri: Uri.parse('https://nut.uk.ac.ir/'),
            httpClient: portal.httpClient,
          ),
        );

        final tx = await client.fetchTransactions(session);
        expect(tx, hasLength(1));

        msg.isUnread = true;
        final topUpPage = await client.fetchTopUpPage(session);
        expect(topUpPage.balanceRial, 650000);

        msg.isUnread = true;
        final basket = await client.fetchBasket(session);
        expect(basket.listings, isEmpty);

        msg.isUnread = true;
        final saleResult = await client.listMealForSale(
          session,
          date: DateTime.utc(2026, 12, 1),
          slot: MealSlot.lunch,
        );
        expect(saleResult, isA<SaleListingSucceeded>());

        msg.isUnread = true;
        final receiptResult = await client.requestForgotReceipt(
          session,
          date: DateTime.utc(2026, 12, 1),
          slot: MealSlot.lunch,
        );
        expect(receiptResult, isA<ForgotReceiptSucceeded>());
      },
    );

    test(
      'PortalSync.sync restores gated account without PortalUnreachableException',
      () async {
        final portal = _StatefulMessagePortal(
          pages: [
            [
              _TestMessageRecord(
                title: 'اتصال به سامانه سکاد',
                bodyHtml: 'کاربران گرامی پیام باز شد.',
                sentDate: '1405/09/04',
                sentTime: '12:04:35',
                isUnread: true,
              ),
            ],
          ],
        );

        final messages = <PortalMessage>[];
        final client = CullinanClient(
          transport: PortalTransport(
            baseUri: Uri.parse('https://nut.uk.ac.ir/'),
            httpClient: portal.httpClient,
          ),
          onPortalMessagesRead: messages.addAll,
        );

        final clock = FixedServerClock.now(DateTime.utc(2026, 12, 1, 12));
        final sessions = SessionManager(
          client: client,
          store: _FixedSessionStore(),
          solver: _ConstSolver(),
          clock: clock,
        );
        final mealStore = LocalMealStore();
        final sync = PortalSync(
          client: client,
          sessions: sessions,
          mealStore: mealStore,
          persist: () async {},
        );

        final result = await sync.sync('401157013');
        expect(result.ok, isTrue);
        expect(result.error, isNull);
        expect(result.balanceRial, 650000);
        expect(mealStore.forAccount('401157013'), hasLength(1));
        expect(messages.single.title, 'اتصال به سامانه سکاد');
      },
    );
  });
}
