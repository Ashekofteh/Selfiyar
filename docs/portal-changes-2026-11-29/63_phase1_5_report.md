# گزارش فاز ۱٫۵ — تکمیل و سخت‌سازی ورود RSA

**تاریخ:** ۱۴۰۵/۰۹/۰۹ — 2026-11-30
**شاخه:** `fix/portal-8.11.2.0-login`
**وضعیت:** دو یافتهٔ غیرمسدودکنندهٔ داوری فاز ۱ بسته شد و پنج مورد جزئی بازبینی فاز ۱٫۵ هم پوشش داده شد؛ کد و آزمون کامل‌اند و انتشار hotfix A (`2.0.9+32`) باقی است.
**مبنا:** [`62_phase1_report.md`](62_phase1_report.md) بخش ۱۱ (داوری مستقل) و [`60_remediation-plan.md`](60_remediation-plan.md).

## ۰. یادداشت نام‌گذاری

کاربر این بستهٔ اصلاحی را **فاز ۱٫۵** نامید. در طرح اولیه هم «فاز ۱٫۵» به معنای **انتشار hotfix A** (`2.0.9+32`) بود. برای جلوگیری از دو شمارهٔ هم‌نام، این دو یک فاز واحد در نظر گرفته می‌شوند:

- **فاز ۱٫۵ = تکمیل ورود RSA + انتشار hotfix A.**
- این گزارش بخش **کد و آزمون** فاز ۱٫۵ است؛ گزارش انتشار/تگ همان فاز جداگانه ثبت می‌شود.
- شمارهٔ نسخهٔ پیشنهادی تغییر نکرده است: `2.0.9+32`.

## ۱. خلاصهٔ اجرایی

| مورد | نتیجه |
|---|---|
| یافتهٔ ۱: گذرواژهٔ بلندتر از ظرفیت RSA | ✅ خطای روشن فارسی پیش از POST؛ بدون fallback به plaintext |
| یافتهٔ ۲: state کهنه در `beginLogin` | ✅ پاک‌سازی `_pendingLogins[accountId]` در شروع هر تلاش |
| تست‌های هدفمند | ✅ ۵۸/۵۸ در سه فایل (۲۳ تست کلید/قرارداد ورود + ۳۵ تست `session_manager`) |
| `flutter test test/core` | ✅ ۷۹۴/۷۹۴ |
| `flutter test` | ✅ ۱۵۸۲/۱۵۸۲ |
| `flutter analyze lib test` | ✅ `No issues found!` |
| رفتار `loginSecurtxt=True` | ✅ بدون تغییر؛ هر دو credential رمزنگاری می‌شوند |
| رفتار `loginSecurtxt=False` | ✅ بدون تغییر؛ بدنهٔ plaintext قدیمی |
| رازداری | ✅ هیچ گذرواژه/کلید خصوصی/ciphertextی در پیام خطا یا log نیست |

## ۲. یافته‌ها و اصلاح‌ها

### ۲.۱. گذرواژهٔ بزرگ‌تر از یک بلوک RSA

**مشکل:** `PortalRsaKey.encrypt` برای ورودی بزرگ‌تر از ظرفیت PKCS#1 v1.5 (۲۴۵ بایت با کلید ۲۰۴۸ بیتی) `ArgumentError` می‌داد. `SessionManager` آن را در شاخهٔ عمومی می‌گرفت و پیام `ورود با خطای غیرمنتظره...` با علت `networkError` نشان می‌داد؛ در حالی که مشکل نه شبکه بود و نه گذرواژهٔ اشتباه.

**اصلاح:**

- `PortalRsaKey` دو عضو تازه گرفت:
  - `maxPlaintextBytes` = `modulusBytes - 11`
  - `canEncrypt(value)` که طول UTF-8 را با این سقف می‌سنجد.
