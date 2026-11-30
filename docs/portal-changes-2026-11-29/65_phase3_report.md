# گزارش فاز ۳ — fixtureهای sanitized و آزمون‌های رگرسیون

**تاریخ:** ۱۴۰۵/۰۹/۰۹ — 2026-11-30
**شاخه:** `fix/portal-8.11.2.0-login`
**وضعیت:** کامل و سبز — سه fixture و یک فایل تست تازه اضافه شد؛ هیچ خطی از `lib/` و هیچ تست موجودی تغییر نکرد.
**مبنا:** [`60_remediation-plan.md`](60_remediation-plan.md) بخش ۶ و چک‌لیست فاز ۳ در بخش ۱۲.

## ۰. خلاصهٔ اجرایی

| مورد | نتیجه |
|---|---|
| fixture ردیف پرداخت‌شدهٔ سکاد | ✅ [`epay_list_sakad.html`](../../test/fixtures/portal/epay_list_sakad.html) |
| fixture تراکنش ۷ ستونی و زیرگریدها | ✅ [`transactions_7col.html`](../../test/fixtures/portal/transactions_7col.html) |
| fixture صفحهٔ خروج و مودال SSO | ✅ [`reservation_logout.html`](../../test/fixtures/portal/reservation_logout.html) |
| آزمون‌های هدفمند فاز ۳ | ✅ ۷/۷ در [`phase3_regression_test.dart`](../../test/adapter/cullinan/phase3_regression_test.dart) |
| `flutter test test/adapter/cullinan` | ✅ ۲۴۸/۲۴۸ |
| `flutter test test/core` | ✅ ۷۹۷/۷۹۷ |
| `flutter test --concurrency=2` | ✅ ۱۵۹۳/۱۵۹۳ |
| `flutter analyze lib test` | ✅ `No issues found!` |
| کد production | ✅ بدون تغییر؛ همهٔ تغییرها در `test/` و `docs/` است |
| تست‌های موجود | ✅ بدون تغییر |
| commit | `test(portal): pin Phase 3 regression fixtures` |
| انتشار/version | ⏸ خارج از دامنهٔ فاز ۳؛ فاز ۴ |

## ۱. دامنه و اصل کار

هدف این فاز **تغییر رفتار نیست**. پارسر پرداخت، پارسر تراکنش و مسیر خروج در وضعیت فعلی درست کار می‌کنند و آزمون‌های این فاز همین قرارداد را قفل می‌کنند:

- ردیف `Accept16.png` + `charged` باید `paid` بماند، `bank=null` باشد و دکمهٔ استعلام غیرفعال به‌عنوان «بدون دکمهٔ تأیید» خوانده شود.
- پارسر تراکنش باید زیرگریدهای `cphMain_grdContent_grdDetail_N` را بخواند؛ ردیف‌های ۷ ستونی نباید با ستون‌های grid اصلی اشتباه شوند؛ ردیف main-only مثل `افزایش اعتبار اینترنتی` نباید وارد دفتر تراکنش‌ها شود.
- خروج باید فقط postback مربوط به `ctl00$logout` را بفرستد و فیلدهای SSO (`hfLogoutSSO` و `chkLogoutSSO`) را نه.

هیچ assertion یا helper در تست‌های موجود عوض نشد. سه fixture از captureهای واقعی موجود در `scratch/` ساخته و sanitize شدند؛ خود `scratch/` طبق `.gitignore` خارج از commit می‌ماند.

## ۲. تغییرها به تفکیک فایل

| فایل | نوع | محتوا |
|---|---|---|
| `test/fixtures/portal/epay_list_sakad.html` | جدید | یک ردیف واقعی پرداخت‌شده با ۱۰ سلول، آیکون `Accept16.png`، مبلغ `200000`، پیام `charged`، بانک `-` و `imgbtnVerify` غیرفعال |
| `test/fixtures/portal/transactions_7col.html` | جدید | grid اصلی با `imgDetail_0`/`imgDetail_2`، دو زیرگرید ۷ ستونی و یک ردیف `افزایش اعتبار اینترنتی` فقط در grid اصلی |
| `test/fixtures/portal/reservation_logout.html` | جدید | لینک واقعی `__doPostBack('ctl00$logout','')`، مودال خروج، `chkLogoutSSO` و `hfLogoutSSO` |
| `test/fixtures/portal/README.md` | جدید | منشأ، جایگزینی‌ها و دستور ساخت دوبارهٔ fixtureها |
| `test/adapter/cullinan/phase3_regression_test.dart` | جدید | ۷ تست در سه گروه: سکاد، تراکنش ۷ ستونی، خروج |
| `docs/portal-changes-2026-11-29/60_remediation-plan.md` | ویرایش | فقط سه مورد فاز ۳ در بخش ۱۲ تیک خوردند؛ موارد فاز ۴ دست‌نخورده‌اند |
| `docs/portal-changes-2026-11-29/65_phase3_report.md` | جدید | همین گزارش |
| `docs/portal-changes-2026-11-29/50_uncertain.md`، `docs/portal-changes-2026-11-29/64_phase2_report.md`، `docs/portal-reference.md` | ویرایش | redact شناسهٔ فاکتور واقعی از گزارش‌های قبلی |

