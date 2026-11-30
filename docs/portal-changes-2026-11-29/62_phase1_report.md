# گزارش فاز ۱ — ورود RSA

**تاریخ:** ۱۴۰۵/۰۹/۰۹ — 2026-11-30
**شاخه:** `fix/portal-8.11.2.0-login`
**وضعیت:** پیاده‌سازی و پذیرش زندهٔ فاز ۱ کامل شد؛ ورود واقعی، خطای گذرواژهٔ اشتباه، بازیابی نشست پس از restart و کپچای خودکار/دستی روی `8.11.2.0` تأیید شدند.
**مبنا:** [`60_remediation-plan.md`](60_remediation-plan.md)، بخش ۴؛ و [`61_phase0_report.md`](61_phase0_report.md).

## ۱. خلاصهٔ اجرایی

| مورد | نتیجه |
|---|---|
| وابستگی‌ها | ✅ `pointycastle 4.0.0` و `asn1lib 1.6.9`؛ `pubspec.lock` commit شد |
| استخراج textarea | ✅ `textareaValue` کنار `hiddenFieldValue`؛ ۷ تست |
| پارس و رمزنگاری کلید | ✅ `lib/adapter/cullinan/portal_rsa.dart`؛ SPKI و PKCS#1، PKCS#1 v1.5، ۸ تست |
| اتصال به ورود | ✅ `beginLogin` کلید و فلگ را از همان پاسخ `GET /` می‌خواند؛ `completeLogin` امن/قدیمی را جدا می‌کند |
| تست قرارداد ورود | ✅ ۸ تست، شامل ۶ مورد طرح و ۲ تست چرخش کلید |
| `flutter test` | ✅ ۱۵۷۴ تست، ۰ شکست (۷۹ ثانیه) |
| `flutter test test/core` | ✅ ۷۹۳ تست، ۰ شکست (۱۵ ثانیه) |
| `flutter analyze lib test` | ✅ `No issues found!` |
| `flutter analyze` کامل | ✅ پس از exclude کردن `scratch/**` در `analysis_options.yaml`؛ `No issues found!` |
| ورود واقعی | ✅ انجام شد (۲۰۲۶-۱۱-۳۰)؛ `Reservation.aspx`، گذرواژهٔ اشتباه، restart و کپچای دستی تأیید شدند |

## ۲. فایل‌های تغییرکرده

| فایل | نوع | تغییر |
|---|---|---|
| `pubspec.yaml` | تغییر | افزودن `pointycastle: ^4.0.0` و `asn1lib: ^1.6.9` |
| `pubspec.lock` | تغییر | قفل نسخه‌های resolved |
| `lib/transport/html_parsing.dart` | تغییر | افزودن `textareaValue` |
| `lib/adapter/cullinan/portal_rsa.dart` | **تازه** | پارس PEM و رمزنگاری PKCS#1 v1.5 |
| `lib/adapter/cullinan/cullinan_auth.dart` | تغییر | خواندن فلگ/کلید در `beginLogin`، رمزنگاری در `completeLogin`، خطای صریح برای نبود نشست |
| `test/transport/html_parsing_test.dart` | **تازه** | ۷ تست `textareaValue` |
| `test/adapter/cullinan/portal_rsa_test.dart` | **تازه** | ۸ تست پارس/PEM/padding |
| `test/adapter/cullinan/cullinan_auth_rsa_test.dart` | **تازه** | ۸ تست قرارداد ورود و چرخش کلید |
| `test/helpers/portal_rsa_fixture.dart` | **تازه** | خواندن fixture، پارس کلید خصوصی تستی، decrypt |
| `test/fixtures/portal_rsa_test_private_2.pem` | **تازه** | جفت کلید دوم، فقط برای تست چرخش |
| `test/fixtures/portal_rsa_test_public_2.pem` | **تازه** | جفت عمومی دوم، فقط برای تست چرخش |
| `test/fixtures/README.md` | تغییر | مستندسازی جفت کلید دوم و دستور بازتولید |
| `docs/portal-changes-2026-11-29/62_phase1_report.md` | **تازه** | همین گزارش |

هیچ فایل نامرتبطی تغییر نکرد و `scratch/` (شواهد) commit نشد.

## ۳. پیاده‌سازی

### ۳.۱. `textareaValue`

تابع دقیقاً مطابق طرح در `lib/transport/html_parsing.dart` اضافه شد:

- اول با `id` و سپس با `name` می‌گردد؛ اگر هر دو باشند، `id` اولویت دارد.
- محتوای چندخطی PEM را با `dotAll` می‌خواند و `trim` می‌کند.
- اگر کنترل نبود، رشتهٔ خالی برمی‌گرداند.
- `<input>` با همان نام را نمی‌خواند، تا با `hiddenFieldValue` اشتباه نشود.

### ۳.۲. `PortalRsaKey`

فایل `lib/adapter/cullinan/portal_rsa.dart`:

- PEM را در دو شکل می‌پذیرد: SPKI (`BEGIN PUBLIC KEY`) و PKCS#1 (`BEGIN RSA PUBLIC KEY`).
- برای SPKI، `BIT STRING` را باز می‌کند و `SEQUENCE` داخلی را می‌خواند؛ برای PKCS#1، خود `SEQUENCE` را.
- modulus و exponent را بررسی می‌کند و مقادیر صفر یا منفی را رد می‌کند.
- رمزنگاری با `PKCS1Encoding(RSAEngine())` انجام می‌شود؛ یعنی PKCS#1 v1.5، نه raw RSA و نه OAEP.
- خروجی base64 استاندارد است؛ form-encode شدن `+`، `/` و `=` را transport انجام می‌دهد.
- هر خطای پارس (base64 خراب، DER ناقص، نوع اشتباه، `RangeError` و مانند آن) به `FormatException` تبدیل می‌شود تا caller یک پیام روشن بدهد.
- هیچ importی از `dart:io` ندارد؛ فقط `dart:convert` و `dart:typed_data`.

### ۳.۳. `beginLogin`

ترتیب کار عیناً مطابق طرح است:

1. `GET /` (صفحهٔ ورود) در همان session.
2. خواندن `loginSecurtxt` از همان پاسخ.
3. اگر مقدار `true` بود، خواندن `publicKeytxt` از همان پاسخ و پارس فوری کلید.
4. فقط پس از موفقیت مراحل بالا، گرفتن تصویر کپچا.

خطاها پیش از کپچا و پیش از هر POST رخ می‌دهند:

| حالت | پیام |
|---|---|
| `loginSecurtxt=True` و کلید خالی | `کلید امنیتی ورود از سامانه دریافت نشد. دوباره تلاش کنید.` |
| `loginSecurtxt=True` و کلید نامعتبر | `کلید امنیتی ورود از سامانه معتبر نبود. دوباره تلاش کنید.` |

هر دو از نوع `PortalUnreachableException` هستند، نه `LoginRejectedException`؛ بنابراین `SessionManager` کاربر را به اشتباه به مسیر «گذرواژه رد شد» نمی‌فرستد.

### ۳.۴. `completeLogin`

- اگر `_PendingLogin` نباشد، دیگر بدنهٔ خالی/plaintext فرستاده نمی‌شود؛ `PortalUnreachableException` با پیام `نشست ورود پیدا نشد. دوباره تلاش کنید.` پرتاب می‌شود.
- اگر صفحه امن باشد، `txtUsername` و `txtPassword` با کلید همان صفحه رمز می‌شوند.
- اگر `loginSecurtxt=False` باشد، رفتار قدیمی plaintext حفظ می‌شود.
- `btnLogin` بدون تغییر و دقیقاً `'ورود سمت سرور '` (با فاصلهٔ انتهایی) است.
- `txtCaptcha` بدون تغییر و با همان مقدار ورودی کاربر فرستاده می‌شود.
- `txtUsernamePlain` و `txtPasswordPlain` اصلاً در بدنه نیستند.
- `__VIEWSTATE` و `__VIEWSTATEGENERATOR` از همان صفحه‌ای می‌آیند که کلید از آن خوانده شده است.

## ۴. تست‌ها