- `encrypt` خودش هم قبل از رمزنگاری همین شرط را بررسی می‌کند و در صورت عبور از سقف، `ArgumentError` با پیام ثابت و بدون مقدار ورودی می‌دهد. این نگهبان برای هر فراخوان آیندهٔ این کلاس هم مفید است.
- در `CullinanAuth.completeLogin`، پیش از رمزنگاری، **هم نام کاربری و هم گذرواژه** با `canEncrypt` بررسی می‌شوند. در صورت عدم جا شدن:

  ```dart
  throw const LoginRejectedException(
    'طول نام کاربری یا گذرواژه برای ورود امن بیش از حد مجاز است.',
  );
  ```

- این خطا **قبل از POST** رخ می‌دهد؛ هیچ درخواستی با بدنهٔ ناقص یا plaintext فرستاده نمی‌شود.
- `SessionManager` همان `LoginRejectedException` را به `SessionFailureCause.badCredentials` نگاشت می‌کند و پیام روشن را با پیشوند «نام کاربری یا گذرواژه پذیرفته نشد: ...» به UI می‌رساند. دیگر خبری از `networkError` عمومی نیست.

**چرا این نگاشت؟** از دید کاربر، مشکل در دادهٔ ورود است، نه اتصال. نگاشت به `badCredentials` همچنین از retry خودکار خطاهای گذرا کنار می‌ماند، چون پیام هیچ‌یک از کلیدواژه‌های deadlock/timeout را ندارد.

### ۲.۲. state کهنهٔ `_pendingLogins` پس از `beginLogin` ناموفق

**مشکل:** اگر یک `beginLogin` موفق state ای برای حساب می‌ساخت و تلاش دوم `beginLogin` شکست می‌خورد، state تلاش اول باقی می‌ماند. `completeLogin` بعدی می‌توانست با viewstate/key قدیمی POST کند. خطر عملی آن کم بود، چون فلگ امنیتی معمولاً در کل نسخهٔ پورتال یکسان است؛ اما اگر صفحهٔ اول legacy و صفحهٔ دوم امن بود، state کهنه می‌توانست با فلگ/کلید قدیمی POST کند. در هر حال state کهنه و گمراه‌کننده بود.

**اصلاح:** در ابتدای `beginLogin` و پیش از هر I/O:

```dart
_pendingLogins.remove(accountId);
```

بنابراین هر تلاش تازه، تلاش قبلی همان حساب را باطل می‌کند؛ اگر تلاش تازه شکست بخورد، `completeLogin` با پیام «نشست ورود پیدا نشد. دوباره تلاش کنید.» رد می‌شود و هیچ POSTای نمی‌زند.

## ۳. فایل‌های تغییرکرده

| فایل | نوع | تغییر |
|---|---|---|
| `lib/adapter/cullinan/portal_rsa.dart` | تغییر | افزودن `maxPlaintextBytes`، `canEncrypt` و نگهبان ظرفیت در `encrypt` |
| `lib/adapter/cullinan/cullinan_auth.dart` | تغییر | پاک‌سازی pending در شروع `beginLogin`؛ بررسی ظرفیت هر دو credential و خطای روشن در `completeLogin` |
| `test/adapter/cullinan/portal_rsa_test.dart` | تغییر | ۳ تست ظرفیت: سقف ۲۴۵ بایت، بلوک حداکثری، و شمارش بایت UTF-8 |
| `test/adapter/cullinan/cullinan_auth_rsa_test.dart` | تغییر | ۴ تست: credential بلند (گذرواژه و نام کاربری)، جایگزینی صفحه در تلاش دوم، پاک شدن state پس از شکست تلاش دوم |
| `test/core/auth/session_manager_test.dart` | تغییر | ۱ تست: نگاشت خطای طول credential به `badCredentials` بدون retry گذرا |
| `docs/portal-changes-2026-11-29/63_phase1_5_report.md` | **تازه** | همین گزارش |
| `docs/portal-changes-2026-11-29/62_phase1_report.md` | تغییر | بستن یافته‌ها و ارجاع به این گزارش |
| `docs/portal-changes-2026-11-29/60_remediation-plan.md` | تغییر | هم‌نام‌سازی فاز ۱٫۵ با تکمیل ورود RSA |
| `docs/portal-changes-2026-11-29/README.md` | تغییر | به‌روزرسانی وضعیت فاز ۱٫۵ |

