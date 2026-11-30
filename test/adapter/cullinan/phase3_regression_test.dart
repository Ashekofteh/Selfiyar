import 'dart:io';

import 'package:bahonar_nut/adapter/cullinan/cullinan_auth.dart';
import 'package:bahonar_nut/adapter/cullinan/cullinan_parser.dart';
import 'package:bahonar_nut/core/finance/top_up.dart';
import 'package:bahonar_nut/core/meal/models.dart';
import 'package:bahonar_nut/core/portal/portal.dart';
import 'package:bahonar_nut/transport/http_transport.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// Phase 3 characterization tests.
///
/// These tests pin behaviour that is already correct, against checked-in
/// sanitized copies of live portal markup. They are deliberately not red-first
/// TDD: their job is to catch a future parser or auth change that breaks the
/// current contract, not to drive a fix.
void main() {
  group('Sakad paid row', () {
    test('a charged row stays paid with no bank and no verify button', () {
      final html = _fixture('epay_list_sakad.html');

      final payments = CullinanParser.parseTopUpPayments(html);

      expect(payments, hasLength(1));
      final payment = payments.single;
      expect(payment.amountRial, 200000);
      expect(payment.status, TopUpStatus.paid);
      expect(payment.bank, isNull);
      expect(payment.message, 'charged');
      expect(payment.hasVerifyButton, isFalse);
      expect(payment.invoiceNumber, '10000000001');
      expect(payment.paidAtJalali, '1405/09/09 12:34:06');
    });

    test('the fixture still carries the disabled verify control', () {
      final html = _fixture('epay_list_sakad.html');

      expect(html, contains('id="cphMain_grdContent"'));
      expect(html, contains('id="cphMain_grdContent_imgPaymentStatus_0"'));
      expect(html, contains('src="../Images/Icon/Accept16.png"'));
      const verifyName = r'name="ctl00$cphMain$grdContent$ctl02$imgbtnVerify"';
      expect(html, contains(verifyName));

      final verifyButton = RegExp(
        '<input[^>]*${RegExp.escape(verifyName)}[^>]*>',
      ).firstMatch(html)?.group(0);
      expect(verifyButton, isNotNull);

      final tag = verifyButton!;
      expect(tag, contains('disabled="disabled"'));
      expect(tag, contains('aspNetDisabled'));
    });

    test(
      'the fixture uses only synthetic invoice and tracking identifiers',
      () {
        final html = _fixture('epay_list_sakad.html');
        final cells = _epayRowCells(html);

        expect(cells, hasLength(10));
        expect(cells[4], '10000000001');
        expect(cells[5], 'TEST-10000000001-1000001');
        expect(html, isNot(contains('PADIDE-')));
        expect(
          RegExp(r'\d{8,}')
              .allMatches(html)
              .map((match) => match.group(0))
              .toSet(),
          {'10000000001'},
        );
      },
    );
  });

  group('seven-column transaction detail grids', () {
    test('the fixture keeps the real detail ids and a main-only row', () {
      final html = _fixture('transactions_7col.html');

      expect(html, contains('id="cphMain_grdContent"'));
      expect(html, contains('id="cphMain_grdContent_imgDetail_0"'));
      expect(html, contains('id="cphMain_grdContent_pnlOrders_0"'));
      expect(html, contains('id="cphMain_grdContent_grdDetail_0"'));
      expect(html, contains('id="cphMain_grdContent_pnlOrders_2"'));
      expect(html, contains('id="cphMain_grdContent_grdDetail_2"'));
      expect(html, contains('افزایش اعتبار اینترنتی'));
    });

    test('every detail grid keeps exactly seven header and data cells', () {
      final html = _fixture('transactions_7col.html');
      final grids = _detailGrids(html);

      expect(grids.map((grid) => grid.id).toList(), [
        'cphMain_grdContent_grdDetail_0',
        'cphMain_grdContent_grdDetail_2',
      ]);

      const header = [
        'نوع تراکنش',
        'غذا',
        'وعده',
        'روز',
        'تاریخ',
        'تعداد',
        'مبلغ',
      ];

      for (final grid in grids) {
        expect(grid.headerCells, header, reason: '${grid.id} header');
        expect(grid.dataRows, isNotEmpty, reason: '${grid.id} data');
        for (final row in grid.dataRows) {
          expect(row, hasLength(7), reason: '${grid.id} data row shape');
        }
      }
    });

    test('the parser reads the detail rows, not the main grid', () {
      final html = _fixture('transactions_7col.html');

      final transactions = CullinanParser.parseTransactions(
        html,
        accountId: 'acct-test',
      );

      expect(transactions, hasLength(2));

      final reservation = transactions[0];
      expect(reservation.accountId, 'acct-test');
      expect(reservation.type, 'رزرو غذا');
      expect(reservation.foodName, 'چلو اکبرجوجه');
      expect(reservation.slot, MealSlot.lunch);
      expect(reservation.weekday, 'یکشنبه');
      expect(reservation.date, '1405/09/08');
      expect(reservation.count, 1);
      expect(reservation.amountRial, 500000);

      final withdrawal = transactions[1];
      expect(withdrawal.accountId, 'acct-test');
      expect(withdrawal.type, 'انصراف از رزرو غذا');
      expect(withdrawal.foodName, 'خوراک سالاد الویه');
      expect(withdrawal.slot, MealSlot.dinner);
      expect(withdrawal.weekday, 'یکشنبه');
      expect(withdrawal.date, '1405/08/10');
      expect(withdrawal.count, 1);
      expect(withdrawal.amountRial, 350000);

      expect(
        transactions.map((transaction) => transaction.type),
        isNot(contains('افزایش اعتبار اینترنتی')),
        reason: 'the main-grid-only top-up must not become a ledger row',
      );
    });
  });

  group('logout postback', () {
    test('logout posts ctl00\$logout without the SSO fields', () async {
      final html = _fixture('reservation_logout.html');
      final requests = <http.Request>[];
      final transport = PortalTransport(
        baseUri: Uri.parse('https://example.test/'),
        httpClient: MockClient((request) async {
          requests.add(request);
          if (request.method == 'GET') {
            return http.Response(
              html,
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          return http.Response(
            'OK',
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }),
      );
      final auth = CullinanAuth(
        transport: transport,
        clock: () => DateTime.utc(2026, 11, 30),
      );
      final session = Session(
        account: 'acct-test',
        cookies: const {'ASP.NET_SessionId': 'session-test'},
        establishedAt: DateTime.utc(2026, 11, 30),
      );

      auth.applySession(session);
      expect(
        transport.jars.jarFor('acct-test').cookies,
        containsPair('ASP.NET_SessionId', 'session-test'),
      );

      await auth.logout(session);

      final gets = requests.where((request) => request.method == 'GET');
      final posts = requests.where((request) => request.method == 'POST');
      expect(gets, hasLength(1));
      expect(posts, hasLength(1));
      expect(gets.single.url.path, '/Reservation/Reservation.aspx');
      expect(posts.single.url.path, '/Reservation/Reservation.aspx');

      final body = posts.single.body;
      expect(body, contains('__VIEWSTATE=VS-LOGOUT'));
      expect(body, contains('__VIEWSTATEGENERATOR=GEN-LOGOUT'));
      expect(body, contains('__EVENTTARGET=ctl00%24logout'));
      expect(body, contains('__EVENTARGUMENT='));

      expect(body, isNot(contains('hfLogoutSSO')));
      expect(body, isNot(contains('chkLogoutSSO')));
      expect(body.toLowerCase(), isNot(contains('hflogoutss')));
      expect(body.toLowerCase(), isNot(contains('chklogoutss')));

      final fields = Uri.splitQueryString(body);
      expect(fields['__VIEWSTATE'], 'VS-LOGOUT');
      expect(fields['__VIEWSTATEGENERATOR'], 'GEN-LOGOUT');
      expect(fields['__EVENTTARGET'], r'ctl00$logout');
      expect(fields['__EVENTARGUMENT'], '');
      expect(
        fields.keys.where((key) => key.toLowerCase().contains('logoutss')),
        isEmpty,
      );

      final jarAfterLogout = transport.jars.existingJar('acct-test');
      expect(jarAfterLogout?.cookies ?? const <String, String>{}, isEmpty);
    });
  });
}

String _fixture(String name) {
  const relative = 'test/fixtures/portal';
  var directory = Directory.current.absolute;

  while (true) {
    final file = File('${directory.path}/$relative/$name');
    if (file.existsSync()) return file.readAsStringSync();

    final parent = directory.parent;
    if (parent.path == directory.path) break;
    directory = parent;
  }

  fail(
    'Missing Phase 3 fixture: $relative/$name. '
    'The fixture is checked in; restore it before running this test.',
  );
}

/// Extracts the ten cells of the single Sakad payment row.
List<String> _epayRowCells(String html) {
  final table = RegExp(
    '<table[^>]*id="cphMain_grdContent"[^>]*>(.*?)</table>',
    dotAll: true,
  ).firstMatch(html);
  if (table == null) {
    fail('fixture has no cphMain_grdContent table');
  }

  final row = RegExp(
    r'<tr[^>]*>(.*?)</tr>',
    dotAll: true,
  ).firstMatch(table.group(1)!);
  if (row == null) {
    fail('fixture has no Sakad payment row');
  }

  return RegExp(
    r'<td[^>]*>(.*?)</td>',
    dotAll: true,
  ).allMatches(row.group(1)!).map((match) => match.group(1)!.trim()).toList();
}

/// A detail sub-grid, parsed just enough to verify the fixture's shape.
class _DetailGrid {
  const _DetailGrid({
    required this.id,
    required this.headerCells,
    required this.dataRows,
  });

  final String id;
  final List<String> headerCells;
  final List<List<String>> dataRows;
}

/// Parses the fixture's detail grids locally to verify their shape.
///
/// This intentionally does not call the production parser: the behavioural
/// test below does that. Keeping the shape check independent means a fixture
/// edit cannot hide a production regression.
List<_DetailGrid> _detailGrids(String html) {
  final ids = RegExp(r'id="(cphMain_grdContent_grdDetail_\d+)"')
      .allMatches(html)
      .map((match) => match.group(1)!)
      .toList();
  final grids = <_DetailGrid>[];

  for (final id in ids) {
    final table = RegExp(
      '<table[^>]*id="${RegExp.escape(id)}"[^>]*>(.*?)</table>',
      dotAll: true,
    ).firstMatch(html);
    if (table == null) {
      fail('fixture names $id but has no table for it');
    }

    final body = table.group(1)!;
    final header = RegExp(
      r'<th[^>]*>(.*?)</th>',
      dotAll: true,
    ).allMatches(body).map((match) => match.group(1)!.trim()).toList();
    final rows = <List<String>>[];

    for (final row in RegExp(
      r'<tr[^>]*>(.*?)</tr>',
      dotAll: true,
    ).allMatches(body)) {
      final cells = RegExp(r'<td[^>]*>(.*?)</td>', dotAll: true)
          .allMatches(row.group(1)!)
          .map((match) => match.group(1)!.trim())
          .toList();
      if (cells.isEmpty) continue;
      rows.add(cells);
    }

    grids.add(_DetailGrid(id: id, headerCells: header, dataRows: rows));
  }

  return grids;
}