| دستور | نتیجهٔ دقیق | زمان | شاهد |
|---|---|---|---|
| `flutter test test/transport/html_parsing_test.dart` | `+7` — ۷ pass، ۰ fail | < ۱s | `scratch/phase1_debug/html_parsing_test.log` |
| `flutter test test/adapter/cullinan/portal_rsa_test.dart` | `+8` — ۸ pass، ۰ fail | < ۱s | `scratch/phase1_debug/portal_rsa_test.log` |
| `flutter test test/adapter/cullinan/cullinan_auth_rsa_test.dart` | `+8` — ۸ pass، ۰ fail | < ۱s | `scratch/phase1_debug/auth_rsa_test.log` |
| `flutter test test/core` | `+793` — همه pass | ۱۵s | `scratch/phase1_debug/core_tests.log` |
| `flutter test` | `+1574` — همه pass | ۷۹s | `scratch/phase1_debug/all_tests.log` |
| `flutter analyze lib test` | `No issues found!` | ۱۱۳٫۴s | `scratch/phase1_debug/analyze_app.log` |
| `flutter analyze` | `No issues found!` (پس از exclude `scratch/**`) | ۶٫۱s | `scratch/phase1_debug/analyze_all_clean.log` |

جمع تست‌های تازه ۲۳ است: ۷ + ۸ + ۸. baseline فاز ۰ برابر ۱۵۵۱ بود و ۱۵۵۱ + ۲۳ = ۱۵۷۴.

اجرای مستقل نهایی روی درخت نهایی هم ۱۵۷۴ تست را با exit 0 گذراند: `scratch/phase1_debug/all_tests_final2.log`. اجرای مستقل `flutter test test/core` هم ۷۹۳ تست را با exit 0 گذراند: `scratch/phase1_debug/core_tests_final.log`.

### ۴.۱. پوشش شش مورد طرح

| # | مورد | تست |
|---|---|---|
| ۱ | ورود RSA موفق؛ decrypt هر دو مقدار؛ عدم برابری با plaintext؛ `btnLogin` دقیق | «a secure login encrypts both credentials and keeps the captcha» |
| ۲ | سازگاری `loginSecurtxt=False` با plaintext | «loginSecurtxt=False keeps the legacy plaintext body» |
| ۳ | کلید خالی → خطای روشن، بدون کپچا و POST | «a secure page with an empty key fails before the captcha or POST» |
| ۴ | کلید نامعتبر → خطای روشن، بدون fallback | «a secure page with an invalid key fails clearly and never falls back» |
| ۵ | رد پورتال → `LoginRejectedException` با همان پیام | «a portal rejection is surfaced as LoginRejectedException» |
| ۶ | کپچا دست‌نخورده در بدنه | «the captcha answer travels unchanged beside the encrypted fields» |

### ۴.۲. تست‌های چرخش کلید

دو تست اضافه شد، مطابق یافته‌های بخش ۳ گزارش فاز ۰:

1. **«each login page encrypts with the key and viewstate of that page»** — دو صفحهٔ ورود با دو کلید و دو viewstate متفاوت؛ هر POST با کلید خصوصی همان صفحه decrypt می‌شود و viewstate همان صفحه را دارد.
2. **«one login attempt makes one login GET and one captcha fetch»** — ترتیب دقیق درخواست‌ها `GET /` → `GET /UserControls/Captcha.ashx` → `POST /` و تعداد هر کدام یک است.

این تست‌ها ثابت می‌کنند کلید بین تلاش‌ها cache نمی‌شود و `beginLogin` GET اضافه به صفحهٔ ورود نمی‌زند.

### ۴.۳. پذیرش زنده روی `8.11.2.0` — ۲۰۲۶-۱۱-۳۰

پس از تأمین حساب آزمون، همان مسیر واقعی اپ (`SessionManager` → `CullinanClient` → `CullinanAuth`) روی سرور اجرا شد. هارنس موقت در `scratch/phase1_live/live_login.dart` است و هیچ username، password، ciphertext یا cookie را چاپ نمی‌کند.

| مورد | نتیجه |
|---|---|
| ورود خودکار | ✅ `SessionManager.ensureSession` → `SessionReady(wasReused=false)`؛ ۳ کوکی |
| بدنهٔ POST | ✅ `txtUsername`/`txtPassword` هر دو base64 ۲۵۶ بایتی؛ هیچ‌کدام برابر plaintext نبود |
| `Reservation.aspx` | ✅ `client.refresh` موفق |
| restart | ✅ `PlatformSessionStore` JSON round-trip با manager و transport تازه؛ `wasReused=true` و refresh موفق |
| گذرواژهٔ اشتباه | ✅ `badCredentials` با پیام خود پورتال «نام کاربری یا کلمه عبور اشتباه است»؛ نه crash و نه «کلید نامعتبر» |
| کپچای خودکار | ✅ solver تصویر واقعی را حل کرد و ورود کامل شد |
| کپچای دستی | ✅ `SessionNeedsCaptcha` → `loginWithCaptcha` با چهار رقم خوانده‌شده توسط کاربر → ورود موفق و `Reservation.aspx` |
| افشا | ✅ هیچ username/password/ciphertext/cookie چاپ یا ذخیره نشد |

