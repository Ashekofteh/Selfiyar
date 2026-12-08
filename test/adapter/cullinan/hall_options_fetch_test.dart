import 'dart:convert';

import 'package:bahonar_nut/adapter/cullinan/cullinan_client.dart';
import 'package:bahonar_nut/core/meal/models.dart';
import 'package:bahonar_nut/core/portal/portal.dart';
import 'package:bahonar_nut/transport/http_transport.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  final session = Session(
    account: '400123456',
    cookies: const {'ASP.NET_SessionId': 's1'},
    establishedAt: DateTime.utc(2026, 10, 20),
  );

  final currentSat = DateTime.utc(2026, 10, 17); // 1405/07/25
  final nextSat = DateTime.utc(2026, 10, 24); // 1405/08/02
  final nextSun = DateTime.utc(2026, 10, 25); // 1405/08/03

  const hallTech = Hall(id: '2', name: 'فنی برادران');

  const hall1LunchDishes = [
    MenuOption(id: '64574', name: 'چلو اکبرجوجه', priceRial: 500000),
    MenuOption(id: '64576', name: 'شوید پلو', priceRial: 350000),
  ];
  const hall2LunchDishes = [
    MenuOption(id: '64639', name: 'چلو اکبرجوجه', priceRial: 500000),
    MenuOption(id: '64641', name: 'شوید پلو', priceRial: 350000),
  ];
  const hall2DinnerDishes = [
    MenuOption(id: '64701', name: 'خوراک قارچ و مرغ', priceRial: 450000),
  ];

  String rowHtml({
    required String grid,
    required int index,
    required String jalaliDate,
    required String hallId,
    bool includeHall2 = true,
    bool held = false,
    bool disabled = false,
    List<MenuOption>? customDishes,
    String? selectedFoodId,
  }) {
    final name = 'ctl00\$cphMain\$$grid\$ctl0$index';
    final dishes =
        customDishes ??
        (grid == 'grdReservationDinner'
            ? (hallId == '2'
                  ? hall2DinnerDishes
                  : const [
                      MenuOption(
                        id: '64601',
                        name: 'خوراک قارچ و مرغ',
                        priceRial: 450000,
                      ),
                    ])
            : (hallId == '2' ? hall2LunchDishes : hall1LunchDishes));
    final chosenFood = selectedFoodId ?? dishes.first.id;
    final checkbox =
        '<input type="checkbox" name="$name\$chkReserve" '
        '${held ? 'checked="checked" ' : ''}'
        '${disabled ? 'disabled="disabled" ' : ''}/>';
    final icon = held
        ? '<img id="cphMain_${grid}_imgStaus_$index" title="رزرو شده" '
              'src="../Images/Icon/AcceptGreen16.png" />'
        : disabled
        ? '<img id="cphMain_${grid}_imgStaus_$index" title="غیرفعال" '
              'src="../Images/Icon/lock24.png" />'
        : '';

    final foodOptionsHtml = dishes
        .map(
          (d) =>
              '<option ${d.id == chosenFood ? 'selected="selected" ' : ''}value="${d.id}">${d.name} ${d.priceRial} ریال</option>',
        )
        .join('\n');

    return '''
    <tr>
      <td>$checkbox</td>
      <td>شنبه $jalaliDate</td>
      <td><select name="$name\$drpSelf">
        <option ${hallId == '1' ? 'selected="selected" ' : ''}value="1">مرکزی برادران</option>
        ${includeHall2 ? '<option ${hallId == '2' ? 'selected="selected" ' : ''}value="2">فنی برادران</option>' : ''}
      </select></td>
      <td><select name="$name\$drpFood">
        $foodOptionsHtml
      </select></td>
      <td><select name="$name\$drpFoodCount">
        <option selected="selected" value="1">1</option>
      </select></td>
      <td>0</td>
      <td>${held ? '500000 ریال' : '0'}</td>
      <td>$icon</td>
    </tr>''';
  }

  String pageHtml({
    required String viewstate,
    List<String> breakfastRows = const [],
    List<String> lunchRows = const [],
    List<String> dinnerRows = const [],
  }) {
    return '''
<html><body>
<label id="lblCredit">5,000,000 ریال</label>
<input type="hidden" name="__VIEWSTATE" id="__VIEWSTATE" value="$viewstate" />
<input type="hidden" name="__VIEWSTATEGENERATOR" id="__VIEWSTATEGENERATOR" value="GEN_VS" />
<table id="cphMain_grdReservationBreakfast">${breakfastRows.join()}</table>
<table id="cphMain_grdReservationLunch">${lunchRows.join()}</table>
<table id="cphMain_grdReservationDinner">${dinnerRows.join()}</table>
<input type="submit" name="ctl00\$cphMain\$btnSaveBreakfast" value="ذخیره" />
<input type="submit" name="ctl00\$cphMain\$btnSaveLunch" value="ذخیره" />
<input type="submit" name="ctl00\$cphMain\$btnSaveDinner" value="ذخیره" />
</body></html>
''';
  }

  http.Response utf8Page(String body) => http.Response.bytes(
    utf8.encode(body),
    200,
    headers: {'content-type': 'text/html; charset=utf-8'},
  );

  group('CullinanReservation.fetchHallOptions', () {
    test(
      'switches current-week row via read-only drpSelf postback and returns hall 2 IDs',
      () async {
        final posts = <Map<String, String>>[];
        final inner = MockClient((request) async {
          if (request.method == 'GET') {
            return utf8Page(
              pageHtml(
                viewstate: 'VS_CUR_1',
                lunchRows: [
                  rowHtml(
                    grid: 'grdReservationLunch',
                    index: 2,
                    jalaliDate: '1405/07/25',
                    hallId: '1',
                  ),
                ],
              ),
            );
          }

          final body = Map<String, String>.from(request.bodyFields);
          posts.add(body);
          expect(
            body['__EVENTTARGET'],
            r'ctl00$cphMain$grdReservationLunch$ctl02$drpSelf',
          );
          expect(body[r'ctl00$cphMain$grdReservationLunch$ctl02$drpSelf'], '2');
          expect(body.keys.any((k) => k.contains('btnSave')), isFalse);

          return utf8Page(
            pageHtml(
              viewstate: 'VS_CUR_2',
              lunchRows: [
                rowHtml(
                  grid: 'grdReservationLunch',
                  index: 2,
                  jalaliDate: '1405/07/25',
                  hallId: '2',
                ),
              ],
            ),
          );
        });

        final client = CullinanPortalClient(
          transport: PortalTransport(
            httpClient: inner,
            baseUri: Uri.parse('https://nut.uk.ac.ir/'),
          ),
        );

        final result = await client.fetchHallOptions(
          session,
          meals: [MealRef(date: currentSat, slot: MealSlot.lunch)],
          hallId: hallTech.id,
        );

        expect(posts, hasLength(1));
        final options = result[MealRef(date: currentSat, slot: MealSlot.lunch)];
        expect(options, isNotNull);
        expect(options!.map((o) => o.id), ['64639', '64641']);
        expect(options.map((o) => o.name), ['چلو اکبرجوجه', 'شوید پلو']);
      },
    );

    test(
      'navigates to next week once and chains drpSelf postbacks across multiple meals',
      () async {
        var getCount = 0;
        final posts = <Map<String, String>>[];
        var satLunchHall = '1';
        var sunLunchHall = '1';
        var satDinnerHall = '1';

        final inner = MockClient((request) async {
          if (request.method == 'GET') {
            getCount++;
            return utf8Page(
              pageHtml(
                viewstate: 'VS_CURRENT',
                lunchRows: [
                  rowHtml(
                    grid: 'grdReservationLunch',
                    index: 2,
                    jalaliDate: '1405/07/25',
                    hallId: '1',
                    disabled: true,
                  ),
                ],
              ),
            );
          }

          final body = Map<String, String>.from(request.bodyFields);
          posts.add(body);
          final target = body['__EVENTTARGET'];
          if (target == r'ctl00$cphMain$grdReservationLunch$ctl02$drpSelf') {
            satLunchHall =
                body[r'ctl00$cphMain$grdReservationLunch$ctl02$drpSelf'] ?? '1';
          } else if (target ==
              r'ctl00$cphMain$grdReservationLunch$ctl03$drpSelf') {
            sunLunchHall =
                body[r'ctl00$cphMain$grdReservationLunch$ctl03$drpSelf'] ?? '1';
          } else if (target ==
              r'ctl00$cphMain$grdReservationDinner$ctl02$drpSelf') {
            satDinnerHall =
                body[r'ctl00$cphMain$grdReservationDinner$ctl02$drpSelf'] ??
                '1';
          }

          return utf8Page(
            pageHtml(
              viewstate: 'VS_NEXT_${posts.length}',
              lunchRows: [
                rowHtml(
                  grid: 'grdReservationLunch',
                  index: 2,
                  jalaliDate: '1405/08/02',
                  hallId: satLunchHall,
                ),
                rowHtml(
                  grid: 'grdReservationLunch',
                  index: 3,
                  jalaliDate: '1405/08/03',
                  hallId: sunLunchHall,
                ),
              ],
              dinnerRows: [
                rowHtml(
                  grid: 'grdReservationDinner',
                  index: 2,
                  jalaliDate: '1405/08/02',
                  hallId: satDinnerHall,
                ),
              ],
            ),
          );
        });

        final client = CullinanPortalClient(
          transport: PortalTransport(
            httpClient: inner,
            baseUri: Uri.parse('https://nut.uk.ac.ir/'),
          ),
        );

        final satLunch = MealRef(date: nextSat, slot: MealSlot.lunch);
        final sunLunch = MealRef(date: nextSun, slot: MealSlot.lunch);
        final satDinner = MealRef(date: nextSat, slot: MealSlot.dinner);

        final result = await client.fetchHallOptions(
          session,
          meals: [satLunch, sunLunch, satDinner],
          hallId: hallTech.id,
        );

        expect(getCount, 1);
        // 1 next-week navigation + 3 drpSelf switch postbacks = 4 POSTs
        expect(posts, hasLength(4));
        expect(posts.first['__EVENTTARGET'], r'ctl00$cphMain$imgbtnNextWeek');
        for (final post in posts) {
          expect(post.keys.any((k) => k.contains('btnSave')), isFalse);
        }

        expect(result[satLunch]!.map((o) => o.id), ['64639', '64641']);
        expect(result[sunLunch]!.map((o) => o.id), ['64639', '64641']);
        expect(result[satDinner]!.map((o) => o.id), ['64701']);
      },
    );

    test(
      'skips postbacks for rows already rendered for the requested hall',
      () async {
        final posts = <Map<String, String>>[];
        final inner = MockClient((request) async {
          if (request.method == 'GET') {
            return utf8Page(
              pageHtml(
                viewstate: 'VS_CUR',
                lunchRows: [
                  rowHtml(
                    grid: 'grdReservationLunch',
                    index: 2,
                    jalaliDate: '1405/07/25',
                    hallId: '2',
                  ),
                ],
              ),
            );
          }
          posts.add(Map<String, String>.from(request.bodyFields));
          return utf8Page(pageHtml(viewstate: 'VS_UNEXPECTED'));
        });

        final client = CullinanPortalClient(
          transport: PortalTransport(
            httpClient: inner,
            baseUri: Uri.parse('https://nut.uk.ac.ir/'),
          ),
        );

        final result = await client.fetchHallOptions(
          session,
          meals: [MealRef(date: currentSat, slot: MealSlot.lunch)],
          hallId: hallTech.id,
        );

        expect(posts, isEmpty);
        expect(
          result[MealRef(date: currentSat, slot: MealSlot.lunch)]!
              .map((o) => o.id),
          ['64639', '64641'],
        );
      },
    );

    test(
      'omits disabled/locked rows and rows without the requested hall',
      () async {
        final posts = <Map<String, String>>[];
        final inner = MockClient((request) async {
          if (request.method == 'GET') {
            return utf8Page(
              pageHtml(
                viewstate: 'VS_CUR',
                lunchRows: [
                  rowHtml(
                    grid: 'grdReservationLunch',
                    index: 2,
                    jalaliDate: '1405/07/25',
                    hallId: '1',
                    disabled: true,
                  ),
                ],
                dinnerRows: [
                  rowHtml(
                    grid: 'grdReservationDinner',
                    index: 2,
                    jalaliDate: '1405/07/25',
                    hallId: '1',
                    includeHall2: false,
                  ),
                ],
              ),
            );
          }
          posts.add(Map<String, String>.from(request.bodyFields));
          return utf8Page(pageHtml(viewstate: 'VS_UNEXPECTED'));
        });

        final client = CullinanPortalClient(
          transport: PortalTransport(
            httpClient: inner,
            baseUri: Uri.parse('https://nut.uk.ac.ir/'),
          ),
        );

        final result = await client.fetchHallOptions(
          session,
          meals: [
            MealRef(date: currentSat, slot: MealSlot.lunch),
            MealRef(date: currentSat, slot: MealSlot.dinner),
          ],
          hallId: hallTech.id,
        );

        expect(posts, isEmpty);
        expect(result, isEmpty);
      },
    );
  });

  group('CullinanReservation.reserveAll with multiple Hall 2 rows', () {
    test(
      'submits 1 save POST when server preserves earlier row hall switch',
      () async {
        final savePosts = <Map<String, String>>[];
        var satHall = '1';
        var sunHall = '1';
        var satHeld = false;
        var sunHeld = false;
        var satFood = '64574';
        var sunFood = '64574';

        final inner = MockClient((request) async {
          if (request.method == 'GET') {
            return utf8Page(
              pageHtml(
                viewstate: 'VS_1',
                lunchRows: [
                  rowHtml(
                    grid: 'grdReservationLunch',
                    index: 2,
                    jalaliDate: '1405/08/02',
                    hallId: satHall,
                    held: satHeld,
                    selectedFoodId: satFood,
                  ),
                  rowHtml(
                    grid: 'grdReservationLunch',
                    index: 3,
                    jalaliDate: '1405/08/03',
                    hallId: sunHall,
                    held: sunHeld,
                    selectedFoodId: sunFood,
                  ),
                ],
              ),
            );
          }

          final body = Map<String, String>.from(request.bodyFields);
          final target = body['__EVENTTARGET'];
          if (target == r'ctl00$cphMain$grdReservationLunch$ctl02$drpSelf') {
            satHall =
                body[r'ctl00$cphMain$grdReservationLunch$ctl02$drpSelf'] ?? '1';
            satFood = satHall == '2' ? '64639' : '64574';
          } else if (target ==
              r'ctl00$cphMain$grdReservationLunch$ctl03$drpSelf') {
            sunHall =
                body[r'ctl00$cphMain$grdReservationLunch$ctl03$drpSelf'] ?? '1';
            sunFood = sunHall == '2' ? '64639' : '64574';
          } else if (body.containsKey(r'ctl00$cphMain$btnSaveLunch')) {
            savePosts.add(body);
            satHeld =
                body[r'ctl00$cphMain$grdReservationLunch$ctl02$chkReserve'] ==
                'on';
            sunHeld =
                body[r'ctl00$cphMain$grdReservationLunch$ctl03$chkReserve'] ==
                'on';
            satFood =
                body[r'ctl00$cphMain$grdReservationLunch$ctl02$drpFood'] ??
                satFood;
            sunFood =
                body[r'ctl00$cphMain$grdReservationLunch$ctl03$drpFood'] ??
                sunFood;
          }

          return utf8Page(
            pageHtml(
              viewstate: 'VS_${savePosts.length + 2}',
              lunchRows: [
                rowHtml(
                  grid: 'grdReservationLunch',
                  index: 2,
                  jalaliDate: '1405/08/02',
                  hallId: satHall,
                  held: satHeld,
                  selectedFoodId: satFood,
                ),
                rowHtml(
                  grid: 'grdReservationLunch',
                  index: 3,
                  jalaliDate: '1405/08/03',
                  hallId: sunHall,
                  held: sunHeld,
                  selectedFoodId: sunFood,
                ),
              ],
            ),
          );
        });

        final client = CullinanPortalClient(
          transport: PortalTransport(
            httpClient: inner,
            baseUri: Uri.parse('https://nut.uk.ac.ir/'),
          ),
        );

        final reservations = await client.reserveAll(session, [
          MealOffering(
            date: nextSat,
            slot: MealSlot.lunch,
            hall: hallTech,
            option: hall2LunchDishes[1],
            reservable: true,
          ),
          MealOffering(
            date: nextSun,
            slot: MealSlot.lunch,
            hall: hallTech,
            option: hall2LunchDishes[1],
            reservable: true,
          ),
        ]);

        expect(savePosts, hasLength(1));
        expect(
          savePosts.single[r'ctl00$cphMain$grdReservationLunch$ctl02$drpSelf'],
          '2',
        );
        expect(
          savePosts.single[r'ctl00$cphMain$grdReservationLunch$ctl02$drpFood'],
          '64641',
        );
        expect(
          savePosts.single[r'ctl00$cphMain$grdReservationLunch$ctl03$drpSelf'],
          '2',
        );
        expect(
          savePosts.single[r'ctl00$cphMain$grdReservationLunch$ctl03$drpFood'],
          '64641',
        );
        expect(reservations, hasLength(2));
        expect(reservations.every((r) => r.hall.id == '2'), isTrue);
        expect(reservations.every((r) => r.option.id == '64641'), isTrue);
      },
    );

    test(
      'defers earlier row when switching second row resets first row back to hall 1',
      () async {
        final savePosts = <Map<String, String>>[];
        var satHall = '1';
        var sunHall = '1';
        var satHeld = false;
        var sunHeld = false;
        var satFood = '64574';
        var sunFood = '64574';

        final inner = MockClient((request) async {
          if (request.method == 'GET') {
            return utf8Page(
              pageHtml(
                viewstate: 'VS_1',
                lunchRows: [
                  rowHtml(
                    grid: 'grdReservationLunch',
                    index: 2,
                    jalaliDate: '1405/08/02',
                    hallId: satHall,
                    held: satHeld,
                    selectedFoodId: satFood,
                  ),
                  rowHtml(
                    grid: 'grdReservationLunch',
                    index: 3,
                    jalaliDate: '1405/08/03',
                    hallId: sunHall,
                    held: sunHeld,
                    selectedFoodId: sunFood,
                  ),
                ],
              ),
            );
          }

          final body = Map<String, String>.from(request.bodyFields);
          final target = body['__EVENTTARGET'];
          if (target == r'ctl00$cphMain$grdReservationLunch$ctl02$drpSelf') {
            satHall =
                body[r'ctl00$cphMain$grdReservationLunch$ctl02$drpSelf'] ?? '1';
            satFood = satHall == '2' ? '64639' : '64574';
            if (!sunHeld) {
              sunHall = '1';
              sunFood = '64574';
            }
          } else if (target ==
              r'ctl00$cphMain$grdReservationLunch$ctl03$drpSelf') {
            sunHall =
                body[r'ctl00$cphMain$grdReservationLunch$ctl03$drpSelf'] ?? '1';
            sunFood = sunHall == '2' ? '64639' : '64574';
            // Simulate ASP.NET grid rebind resetting the earlier unheld row back to hall 1.
            if (!satHeld) {
              satHall = '1';
              satFood = '64574';
            }
          } else if (body.containsKey(r'ctl00$cphMain$btnSaveLunch')) {
            savePosts.add(body);
            // Assert we NEVER post a Hall-2 dish ID while the row is on Hall 1.
            if (body[r'ctl00$cphMain$grdReservationLunch$ctl02$chkReserve'] ==
                'on') {
              if (!satHeld) {
                expect(satHall, '2');
              }
              satHeld = true;
              satHall =
                  body[r'ctl00$cphMain$grdReservationLunch$ctl02$drpSelf'] ??
                  satHall;
              satFood =
                  body[r'ctl00$cphMain$grdReservationLunch$ctl02$drpFood'] ??
                  satFood;
            }
            if (body[r'ctl00$cphMain$grdReservationLunch$ctl03$chkReserve'] ==
                'on') {
              if (!sunHeld) {
                expect(sunHall, '2');
              }
              sunHeld = true;
              sunHall =
                  body[r'ctl00$cphMain$grdReservationLunch$ctl03$drpSelf'] ??
                  sunHall;
              sunFood =
                  body[r'ctl00$cphMain$grdReservationLunch$ctl03$drpFood'] ??
                  sunFood;
            }
          }

          return utf8Page(
            pageHtml(
              viewstate: 'VS_${savePosts.length + 10}',
              lunchRows: [
                rowHtml(
                  grid: 'grdReservationLunch',
                  index: 2,
                  jalaliDate: '1405/08/02',
                  hallId: satHall,
                  held: satHeld,
                  selectedFoodId: satFood,
                ),
                rowHtml(
                  grid: 'grdReservationLunch',
                  index: 3,
                  jalaliDate: '1405/08/03',
                  hallId: sunHall,
                  held: sunHeld,
                  selectedFoodId: sunFood,
                ),
              ],
            ),
          );
        });

        final client = CullinanPortalClient(
          transport: PortalTransport(
            httpClient: inner,
            baseUri: Uri.parse('https://nut.uk.ac.ir/'),
          ),
        );

        final reservations = await client.reserveAll(session, [
          MealOffering(
            date: nextSat,
            slot: MealSlot.lunch,
            hall: hallTech,
            option: hall2LunchDishes[1],
            reservable: true,
          ),
          MealOffering(
            date: nextSun,
            slot: MealSlot.lunch,
            hall: hallTech,
            option: hall2LunchDishes[1],
            reservable: true,
          ),
        ]);

        expect(savePosts, hasLength(2));
        // First save books Sunday (ctl03) cleanly on Hall 2, leaving Saturday unchecked.
        expect(
          savePosts[0][r'ctl00$cphMain$grdReservationLunch$ctl03$chkReserve'],
          'on',
        );
        expect(
          savePosts[0].containsKey(
            r'ctl00$cphMain$grdReservationLunch$ctl02$chkReserve',
          ),
          isFalse,
        );
        expect(
          savePosts[0][r'ctl00$cphMain$grdReservationLunch$ctl03$drpFood'],
          '64641',
        );

        // Second save books Saturday (ctl02) cleanly on Hall 2 while keeping Sunday checked.
        expect(
          savePosts[1][r'ctl00$cphMain$grdReservationLunch$ctl02$chkReserve'],
          'on',
        );
        expect(
          savePosts[1][r'ctl00$cphMain$grdReservationLunch$ctl03$chkReserve'],
          'on',
        );
        expect(
          savePosts[1][r'ctl00$cphMain$grdReservationLunch$ctl02$drpFood'],
          '64641',
        );

        expect(reservations, hasLength(2));
        expect(reservations.every((r) => r.hall.id == '2'), isTrue);
        expect(reservations.every((r) => r.option.id == '64641'), isTrue);
      },
    );
  });
}