## ۴. آزمون‌ها

| آزمون | نتیجه |
|---|---|
| `flutter test test/adapter/cullinan/portal_rsa_test.dart test/adapter/cullinan/cullinan_auth_rsa_test.dart test/core/auth/session_manager_test.dart` | ✅ ۵۸/۵۸ |
| `flutter test test/core` | ✅ ۷۹۴/۷۹۴ |
| `flutter test` | ✅ ۱۵۸۲/۱۵۸۲ |
| `flutter analyze lib test` | ✅ بدون یافته |

تست‌های تازه:

1. `PortalRsaKey block limits › reports the PKCS#1 v1.5 plaintext capacity` — سقف ۲۴۵ بایت و رفتار `canEncrypt` در مرز.
2. `PortalRsaKey block limits › encrypts the maximum block and rejects one more byte` — رمزگشایی موفق بلوک حداکثری و `ArgumentError` برای یک بایت اضافه.
3. `PortalRsaKey block limits › counts UTF-8 bytes, not characters` — ۱۲۲ کاراکتر فارسی (۲۴۴ بایت) جا می‌شود و ۱۲۳ کاراکتر (۲۴۶ بایت) رد می‌شود.
4. `Phase 1.5 boundaries › a credential too long for the RSA block fails clearly before the POST` — `LoginRejectedException` با پیام روشن و `posts == 0`.
5. `Phase 1.5 boundaries › a username too long for the RSA block fails clearly before the POST` — همان قرارداد برای شاخهٔ نام کاربری.
6. `Phase 1.5 boundaries › a second beginLogin uses the new page and supersedes the old one` — viewstate و کلید صفحهٔ دوم استفاده می‌شوند.
7. `Phase 1.5 boundaries › a failed second beginLogin clears the old pending page` — پس از شکست تلاش دوم، `completeLogin` state قبلی را نمی‌پذیرد و POSTی نمی‌زند.
8. `failure modes are explicit › an over-long RSA credential -> badCredentials with a clear reason` — `SessionManager` پیام روشن را با `badCredentials` برمی‌گرداند و retry نمی‌کند.

تست شمارهٔ ۶ در برابر کد قبل هم سبز می‌شد (موفقیت تلاش دوم state را بازنویسی می‌کرد)؛ ارزشش این است که رفتار «آخرین صفحه برنده است» را قفل می‌کند. تست شمارهٔ ۷ تست رگرسیون واقعی یافتهٔ ۲ است. بازبینی مستقل با بازگرداندن `lib/` به `86949a2` و نگه‌داشتن تست‌های تازه تأیید کرد که پیش از اصلاح، تست طول credential به `ArgumentError` و تست state کهنه به یک POST موفق (state کهنه) می‌رسیدند.

## ۵. سازگاری و عدم تغییر رفتار

- `loginSecurtxt=True`: نام کاربری و گذرواژه مثل فاز ۱ با کلید همان صفحه و PKCS#1 v1.5 رمز می‌شوند.
- `loginSecurtxt=False`: بدنهٔ plaintext قدیمی بدون تغییر می‌ماند.
- حالت امن هرگز به plaintext برنمی‌گردد؛ سقف ظرفیت هم به همین قاعده احترام می‌گذارد.
- پیام خطای تازه فقط طول را بیان می‌کند و نه مقدار credential را.
- هیچ API عمومی حذف یا تغییر رفتار نداده است؛ فقط دو getter/متد تازه به `PortalRsaKey` اضافه شده است.

## ۶. محدودیت‌ها

- سقف ۲۴۵ بایت برای کلید ۲۰۴۸ بیتی و **برای هر فیلد** است. نام کاربری و گذرواژهٔ پورتال در عمل بسیار کوتاه‌ترند؛ این بررسی یک نگهبان دفاعی است.
- طول بر حسب بایت UTF-8 سنجیده می‌شود، نه کاراکتر؛ یک گذرواژهٔ فارسی می‌تواند زودتر به سقف برسد. پیام خطا همین را پوشش می‌دهد.
- کلیدهای `test/fixtures/` فقط تستی‌اند و هیچ ارتباطی با پورتال ندارند.
- اجرای زندهٔ دوبارهٔ پورتال انجام نشد؛ تغییرات رفتاری در سطح قرارداد ورودند و با mock پورتال آزموده شده‌اند.

