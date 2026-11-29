# گزارش فاز ۰ — آماده‌سازی و خط پایه

**تاریخ:** ۱۴۰۵/۰۹/۰۸ — 2026-11-29
**شاخه:** `fix/portal-8.11.2.0-login` (از `master` در `dd4ada7`)
**وضعیت:** کارهای فاز ۰ انجام شد؛ در زمان اجرای فاز ۰ هیچ commitای زده نشد و تغییرات برای بازبینی در working tree قرار گرفت.
**مبنا:** [`60_remediation-plan.md`](60_remediation-plan.md)، بخش ۳.

## ۱. خلاصهٔ اجرایی

| مورد | نتیجه |
|---|---|
| شاخهٔ کاری | ✅ `fix/portal-8.11.2.0-login` از `master` در `dd4ada7` |
| `flutter analyze` | ⚠️ پیش از spike بدون یافته؛ اکنون ۱۴ info فقط در `scratch/rsa_spike/` (gitignored) |
| `flutter test` | ✅ ۱۵۵۱ تست، ۰ شکست (۴۶ ثانیه) |
| `dart test test/core` | ⚠️ ۷۸۲ pass، ۱ خطای load — پایین توضیح داده شده |
| `flutter test test/core` | ✅ ۷۹۳ تست، ۰ شکست (۱۴ ثانیه) |
| نسخهٔ پورتال | ✅ `8.11.2.0`؛ `loginSecurtxt=True`؛ `publicKeytxt` موجود |
| چرخش کلید | ⚠️ کلید در هر رندر صفحهٔ ورود عوض می‌شود؛ باید از همان پاسخ خوانده شود |
| Spike رمزنگاری | ✅ ۷/۷ تست؛ PEM واقعی پارس شد؛ PKCS#1 v1.5 تأیید شد |
| Fixture کلید تست | ✅ ساخته شد و round-trip آن سبز است |
| تغییر production | ✅ هیچ تغییری در `lib/`، `pubspec.yaml` یا `pubspec.lock` نیست |

نکتهٔ ابزار: دستور `dart test test/core` در طرح، به‌دلیل یک فایل تست از پیش موجود و وابسته به UI در `test/core`، با خطای load تمام می‌شود؛ در طرح به `flutter test test/core` اصلاح شد. با `flutter test test/core` همان مجموعه کامل (۷۹۳ تست) سبز است. این یک ایراد ابزار اجرا/جای تست است، نه رگرسیون فاز ۰.

## ۲. خط پایهٔ تست‌ها

| دستور | نتیجهٔ دقیق | زمان | شاهد |
|---|---|---|---|
| `flutter analyze` | پیش از spike: `No issues found!`؛ اکنون ۱۴ info فقط در `scratch/rsa_spike/` | ۱۱۳٫۸s | `scratch/phase0/analyze.txt` (پیش از spike)؛ `scratch/phase0/analyze_after_spike.txt` (فعلی) |
| `dart test test/core` | `+782 -1` — ۷۸۲ pass، ۱ فایل load نشد | ۲۲s | `scratch/phase0/dart_test_core.txt` |
| `flutter test test/core` | `+793` — همه pass | ۱۴s | `scratch/phase0/flutter_test_core.txt` |
| `flutter test` | `+1551` — همه pass | ۴۶s | `scratch/phase0/flutter_test.txt` |

> این ۱۴ مورد از نوع `avoid_print` / `avoid_relative_lib_imports` هستند و همه در `scratch/rsa_spike/` (gitignored) قرار دارند؛ هیچ یافته‌ای در `lib/` یا کد اپ نیست. `analysis_options.yaml` تغییری نکرد.

### ۲.۱. علت خطای `dart test test/core`

فایل `test/core/hunt/hunt_optimization_test.dart` با `dart test` load نمی‌شود:

```text
Failed to load "test/core\hunt\hunt_optimization_test.dart":
/D:/flutter/packages/flutter/lib/src/foundation/binding.dart:227:3: Error:
Type 'ui.SingletonFlutterWindow' not found.
```

علت: این فایل `package:bahonar_nut/ui/state/hunt_state.dart` را import می‌کند و آن فایل به Flutter وابسته است. `dart test` موتور `dart:ui` را ندارد؛ `flutter test` دارد. خود فایل ۱۱ تست دارد و ۷۸۲ + ۱۱ = ۷۹۳، یعنی با `flutter test test/core` همهٔ تست‌های core اجرا و سبز می‌شوند.

این وضعیت از پیش موجود است: فایل تست آخرین بار در `a934f1f` (۱۴۰۵/۰۹/۰۲ — 2026-11-23) تغییر کرده و فاز ۰ هیچ فایل موجودی در `test/` یا `lib/` را عوض نکرده است؛ فقط fixtureهای تازه زیر `test/fixtures/` اضافه شده‌اند.