شاهد: `scratch/phase1_live/live_acceptance.log`. این پوشه gitignored است و commit نمی‌شود.

### ۴.۴. تست واحد پارس/PEM

`portal_rsa_test.dart` علاوه بر SPKI واقعی‌شکل، این موارد را پوشش می‌دهد:

- پارس PKCS#1 عمومی (ساخته‌شده از همان جفت کلید تستی)؛
- round-trip رمزنگاری/decrypt با کلید خصوصی fixture؛
- بررسی نوع بلوک padding برابر ۲ و حداقل ۸ بایت غیرصفر؛
- `FormatException` برای PEM خالی، base64 خراب، base64 معتبر غیرکلید و modulus صفر.

## ۵. معیار پذیرش فاز ۱

| # | معیار طرح | وضعیت |
|---|---|---|
| ۱ | ورود واقعی با حساب آزمون روی `8.11.2.0` و رسیدن به `Reservation.aspx` | ✅ زنده، ۲۰۲۶-۱۱-۳۰؛ `Reservation.aspx` |
| ۲ | نبود نام کاربری/گذرواژهٔ plaintext در POST | ✅ تست خودکار (decrypt) + زنده (۲۵۶ بایت و بدون plaintext) |
| ۳ | گذرواژهٔ اشتباه → خطای پورتال، نه crash و نه «کلید نامعتبر» | ✅ تست + زنده؛ پیام خود پورتال و `badCredentials` |
| ۴ | ورود خودکار/بازیابی نشست پس از restart | ✅ زنده؛ session از store پس از transport تازه بازیابی و refresh شد |
| ۵ | کپچا با solver و ورود دستی | ✅ زنده؛ solver و `loginWithCaptcha` هر دو ورود موفق دادند |
| ۶ | `loginSecurtxt=False` همچنان plaintext | ✅ تست |
| ۷ | سبزی `flutter test`، `flutter test test/core` و analyze کد اپ | ✅ ۱۵۷۴ و ۷۹۳ تست؛ `flutter analyze lib test` و `flutter analyze` کامل بدون یافته (پس از exclude `scratch/**`) |
| ۸ | نبود کلید خصوصی/گذرواژه/ciphertext در log | ✅ هارنس زنده فقط وضعیت چاپ می‌کند؛ تست‌ها چیزی چاپ نمی‌کنند |

## ۶. انحراف‌ها از طرح

1. **تست واحد اضافه:** `test/adapter/cullinan/portal_rsa_test.dart` در طرح نام برده نشده بود، اما برای اثبات مستقل پارس SPKI/PKCS#1 و نوع padding اضافه شد (۸ تست).
2. **جفت کلید دوم:** برای تست چرخش کلید، `portal_rsa_test_private_2.pem` و `portal_rsa_test_public_2.pem` اضافه شدند. هر دو تستی‌اند و هیچ ارتباطی با پورتال ندارند.
3. **API کوچک اضافه:** `PortalRsaKey` علاوه بر `encrypt`، getterهای `modulus`، `exponent` و `modulusBytes` دارد تا تست بتواند پارس را بدون decrypt بررسی کند.
4. **بسته‌بندی خطا:** `fromPem` هر خطای غیر از `FormatException` را هم به `FormatException` تبدیل می‌کند؛ طرح فقط پارس خام را نشان داده بود.
5. **تست id/name:** یک تست اضافه برای اولویت `id` وقتی دو textarea هم‌نام وجود دارد.
6. **نکتهٔ PointyCastle:** `RSAPrivateKey.publicExponent` در PointyCastle یک معکوس modulo phi است و می‌تواند نمایشی متفاوت از `65537` بدهد. تست‌ها به‌جای آن، `65537` را صریح assert می‌کنند؛ این فقط یک جزئیات helper تستی است و در کد اپ اثری ندارد.
7. **Exclude تحلیل:** `scratch/**` به `analysis_options.yaml` اضافه شد تا `flutter analyze` کامل سبز شود و شواهد فاز ۰ حفظ شوند. کد اپ همچنان جداگانه با `flutter analyze lib test` بررسی می‌شود.

