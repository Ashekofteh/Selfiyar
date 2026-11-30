# گزارش فاز ۲ — سقف شارژ ۱۵٬۰۰۰٬۰۰۰ ریال و درگاه سکاد

**تاریخ:** ۱۴۰۵/۰۹/۰۹ — 2026-11-30
**شاخه:** `fix/portal-8.11.2.0-login`
**وضعیت:** کد و آزمون فاز ۲ کامل و سبز است؛ شارژ زنده تا صفحهٔ تأیید و آزمون `btnPay`/`charged` (فاز ۲B) انجام نشده و باقی است.
**مبنا:** [`60_remediation-plan.md`](60_remediation-plan.md) بخش ۵ و [`40_non-critical.md`](40_non-critical.md) بخش‌های ۱ و ۲.

## ۰. خلاصهٔ اجرایی

| مورد | نتیجه |
|---|---|
| سقف شارژ | ✅ از ۵٬۰۰۰٬۰۰۰ به ۱۵٬۰۰۰٬۰۰۰ ریال رسید |
| کف شارژ | ✅ بدون تغییر: ۱۲۰٬۰۰۰ ریال |
| برچسب بازه | ✅ `TopUpAmount.rangeLabel` از همان constants ساخته می‌شود |
| پیام adapter | ✅ پیام رد مبلغ از `rangeLabel` می‌آید، نه عدد hardcode |
| کلیدواژه‌های درگاه | ✅ `سکاد`/`sakad`/`swf.jpg` پیش از `سداد`/`sadad` |
| تست‌های هدفمند | ✅ ۵۲/۵۲ در سه فایل |
| `flutter test test/core` | ✅ ۷۹۷/۷۹۷ |
| `flutter test` | ✅ ۱۵۸۶/۱۵۸۶ (با `--concurrency=2`؛ اجرای پیش‌فرض به OOM محیطی خورد) |
| `flutter analyze lib test` | ✅ `No issues found!` |
| رفتار پرداخت/پارسر | ✅ بدون تغییر؛ هیچ تغییری در `charged`، پارسر یا صفحهٔ درگاه داده نشد |

## ۱. تغییرها به تفکیک فایل

### ۱.۱. `lib/core/finance/top_up.dart`

| مورد | قبل | بعد |
|---|---|---|
| doc بالای فایل | بازهٔ ۱۲۰٬۰۰۰–۵٬۰۰۰٬۰۰۰ ریال | بازهٔ ۱۲۰٬۰۰۰–۱۵٬۰۰۰٬۰۰۰ ریال، تأییدشده در ۱۴۰۵/۰۹/۰۸ (2026-11-29) روی پورتال 8.11.2.0؛ سقف قدیمی 8.10.27.1 برابر ۵٬۰۰۰٬۰۰۰ بود |
| `maxTopUpRial` | `5000000` | `15000000` |
| `TopUpAmount.rangeLabel` | وجود نداشت | getter ثابت: `کمترین ۱۲٬۰۰۰ و بیشترین ۱٬۵۰۰٬۰۰۰ تومان` |
| `_stableGatewayKeywords` | `سداد`, `sadad` | `سکاد`, `sakad`, `swf.jpg`, `سداد`, `sadad` |
| doc کلیدواژه‌ها | سداد تنها درگاه اثبات‌شده | سکاد درگاه اثبات‌شدهٔ 8.11.2.0؛ سداد fallback صفحات قدیمی |

`rangeLabel` از همان `_toman`/`_groupDigits` استفاده می‌کند، پس ارقام فارسی و جداکنندهٔ `٬` با تغییر constants هم‌گام می‌مانند و عددی جدا از `minTopUpRial`/`maxTopUpRial` نگه‌داری نمی‌شود.

### ۱.۲. `lib/adapter/cullinan/cullinan_top_up.dart`

در بررسی نبود `btnPay` روی صفحهٔ تأیید، پیام قبلی با عدد hardcode ساخته می‌شد:

```dart
'این مبلغ پذیرفته نشد. کمترین ۱۲٬۰۰۰ و بیشترین ۵۰۰٬۰۰۰ تومان است.'
```

اکنون از دامنه ساخته می‌شود:

```dart
throw TopUpRejectedException(
  'این مبلغ پذیرفته نشد. ${TopUpAmount.rangeLabel} است.',
);
```

پیام حاصل: `این مبلغ پذیرفته نشد. کمترین ۱۲٬۰۰۰ و بیشترین ۱٬۵۰۰٬۰۰۰ تومان است.`

### ۱.۳. doc commentها