## ۷. شواهد

| شاهد | محتوا |
|---|---|
| `scratch/phase1_5/targeted_tests.log` | ۵۸/۵۸ تست هدفمند در سه فایل |
| `scratch/phase1_5/core_tests.log` | `flutter test test/core` — ۷۹۴ تست |
| `scratch/phase1_5/all_tests.log` | `flutter test` — ۱۵۸۲ تست |
| `scratch/phase1_5/analyze_app.log` | `flutter analyze lib test` — بدون یافته |

شواهد در `scratch/` و طبق `.gitignore` خارج از commit هستند.

## ۸. گام بعدی

1. بازبینی مستقل همین بسته انجام شد (بخش ۹)؛ موارد جزئی آن هم پوشش داده شدند.
2. انتشار hotfix A (`2.0.9+32`) و سپس فاز ۲ (سقف شارژ و درگاه سکاد).

## ۹. داوری مستقل — ۲۰۲۶-۱۱-۳۰

یک ایجنت مستقل با مدل `opencode/deepseek-v4.1-flash-free` دو commit `5145101` و `2e9f439` را بدون تکیه بر این گزارش بازبینی کرد. بازبینی فقط خواندنی بود؛ هیچ فایل، commit یا درخواست زنده‌ای به پورتال ایجاد نکرد. برای آزمون رگرسیون، یک کپی موقت از مخزن ساخت و `lib/` را به `86949a2` برگرداند.

| بررسی | نتیجه |
|---|---|
| `git diff --check` و وضعیت تمیز | ✅ |
| تست‌های هدفمند | ✅ ۲۱/۲۱ |
| `flutter test test/core` | ✅ ۷۹۳/۷۹۳ |
| `flutter test` | ✅ ۱۵۷۹/۱۵۷۹ |
| `flutter analyze lib test` | ✅ `No issues found!` |
| بازپخش پیش از اصلاح | ✅ تست طول credential و تست state کهنه شکست خوردند؛ state کهنه یک POST موفق داد |
| بررسی پیام `SessionManager` | ✅ `badCredentials`، یک تلاش، بدون sleep |

**نتیجه: PASS.** هیچ یافتهٔ BLOCKER یا MAJOR وجود نداشت. پنج مورد MINOR مطرح شد و همه در ادامهٔ همین فاز پوشش داده شدند:

1. تست مرز UTF-8 و شاخهٔ نام کاربری اضافه شد.
2. تست رگرسیون نگاشت `SessionManager` به `badCredentials` اضافه شد.
3. یادداشت «اعداد فاز ۱» به گزارش ۶۲ اضافه شد تا اعداد ۱۵۷۴/۷۹۳ با اعداد نهایی فاز ۱٫۵ اشتباه نشوند.
4. ادعای «عدم امکان plaintext در state کهنه» با توضیح دقیق‌تر جایگزین شد.
5. وضعیت این گزارش صریح شد: کد/آزمون کامل، انتشار hotfix باقی.

پس از این تغییرات تست‌محور، اجرای نهایی همین گزارش ۵۸/۵۸ هدفمند، ۷۹۴/۷۹۴ در `test/core` و ۱۵۸۲/۱۵۸۲ در کل تست‌ها را نشان داد؛ رفتار production تغییر نکرد.

### محدودیت‌های داوری

- ورود زنده বা درخواست شبکه انجام نشد؛ پذیرش بدنهٔ رمزشده متکی بر شاهد زندهٔ فاز ۱ است.
- بازپخش پیش از اصلاح در یک کپی موقت انجام و حذف شد؛ درخت اصلی دست‌نخورده ماند.
- اجراها فقط روی Windows بودند، نه Android/iOS/web.