## ۷. ریسک‌ها و محدودیت‌ها

| ریسک | وضعیت/کاهش |
|---|---|
| پذیرش بدنهٔ رمزشده توسط سرور واقعی | ✅ ۲۰۲۶-۱۱-۳۰ با ورود واقعی اثبات شد؛ ciphertext ۲۵۶ بایتی پذیرفته شد |
| چرخش کلید بین GET و POST | کلید از همان پاسخ خوانده می‌شود و GET اضافه زده نمی‌شود؛ تست چرخش این را ثابت می‌کند |
| گذرواژهٔ بلندتر از ظرفیت RSA | PKCS#1 v1.5 حداکثر ۲۴۵ بایت برای کلید ۲۰۴۸ بیتی می‌پذیرد؛ در عمل رخ نمی‌دهد، اما خطای دوستانهٔ اختصاصی ندارد |
| تغییر شکل صفحهٔ پورتال | کلید خالی/نامعتبر به پیام روشن فارسی تبدیل می‌شود، نه crash |
| باقی‌ماندن ۱۴ info در `scratch/rsa_spike/` | ✅ حل شد؛ `scratch/**` از تحلیل exclude شد و `flutter analyze` کامل سبز است |
| تأیید restart و solver | ✅ ۲۰۲۶-۱۱-۳۰ زنده تأیید شد؛ restart، solver و ورود دستی |

## ۸. گام بعدی

1. فاز ۲ (سقف شارژ ۱۵M و درگاه سکاد) طبق بخش ۵ طرح.
2. فاز ۱٫۵ (آماده‌سازی hotfix/انتشار) در صورت نیاز.
3. (اختیاری) پاک‌سازی شواهد موقت `scratch/phase1_live/` پس از انتشار.

## ۹. شواهد

| شاهد | محتوا |
|---|---|
| `scratch/phase1_debug/html_parsing_test.log` | ۷/۷ تست `textareaValue` |
| `scratch/phase1_debug/portal_rsa_test.log` | ۸/۸ تست پارس/PEM/padding |
| `scratch/phase1_debug/auth_rsa_test.log` | ۸/۸ تست قرارداد ورود و چرخش |
| `scratch/phase1_debug/targeted_tests.log` | ۲۳/۲۳ تست تازه با هم |
| `scratch/phase1_debug/core_tests.log` | `flutter test test/core` — ۷۹۳ تست |
| `scratch/phase1_debug/all_tests.log` | `flutter test` — ۱۵۷۴ تست |
| `scratch/phase1_debug/all_tests_final.log` | اجرای مستقل نهایی `flutter test` — ۱۵۷۴ تست، exit 0 |
| `scratch/phase1_debug/all_tests_final2.log` | آخرین اجرای `flutter test` روی درخت نهایی — ۱۵۷۴ تست، exit 0 |
| `scratch/phase1_debug/core_tests_final.log` | اجرای مستقل `flutter test test/core` — ۷۹۳ تست، exit 0 |
| `scratch/phase1_debug/analyze_app.log` | `flutter analyze lib test` — بدون یافته |
| `scratch/phase1_debug/analyze_all_clean.log` | `flutter analyze` کامل پس از exclude `scratch/**` — بدون یافته |
| `scratch/phase1_live/live_acceptance.log` | سه اجرای زنده: auto / wrong / manual؛ بدون دادهٔ حساس |
| `scratch/phase1_live/live_login.dart` | هارنس موقت پذیرش زنده (gitignored) |

شواهد در `scratch/` و طبق `.gitignore` خارج از commit هستند.

## ۱۰. commitها

| # | موضوع | دامنه |
|---|---|---|
| ۱ | `feat(portal): add RSA login key support` | وابستگی‌ها، `textareaValue`، `portal_rsa.dart`، fixtureها و تست‌های پارس |
| ۲ | `feat(auth): encrypt login credentials when the portal asks` | اتصال `beginLogin`/`completeLogin` و تست قرارداد ورود |
| ۳ | `docs(portal): add the Phase 1 report` | همین گزارش |
| ۴ | `docs(portal): record the live Phase 1 acceptance` | پذیرش زنده، به‌روزرسانی وضعیت‌ها و exclude `scratch/**` |

SHAهای دقیق در پاسخ نهایی به کاربر گزارش شده‌اند. هیچ commitای push نشد.