| فایل | تغییر |
|---|---|
| `lib/platform/top_up_service.dart` | بازهٔ doc از `120,000–5,000,000` به `120,000–15,000,000` |
| `lib/ui/features/top_up/top_up_sheet.dart` | بازهٔ doc از `120,000 and 5,000,000` به `120,000 and 15,000,000` |

رفتار این دو فایل تغییر نکرده است؛ فقط متن توضیحی با constants هم‌گام شده است.

### ۱.۴. تست‌ها

| فایل | تغییر |
|---|---|
| `test/core/finance/top_up_test.dart` | مرز جدید ۱۵٬۰۰۰٬۰۰۰/۱۵٬۰۰۰٬۰۰۱؛ پذیرش ۱۲۰٬۰۰۰ و رد ۱۱۹٬۹۰۰ (۱۱۹٬۹۹۹ حفظ شد)؛ assert پیام برای ۱۶٬۰۰۰٬۰۰۰؛ تست `rangeLabel`؛ دو تست سکاد |
| `test/platform/top_up_service_test.dart` | `6000000` → `16000000`؛ تست تازه برای شروع موفق ۱۵٬۰۰۰٬۰۰۰ و رد ۱۵٬۰۰۰٬۰۰۱ پیش از هر درخواست |
| `test/adapter/cullinan/top_up_write_path_test.dart` | پیام `TopUpRejectedException` باید هم `۱٬۵۰۰٬۰۰۰` و هم `۱۲٬۰۰۰` را داشته باشد؛ assert نبود POST پرداخت حفظ شد |

## ۲. آزمون‌ها

| آزمون | نتیجه |
|---|---|
| `flutter test test/core/finance/top_up_test.dart test/platform/top_up_service_test.dart test/adapter/cullinan/top_up_write_path_test.dart` | ✅ ۵۲/۵۲ |
| `flutter test test/core` | ✅ ۷۹۷/۷۹۷ |
| `flutter test --concurrency=2` | ✅ ۱۵۸۶/۱۵۸۶ |
| `flutter analyze lib test` | ✅ بدون یافته |

**یادداشت اجرای کامل:** اجرای `flutter test` با concurrency پیش‌فرض در حدود تست ۱۵۵۳ با خطای `Out of memory` در `flutter_tester` متوقف شد؛ هیچ assertionای شکست نخورد و چند تست به‌صورت «did not complete» گزارش شدند. همان مجموعه با `--concurrency=2` کامل و سبز شد. این یک محدودیت حافظهٔ محیط اجراست، نه شکست تست یا تغییر رفتار. هر دو خروجی در `scratch/phase2/` نگه داشته شده‌اند.

تست‌های تازه/به‌روزشدهٔ شاخص:

1. `the portal accepts 15,000,000 Rial and refuses more` — مرز بالای جدید.
2. `the portal accepts 120,000 Rial and refuses less` — ۱۱۹٬۹۰۰ و ۱۱۹٬۹۹۹ رد، ۱۲۰٬۰۰۰ پذیرفته.
3. `a refused amount says what is wrong, in Persian` — پیام ۱۶٬۰۰۰٬۰۰۰ شامل `۱٬۵۰۰٬۰۰۰`.
4. `the accepted range is one sentence for user-facing errors` — برابری دقیق `rangeLabel`.
5. `Sakad is chosen even when it is listed second` — عنوان «صندوق رفاه دانشجویان (سکاد)» بر درگاه اولِ ناشناخته ترجیح دارد.
6. `Sakad is recognised by logo even when its title is empty` — لوگوی `../Images/Logo/Swf.jpg`.
7. `the upper bound starts and the next Rial is refused` — سرویس ۱۵٬۰۰۰٬۰۰۰ را می‌فرستد و ۱۵٬۰۰۰٬۰۰۱ را پیش از درخواست رد می‌کند.
8. `a refused amount is reported, not posted on` — پیام adapter هر دو سر بازه را دارد و هیچ POST پرداختی نمی‌رود.

تست‌های سداد موجود (انتخاب با عنوان و لوگو) و تست «تک‌درگاه بدون تغییر برمی‌گردد» حفظ شده‌اند و سبزند.

## ۳. شواهد TDD

پیش از پیاده‌سازی، تست‌ها ابتدا نوشته و اجرا شدند. خروجی آن اجرا در `scratch/phase2/targeted_tests_before.log` است:

- `test/core/finance/top_up_test.dart` به دلیل نبود `TopUpAmount.rangeLabel` کامپایل نشد (`Member not found: 'rangeLabel'`).
- `the upper bound starts and the next Rial is refused` شکست خورد: `Expected: true / Actual: <false>` برای ۱۵٬۰۰۰٬۰۰۰، چون سقف هنوز ۵٬۰۰۰٬۰۰۰ بود.
- `a refused amount is reported, not posted on` شکست خورد: پیام واقعی «بیشترین ۵۰۰٬۰۰۰ تومان» بود و `۱٬۵۰۰٬۰۰۰` نداشت.

