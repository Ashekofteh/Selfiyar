import 'package:bahonar_nut/adapter/cullinan/cullinan_client.dart';
import 'package:bahonar_nut/core/meal/models.dart';
import 'package:bahonar_nut/core/portal/portal.dart';
import 'package:bahonar_nut/transport/http_transport.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// The jar is filled by the portal's responses, so a session **restored from
/// storage** — which was never a response — starts with an empty jar. Every
/// request would then go out unauthenticated, the portal would answer with the
/// login page, and the read would be reported as an expired session rather
/// than as a session that was never applied.
///
/// These tests use the balance read: it is one request, so the cookie jar is
/// the only thing under test. (The reservation read deliberately refuses a
/// page that is not the weekly reservation form — see H3 — so it is not a
/// suitable probe for cookie plumbing.)
const _balancePage =
    '<html><body><label id="lblCredit">500000 ریال</label></body></html>';

/// A response that carries the balance page as UTF-8.
http.Response _balanceResponse() => http.Response(
  _balancePage,
  200,
  headers: {'content-type': 'text/html; charset=utf-8'},
);

void main() {
  group('a restored session', () {
    test('its cookies reach the request', () async {
      final sent = <String?>[];
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          sent.add(request.headers['cookie']);
          return _balanceResponse();
        }),
      );
      final client = CullinanPortalClient(transport: transport);

      await client.fetchBalance(
        Session(
          account: 'a1',
          cookies: const {
            'ASP.NET_SessionId': 'stored-session',
            '__AntiXsrfToken': 'stored-token',
          },
          establishedAt: DateTime.utc(2026, 10, 20),
        ),
      );

      expect(sent, isNotEmpty);
      for (final cookie in sent) {
        expect(cookie, contains('ASP.NET_SessionId=stored-session'));
        expect(cookie, contains('__AntiXsrfToken=stored-token'));
      }
    });

    test('the cookies survive the read', () async {
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async => _balanceResponse()),
      );
      final client = CullinanPortalClient(transport: transport);

      await client.fetchBalance(
        Session(
          account: 'a1',
          cookies: const {'ASP.NET_SessionId': 'stored-session'},
          establishedAt: DateTime.utc(2026, 10, 20),
        ),
      );

      expect(
        transport.jars.jarFor('a1').cookies['ASP.NET_SessionId'],
        'stored-session',
      );
    });

    test('the cookies are not sent for another account', () async {
      final sent = <String?>[];
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          sent.add(request.headers['cookie']);
          return _balanceResponse();
        }),
      );
      final client = CullinanPortalClient(transport: transport);

      await client.fetchBalance(
        Session(
          account: 'a1',
          cookies: const {'ASP.NET_SessionId': 'session-of-a1'},
          establishedAt: DateTime.utc(2026, 10, 20),
        ),
      );
      await client.fetchBalance(
        Session(
          account: 'a2',
          cookies: const {'ASP.NET_SessionId': 'session-of-a2'},
          establishedAt: DateTime.utc(2026, 10, 20),
        ),
      );

      expect(sent.first, contains('session-of-a1'));
      expect(sent.first, isNot(contains('session-of-a2')));
      expect(sent.last, contains('session-of-a2'));
      expect(sent.last, isNot(contains('session-of-a1')));
    });

    test('restored cookies reach requestForgotReceipt, listMealForSale, removeFromSale, holdingsOnBuyPage, and logout', () async {
      final sentCookies = <String, List<String?>>{};
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          sentCookies.putIfAbsent(request.url.path, () => []).add(
            request.headers['cookie'],
          );
          if (request.url.path == '/Reservation/ForgotReceipt.aspx') {
            return http.Response(
              '<html><body><form method="post"><input type="hidden" name="__VIEWSTATE" value="VS" />'
              '<div id="cphMain_alertBox"><label id="cphMain_alertBoxValue">کد فیش: 112233</label></div>'
              '</form></body></html>',
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          if (request.url.path == '/FoodBasket/FoodBasketSale.aspx') {
            return http.Response(
              '<html><body><form method="post"><input type="hidden" name="__VIEWSTATE" value="VS" />'
              '<input type="submit" name="btnSale" value="فروش" />'
              '</form></body></html>',
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          if (request.url.path == '/FoodBasket/FoodBasketBuy.aspx') {
            return http.Response(
              '<html><body><input type="hidden" name="__VIEWSTATE" value="VS" />'
              '<input type="text" id="ctl00_cphMain_txtDate" value="1405/08/06" />'
              '<table id="grdFoodBasketReservation"></table></body></html>',
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          return http.Response(
            '<html><body><input type="hidden" name="__VIEWSTATE" value="VS" /></body></html>',
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }),
      );
      final client = CullinanPortalClient(transport: transport);

      final restored = Session(
        account: 'restored-acct',
        cookies: const {'ASP.NET_SessionId': 'disk-cookie-123'},
        establishedAt: DateTime.utc(2026, 10, 20),
      );

      await client.requestForgotReceipt(
        restored,
        date: DateTime.utc(2026, 10, 28),
        slot: MealSlot.lunch,
      );
      transport.jars.clear();
      await client.listMealForSale(
        restored,
        date: DateTime.utc(2026, 10, 28),
        slot: MealSlot.lunch,
      );
      transport.jars.clear();
      await client.removeFromSale(
        restored,
        date: DateTime.utc(2026, 10, 28),
        slot: MealSlot.lunch,
      );
      transport.jars.clear();
      await client.holdingsOnBuyPage(
        restored,
        date: DateTime.utc(2026, 10, 28),
        optionId: '62742',
      );
      transport.jars.clear();
      await client.logout(restored);

      for (final path in [
        '/Reservation/ForgotReceipt.aspx',
        '/FoodBasket/FoodBasketSale.aspx',
        '/FoodBasket/FoodBasketBuy.aspx',
        '/Reservation/Reservation.aspx',
      ]) {
        expect(sentCookies[path], isNotEmpty);
        for (final cookie in sentCookies[path]!) {
          expect(cookie, contains('ASP.NET_SessionId=disk-cookie-123'));
        }
      }
    });
  });
}
