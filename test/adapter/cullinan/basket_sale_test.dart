import 'dart:io';

import 'package:bahonar_nut/adapter/cullinan/cullinan_client.dart';
import 'package:bahonar_nut/adapter/cullinan/cullinan_parser.dart';
import 'package:bahonar_nut/core/auth/session.dart';
import 'package:bahonar_nut/core/auth/session_manager.dart';
import 'package:bahonar_nut/core/meal/models.dart';
import 'package:bahonar_nut/core/portal/portal.dart';
import 'package:bahonar_nut/core/shared/time.dart';
import 'package:bahonar_nut/transport/http_transport.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../../helpers/memory_stores.dart';

void main() {
  final session = Session(
    account: '400123456',
    cookies: const {'ASP.NET_SessionId': 'test-session'},
    establishedAt: DateTime.utc(2026, 10, 20),
  );

  String sampleSalePage({
    String viewState = 'VS123',
    String viewStateGen = 'GEN456',
    String alert = '',
    bool hasSellButton = false,
    bool hasCancelButton = false,
  }) =>
      '''
<!DOCTYPE html>
<html>
<body>
  <form method="post" action="./FoodBasketSale.aspx" id="MainForm">
    <input type="hidden" name="__VIEWSTATE" id="__VIEWSTATE" value="$viewState" />
    <input type="hidden" name="__VIEWSTATEGENERATOR" id="__VIEWSTATEGENERATOR" value="$viewStateGen" />
    <div id="cphMain_alertBox" class="alertBox" style="${alert.isEmpty ? 'display:none;' : ''}">
      <label id="cphMain_alertBoxValue">$alert</label>
    </div>
    <input name="ctl00\$cphMain\$txtDate" type="text" id="cphMain_txtDate" value="1405/07/26" />
    <select name="ctl00\$cphMain\$drpReserveType" id="cphMain_drpReserveType">
      <option value="0">رزرو هفتگی</option>
      <option value="1">روزفروش</option>
    </select>
    <select name="ctl00\$cphMain\$drpFoodType" id="cphMain_drpFoodType">
      <option value="1">صبحانه</option>
      <option value="2">ناهار</option>
      <option value="3">شام</option>
    </select>
    <input name="ctl00\$cphMain\$btnFoodReload" type="submit" id="cphMain_btnFoodReload" value="بارگذاری غذا" />
    ${hasSellButton ? '<input name="ctl00\$cphMain\$btnFoodSell" type="submit" id="cphMain_btnFoodSell" value="فروش به سبد غذا" />' : ''}
    ${hasCancelButton ? '<input name="ctl00\$cphMain\$btnCancel" type="submit" id="cphMain_btnCancel" value="انصراف" />' : ''}
  </form>
</body>
</html>
''';

  group('CullinanParser - FoodBasketSale.aspx', () {
    test('saleFormBody constructs valid WebForms post payload', () {
      final html = sampleSalePage(viewState: 'MY_VS', viewStateGen: 'MY_GEN');
      final body = CullinanParser.saleFormBody(
        html,
        jalaliDate: '1405/08/04',
        slot: MealSlot.lunch,
      );

      expect(body['__VIEWSTATE'], 'MY_VS');
      expect(body['__VIEWSTATEGENERATOR'], 'MY_GEN');
      expect(body['__VIEWSTATEENCRYPTED'], '');
      expect(body['__EVENTTARGET'], '');
      expect(body['__EVENTARGUMENT'], '');
      expect(body[r'ctl00$cphMain$txtDate'], '1405/08/04');
      expect(body[r'ctl00$cphMain$drpReserveType'], '0');
      expect(body[r'ctl00$cphMain$drpFoodType'], '2'); // lunch = 2
      expect(body[r'ctl00$cphMain$btnFoodReload'], 'بارگذاری غذا');
    });

    test('drpFoodType maps all meal slots correctly', () {
      final html = sampleSalePage();
      expect(
        CullinanParser.saleFormBody(
          html,
          jalaliDate: '1405/08/01',
          slot: MealSlot.breakfast,
        )[r'ctl00$cphMain$drpFoodType'],
        '1',
      );
      expect(
        CullinanParser.saleFormBody(
          html,
          jalaliDate: '1405/08/01',
          slot: MealSlot.lunch,
        )[r'ctl00$cphMain$drpFoodType'],
        '2',
      );
      expect(
        CullinanParser.saleFormBody(
          html,
          jalaliDate: '1405/08/01',
          slot: MealSlot.dinner,
        )[r'ctl00$cphMain$drpFoodType'],
        '3',
      );
    });

    test('parseSaleAlert extracts alert text when present', () {
      final htmlWithAlert = sampleSalePage(alert: 'غذایی جهت فروش یافت نشد.');
      expect(
        CullinanParser.parseSaleAlert(htmlWithAlert),
        'غذایی جهت فروش یافت نشد.',
      );

      final htmlWithoutAlert = sampleSalePage(alert: '');
      expect(CullinanParser.parseSaleAlert(htmlWithoutAlert), isNull);
    });

    test('parseSaleAlert handles toastr and scriptToast notifications', () {
      const toastrErrorHtml =
          '<script>toastr.error("ظرفیت سبد پر است", "خطا");</script>';
      expect(
        CullinanParser.parseSaleAlert(toastrErrorHtml),
        'ظرفیت سبد پر است',
      );

      const scriptToastTwoArgsHtml =
          '<script>scriptToast("خطای سیستم", "امکان فروش وجود ندارد");</script>';
      expect(
        CullinanParser.parseSaleAlert(scriptToastTwoArgsHtml),
        'امکان فروش وجود ندارد',
      );

      const scriptToastSingleArgHtml =
          '<script>scriptToast("فروش با موفقیت ثبت شد");</script>';
      expect(
        CullinanParser.parseSaleAlert(scriptToastSingleArgHtml),
        'فروش با موفقیت ثبت شد',
      );
    });

    test(
      'saleCancelFormBody constructs valid WebForms cancellation payload',
      () {
        final html = sampleSalePage(
          viewState: 'CANCEL_VS',
          viewStateGen: 'CANCEL_GEN',
          hasCancelButton: true,
        );
        final body = CullinanParser.saleCancelFormBody(
          html,
          jalaliDate: '1405/08/04',
          slot: MealSlot.lunch,
        );

        expect(body['__VIEWSTATE'], 'CANCEL_VS');
        expect(body['__VIEWSTATEGENERATOR'], 'CANCEL_GEN');
        expect(body['__VIEWSTATEENCRYPTED'], '');
        expect(body['__EVENTTARGET'], '');
        expect(body['__EVENTARGUMENT'], '');
        expect(body[r'ctl00$cphMain$txtDate'], '1405/08/04');
        expect(body[r'ctl00$cphMain$drpReserveType'], '0');
        expect(body[r'ctl00$cphMain$drpFoodType'], '2');
        expect(body[r'ctl00$cphMain$btnCancel'], 'انصراف');
      },
    );

    test('saleFormBody respects reserveType parameter', () {
      final html = sampleSalePage();
      final weeklyBody = CullinanParser.saleFormBody(
        html,
        jalaliDate: '1405/08/04',
        slot: MealSlot.lunch,
        reserveType: ReserveType.weekly,
      );
      expect(weeklyBody[r'ctl00$cphMain$drpReserveType'], '0');

      final dailyBody = CullinanParser.saleFormBody(
        html,
        jalaliDate: '1405/08/04',
        slot: MealSlot.lunch,
        reserveType: ReserveType.daily,
      );
      expect(dailyBody[r'ctl00$cphMain$drpReserveType'], '1');

      final basketBody = CullinanParser.saleFormBody(
        html,
        jalaliDate: '1405/08/04',
        slot: MealSlot.lunch,
        reserveType: ReserveType.foodBasket,
      );
      expect(basketBody[r'ctl00$cphMain$drpReserveType'], '0');
    });

    test('parseSaleReloadButton detects input, button, and link variants and skips disabled', () {
      const inputHtml =
          '<input name="ctl00\$cphMain\$btnReloadCustom" type="submit" value="بارگذاری مجدد غذا" />';
      final inputBtn = CullinanParser.parseSaleReloadButton(inputHtml);
      expect(inputBtn.name, r'ctl00$cphMain$btnReloadCustom');
      expect(inputBtn.value, 'بارگذاری مجدد غذا');
      expect(inputBtn.isEventTarget, isFalse);

      const buttonHtml = '<button name="btnCustomReload">بارگذاری غذا</button>';
      final buttonBtn = CullinanParser.parseSaleReloadButton(buttonHtml);
      expect(buttonBtn.name, 'btnCustomReload');
      expect(buttonBtn.isEventTarget, isFalse);

      const linkHtml =
          '<a href="javascript:__doPostBack(\'ctl00\$lnkReload\', \'\')">بارگذاری غذا</a>';
      final linkBtn = CullinanParser.parseSaleReloadButton(linkHtml);
      expect(linkBtn.name, r'ctl00$lnkReload');
      expect(linkBtn.isEventTarget, isTrue);

      const disabledHtml =
          '<input name="ctl00\$cphMain\$btnFoodReload" disabled="disabled" type="submit" value="بارگذاری غذا" />';
      final defaultBtn = CullinanParser.parseSaleReloadButton(disabledHtml);
      expect(defaultBtn.name, r'ctl00$cphMain$btnFoodReload');
    });

    test('parseSaleSubmitButton and parseSaleCancelButton ignore disabled elements', () {
      const disabledSellHtml =
          '<input name="ctl00\$cphMain\$btnFoodSell" disabled="disabled" type="submit" value="فروش به سبد غذا" />';
      expect(CullinanParser.parseSaleSubmitButton(disabledSellHtml), isNull);

      const disabledCancelHtml =
          '<input name="ctl00\$cphMain\$btnCancel" class="aspNetDisabled" type="submit" value="انصراف از فروش" />';
      expect(CullinanParser.parseSaleCancelButton(disabledCancelHtml), isNull);

      const linkCancelHtml =
          '<a href="javascript:__doPostBack(\'ctl00\$cphMain\$lnkCancel\', \'\')">انصراف از فروش</a>';
      final cancelLink = CullinanParser.parseSaleCancelButton(linkCancelHtml);
      expect(cancelLink, isNotNull);
      expect(cancelLink!.name, r'ctl00$cphMain$lnkCancel');
      expect(cancelLink.isEventTarget, isTrue);
    });
  });

  group('CullinanPortalClient.listMealForSale', () {
    test('succeeds with two-step postback: reload then confirm sell', () async {
      final sentBodies = <Map<String, String>>[];
      final requestUrls = <String>[];
      int postCount = 0;

      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          requestUrls.add('${request.method} ${request.url.path}');
          if (request.method == 'POST') {
            sentBodies.add(request.bodyFields);
            postCount++;
          }

          if (request.url.path.contains('FoodBasketSale.aspx')) {
            if (request.method == 'GET') {
              return http.Response(
                sampleSalePage(viewState: 'GET_VS', viewStateGen: 'GET_GEN'),
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            } else if (request.method == 'POST') {
              if (postCount == 1) {
                // Step 1: Return reloaded page with meal info and sell button
                return http.Response(
                  sampleSalePage(
                    viewState: 'RELOAD_VS',
                    viewStateGen: 'RELOAD_GEN',
                    hasSellButton: true,
                  ),
                  200,
                  headers: {'content-type': 'text/html; charset=utf-8'},
                );
              } else {
                // Step 2: Return confirmation page
                return http.Response(
                  sampleSalePage(
                    viewState: 'CONFIRM_VS',
                    viewStateGen: 'CONFIRM_GEN',
                    alert: 'غذا با موفقیت در سبد فروش قرار گرفت.',
                  ),
                  200,
                  headers: {'content-type': 'text/html; charset=utf-8'},
                );
              }
            }
          }
          return http.Response('Not Found', 404);
        }),
      );

      final client = CullinanPortalClient(transport: transport);
      // 2026-10-25 = Sunday 1405/08/03
      final result = await client.listMealForSale(
        session,
        date: DateTime.utc(2026, 10, 25),
        slot: MealSlot.lunch,
      );

      expect(result, isA<SaleListingSucceeded>());
      expect((result as SaleListingSucceeded).message, contains('موفقیت'));
      expect(requestUrls, [
        'GET /FoodBasket/FoodBasketSale.aspx',
        'POST /FoodBasket/FoodBasketSale.aspx',
        'POST /FoodBasket/FoodBasketSale.aspx',
      ]);
      // Step 1 body: reload
      expect(sentBodies[0][r'ctl00$cphMain$txtDate'], '1405/08/03');
      expect(sentBodies[0][r'ctl00$cphMain$drpFoodType'], '2');
      expect(sentBodies[0][r'ctl00$cphMain$btnFoodReload'], 'بارگذاری غذا');
      // Step 2 body: confirm sell
      expect(sentBodies[1][r'ctl00$cphMain$txtDate'], '1405/08/03');
      expect(sentBodies[1][r'ctl00$cphMain$drpFoodType'], '2');
      expect(sentBodies[1][r'ctl00$cphMain$btnFoodSell'], 'فروش به سبد غذا');
      expect(sentBodies[1]['__VIEWSTATE'], 'RELOAD_VS');
    });

    test(
      'refuses when alert indicates error or no meal found on reload',
      () async {
        final transport = PortalTransport(
          baseUri: Uri.parse('https://nut.uk.ac.ir/'),
          httpClient: MockClient((request) async {
            if (request.method == 'GET') {
              return http.Response(
                sampleSalePage(),
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            }
            return http.Response(
              sampleSalePage(alert: 'غذایی جهت فروش در این وعده وجود ندارد.'),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }),
        );

        final client = CullinanPortalClient(transport: transport);
        final result = await client.listMealForSale(
          session,
          date: DateTime.utc(2026, 10, 25),
          slot: MealSlot.breakfast,
        );

        expect(result, isA<SaleListingRefused>());
        expect(
          (result as SaleListingRefused).reason,
          'غذایی جهت فروش در این وعده وجود ندارد.',
        );
      },
    );

    test(
      'refuses when server postback silently fails to list meal in basket',
      () async {
        int postCount = 0;
        final transport = PortalTransport(
          baseUri: Uri.parse('https://nut.uk.ac.ir/'),
          httpClient: MockClient((request) async {
            if (request.method == 'GET') {
              return http.Response(
                sampleSalePage(),
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            }
            postCount++;
            if (postCount == 1) {
              // Step 1: Reload returns page with sell button
              return http.Response(
                sampleSalePage(viewState: 'RELOAD_VS', hasSellButton: true),
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            } else {
              // Step 2: Server silently fails, returning page still having sell button and no cancel button
              return http.Response(
                sampleSalePage(
                  viewState: 'STILL_NOT_SOLD_VS',
                  hasSellButton: true,
                  hasCancelButton: false,
                ),
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            }
          }),
        );

        final client = CullinanPortalClient(transport: transport);
        final result = await client.listMealForSale(
          session,
          date: DateTime.utc(2026, 10, 25),
          slot: MealSlot.lunch,
        );

        // Must be refused, not false-succeeded
        expect(result, isA<SaleListingRefused>());
        expect((result as SaleListingRefused).reason, contains('ثبت نکرد'));
      },
    );

    test('refuses when reloaded page has no sell button', () async {
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          if (request.method == 'GET') {
            return http.Response(
              sampleSalePage(),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          // Reloaded page with no sell button and no cancel button
          return http.Response(
            sampleSalePage(viewState: 'RELOAD_VS', hasSellButton: false),
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }),
      );

      final client = CullinanPortalClient(transport: transport);
      final result = await client.listMealForSale(
        session,
        date: DateTime.utc(2026, 10, 25),
        slot: MealSlot.lunch,
      );

      expect(result, isA<SaleListingRefused>());
      expect(
        (result as SaleListingRefused).reason,
        contains('امکان فروش این وعده'),
      );
    });

    test('throws LoginRejectedException when redirected to login page due to expired session', () async {
      final loginHtml =
          '<html><input name="txtUsernamePlain" id="txtUsernamePlain" /></html>';
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          return http.Response(
            loginHtml,
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }),
      );

      final client = CullinanPortalClient(transport: transport);
      await expectLater(
        () => client.listMealForSale(
          session,
          date: DateTime.utc(2026, 10, 25),
          slot: MealSlot.lunch,
        ),
        throwsA(isA<LoginRejectedException>()),
      );
    });

    test('returns ambiguous on transport exception', () async {
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          throw const SocketException('Connection reset by peer');
        }),
      );

      final client = CullinanPortalClient(transport: transport);
      final result = await client.listMealForSale(
        session,
        date: DateTime.utc(2026, 10, 25),
        slot: MealSlot.lunch,
      );

      expect(result, isA<SaleListingAmbiguous>());
    });

    test(
      'passes non-default reserveType to step 1 and step 2 postbacks',
      () async {
        final sentBodies = <Map<String, String>>[];
        int postCount = 0;

        final transport = PortalTransport(
          baseUri: Uri.parse('https://nut.uk.ac.ir/'),
          httpClient: MockClient((request) async {
            if (request.method == 'GET') {
              return http.Response(
                sampleSalePage(),
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            }
            sentBodies.add(request.bodyFields);
            postCount++;
            if (postCount == 1) {
              return http.Response(
                sampleSalePage(hasSellButton: true),
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            }
            return http.Response(
              sampleSalePage(alert: 'غذا با موفقیت در سبد قرار گرفت.'),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }),
        );

        final client = CullinanPortalClient(transport: transport);
        final result = await client.listMealForSale(
          session,
          date: DateTime.utc(2026, 10, 25),
          slot: MealSlot.lunch,
          reserveType: ReserveType.daily,
        );

        expect(result, isA<SaleListingSucceeded>());
        expect(sentBodies[0][r'ctl00$cphMain$drpReserveType'], '1');
        expect(sentBodies[1][r'ctl00$cphMain$drpReserveType'], '1');
      },
    );

    test('refuses immediately without network requests when reserveType is foodBasket', () async {
      int requestCount = 0;
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          requestCount++;
          return http.Response(sampleSalePage(), 200);
        }),
      );

      final client = CullinanPortalClient(transport: transport);
      final result = await client.listMealForSale(
        session,
        date: DateTime.utc(2026, 10, 25),
        slot: MealSlot.lunch,
        reserveType: ReserveType.foodBasket,
      );

      expect(result, isA<SaleListingRefused>());
      expect(
        (result as SaleListingRefused).reason,
        contains('امکان فروش مجدد در سبد را ندارد'),
      );
      expect(requestCount, 0);
    });

    test('refuses when step 2 postback returns server refusal alert', () async {
      int postCount = 0;
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          if (request.method == 'GET') {
            return http.Response(
              sampleSalePage(),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          postCount++;
          if (postCount == 1) {
            return http.Response(
              sampleSalePage(hasSellButton: true),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          return http.Response(
            sampleSalePage(alert: 'ظرفیت سبد فروش برای این وعده تکمیل است.'),
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }),
      );

      final client = CullinanPortalClient(transport: transport);
      final result = await client.listMealForSale(
        session,
        date: DateTime.utc(2026, 10, 25),
        slot: MealSlot.lunch,
      );

      expect(result, isA<SaleListingRefused>());
      expect(
        (result as SaleListingRefused).reason,
        'ظرفیت سبد فروش برای این وعده تکمیل است.',
      );
    });
  });

  group('CullinanPortalClient.removeFromSale', () {
    test(
      'succeeds with two-step postback: reload then confirm cancel',
      () async {
        final sentBodies = <Map<String, String>>[];
        final requestUrls = <String>[];
        int postCount = 0;

        final transport = PortalTransport(
          baseUri: Uri.parse('https://nut.uk.ac.ir/'),
          httpClient: MockClient((request) async {
            requestUrls.add('${request.method} ${request.url.path}');
            if (request.method == 'POST') {
              sentBodies.add(request.bodyFields);
              postCount++;
            }

            if (request.url.path.contains('FoodBasketSale.aspx')) {
              if (request.method == 'GET') {
                return http.Response(
                  sampleSalePage(viewState: 'GET_VS', viewStateGen: 'GET_GEN'),
                  200,
                  headers: {'content-type': 'text/html; charset=utf-8'},
                );
              } else if (request.method == 'POST') {
                if (postCount == 1) {
                  // Step 1: Return reloaded page with cancel button
                  return http.Response(
                    sampleSalePage(
                      viewState: 'RELOAD_VS',
                      viewStateGen: 'RELOAD_GEN',
                      hasCancelButton: true,
                    ),
                    200,
                    headers: {'content-type': 'text/html; charset=utf-8'},
                  );
                } else {
                  // Step 2: Return cancellation confirmed page
                  return http.Response(
                    sampleSalePage(
                      viewState: 'CONFIRM_VS',
                      viewStateGen: 'CONFIRM_GEN',
                      alert: 'حذف از سبد با موفقیت انجام شد.',
                    ),
                    200,
                    headers: {'content-type': 'text/html; charset=utf-8'},
                  );
                }
              }
            }
            return http.Response('Not Found', 404);
          }),
        );

        final client = CullinanPortalClient(transport: transport);
        final result = await client.removeFromSale(
          session,
          date: DateTime.utc(2026, 10, 25),
          slot: MealSlot.lunch,
        );

        expect(result, isA<SaleListingSucceeded>());
        expect((result as SaleListingSucceeded).message, contains('موفقیت'));
        expect(requestUrls, [
          'GET /FoodBasket/FoodBasketSale.aspx',
          'POST /FoodBasket/FoodBasketSale.aspx',
          'POST /FoodBasket/FoodBasketSale.aspx',
        ]);
        // Step 1: Reload
        expect(sentBodies[0][r'ctl00$cphMain$txtDate'], '1405/08/03');
        expect(sentBodies[0][r'ctl00$cphMain$drpFoodType'], '2');
        expect(sentBodies[0][r'ctl00$cphMain$btnFoodReload'], 'بارگذاری غذا');
        // Step 2: Cancel
        expect(sentBodies[1][r'ctl00$cphMain$txtDate'], '1405/08/03');
        expect(sentBodies[1][r'ctl00$cphMain$drpFoodType'], '2');
        expect(sentBodies[1][r'ctl00$cphMain$btnCancel'], 'انصراف');
        expect(sentBodies[1]['__VIEWSTATE'], 'RELOAD_VS');
      },
    );

    test('refuses when alert indicates error during cancel', () async {
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          if (request.method == 'GET') {
            return http.Response(
              sampleSalePage(),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          return http.Response(
            sampleSalePage(alert: 'غذای مورد نظر یافت نشد یا فروخته شده است.'),
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }),
      );

      final client = CullinanPortalClient(transport: transport);
      final result = await client.removeFromSale(
        session,
        date: DateTime.utc(2026, 10, 25),
        slot: MealSlot.dinner,
      );

      expect(result, isA<SaleListingRefused>());
      expect(
        (result as SaleListingRefused).reason,
        'غذای مورد نظر یافت نشد یا فروخته شده است.',
      );
    });

    test('throws LoginRejectedException when redirected to login page due to expired session', () async {
      final loginHtml =
          '<html><input name="txtUsernamePlain" id="txtUsernamePlain" /></html>';
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          return http.Response(
            loginHtml,
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }),
      );

      final client = CullinanPortalClient(transport: transport);
      await expectLater(
        () => client.removeFromSale(
          session,
          date: DateTime.utc(2026, 10, 25),
          slot: MealSlot.lunch,
        ),
        throwsA(isA<LoginRejectedException>()),
      );
    });

    test('returns ambiguous on transport exception', () async {
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          throw const SocketException('Connection reset by peer');
        }),
      );

      final client = CullinanPortalClient(transport: transport);
      final result = await client.removeFromSale(
        session,
        date: DateTime.utc(2026, 10, 25),
        slot: MealSlot.lunch,
      );

      expect(result, isA<SaleListingAmbiguous>());
    });

    test(
      'passes non-default reserveType to step 1 and step 2 postbacks',
      () async {
        final sentBodies = <Map<String, String>>[];
        int postCount = 0;

        final transport = PortalTransport(
          baseUri: Uri.parse('https://nut.uk.ac.ir/'),
          httpClient: MockClient((request) async {
            if (request.method == 'GET') {
              return http.Response(
                sampleSalePage(),
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            }
            sentBodies.add(request.bodyFields);
            postCount++;
            if (postCount == 1) {
              return http.Response(
                sampleSalePage(hasCancelButton: true),
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            }
            return http.Response(
              sampleSalePage(alert: 'حذف از سبد انجام شد.'),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }),
        );

        final client = CullinanPortalClient(transport: transport);
        final result = await client.removeFromSale(
          session,
          date: DateTime.utc(2026, 10, 25),
          slot: MealSlot.lunch,
          reserveType: ReserveType.daily,
        );

        expect(result, isA<SaleListingSucceeded>());
        expect(sentBodies[0][r'ctl00$cphMain$drpReserveType'], '1');
        expect(sentBodies[1][r'ctl00$cphMain$drpReserveType'], '1');
      },
    );

    test('refuses without sending step 2 when cancel button is not active (meal already sold)', () async {
      int postCount = 0;
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          if (request.method == 'GET') {
            return http.Response(
              sampleSalePage(),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          postCount++;
          // Step 1: Reload returns page with neither cancel button nor sell button (meal is sold)
          return http.Response(
            sampleSalePage(hasCancelButton: false, hasSellButton: false),
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }),
      );

      final client = CullinanPortalClient(transport: transport);
      final result = await client.removeFromSale(
        session,
        date: DateTime.utc(2026, 10, 25),
        slot: MealSlot.lunch,
      );

      expect(result, isA<SaleListingRefused>());
      expect((result as SaleListingRefused).reason, contains('فعال نیست'));
      // Step 2 must NEVER be sent
      expect(postCount, 1);
    });

    test('succeeds without step 2 when meal is already not listed in basket (sell button active)', () async {
      int postCount = 0;
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          if (request.method == 'GET') {
            return http.Response(
              sampleSalePage(),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          postCount++;
          // Step 1: Reload returns page with sell button active and no cancel button
          return http.Response(
            sampleSalePage(hasCancelButton: false, hasSellButton: true),
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }),
      );

      final client = CullinanPortalClient(transport: transport);
      final result = await client.removeFromSale(
        session,
        date: DateTime.utc(2026, 10, 25),
        slot: MealSlot.lunch,
      );

      expect(result, isA<SaleListingSucceeded>());
      expect((result as SaleListingSucceeded).message, contains('قرار ندارد'));
      expect(postCount, 1);
    });

    test('refuses immediately without network requests when reserveType is foodBasket', () async {
      int requestCount = 0;
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          requestCount++;
          return http.Response(sampleSalePage(), 200);
        }),
      );

      final client = CullinanPortalClient(transport: transport);
      final result = await client.removeFromSale(
        session,
        date: DateTime.utc(2026, 10, 25),
        slot: MealSlot.lunch,
        reserveType: ReserveType.foodBasket,
      );

      expect(result, isA<SaleListingRefused>());
      expect((result as SaleListingRefused).reason, contains('وجود ندارد'));
      expect(requestCount, 0);
    });

    test('refuses when step 2 alert contains negative keywords even if containing word حذف', () async {
      int postCount = 0;
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          if (request.method == 'GET') {
            return http.Response(
              sampleSalePage(),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          postCount++;
          if (postCount == 1) {
            return http.Response(
              sampleSalePage(hasCancelButton: true),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          // Critical bug regression test: Step 2 alert containing "حذف" but expressing refusal
          return http.Response(
            sampleSalePage(alert: 'امکان حذف از سبد وجود ندارد.'),
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }),
      );

      final client = CullinanPortalClient(transport: transport);
      final result = await client.removeFromSale(
        session,
        date: DateTime.utc(2026, 10, 25),
        slot: MealSlot.lunch,
      );

      expect(result, isA<SaleListingRefused>());
      expect(
        (result as SaleListingRefused).reason,
        'امکان حذف از سبد وجود ندارد.',
      );
    });

    test(
      'refuses when step 2 alert indicates removal deadline passed',
      () async {
        int postCount = 0;
        final transport = PortalTransport(
          baseUri: Uri.parse('https://nut.uk.ac.ir/'),
          httpClient: MockClient((request) async {
            if (request.method == 'GET') {
              return http.Response(
                sampleSalePage(),
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            }
            postCount++;
            if (postCount == 1) {
              return http.Response(
                sampleSalePage(hasCancelButton: true),
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            }
            return http.Response(
              sampleSalePage(alert: 'مهلت حذف غذا به پایان رسیده است.'),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }),
        );

        final client = CullinanPortalClient(transport: transport);
        final result = await client.removeFromSale(
          session,
          date: DateTime.utc(2026, 10, 25),
          slot: MealSlot.lunch,
        );

        expect(result, isA<SaleListingRefused>());
        expect(
          (result as SaleListingRefused).reason,
          'مهلت حذف غذا به پایان رسیده است.',
        );
      },
    );

    test('refuses when step 2 neither flips to sell button nor shows cancel (meal sold during operation)', () async {
      int postCount = 0;
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          if (request.method == 'GET') {
            return http.Response(
              sampleSalePage(),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          postCount++;
          if (postCount == 1) {
            // Step 1: cancel button is present
            return http.Response(
              sampleSalePage(hasCancelButton: true),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          if (postCount == 2) {
            // Step 2: returns page with neither cancel nor sell button (empty state)
            return http.Response(
              sampleSalePage(hasCancelButton: false, hasSellButton: false),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          // Step 3 (read-back verification reload): still empty
          return http.Response(
            sampleSalePage(hasCancelButton: false, hasSellButton: false),
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }),
      );

      final client = CullinanPortalClient(transport: transport);
      final result = await client.removeFromSale(
        session,
        date: DateTime.utc(2026, 10, 25),
        slot: MealSlot.lunch,
      );

      expect(result, isA<SaleListingRefused>());
      expect(
        (result as SaleListingRefused).reason,
        contains('به فروش رفته است'),
      );
      expect(postCount, 3);
    });
  });

  group('expired session recovery and restored cookies', () {
    test('throws LoginRejectedException on step 1 or step 2 login bounce in listMealForSale and removeFromSale', () async {
      const loginHtml =
          '<html><input name="txtUsernamePlain" id="txtUsernamePlain" /></html>';

      for (final bounceAtStep in [1, 2]) {
        for (final isRemove in [false, true]) {
          var postCount = 0;
          final transport = PortalTransport(
            baseUri: Uri.parse('https://nut.uk.ac.ir/'),
            httpClient: MockClient((request) async {
              if (request.method == 'GET') {
                return http.Response(
                  sampleSalePage(),
                  200,
                  headers: {'content-type': 'text/html; charset=utf-8'},
                );
              }
              postCount++;
              if (postCount == bounceAtStep) {
                return http.Response(
                  loginHtml,
                  200,
                  headers: {'content-type': 'text/html; charset=utf-8'},
                );
              }
              return http.Response(
                sampleSalePage(
                  hasSellButton: !isRemove,
                  hasCancelButton: isRemove,
                ),
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            }),
          );

          final client = CullinanPortalClient(transport: transport);
          await expectLater(
            () => isRemove
                ? client.removeFromSale(
                    session,
                    date: DateTime.utc(2026, 10, 25),
                    slot: MealSlot.lunch,
                  )
                : client.listMealForSale(
                    session,
                    date: DateTime.utc(2026, 10, 25),
                    slot: MealSlot.lunch,
                  ),
            throwsA(isA<LoginRejectedException>()),
          );
        }
      }
    });

    test('returns SaleListingAmbiguous when verification reload bounces to login', () async {
      const loginHtml =
          '<html><input name="txtUsernamePlain" id="txtUsernamePlain" /></html>';
      var postCount = 0;
      final transport = PortalTransport(
        baseUri: Uri.parse('https://nut.uk.ac.ir/'),
        httpClient: MockClient((request) async {
          if (request.method == 'GET') {
            return http.Response(
              sampleSalePage(),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          postCount++;
          if (postCount == 1) {
            return http.Response(
              sampleSalePage(hasSellButton: true),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          if (postCount == 2) {
            // Confirm returns neutral page so step 3 verify reload runs.
            return http.Response(
              sampleSalePage(hasSellButton: false, hasCancelButton: false),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }
          return http.Response(
            loginHtml,
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }),
      );

      final client = CullinanPortalClient(transport: transport);
      final result = await client.listMealForSale(
        session,
        date: DateTime.utc(2026, 10, 25),
        slot: MealSlot.lunch,
      );

      expect(postCount, 3);
      expect(result, isA<SaleListingAmbiguous>());
    });

    test('SessionManager.withSession transparently recovers expired sessions for listMealForSale and removeFromSale', () async {
      const loginFormHtml = '''
<html><body>
<input type="hidden" name="__VIEWSTATE" value="VS_LOGIN" />
<input type="hidden" name="__VIEWSTATEGENERATOR" value="GEN_LOGIN" />
<input name="txtUsernamePlain" id="txtUsernamePlain" />
<textarea name="loginSecurtxt" id="loginSecurtxt">False</textarea>
</body></html>''';

      for (final isRemove in [false, true]) {
        var expiredRejected = false;
        final transport = PortalTransport(
          baseUri: Uri.parse('https://nut.uk.ac.ir/'),
          httpClient: MockClient((request) async {
            if (request.url.path == '/' && request.method == 'GET') {
              return http.Response(
                loginFormHtml,
                200,
                headers: {
                  'content-type': 'text/html; charset=utf-8',
                  'set-cookie': 'ASP.NET_SessionId=fresh-session; path=/',
                },
              );
            }
            if (request.url.path == '/UserControls/Captcha.ashx') {
              return http.Response.bytes(
                [1, 2, 3, 4],
                200,
                headers: {'content-type': 'image/gif'},
              );
            }
            if (request.url.path == '/' && request.method == 'POST') {
              return http.Response(
                '<html><body>Reservation Hub</body></html>',
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            }

            final cookie = request.headers['cookie'] ?? '';
            if (!cookie.contains('fresh-session')) {
              expiredRejected = true;
              return http.Response(
                loginFormHtml,
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            }

            if (request.method == 'GET') {
              return http.Response(
                sampleSalePage(),
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            }
            if (request.body.contains('btnFoodSell') ||
                request.body.contains('btnCancel')) {
              return http.Response(
                sampleSalePage(
                  alert: isRemove
                      ? 'غذا با موفقیت از سبد خارج شد.'
                      : 'غذا با موفقیت در سبد قرار گرفت.',
                ),
                200,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            }
            return http.Response(
              sampleSalePage(
                hasSellButton: !isRemove,
                hasCancelButton: isRemove,
              ),
              200,
              headers: {'content-type': 'text/html; charset=utf-8'},
            );
          }),
        );

        final client = CullinanPortalClient(transport: transport);
        final store = MemorySessionStore();
        await store.writeSession(
          StoredSession(
            accountId: '400123456',
            cookies: const {'ASP.NET_SessionId': 'stale-session'},
            establishedAt: DateTime.now().toUtc(),
          ),
        );
        final manager = SessionManager(
          client: client,
          store: store,
          solver: _FixedCodeSolver(),
          clock: FixedServerClock.now(DateTime.utc(2026, 10, 20, 12)),
        );

        final result = await manager.withSession(
          '400123456',
          (s) => isRemove
              ? client.removeFromSale(
                  s,
                  date: DateTime.utc(2026, 10, 25),
                  slot: MealSlot.lunch,
                )
              : client.listMealForSale(
                  s,
                  date: DateTime.utc(2026, 10, 25),
                  slot: MealSlot.lunch,
                ),
        );

        expect(expiredRejected, isTrue);
        expect(result, isA<SaleListingSucceeded>());
      }
    });
  });
}

class _FixedCodeSolver implements ChallengeSolver {
  @override
  Future<String?> solve(LoginChallenge challenge) async => '1234';
}