پس از اصلاح، همان سه فایل ۵۲/۵۲ سبز شدند. این ترتیب نشان می‌دهد تست‌ها قرارداد جدید را قفل می‌کنند، نه اینکه بعد از تغییر کد نوشته شده باشند.

## ۴. سازگاری و عدم تغییر رفتار

- **ترتیب درگاه:** سکاد اول جست‌وجو می‌شود، چون درگاه اثبات‌شدهٔ 8.11.2.0 است؛ سداد بعد از آن به‌عنوان fallback صفحات قدیمی می‌ماند و تطبیق همچنان غیرحساس به حروف و روی عنوان و نام فایل لوگو است.
- **تک‌درگاه:** مسیر `banks.length <= 1` دست‌نخورده است؛ صفحهٔ فعلی که فقط یک درگاه دارد همان را برمی‌گرداند.
- **بدون تغییر پارسر/`charged`:** هیچ تغییری در `CullinanParser`، معنای `charged`، وضعیت‌های پرداخت یا صفحهٔ درگاه (`top_up_gateway_screen.dart`) داده نشد.
- **بدون تغییر جریان پرداخت:** `beginTopUp` فقط متن خطای رد مبلغ را از constants می‌گیرد؛ برای مبلغ معتبر، بدنه و ترتیب درخواست‌ها همان است.
- **پیام‌ها:** فقط پیام رد مبلغ عوض شده است؛ پیام‌های موجود برای نبود redirect، نشانی نامعتبر و خطاهای شبکه دست‌نخورده‌اند.
- **بدون تماس زنده:** هیچ درخواستی به پورتال یا درگاه در این فاز زده نشد.

## ۵. محدودیت‌ها

- **شارژ زنده تا صفحهٔ تأیید اجرا نشد.** این آزمون به حساب/نشست آزمون و اجازهٔ صریح کاربر نیاز دارد و در محدودهٔ این بسته نبود. بنابراین موارد ۵ و ۷ معیار پذیرش §۵٫۴ برنامه باز می‌مانند.
- **فاز ۲B اجرا نشد.** نه `btnPay` زده شد و نه معنای `charged` با پرداخت واقعی سنجیده شد. هیچ تغییری در منطق وضعیت پرداخت بر اساس حدس داده نشد.
- **ترجیح سکاد پیشگیرانه است.** صفحهٔ فعلی 8.11.2.0 فقط یک درگاه دارد؛ ترتیب سکاد-سپس-سداد برای روزی است که پورتال دو درگاه برگرداند. در آن روز باید با شاهد زنده تأیید شود.
- **آزمون کامل روی Windows** اجرا شد، نه Android/iOS/web.
- **OOM محیطی:** اجرای کامل با concurrency پیش‌فرض به حافظه خورد؛ با `--concurrency=2` سبز شد. این را نباید به‌عنوان سبز بودن اجرای پیش‌فرض تلقی کرد.

## ۶. گام بعدی

1. با حساب آزمون و اجازهٔ صریح، شارژ `120,000` و `15,000,000` تا صفحهٔ تأیید برود و `15,000,001` رد شود؛ **دکمهٔ پرداخت زده نشود**.
2. پس از تأیید کاربر، فاز ۲B: آزمون `btnPay` با `followRedirects: false` و مستندسازی نتیجه، سپس در صورت نیاز آزمون `charged`.
3. انتشار minor B (`2.1.0+33`) پس از فاز ۲B و فاز ۳.

## ۷. شواهد

| شاهد | محتوا |
|---|---|
| `scratch/phase2/targeted_tests_before.log` | اجرای TDD پیش از اصلاح: ۳۲ pass و ۳ شکست مورد انتظار |
| `scratch/phase2/targeted_tests.log` | ۵۲/۵۲ تست هدفمند |
| `scratch/phase2/core_tests.log` | `flutter test test/core` — ۷۹۷ تست |
| `scratch/phase2/all_tests_oom_attempt.log` | اجرای کامل با concurrency پیش‌فرض و OOM محیطی |
| `scratch/phase2/all_tests.log` | `flutter test --concurrency=2` — ۱۵۸۶ تست |
| `scratch/phase2/analyze_app.log` | `flutter analyze lib test` — بدون یافته |

شواهد در `scratch/` و طبق `.gitignore` خارج از commit هستند.