### ۲.۱. آزمون سکاد

`CullinanParser.parseTopUpPayments` روی fixture دقیقاً یک پرداخت برمی‌گرداند و این مقادیر assert می‌شوند:

| فیلد | مقدار انتظاری |
|---|---|
| `amountRial` | `200000` |
| `status` | `TopUpStatus.paid` |
| `bank` | `null` |
| `message` | `charged` |
| `hasVerifyButton` | `false` |
| `invoiceNumber` | `10000000001` |
| `paidAtJalali` | `1405/09/09 12:34:06` |

یک تست ساختاری جداگانه تأیید می‌کند fixture واقعاً `disabled="disabled"` و `aspNetDisabled` را نگه داشته است؛ بدون این دو، `hasVerifyButton` می‌توانست به‌اشتباه `true` شود و تست رفتاری علت شکست را نشان ندهد.

### ۲.۲. آزمون تراکنش ۷ ستونی

یک parser محلی و کوچک در خود فایل تست، جدول‌های `grdDetail_N` را می‌خواند و تأیید می‌کند:

- شناسه‌های زیرگرید دقیقاً `cphMain_grdContent_grdDetail_0` و `cphMain_grdContent_grdDetail_2` هستند و `imgDetail_0` در fixture هست.
- هر زیرگرید سرآمد دقیقاً ۷ `<th>` دارد: `نوع تراکنش`، `غذا`، `وعده`، `روز`، `تاریخ`، `تعداد`، `مبلغ`.
- هر ردیف داده دقیقاً ۷ `<td>` دارد.
- `parseTransactions` فقط دو ردیف جزئیات را برمی‌گرداند: `رزرو غذا` (ناهار → `MealSlot.lunch`, مبلغ `500000`) و `انصراف از رزرو غذا` (شام → `MealSlot.dinner`, مبلغ `350000`).
- ردیف `افزایش اعتبار اینترنتی` که فقط در grid اصلی است، در خروجی پارسر نیست.

### ۲.۳. آزمون خروج

با `PortalTransport` و `MockClient`، صفحهٔ fixture روی `GET /Reservation/Reservation.aspx` سرو می‌شود. ابتدا `Session` با کوکی `ASP.NET_SessionId` روی transport اعمال می‌شود، سپس `auth.logout(session)` فراخوانی می‌شود.

| بررسی | انتظار |
|---|---|
| تعداد GET | دقیقاً ۱ |
| تعداد POST | دقیقاً ۱ |
| مسیر هر دو | `/Reservation/Reservation.aspx` |
| بدنهٔ POST | شامل `__VIEWSTATE=VS-LOGOUT`، `__VIEWSTATEGENERATOR=GEN-LOGOUT`، `__EVENTTARGET=ctl00%24logout`، `__EVENTARGUMENT=` |
| فیلدهای SSO در بدنه | هیچ؛ نه `hfLogoutSSO`، نه `chkLogoutSSO` و نه شکل encode‌شدهٔ آن‌ها |
| cookie jar بعد از خروج | خالی |

این تست عمداً بدنه را با `Uri.splitQueryString` هم تجزیه می‌کند تا فقط وجود رشته کافی نباشد؛ کلیدهای `__EVENTTARGET` و `__EVENTARGUMENT` با مقدار دقیق بررسی می‌شوند.

## ۳. منشأ و sanitization داده‌ها

| fixture | منبع در `scratch/` | جایگزینی‌ها |
|---|---|---|
| `epay_list_sakad.html` | `portal_live/out/live_2026-11-30/50_epay_list.html` (ردیف ۲۳۹–۲۴۷) | فاکتور `<redacted>` ← `10000000001`؛ رهگیری `<redacted>` ← `TEST-10000000001-1000001`؛ `__VIEWSTATE` ← `VS-EPAY`؛ `__VIEWSTATEGENERATOR` ← `GEN-EPAY` |
| `transactions_7col.html` | `portal_live/out/now1129/11_transactions.html` (grid از خط ۴۷۱) | فقط سه ردیف انتخاب و به‌صورت یک برش دست‌ساز کنار هم گذاشته شدند؛ `__VIEWSTATE` ← `VS-TXN`؛ `__VIEWSTATEGENERATOR` ← `GEN-TXN` |
| `reservation_logout.html` | `portal_live/out/live_2026-11-30/50_epay_list.html` (لینک خروج خط ۱۴۱؛ مودال ۴۹۱–۵۰۹) | `__VIEWSTATE` ← `VS-LOGOUT`؛ `__VIEWSTATEGENERATOR` ← `GEN-LOGOUT` |