**تصمیم اعمال‌شده در طرح:** دستور baseline از `dart test test/core` به `flutter test test/core` تغییر کرد؛ انتقال تست UI-وابسته از `test/core` به `test/ui`/`test/platform` به فاز بعد موکول شد. معیار «baseline سبز» با `flutter test` و `flutter test test/core` برآورده است، نه با `dart test test/core` به‌تنهایی.

## ۳. تأیید زندهٔ پورتال و چرخش کلید

### ۳.۱. تأیید نسخه

`GET https://nut.uk.ac.ir/` بدون ورود:

- `HTTP 200`
- `Version : 8.11.2.0`
- `loginSecurtxt = True` (textarea)
- `publicKeytxt` موجود، غیرخالی، با هدر `-----BEGIN PUBLIC KEY-----`

شاهد: `scratch/phase0/00_login_live.html` و `scratch/phase0/00_login_live.headers.txt`.

### ۳.۲. کلید در هر رندر عوض می‌شود

پنج GET جداگانه، پنج کلید متفاوت برگرداندند. همهٔ کلیدها SPKI، ۲۰۴۸ بیتی، با توان `65537` و DER ۲۹۴ بایتی هستند:

| # | منبع | SHA-256 DER |
|---|---|---|
| ۱ | کپچر `final1129` | `40f39856540d00afbd7107fe238e1cdfabb5acfd3ea19aa4dfed2c41dd0145f9` |
| ۲ | GET زندهٔ اول | `25d9e76ef06d943db9a832d982b9851c5c35b98d62147f314142d128da61094e` |
| ۳ | GET زندهٔ دوم | `08635bcd554939e9dd37916a705705c623c89e573aaf57aebdcaa6614794b7ec` |
| ۴ | همان session، GET اول | `ca98853e33371ab7246b164c8727c76d7aee24a5c54fb4ecea57d7bc5d71fcf0` |
| ۵ | همان session، GET دوم | `a498b8e971088e85d9c80cbaff87ec4175f75a2937ea2faa827210ad6a67f74b` |

در جفت ۴ و ۵، `ASP.NET_SessionId` و کوکی `keyId` بین دو GET ثابت ماندند (مقادیرشان برای پرهیز از افشای دادهٔ نشست حذف شده است):

```text
ASP.NET_SessionId=<redacted>
keyId=<redacted>
```

با این حال کلید عوض شد. یعنی چرخش کلید به **هر رندر صفحهٔ ورود** گره خورده است، نه فقط به ایجاد session تازه.

### ۳.۳. endpoint کپچا کلید را نمی‌چرخاند

دو GET متوالی به `/UserControls/Captcha.ashx` در همان session:

- هر دو `HTTP 200`، `image/GIF`
- هیچ `Set-Cookie`ای نداشتند
- مقدار `keyId` تغییر نکرد

این با ترتیب موردنظر طرح سازگار است: کلید از پاسخ `GET /` خوانده شود، سپس تصویر کپچا گرفته شود. با این حال، **هیچ GET اضافه‌ای به خود صفحهٔ ورود** بین خواندن کلید و POST نباید زده شود.

### ۳.۴. پیامدها برای فاز ۱

1. `loginSecurtxt` و `publicKeytxt` باید از همان پاسخ `GET /` خوانده شوند که `__VIEWSTATE` و کپچا از آن آمده‌اند؛ همان کاری که ساختار `_PendingLogin` در طرح پیش‌بینی کرده است.
2. کلید نباید بین تلاش‌ها cache شود و نباید hardcode شود. کپچر `final1129` از نظر ساختاری معتبر است، اما کلیدش کهنه است؛ spike از کپچر زندهٔ `scratch/phase0/00_login_live.html` استفاده کرد.
3. تست فاز ۱ باید ثابت کند که:
   - دو صفحهٔ ورود متفاوت دو کلید متفاوت می‌دهند؛
   - بدنهٔ POST با کلید همان صفحه‌ای رمز می‌شود که viewstate از آن آمده؛
   - `beginLogin` بیش از یک GET به صفحهٔ ورود نمی‌زند.
4. اینکه سرور کلید قدیمی را پس از رندر بعدی می‌پذیرد یا نه، بدون ورود واقعی قابل اثبات نیست. فرض امن، «فقط کلید آخرین رندر» است.

## ۴. Spike رمزنگاری RSA

**مکان:** `scratch/rsa_spike/` — یک package مستقل و gitignored؛ هیچ ارتباطی با کد اپ ندارد.

**وابستگی‌ها:** `pointycastle 4.0.0`، `asn1lib 1.6.9`، `test 1.33.0` روی Dart 3.13.5.

**فایل‌ها:**