**تاریخ و نسخهٔ capture:** fixtureهای سکاد و خروج از capture زندهٔ 2026-11-30 روی پورتال 8.11.4.0 گرفته شده‌اند؛ `transactions_7col.html` از ردیف‌های capture 2026-11-29 ساخته شده است که در آن زمان نسخهٔ پورتال 8.11.2.0 بود. برای تراکنش‌ها capture تازهٔ 8.11.4.0 گرفته نشد؛ ساختارهایی که پارسر به آن‌ها تکیه دارد (`grdDetail_N`، هفت ستون و شکل ردیف‌ها) فقط در capture 8.11.2.0 تأیید شده‌اند. این یک آزمون زندهٔ تراکنش روی 8.11.4.0 نیست؛ فاز ۴ باید پیش از انتشار fixture و رفتار را با نسخهٔ زنده دوباره بررسی کند.

**شناسه‌های واقعی:** مقادیر اصلی فاکتور و رهگیری عمداً در repo ثبت نشده‌اند و در جدول بالا `<redacted>` هستند؛ فقط مقادیر ساختگیِ جایگزین در fixtureها هست. همین redaction روی گزارش‌های قبلی که همان فاکتور را داشتند (`50_uncertain.md`، `64_phase2_report.md`، `docs/portal-reference.md`) هم اعمال شد تا این ادعا در تمام فایل‌های tracked درست باشد.

**چه چیزی حذف شد:** کوکی‌ها، هدرهای `Set-Cookie`، شناسهٔ نشست، نام و شمارهٔ دانشجو، کلید RSA، توکن‌ها، اسکریپت‌ها، منوها و بقیهٔ ردیف‌های صفحه. هیچ URL خارجی یا منبعی که تست به آن درخواست بزند در fixture نیست؛ مسیرها نسبی‌اند.

**چه چیزی حفظ شد:** ساختار سلول‌ها و idهایی که پارسر/auth فعلی به آن‌ها وابسته است، از جمله ترتیب ۱۰ سلولی ردیف سکاد، `Accept16.png`، `disabled="disabled"` و `aspNetDisabled`، `grdDetail_N`ها، `imgDetail_N`ها، شکل `javascript:__doPostBack(&#39;ctl00$logout&#39;,&#39;&#39;)` و `hfLogoutSSO`/`chkLogoutSSO` در صفحهٔ خروج.

fixture تراکنش **برش پیوستهٔ بایت‌به‌بایت نیست**؛ از ردیف‌های واقعی همان capture با همان ستون‌ها و همان واژگان ساخته شده و شماره‌گذاری `_0`/`_2` عمداً ناپیوسته مانده تا شبیه grid زنده باشد. جزئیات دقیق در [`README.md`](../../test/fixtures/portal/README.md).

## ۴. آزمون‌ها و نتیجهٔ واقعی

همهٔ دستورها از ریشهٔ `D:\Bahonar-Nut` اجرا شدند. چون `flutter` روی `PATH` این ماشین نیست، فراخوانی واقعی با `D:\flutter\bin\flutter.bat` انجام شد؛ دستورهای زیر همان معادل منطقی‌اند.

| # | دستور | نتیجه |
|---|---|---|
| ۱ | `flutter test test/adapter/cullinan/phase3_regression_test.dart` | ✅ ۷/۷ |
| ۲ | `flutter test test/adapter/cullinan` | ✅ ۲۴۸/۲۴۸ |
| ۳ | `flutter test test/core` | ✅ ۷۹۷/۷۹۷ |
| ۴ | `flutter test --concurrency=2` | ✅ ۱۵۹۳/۱۵۹۳ |
| ۵ | `flutter analyze lib test` | ✅ `No issues found!` |

افزایش ۷تایی مجموعهٔ کامل (۱۵۸۶ → ۱۵۹۳) دقیقاً همان ۷ تست تازه است؛ یعنی هیچ تست موجودی حذف یا skip نشده است.

هفت تست تازه:

1. `a charged row stays paid with no bank and no verify button`
2. `the fixture still carries the disabled verify control`
3. `the fixture uses only synthetic invoice and tracking identifiers`
4. `the fixture keeps the real detail ids and a main-only row`
5. `every detail grid keeps exactly seven header and data cells`
6. `the parser reads the detail rows, not the main grid`
7. `logout posts ctl00$logout without the SSO fields`

## ۵. ماهیت آزمون: characterization، نه TDD قرمز‌اول

این فاز عمداً برخلاف فازهای ۱ و ۲ نوشته شده است. در فاز ۱ تست قرارداد RSA پیش از پیاده‌سازی fail می‌شد و در فاز ۲ مرزهای مبلغ ابتدا شکست می‌خوردند. اینجا رفتار فعلی **از قبل درست است** و تست تازه در اولین اجرا سبز شد (۷/۷)؛ بنابراین «شاهد قرمز» وجود ندارد و نباید هم وجود داشته باشد.

معنای این سبزبودن این است:

- تست‌ها قرارداد امروز را قفل می‌کنند، نه یک fix جدید را.
- اگر در آینده یکی از این تست‌ها fail شد، ابتدا باید بررسی شود آیا پارسر/auth عوض شده یا fixture/انتظار باید آگاهانه به‌روز شود؛ blind update ممنوع.
- هیچ تغییری در `lib/` برای سبزکردن تست‌ها لازم نبود، و هیچ تغییری هم داده نشد.

## ۶. محدودیت‌ها

- **fixtureها برش صفحه‌اند، نه کل صفحه.** فقط ساختارهایی در آن‌ها هست که پارسر/auth می‌خواند؛ رفتارهای وابسته به اسکریپت، CSS یا گردش کامل صفحه پوشش داده نمی‌شوند.
- **صفحهٔ خروج کامل نیست.** تست بدنهٔ POST و پاک‌شدن jar سمت کلاینت را تأیید می‌کند، نه invalidate‌شدن نشست در سرور.
- **تراکنش‌ها یک برش دست‌ساز است.** ساختار ۷ ستونی و دو نوع ردیف را پوشش می‌دهد، اما همهٔ ترکیب‌های index/row و همهٔ انواع تراکنش پورتال را نه.
- **سکاد فقط ردیف paid دارد.** ردیف‌های pending/failed و `Cancel16.png` در این fixture نیستند؛ رفتار آن‌ها جای دیگری پوشش داده شده است.
- **هیچ تماس زندهٔ تازه‌ای در فاز ۳ زده نشد.** شاهد زندهٔ `charged` و `btnPay` همان آزمون ۲B در گزارش فاز ۲ است؛ این فاز فقط fixture و تست آفلاین اضافه کرد.
- **اجرای کامل با `--concurrency=2` انجام شد.** اجرای پیش‌فرض در فاز ۲ به محدودیت حافظهٔ محیط (`Out of memory` در `flutter_tester`) خورده بود؛ در این فاز همان تنظیم امن تکرار شد و اجرای پیش‌فرض دوباره آزمایش نشد. این یک محدودیت محیط است، نه شکست تست.
- **فقط Windows.** آزمون روی Android/iOS/web اجرا نشد.
- **`flutter analyze lib test` فقط کد اپ و تست را می‌سنجد.** `scratch/` طبق `analysis_options.yaml` از analyze خارج است و در commit هم نیست.

## ۷. خارج از دامنه و گام بعدی

موارد زیر متعلق به فاز ۴ هستند و در این فاز انجام نشدند:

- به‌روزرسانی `CHANGELOG.md`، `version` و `version.json`.
- build و release.
- smoke test نصب تازه.

گام بعدی، اجرای فاز ۴ پس از تأیید این گزارش است. اگر پیش از انتشار fixture تازه‌ای از پورتال گرفته شد، باید با همان قاعدهٔ sanitization این پوشه به‌روز شود و سپس هر سه دستور آزمون دوباره اجرا شوند.

## ۸. شواهد

| شاهد | محتوا |
|---|---|
| [`test/fixtures/portal/epay_list_sakad.html`](../../test/fixtures/portal/epay_list_sakad.html) | ردیف پرداخت‌شدهٔ سکاد با فاکتور و رهگیری جایگزین‌شده |
| [`test/fixtures/portal/transactions_7col.html`](../../test/fixtures/portal/transactions_7col.html) | دو زیرگرید ۷ ستونی و ردیف main-only |
| [`test/fixtures/portal/reservation_logout.html`](../../test/fixtures/portal/reservation_logout.html) | لینک خروج، مودال و فیلدهای SSO |
| [`test/fixtures/portal/README.md`](../../test/fixtures/portal/README.md) | منشأ، جایگزینی‌ها و روش recapture |
| [`test/adapter/cullinan/phase3_regression_test.dart`](../../test/adapter/cullinan/phase3_regression_test.dart) | ۷ تست characterization |
| [`60_remediation-plan.md`](60_remediation-plan.md) بخش ۱۲ | سه مورد فاز ۳ تیک خورده؛ فاز ۴ دست‌نخورده |
| `scratch/portal_live/out/live_2026-11-30/50_epay_list.html` | capture اصلی ردیف سکاد و مودال خروج (خارج از commit) |
| `scratch/portal_live/out/now1129/11_transactions.html` | capture اصلی grid تراکنش و زیرگریدها (خارج از commit) |