- `scratch/rsa_spike/lib/portal_rsa.dart` — پارس SPKI/PKCS#1، رمزنگاری PKCS#1 v1.5، استخراج textarea
- `scratch/rsa_spike/test/rsa_spike_test.dart` — ۷ تست
- `scratch/rsa_spike/bin/spike.dart` — اجرای شاهد و چاپ metadata عمومی

**نتیجه: ۷/۷ تست سبز** (`scratch/phase0/rsa_spike_test.txt`).

خروجی اجرای شاهد (`scratch/phase0/rsa_spike_run.txt`):

```text
live_pem_header=-----BEGIN PUBLIC KEY-----
live_der_bytes=294
live_modulus_bits=2048
live_exponent=65537
live_cipher_bytes=256
live_cipher_differs_from_plaintext=true
fixture_modulus_bits=2048
fixture_cipher_bytes=256
fixture_round_trip=true
fixture_padding_type=2
fixture_padding_separator=235
fixture_padding_message=phase0-sample-value
```

یعنی:

- PEM واقعی پورتال با `asn1lib` پارس می‌شود و کلید ۲۰۴۸ بیتی با توان `65537` می‌دهد.
- رمزنگاری یک بلوک ۲۵۶ بایتی تولید می‌کند، نه plaintext.
- با کلید خصوصی fixture، decrypt به مقدار اصلی می‌رسد.
- بلوک خام، padding نوع ۲ (PKCS#1 v1.5) با جداکنندهٔ صفر در بایت ۲۳۵ و حداقل ۸ بایت غیرصفر دارد.

### ۴.۱. تصمیم کتابخانه

**`pointycastle` + `asn1lib`** انتخاب می‌شود.

- رمزنگاری با `PKCS1Encoding(RSAEngine())` انجام می‌شود؛ نه `RSAEngine` خام و نه OAEP.
- `basic_utils` لازم نیست؛ `CryptoUtils.rsaEncrypt` آن بدون padding رمز می‌کند و برای این قرارداد مناسب نیست.
- پارس SPKI با `ASN1Parser` و `ASN1BitString.contentBytes()` در حدود ۲۰ خط انجام شد و با کلید واقعی سبز است.
- کد spike یک prototype است؛ فاز ۱ همان منطق را به `lib/adapter/cullinan/portal_rsa.dart` منتقل می‌کند و تست واحد می‌دهد. `textareaValue` هم از spike به `lib/transport/html_parsing.dart` می‌رود.

## ۵. Fixture کلید تست

| فایل | فرمت | اندازه | توضیح |
|---|---|---|---|
| `test/fixtures/portal_rsa_test_private.pem` | PKCS#1 (`BEGIN RSA PRIVATE KEY`) | ۲۰۴۸ بیت، ۱۶۷۵ بایت | فقط برای decrypt در تست |
| `test/fixtures/portal_rsa_test_public.pem` | SPKI (`BEGIN PUBLIC KEY`) | ۲۰۴۸ بیت، ۴۵۱ بایت | جفت عمومی همان کلید |

- SHA-256 DER کلید عمومی fixture: `7dd5e6aa75d29aba09cdfa8e10a5295a1b90af320aa31ed3d3213ec5c4dd11ac`
- کلید خصوصی با `openssl genrsa -traditional` ساخته شده تا PKCS#1 بماند.
- `openssl rsa -check` نتیجهٔ `RSA key ok` داد.
- عمومی و خصوصی یک جفت‌اند و round-trip آن در spike سبز است.
- `test/fixtures/README.md` صریح می‌گوید: «کلید تست است؛ هیچ ارتباطی با پورتال ندارد.»
- کلید خصوصی واقعی پورتال وجود ندارد؛ پورتال فقط کلید عمومی منتشر می‌کند.

## ۶. وضعیت فایل‌ها و تغییرات

- شاخه: `fix/portal-8.11.2.0-login` در `dd4ada7`؛ همان commit `master`. `master` محلی ۶ commit از `origin/master` جلوتر است و عقب‌تر نیست.
- **در زمان اجرای فاز ۰ هیچ commitای زده نشد.**
- **هیچ تغییری در `lib/`، `pubspec.yaml` یا `pubspec.lock` نیست.**
- در زمان اجرای فاز ۰، تغییر از پیش موجود `docs/portal-reference.md` و فایل‌های از پیش موجود پوشهٔ untracked `docs/portal-changes-2026-11-29/` دست‌نخورده ماندند؛ فقط گزارش تازه به آن پوشه اضافه شد. اصلاح‌های پس از بازبینی فقط مستندات را تغییر دادند.
- فایل‌های تازهٔ untracked در زمان اجرای فاز ۰:
  - `test/fixtures/portal_rsa_test_private.pem`
  - `test/fixtures/portal_rsa_test_public.pem`
  - `test/fixtures/README.md`
  - `docs/portal-changes-2026-11-29/61_phase0_report.md` (همین فایل)
- شواهد در `scratch/phase0/` و `scratch/rsa_spike/` هستند و طبق `.gitignore` commit نمی‌شوند.

## ۷. معیار خروج فاز ۰

| معیار | وضعیت |
|---|---|
| شاخه ساخته شد | ✅ `fix/portal-8.11.2.0-login` از `master` |
| baseline ثبت شد | ✅ با توضیح بند ۲؛ `flutter test` و `flutter test test/core` سبزند |
| نسخهٔ پورتال تأیید شد | ✅ `8.11.2.0`، `loginSecurtxt=True`، `publicKeytxt` موجود |
| PEM واقعی با کتابخانهٔ انتخابی پارس شد | ✅ `pointycastle` + `asn1lib`، ۷/۷ تست |
| fixture تست ساخته شد و decrypt شد | ✅ ۲۰۴۸ بیتی، round-trip سبز |
| تصمیم مکتوب کتابخانه | ✅ `pointycastle` + `asn1lib` |

**نکتهٔ واحد:** «baseline سبز» برای `flutter test` کامل برقرار است؛ برای دستور `dart test test/core` که در طرح نوشته شده بود، به دلیل یک تست وابسته به Flutter، نه. این مورد در طرح به `flutter test test/core` اصلاح شد و کد در فاز ۰ تغییر نکرد.

## ۸. گام بعدی — فاز ۱

1. افزودن `pointycastle` و `asn1lib` به `pubspec.yaml` و commit کردن `pubspec.lock`.
2. افزودن `textareaValue` و تست‌های id/name/چندخطی/غایب/`<input>`.
3. انتقال `PortalRsaKey` از spike به `lib/adapter/cullinan/portal_rsa.dart` با تست واحد.
4. اتصال `beginLogin`/`completeLogin` طبق بخش ۴٫۲ طرح، با همان ترتیب «GET صفحهٔ ورود → خواندن کلید و viewstate → گرفتن کپچا».
5. تست‌های قرارداد RSA + سازگاری `loginSecurtxt=False` + کلید خالی/نامعتبر + رد پورتال + کپچا.
6. تست‌های تازهٔ چرخش کلید:
   - دو صفحهٔ متفاوت → دو کلید متفاوت؛
   - رمزنگاری با کلید همان صفحه؛
   - فقط یک GET به صفحهٔ ورود در هر تلاش.
7. ورود واقعی با حساب آزمون روی `8.11.2.0` — این قدم به تأیید و گذرواژهٔ حساب نیاز دارد و در فاز ۰ انجام نشد.

## ۹. شواهد

| شاهد | محتوا |
|---|---|
| `scratch/phase0/analyze.txt` | خروجی `flutter analyze` |
| `scratch/phase0/dart_test_core.txt` | خروجی `dart test test/core` و خطای load |
| `scratch/phase0/flutter_test.txt` | خروجی `flutter test` (۱۵۵۱ تست) |
| `scratch/phase0/flutter_test_core.txt` | خروجی `flutter test test/core` (۷۹۳ تست) |
| `scratch/phase0/00_login_live.html` | صفحهٔ ورود زندهٔ اول |
| `scratch/phase0/00_login_live_2.html` | صفحهٔ ورود زندهٔ دوم |
| `scratch/phase0/00_login_same_session_1.html` | GET اول در یک session |
| `scratch/phase0/00_login_same_session_2.html` | GET دوم در همان session |
| `scratch/phase0/portal_key_evidence.txt` | هش کلیدها و مقایسهٔ کپچر/زنده |
| `scratch/phase0/rsa_spike_test.txt` | ۷/۷ تست spike |
| `scratch/phase0/rsa_spike_run.txt` | خروجی شاهد spike |
| `scratch/rsa_spike/` | package مستقل spike (gitignored) |

## ۱۰. تصمیم‌های باز

| # | تصمیم | پیشنهاد | نیاز به تأیید |
|---|---|---|---|
| ۱ | دستور baseline در طرح | انجام شد: `flutter test test/core` جای `dart test test/core`؛ انتقال تست UI-وابسته به فاز بعد | تیم |
| ۲ | دامنهٔ commit | commit 1: مستندات audit + `docs/portal-reference.md`؛ commit 2: گزارش فاز ۰ + `test/fixtures/`؛ `_briefing.md` خارج از commit و در `scratch/`؛ هر دو commit با هم push شوند (commit 1 تا پیش از commit 2 سه لینک رو به جلو به همین گزارش دارد) | کاربر |
| ۳ | کپی شواهد در repo | شواهد فعلاً در `scratch/` (ignored)؛ فقط خلاصه و هش‌ها در گزارش آمده‌اند | تیم |
| ۴ | پذیرش کلید قدیمی توسط سرور | بدون ورود واقعی قابل اثبات نیست؛ فرض امن «فقط کلید آخرین رندر» | فاز ۱ |
