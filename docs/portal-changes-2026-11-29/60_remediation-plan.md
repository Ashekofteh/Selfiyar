# برنامهٔ گام‌بندی‌شدهٔ اصلاحات پورتال ۸.۱۱.۲.۰

**تاریخ تدوین:** ۱۴۰۵/۰۹/۰۸ — 2026-11-29
**مبنا:** [`README.md`](README.md) و گزارش‌های ۱۰ تا ۵۰
**وضعیت:** پیشنهاد اجرایی؛ هیچ کدی در این مرحله تغییر نکرده است.

## ۰. خلاصهٔ اجرایی

از میان تغییرات پورتال، فقط **ورود RSA** اپ را از کار می‌اندازد. بقیهٔ موارد یا محدودیت کارکردی‌اند (سقف شارژ، نام درگاه) یا قابلیت تازه‌ای که اپ پوشش نمی‌دهد (انتقال اعتبار، آپلود تصویر نظرسنجی). بنابراین برنامه به دو قطار انتشار تقسیم می‌شود:

| قطار | نسخهٔ پیشنهادی | محتوا | هدف زمانی |
|---|---|---|---|
| **A — hotfix** | `2.0.9+32` | فقط ورود RSA + تست‌ها | ۲ تا ۳ روز کاری |
| **B — minor** | `2.1.0+33` | سقف شارژ ۱۵M، کلیدواژهٔ سکاد، پیام بازه، fixtureهای رگرسیون | ۱ تا ۲ روز پس از A |

قابلیت‌های تازه (انتقال اعتبار، نظرسنجی، نمایش پیام‌ها) **در این برنامه نیستند**؛ در بخش ۸ به‌عنوان backlog آمده‌اند.

## ۱. اصول و محدوده

### اصول

1. **کوچک‌ترین اصلاح برای بحرانی‌ترین شکست.** hotfix فقط ورود را عوض می‌کند؛ هیچ refactor جانبی ندارد.
2. **Test-first برای قرارداد پورتال.** ابتدا تستی که قرارداد ۸.۱۱.۲.۰ را قفل می‌کند، سپس پیاده‌سازی.
3. **هیچ نوشتن واقعی بدون تأیید صریح.** رزرو، خرید، فروش، انتقال و پرداخت فقط با اجازهٔ کاربر و با کمترین مبلغ/ریسک.
4. **کلید و گذرواژه هرگز hardcode یا log نمی‌شوند.** کلید عمومی از همان صفحهٔ ورود خوانده می‌شود؛ fixture تست، کلید واقعی پورتال نیست.
5. **رفتار قدیمی حفظ می‌شود.** اگر پورتال `loginSecurtxt=False` برگرداند، اپ باید مثل قبل plaintext بفرستد (سازگاری عقب‌رو).
6. **هر فاز یک معیار پذیرش قابل‌سنجش دارد.** فاز بدون معیار، تمام‌شده حساب نمی‌شود.

### داخل محدوده

- ورود، کپچا، نشست، ورود خودکار، خروج.
- شارژ اعتبار: سقف/کف مبلغ، انتخاب درگاه، صفحهٔ تأیید، لیست پرداخت.
- تست‌های رگرسیون برای ردیف‌های سکاد و ساختار تراکنش.

### خارج از محدوده (این برنامه)

- پیاده‌سازی «انتقال اعتبار» (`/Facility/CreditTransfer.aspx`).
- پیاده‌سازی نظرسنجی یا آپلود تصویر آن.
- نمایش اطلاعیه‌ها/پیام‌های پورتال در اپ.
- بازطراحی UI شارژ یا صفحهٔ درگاه.
- تغییر منطق وضعیت پرداخت بر اساس حدس؛ فقط پس از شاهد واقعی.

## ۲. نمای کلی فازها

| فاز | نام | وابستگی | خروجی | تخمین |
|---|---|---|---|---|
| ۰ | آماده‌سازی و خط پایه | — | branch، baseline سبز، fixture کلید تست | ۰٫۵ روز |
| ۱ | **حیاتی:** ورود RSA | فاز ۰ | ورود واقعی موفق + تست‌ها | ۱٫۵–۲ روز |
| ۱٫۵ | تکمیل ورود RSA + انتشار hotfix A | فاز ۱ | `2.0.9+32` منتشرشده؛ یافته‌های داوری بسته‌شده | ۰٫۵ روز |
| ۲ | شارژ: سقف ۱۵M و درگاه سکاد | فاز ۰ (اجرا)، فاز ۱ (تست زنده) | محدودیت برداشته‌شده + انتخاب درگاه درست | ۰٫۵–۱ روز |
| ۲B | تأیید `btnPay` و معنای `charged` | فاز ۱ + تأیید کاربر | تصمیم مستند، نه حدس | ۰٫۵ روز + پرداخت |
| ۳ | تثبیت غیرحیاتی‌ها | فاز ۰ | fixtureهای رگرسیون، بدون تغییر رفتار | ۰٫۵ روز |
| ۴ | انتشار minor B | فاز ۲ و ۳ | `2.1.0+33` منتشرشده | ۰٫۵ روز |
| ۵ | پایش و backlog | انتشار | گزارش پس از انتشار ([`67_phase5_report.md`](67_phase5_report.md)) ✅ | مستمر |

**مسیر بحرانی:** ۰ → ۱ → ۱٫۵. فاز ۲ می‌تواند موازی با فاز ۱ شروع شود، اما تست زندهٔ شارژ تا سبز شدن ورود معنا ندارد.

> **یادداشت نام‌گذاری (۲۰۲۶-۱۱-۳۰):** بستهٔ اصلاح دو یافتهٔ غیرمسدودکنندهٔ داوری نیز «فاز ۱٫۵» نامیده شد. برای پرهیز از دو شمارهٔ هم‌نام، فاز ۱٫۵ هم این اصلاح‌ها را در بر می‌گیرد و هم انتشار hotfix A را؛ شمارهٔ نسخه همان `2.0.9+32` است. گزارش کد: [`63_phase1_5_report.md`](63_phase1_5_report.md).

## ۳. فاز ۰ — آماده‌سازی و خط پایه

### کارها

1. ساخت branch از `master` (شاخهٔ پیش‌فرض مخزن):
   ```powershell
   git switch master
   git pull --ff-only
   git switch -c fix/portal-8.11.2.0-login
   ```
2. ثبت خط پایهٔ تست‌ها **قبل از هر تغییر**:
   ```powershell
   flutter analyze
   flutter test test/core
   flutter test
   ```
   > نکته: `dart test test/core` به دلیل خطای load از پیش موجود در `test/core/hunt/hunt_optimization_test.dart` با exit code 1 تمام می‌شود؛ baseline و acceptance با `flutter test test/core` سنجیده می‌شود.
   تعداد pass/fail را در PR بنویسید؛ عدد ۷۰۰ را فرض نکنید.
3. تأیید زندهٔ نسخهٔ پورتال (بدون ورود):
   - `GET https://nut.uk.ac.ir/`
   - بررسی `Version : 8.11.2.0` و وجود `loginSecurtxt` / `publicKeytxt`.
   - اگر نسخه عوض شده، قبل از ادامه یک کپچر تازه بگیرید:
     ```powershell
     python scratch/portal_live/struct_diff_audit.py <tag>
     ```
4. **Spike کلید RSA** (بدون تغییر production):
   - یک اسکریپت Dart موقت یا تست واحد که PEM واقعیِ کپچر `00_login.html` را با کتابخانهٔ انتخابی پارس کند.
   - یک مقدار نمونه را رمزنگاری کند و با کلید خصوصیِ **تستی** decrypt کند.
   - اگر پارس SPKI شکست خورد، همان‌جا گزینهٔ کتابخانه را عوض کنید؛ قبل از نوشتن کد اپ، این ریسک را ببندید.
5. ساخت fixture کلید تست (نه کلید پورتال):
   ```powershell
   openssl genrsa -traditional -out test/fixtures/portal_rsa_test_private.pem 2048
   openssl rsa -in test/fixtures/portal_rsa_test_private.pem -pubout -out test/fixtures/portal_rsa_test_public.pem
   ```
   در یک فایل README کنار fixture بنویسید: «کلید تست است؛ هیچ ارتباطی با پورتال ندارد.»
6. تصمیم مکتوب دربارهٔ کتابخانه: پیشنهاد این برنامه `pointycastle` + `asn1lib` است (بخش ۴٫۳).

### معیار خروج

- branch ساخته شده و baseline سبز است.
- PEM واقعی پورتال با کتابخانهٔ انتخابی پارس می‌شود.
- fixture تست ساخته شده و با کلید خصوصی decrypt می‌شود.
- نسخهٔ پورتال تأیید شده است.

## ۴. فاز ۱ — حیاتی: ورود RSA

### ۴.۱. خلاصهٔ تغییر

| فایل | تغییر |
|---|---|
| `pubspec.yaml` | افزودن `pointycastle` و `asn1lib` |
| `lib/transport/html_parsing.dart` | افزودن `textareaValue` (هر دو کنترل ورود `<textarea>` هستند) |
| `lib/adapter/cullinan/portal_rsa.dart` | **فایل تازه:** پارس PEM و رمزنگاری PKCS#1 v1.5 |
| `lib/adapter/cullinan/cullinan_auth.dart` | خواندن کلید/فلگ در `beginLogin`، رمزنگاری در `completeLogin` |
| `test/transport/html_parsing_test.dart` | **فایل تازه:** تست `textareaValue` |
| `test/adapter/cullinan/cullinan_auth_rsa_test.dart` | **فایل تازه:** تست قرارداد ورود جدید |
| `test/helpers/portal_rsa_fixture.dart` | **فایل تازه:** decrypt با کلید خصوصی تستی |

### ۴.۲. گام‌ها (TDD)

#### گام ۱ — تست قرارداد، قبل از پیاده‌سازی

فایل `test/adapter/cullinan/cullinan_auth_rsa_test.dart` را با این موارد بسازید (در ابتدا fail می‌شوند):

1. **RSA موفق:** صفحهٔ ورود با `loginSecurtxt=True` و `publicKeytxt` عمومی تستی؛ `beginLogin` → `completeLogin`. بدنهٔ POST را با `Uri.splitQueryString` پارس کنید و با کلید خصوصی decrypt کنید:
   - `txtUsername` برابر نام کاربری اصلی باشد.
   - `txtPassword` برابر گذرواژهٔ اصلی باشد.
   - هیچ‌کدام برابر plaintext نباشند.
   - `btnLogin` دقیقاً `'ورود سمت سرور '` باشد.
2. **سازگاری قدیمی:** `loginSecurtxt=False` و `publicKeytxt=pubTxt` → بدنه باید plaintext باشد (رفتار ۸.۱۰.۲۷.۱).
3. **کلید خالی:** `loginSecurtxt=True` + `publicKeytxt` خالی → `beginLogin` باید `PortalUnreachableException` با پیام فارسی روشن بدهد و **هیچ POSTای** نزند.
4. **کلید نامعتبر:** PEM خراب → همان خطای روشن، بدون fallback به plaintext.
5. **رد پورتال:** POST پاسخ صفحهٔ ورود با `lblLoginError` بدهد → `LoginRejectedException` با همان پیام.
6. **کپچا:** `txtCaptcha` هنوز در بدنه هست و مقدارش دست‌نخورده است.

> نکته: برای ساخت HTML ورود از همان ساختار کپچر واقعی استفاده کنید؛ `loginSecurtxt` و `publicKeytxt` هر دو `<textarea>` هستند، نه `<input>`.

#### گام ۲ — `textareaValue`

در `lib/transport/html_parsing.dart` کنار `hiddenFieldValue` اضافه کنید:

```dart
/// Extracts the text of a <textarea> by id or name.
String textareaValue(String html, String nameOrId) {
  final byId = RegExp(
    '<textarea[^>]*id="${RegExp.escape(nameOrId)}"[^>]*>(.*?)</textarea>',
    dotAll: true,
  ).firstMatch(html);
  if (byId != null) return byId.group(1)!.trim();

  final byName = RegExp(
    '<textarea[^>]*name="${RegExp.escape(nameOrId)}"[^>]*>(.*?)</textarea>',
    dotAll: true,
  ).firstMatch(html);
  return byName?.group(1)?.trim() ?? '';
}
```

تست‌های `test/transport/html_parsing_test.dart`:
- textarea با id، با name، با هر دو.
- محتوای چندخطی PEM.
- نبودن کنترل → رشتهٔ خالی.
- کنترل `<input>` با همان نام → رشتهٔ خالی (تا با `hiddenFieldValue` اشتباه نشود).

#### گام ۳ — `PortalRsaKey`

فایل `lib/adapter/cullinan/portal_rsa.dart`:

```dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:asn1lib/asn1lib.dart';
import 'package:pointycastle/export.dart';

/// The portal's login key, parsed from the `publicKeytxt` textarea.
class PortalRsaKey {
  PortalRsaKey._(this._publicKey);

  factory PortalRsaKey.fromPem(String pem) {
    final der = _pemBytes(pem);
    final isPkcs1 = pem.contains('BEGIN RSA PUBLIC KEY');

    final top = ASN1Parser(der).nextObject() as ASN1Sequence;
    final rsaSequence = isPkcs1
        ? top
        : ASN1Parser(
            (top.elements[1] as ASN1BitString).contentBytes(),
          ).nextObject() as ASN1Sequence;

    final modulus =
        (rsaSequence.elements[0] as ASN1Integer).valueAsBigInteger;
    final exponent =
        (rsaSequence.elements[1] as ASN1Integer).valueAsBigInteger;

    if (modulus <= BigInt.zero || exponent <= BigInt.zero) {
      throw const FormatException('invalid RSA public key');
    }

    return PortalRsaKey._(RSAPublicKey(modulus, exponent));
  }

  final RSAPublicKey _publicKey;

  /// Encrypts [value] the way the portal's JSEncrypt does: PKCS#1 v1.5.
  String encrypt(String value) {
    final engine = PKCS1Encoding(RSAEngine())
      ..init(true, PublicKeyParameter<RSAPublicKey>(_publicKey));
    final cipher = engine.process(Uint8List.fromList(utf8.encode(value)));
    return base64.encode(cipher);
  }

  static Uint8List _pemBytes(String pem) {
    final body = pem
        .split(RegExp(r'\r?\n'))
        .where((line) => !line.contains('-----'))
        .join()
        .replaceAll(RegExp(r'\s'), '');
    return Uint8List.fromList(base64.decode(body));
  }
}
```

نکات پیاده‌سازی:

- **`CryptoUtils.rsaEncrypt` از `basic_utils` را استفاده نکنید.** آن متد `RSAEngine` خام است و **بدون padding** رمز می‌کند؛ JSEncrypt از PKCS#1 v1.5 استفاده می‌کند. اگر `basic_utils` را فقط برای پارس PEM خواستید، رمزنگاری را همچنان با `PKCS1Encoding` انجام دهید.
- `base64.encode` استاندارد کافی است؛ `Uri.encodeQueryComponent` در `http_transport.dart` کاراکترهای `+`، `/` و `=` را درست form-encode می‌کند.
- کلید را از همان پاسخ `GET /` بخوانید؛ یک GET اضافی برای کلید نزنید، چون session کپچا را می‌چرخاند.
- `beginLogin` باید کلید را همان‌جا پارس کند تا اگر صفحه ناقص بود، **قبل از نمایش کپچا** خطا بدهد.

#### گام ۴ — `cullinan_auth.dart`

1. import:
   ```dart
   import 'portal_rsa.dart';
   ```
2. `_PendingLogin`:
   ```dart
   const _PendingLogin({
     required this.viewState,
     required this.viewStateGenerator,
     this.sessionId,
     this.secureLogin = false,
     this.publicKey,
   });

   final bool secureLogin;
   final PortalRsaKey? publicKey;
   ```
3. در `beginLogin`، بلافاصله بعد از `transport.get` و **قبل از** `getBytes` کپچا:
   ```dart
   final secureLogin =
       textareaValue(response.body, 'loginSecurtxt').toLowerCase() == 'true';

   PortalRsaKey? publicKey;
   if (secureLogin) {
     final pem = textareaValue(response.body, 'publicKeytxt');
     if (pem.isEmpty) {
       throw const PortalUnreachableException(
         'کلید امنیتی ورود از سامانه دریافت نشد. دوباره تلاش کنید.',
       );
     }
     try {
       publicKey = PortalRsaKey.fromPem(pem);
     } catch (_) {
       // DER خراب می‌تواند FormatException، ASN1Exception یا RangeError بدهد؛
       // همه به یک پیام روشن تبدیل می‌شوند تا صفحهٔ ناقص باعث crash نشود.
       throw const PortalUnreachableException(
         'کلید امنیتی ورود از سامانه معتبر نبود. دوباره تلاش کنید.',
       );
     }
   }
   ```
   سپس در `_PendingLogin`:
   ```dart
   secureLogin: secureLogin,
   publicKey: publicKey,
   ```
4. در `completeLogin`، جای `txtUsername`/`txtPassword`:
   ```dart
   final pendingLogin = pending;
   if (pendingLogin == null) {
     // بدون pending، حالت امن/قدیمی معلوم نیست؛ plaintext فرستادن حدس است.
     throw const PortalUnreachableException(
       'نشست ورود پیدا نشد. دوباره تلاش کنید.',
     );
   }
   if (pendingLogin.secureLogin) {
     final key = pendingLogin.publicKey;
     if (key == null) {
       throw const PortalUnreachableException(
         'کلید امنیتی ورود از سامانه دریافت نشد. دوباره تلاش کنید.',
       );
     }
     body['txtUsername'] = key.encrypt(username);
     body['txtPassword'] = key.encrypt(password);
   } else {
     body['txtUsername'] = username;
     body['txtPassword'] = password;
   }
   ```
5. `btnLogin` را دست نزنید: `'ورود سمت سرور '` با فاصلهٔ انتهایی.
6. `txtUsernamePlain`/`txtPasswordPlain` را **نفرستید**؛ آزمون نشان داد لازم نیستند.

> **چرا `PortalUnreachableException`؟** تعریف آن در `session_manager.dart` «پورتال در دسترس نبود یا چیزی غیرقابل‌استفاده برگرداند» است. اگر `LoginRejectedException` پرتاب کنیم، `SessionManager` آن را «نام کاربری یا گذرواژه پذیرفته نشد» تفسیر می‌کند و کاربر را به اشتباه به سمت تغییر رمز می‌فرستد.

#### گام ۵ — تست decrypt

`test/helpers/portal_rsa_fixture.dart`:

```dart
RSAPrivateKey privateKeyFromPkcs1Pem(String pem) {
  final der = ...; // همان _pemBytes
  final seq = ASN1Parser(der).nextObject() as ASN1Sequence;
  final n = (seq.elements[1] as ASN1Integer).valueAsBigInteger;
  final d = (seq.elements[3] as ASN1Integer).valueAsBigInteger;
  final p = (seq.elements[4] as ASN1Integer).valueAsBigInteger;
  final q = (seq.elements[5] as ASN1Integer).valueAsBigInteger;
  return RSAPrivateKey(n, d, p, q);
}

String decryptPkcs1(String base64Cipher, RSAPrivateKey key) {
  final engine = PKCS1Encoding(RSAEngine())
    ..init(false, PrivateKeyParameter<RSAPrivateKey>(key));
  final clear = engine.process(base64.decode(base64Cipher));
  return utf8.decode(clear);
}
```

سپس در تست، `txtUsername`/`txtPassword` را با این helper decrypt کنید و با مقدار اصلی مقایسه کنید. این تست هم padding درست را ثابت می‌کند، هم اتصال به کلید عمومی درست را.

#### گام ۶ — اجرا و پاک‌سازی

```powershell
flutter pub add pointycastle asn1lib
flutter test test/transport/html_parsing_test.dart
flutter test test/adapter/cullinan/cullinan_auth_rsa_test.dart
flutter test test/core
flutter test
flutter analyze
```

`pubspec.lock` را commit کنید. هیچ importی از `dart:io` در `portal_rsa.dart` نباشد.

### ۴.۳. انتخاب کتابخانه

| گزینه | مزیت | ریسک |
|---|---|---|
| **`pointycastle` + `asn1lib`** (پیشنهاد) | کنترل کامل روی SPKI و PKCS#1؛ pure Dart؛ بدون wrapper | پارس SPKI حدود ۲۰ خط کد |
| `basic_utils` + `pointycastle` | پارس PEM آماده (`CryptoUtils.rsaPublicKeyFromPem`) | باید مراقب `rsaEncrypt` بدون padding بود؛ وابستگی اضافه |
| `encrypt` | API سطح‌بالا (`RSAKeyParser` + `RSAEncoding.PKCS1`) | باید SPKI را با کپچر واقعی تأیید کرد؛ وابستگی wrapper |

هر گزینه‌ای انتخاب شد، **Spike فاز ۰ باید با PEM واقعی پورتال سبز شود** و رمزنگاری باید PKCS#1 v1.5 باشد، نه OAEP و نه raw RSA.

### ۴.۴. معیار پذیرش فاز ۱

1. ورود واقعی با حساب آزمون روی `8.11.2.0` موفق می‌شود و به `Reservation.aspx` می‌رسد.
2. بدنهٔ POST هیچ‌جا نام کاربری/گذرواژهٔ plaintext ندارد (تست خودکار).
3. گذرواژهٔ اشتباه همان خطای پورتال را نشان می‌دهد، نه crash و نه «کلید نامعتبر».
4. ورود خودکار/بازیابی نشست پس از restart اپ کار می‌کند.
5. کپچا هم با solver و هم با ورود دستی کار می‌کند.
6. `loginSecurtxt=False` (پورتال قدیمی) هنوز plaintext می‌فرستد (تست).
7. `flutter test`، `flutter test test/core` و `flutter analyze` برای کد اپ سبزند؛ تا وقتی `scratch/rsa_spike/` (gitignored) هست، analyze فقط ۱۴ info در همان پوشه می‌دهد و exit 1 می‌شود. قبل از پذیرش نهایی، spike حذف شود یا معیار به کد اپ محدود شود.
8. هیچ کلید خصوصی، گذرواژه یا ciphertext در log نوشته نمی‌شود.

### ۴.۵. ریسک‌های فاز ۱

| ریسک | کاهش |
|---|---|
| چرخش کلید عمومی | خواندن از هر صفحهٔ ورود؛ عدم hardcode؛ تست با کلید ثابت تستی |
| PEM با newline/space | `trim` و حذف whitespace در `_pemBytes` |
| base64 و form encoding | `base64.encode` استاندارد + `Uri.encodeQueryComponent` موجود |
| کلید ۱۰۲۴ یا کوتاه | پارس و رمزنگاری کار می‌کند؛ در صورت خطا پیام روشن |
| گذرواژهٔ بلندتر از ظرفیت RSA | خطای روشن؛ عملاً رخ نمی‌دهد |
| پلتفرم وب | `pointycastle`/`asn1lib` pure Dart هستند؛ `dart:io` ممنوع |
| تست غیرقطعی | fixture ثابت، نه کلید واقعی پورتال |
| گم‌شدن `_PendingLogin` (restart/race) | خطای روشن؛ در حالت نامعلوم هرگز plaintext فرستاده نمی‌شود |

## ۵. فاز ۲ — شارژ: سقف ۱۵M و درگاه سکاد

### ۵.۱. تغییرها

| فایل | تغییر |
|---|---|
| `lib/core/finance/top_up.dart` | `maxTopUpRial = 15000000`؛ به‌روزرسانی doc؛ افزودن `TopUpAmount.rangeLabel` |
| `lib/adapter/cullinan/cullinan_top_up.dart` | پیام رد مبلغ از `rangeLabel` بسازد، نه عدد hardcode |
| `lib/core/finance/top_up.dart` | افزودن `سکاد`/`sakad`/`swf.jpg` به `_stableGatewayKeywords` |
| `test/core/finance/top_up_test.dart` | مرزهای جدید + تست انتخاب سکاد |
| `test/platform/top_up_service_test.dart` | `6,000,000` → `16,000,000` (چون ۶M دیگر معتبر است) |
| `lib/platform/top_up_service.dart` | به‌روزرسانی doc comment بازه |
| `lib/ui/features/top_up/top_up_sheet.dart` | به‌روزرسانی doc comment بازه |

### ۵.۲. گام‌ها

1. **تست مرزها را اول عوض کنید:**
   ```dart
   test('the portal accepts 15,000,000 Rial and refuses more', () {
     expect(const TopUpAmount(15000000).isValid, isTrue);
     expect(const TopUpAmount(15000001).isValid, isFalse);
   });
   ```
   و تست پیام:
   ```dart
   expect(const TopUpAmount(16000000).problem, contains('۱٬۵۰۰٬۰۰۰'));
   ```
2. `maxTopUpRial` را به `15000000` تغییر دهید و doc بالای فایل را به بازهٔ جدید و تاریخ تأیید (۱۴۰۵/۰۹/۰۸) به‌روز کنید.
3. `TopUpAmount.rangeLabel` را اضافه کنید:
   ```dart
   static String get rangeLabel =>
       'کمترین ${_toman(minTopUpRial)} و بیشترین ${_toman(maxTopUpRial)} تومان';
   ```
   و در `cullinan_top_up.dart:141-145`:
   ```dart
   throw TopUpRejectedException(
     'این مبلغ پذیرفته نشد. ${TopUpAmount.rangeLabel} است.',
   );
   ```
4. کلیدواژه‌ها:
   ```dart
   const List<String> _stableGatewayKeywords = [
     'سکاد',
     'sakad',
     'swf.jpg',
     'سداد',
     'sadad',
   ];
   ```
   ترتیب: سکاد جلوتر، چون درگاه اثبات‌شدهٔ نسخهٔ فعلی است؛ سداد به‌عنوان fallback می‌ماند.
5. تست‌های انتخاب درگاه:
   - سکاد با عنوان «صندوق رفاه دانشجویان (سکاد)» حتی وقتی دوم است.
   - سکاد با عنوان خالی و لوگوی `Swf.jpg`.
   - سداد قدیمی همچنان پیدا می‌شود.
   - تک‌درگاه بدون تغییر برمی‌گردد.
6. تست adapter برای پیام رد مبلغ: صفحهٔ تأیید بدون `btnPay` → پیام شامل `۱٬۵۰۰٬۰۰۰`.
7. تست زنده (پس از فاز ۱): مبلغ `120,000` و `15,000,000` تا صفحهٔ تأیید برود؛ `15,000,001` رد شود. **دکمهٔ پرداخت زده نشود.**

> **وضعیت اجرا (۱۴۰۵/۰۹/۰۹):** آزمون ۲B با مبلغ ۲۰۰٬۰۰۰ ریال تا پرداخت کامل انجام شد. مرزهای ۱۲۰٬۰۰۰/۱۵٬۰۰۰٬۰۰۰ و رد ۱۵٬۰۰۰٬۰۰۱ در همان نشست دوباره پیموده نشدند؛ شاهد پذیرش مرزها probeهای ۱۴۰۵/۰۹/۰۸ و تست‌های واحد است (بخش ۵ گزارش فاز ۲).

### ۵.۳. فاز ۲B — تأیید `btnPay` و معنای `charged` (✅ انجام شد)

این فاز فقط با **تأیید صریح کاربر** اجرا می‌شود، چون یک تلاش پرداخت واقعی است.

> **نتیجهٔ اجرا (۱۴۰۵/۰۹/۰۹):** با تأیید کاربر، ۲۰۰٬۰۰۰ ریال پرداخت شد. `btnPay` → `302` + `Location` به `services.sekaad.ir`؛ ردیف `charged` + `Accept16.png` با اعتبار ۲۰۰٬۰۰۰ ریال تأیید شد. جزئیات در [`64_phase2_report.md`](64_phase2_report.md) بخش ۴.۱.

**آزمون A — پاسخ `btnPay`:**

- با حساب تست یا حساب کاربر، مبلغ حداقلی `120,000` ریال.
- تا صفحهٔ تأیید بروید و `btnPay` را با `followRedirects: false` بزنید.
- فقط هدر/بدنهٔ پاسخ را بخوانید؛ فرم کارت پر نمی‌شود.
- نتیجه:
  - `302` + `Location` → مسیر فعلی `beginTopUp` سالم است. مورد را در `50_uncertain.md` ببندید.
  - `200` + فرم/JS → `beginTopUp` باید HTML درگاه را به WebView بدهد. این یک تغییر طراحی است، نه یک خط fix؛ فاز ۲C بسازید.
- در هر دو حالت، مقصد نهایی را با `lib/ui/features/top_up/top_up_gateway_screen.dart` تطبیق دهید: تشخیص موفقیت/بازگشت آن روی الگوهای سداد است؛ اگر سکاد صفحهٔ تأیید متفاوتی دارد، همان‌جا هم تغییر لازم است.

**آزمون B — معنای `charged`:**

- پس از یک پرداخت کامل و حداقلی، ردیف `MyePayList.aspx` را بلافاصله و چند دقیقه بعد ببینید.
- اگر `Accept16.png` + `charged` بود اما اعتبار اضافه نشد → `charged` به‌معنی «در انتظار استعلام» است و پارسر نباید آن را قطعی `paid` بخواند.
- تا آن زمان، **منطق وضعیت را عوض نکنید**. فقط یک fixture رگرسیون اضافه کنید که رفتار فعلی را قفل کند.

**خروجی:** یک تصمیم مکتوب در `50_uncertain.md` با تاریخ و شاهد، نه حدس.

### ۵.۴. معیار پذیرش فاز ۲

1. `15,000,000` در اپ پذیرفته و `15,000,001` با پیام فارسی رد می‌شود.
2. `120,000` پذیرفته و `119,900` رد می‌شود.
3. پیام رد مبلغ با تغییر constants هم‌گام است (تست).
4. سکاد با نام و لوگو انتخاب می‌شود؛ سداد قدیمی همچنان کار می‌کند.
5. ✅ شارژ زنده تا صفحهٔ تأیید رفت؛ در آزمون ۲B تا پرداخت کامل هم پیش رفت (۲۰۰٬۰۰۰ ریال).
6. `flutter test` / `flutter test test/core` / `flutter analyze` برای کد اپ سبزند (۱۴ info فقط در `scratch/rsa_spike/` تا حذف spike).
7. ✅ نتیجهٔ آزمون `btnPay` و `charged` مستند شد (بخش ۴.۱ گزارش فاز ۲).

## ۶. فاز ۳ — تثبیت غیرحیاتی‌ها

هدف این فاز **تغییر رفتار نیست**؛ قفل‌کردن قرارداد فعلی با fixture است تا اصلاحات بعدی چیزی را نشکنند.

| مورد | اقدام | چرا |
|---|---|---|
| ردیف سکاد در لیست پرداخت | fixture با سلول‌های واقعی؛ assert: `status=paid`، `bank=null`، `message='charged'`، `hasVerifyButton=false` | پارسر فعلی درست است؛ فقط می‌خواهیم در آینده نشکند |
| تراکنش ۷ ستونی + `imgDetail_N` | fixture با زیرگرید `grdDetail_N`؛ assert: ۷ ستون و پارس جزئیات | ساختار جدید نباید پارسر را بشکند |
| مودال خروج | تست postback `ctl00$logout` بدون `hfLogoutSSO` | تأیید رفتار فعلی |
| `__LASTFOCUS` | هیچ تغییری | فیلد استاندارد ASP.NET است |
| نسخه/پاورقی | هیچ تغییری | اپ نمی‌خواند |
| `imgbtnVerify` | هیچ تغییری | جابه‌جایی ردیف‌هاست |
| `charged` به‌عنوان paid/pending | **تأیید شد (فاز ۲B): `charged` = paid** | شاهد زنده: اعتبار واقعی؛ فقط fixture رگرسیون اضافه شود |
| CreditTransfer | **backlog** | قابلیت تازه، خارج از رفع شکست |
| نظرسنجی/آپلود تصویر | **backlog** | اپ نظرسنجی ندارد |
| اطلاعیهٔ ۲۱۴۷ | **تصمیم محصولی** | نمایش در اپ اختیاری است |

### معیار پذیرش فاز ۳

- fixtureهای جدید سبزند و هیچ تست قدیمی عوض نشده (مگر تست‌های مرز مبلغ در فاز ۲).
- هیچ تغییر رفتاری در تراکنش، خروج، رزرو، سبد و فیش وجود ندارد.

## ۷. فاز ۴ — انتشار

### ۷.۱. قبل از انتشار

```powershell
flutter analyze
flutter test test/core
flutter test
```

> نکته: `flutter analyze` تا وقتی `scratch/rsa_spike/` (gitignored) وجود دارد ۱۴ info فقط در همان پوشه می‌دهد و exit 1 می‌شود؛ کد اپ (`lib/`/`test/`) یافته‌ای ندارد. پیش از انتشار، spike حذف شود یا خروجی analyze با معیار «کد اپ» سنجیده شود.

- به‌روزرسانی `CHANGELOG.md`:
  - **Fixed:** ورود به پورتال ۸.۱۱.۲.۰ با رمزنگاری RSA.
  - **Fixed:** سقف شارژ ۱۵٬۰۰۰٬۰۰۰ ریال و پیام بازه.
  - **Fixed:** شناسایی درگاه سکاد.
- به‌روزرسانی `pubspec.yaml` (`2.0.9+32` برای hotfix، `2.1.0+33` برای minor).
  > **تصمیم اجرایی (۱۴۰۵/۰۹/۰۹ — 2026-11-30):** hotfix A منتشر نشد و هر دو قطار در یک انتشار ادغام شدند. با تأیید کاربر، شمارهٔ نسخه به **`3.0.0+33`** و تگ به **`v3.0.0`** تغییر کرد (تغییر ساختاری ورود RSA). جزئیات در [`66_phase4_report.md`](66_phase4_report.md).
- به‌روزرسانی `version.json` (version، build_number، release_title، release_notes، published_at، release_url، assets).
- به‌روزرسانی `docs/portal-reference.md` با نتیجهٔ نهایی فاز ۲B.

### ۷.۲. ساخت و انتشار

- Android: `flutter build apk --release` (و App Bundle در صورت نیاز).
- Windows: `flutter build windows --release`.
- بقیهٔ پلتفرم‌ها طبق CI موجود.
- تگ `v2.0.9` (یا `v2.1.0`) و انتشار GitHub Release با assets.
- در release notes صریح بنویسید: «برای پورتال ۸.۱۱.۲.۰؛ نسخه‌های قبلی نمی‌توانند وارد شوند.»

### ۷.۳. Smoke test بعد از انتشار

1. نصب تازه (clean install) روی Android.
2. ورود دستی + کپچا.
3. بستن و باز کردن اپ → ورود خودکار.
4. یک صفحهٔ داده‌ای (رزرو/تراکنش) باز شود.
5. شارژ تا صفحهٔ تأیید (بدون پرداخت).
6. خروج و ورود دوباره.
7. Windows build: همان سناریوی ۱ تا ۳.

### ۷.۴. پایش پس از انتشار

- کانال پشتیبانی: هر گزارش «خطا در دریافت اطلاعات کاربر» یا «ورود ناموفق» را با نسخهٔ اپ و زمان جمع‌آوری کنید.
- اگر ورود همچنان شکست خورد:
  1. `GET /` بدون ورود؛ آیا `loginSecurtxt` و `publicKeytxt` هنوز هستند؟
  2. آیا `publicKeytxt` با کپچر ۱۴۰۵/۰۹/۰۸ فرق دارد؟
  3. آیا خطا از سمت اپ «کلید نامعتبر» است یا از سمت پورتال؟
- **Rollback عملی نیست** (نسخهٔ قدیمی نمی‌تواند وارد شود)؛ استراتژی، hotfix رو به جلوست.

## ۸. فاز ۵ — backlog پس از انتشار

> **وضعیت اجرا (۱۴۰۵/۰۹/۱۰ — 2026-12-01):** پایش نخست پس از انتشار انجام شد: قرارداد ورود پورتال بدون تغییر (`8.11.4.0`، `loginSecurtxt=True`، کلید SPKI ۲۰۴۸ بیتی)، انتشار `v3.0.0` سالم، و هر ردیف این جدول در گزارش فاز ۵ تریاژ شد. هیچ موردی از این جدول پیاده نشد: سه مورد منتظر تصمیم محصولی است، یکی (چند درگاه) شاهد امروز ندارد و دو مورد قابل شروع، منتظر تصمیم اجرایی‌اند؛ جزئیات: [`67_phase5_report.md`](67_phase5_report.md).

| مورد | نوع | شرط شروع |
|---|---|---|
| پشتیبانی از انتقال اعتبار | قابلیت تازه | تصمیم محصولی + کپچر کامل جریان دو مرحله‌ای |
| آپلود تصویر نظرسنجی | قابلیت تازه | فقط اگر نظرسنجی به اپ اضافه شود |
| نمایش اطلاعیه/پیام‌های پورتال | قابلیت تازه | تصمیم محصولی |
| ترجیح چند درگاه | بهبود | فقط اگر پورتال بیش از یک درگاه برگرداند |
| پایش خودکار قرارداد پورتال | ابزار | اجرای دوره‌ای `struct_diff_audit.py` و هشدار روی تغییر `loginSecurtxt` |

## ۹. ماتریس تست

| سناریو | نوع | فاز | ابزار |
|---|---|---|---|
| `textareaValue` با id/name/چندخطی/غایب | واحد | ۱ | `flutter test` |
| رمزنگاری/decrypt با کلید تستی | واحد | ۱ | `flutter test` |
| بدنهٔ ورود RSA بدون plaintext | adapter | ۱ | MockClient |
| ورود قدیمی `False` → plaintext | adapter | ۱ | MockClient |
| کلید خالی/نامعتبر → خطای روشن | adapter | ۱ | MockClient |
| رد پورتال → `LoginRejectedException` | adapter | ۱ | MockClient |
| مرز ۱۲۰٬۰۰۰ / ۱۵٬۰۰۰٬۰۰۰ | واحد | ۲ | `flutter test test/core` |
| انتخاب سکاد با نام/لوگو | واحد | ۲ | `flutter test test/core` |
| پیام رد مبلغ از constants | adapter | ۲ | MockClient |
| ردیف سکاد (`charged`, bank null, paid) | parser | ۳ | fixture |
| تراکنش ۷ ستونی + `grdDetail_N` | parser | ۳ | fixture |
| خروج بدون `hfLogoutSSO` | adapter | ۳ | MockClient |
| ورود واقعی ۸.۱۱.۲.۰ | دستی | ۱ | اپ |
| شارژ تا صفحهٔ تأیید | دستی | ۲ | اپ |
| `btnPay` → درگاه | دستی/گیت | ۲B | probe |

## ۱۰. ریسک‌ها و تصمیم‌های باز

| # | تصمیم/ریسک | پیشنهاد | نیاز به تأیید |
|---|---|---|---|
| ۱ | hotfix تنها یا همراه با شارژ؟ | **hotfix تنها**؛ ورود مسیر اصلی است | کاربر |
| ۲ | کتابخانهٔ RSA | `pointycastle` + `asn1lib` | تیم |
| ۳ | آزمون واقعی `btnPay` | فقط با تأیید و مبلغ حداقلی | کاربر |
| ۴ | تغییر وضعیت `charged` | تا شاهد واقعی، تغییر نده | کاربر/تیم |
| ۵ | CreditTransfer | backlog، نه این انتشار | محصول |
| ۶ | نمایش اطلاعیهٔ ۲۱۴۷ | backlog | محصول |

## ۱۱. برآورد و ترتیب اجرا

| هفته/روز | کار |
|---|---|
| روز ۱ صبح | فاز ۰: branch، baseline، spike PEM، fixture |
| روز ۱ بعدازظهر – روز ۳ | فاز ۱: تست‌ها، `PortalRsaKey`، `cullinan_auth`، تست واقعی |
| روز ۳ | انتشار hotfix A (`2.0.9+32`) |
| روز ۳–۴ | فاز ۲: مرزها، کلیدواژه‌ها، تست‌ها |
| روز ۴ | فاز ۲B (در صورت تأیید) + فاز ۳ fixtureها |
| روز ۵ | انتشار minor B (`2.1.0+33`) + smoke test |

**جمع:** حدود ۵ روز کاری با یک توسعه‌دهنده؛ hotfix در ۲ تا ۳ روز.

## ۱۲. چک‌لیست اجرا

### فاز ۰

- [ ] branch ساخته شد.
- [ ] baseline تست‌ها ثبت شد.
- [ ] نسخهٔ پورتال تأیید شد.
- [ ] PEM واقعی با کتابخانهٔ انتخابی پارس شد.
- [ ] fixture کلید تستی ساخته شد.

### فاز ۱

- [ ] تست قرارداد RSA نوشته شد و fail شد.
- [ ] `textareaValue` + تست اضافه شد.
- [ ] `PortalRsaKey` + تست decrypt اضافه شد.
- [ ] `beginLogin` کلید/فلگ را می‌خواند و قبل از کپچا اعتبارسنجی می‌کند.
- [ ] `completeLogin` فقط در حالت secure رمز می‌کند.
- [ ] fallback قدیمی (`False`) حفظ شد.
- [ ] ورود واقعی موفق شد.
- [ ] تست‌ها و analyze کد اپ سبزند (infoهای `scratch/rsa_spike/` تا حذف spike باقی‌اند).
- [ ] hotfix منتشر شد.

### فاز ۲

- [x] `maxTopUpRial` = ۱۵٬۰۰۰٬۰۰۰.
- [x] تست‌های مرز و پیام عوض شدند.
- [x] `rangeLabel` اضافه شد و پیام adapter از آن می‌آید.
- [x] کلیدواژه‌های سکاد اضافه شدند.
- [x] تست انتخاب سکاد/سداد سبز است.
- [x] شارژ زنده تا صفحهٔ تأیید رفت (و در ۲B با ۲۰۰٬۰۰۰ ریال کامل شد).
- [x] نتیجهٔ `btnPay` (و `charged`) مستند شد.

### فاز ۵

- [x] قرارداد ورود پورتال پس از انتشار بررسی شد (بدون ورود): `8.11.4.0`، `loginSecurtxt=True`، کلید ۲۰۴۸ بیتی و چرخش کلید.
- [x] سلامت انتشار `v3.0.0` (شش asset، `isDraft: false`) و وضعیت CI `master` ثبت شد.
- [x] هر ردیف backlog وضعیت و شرط شروع گرفت.
- [x] گزارش پس از انتشار نوشته شد: [`67_phase5_report.md`](67_phase5_report.md).
- [ ] تصمیم دربارهٔ پایش خودکار قرارداد و کانال هشدار.
- [ ] تصمیم محصولی دربارهٔ انتقال اعتبار و نمایش اطلاعیه/پیام‌ها.
- [ ] رفع خطای از پیش موجود CI در `dart test test/core` (بی‌ارتباط با پورتال).

### فاز ۳ و ۴

- [x] fixture ردیف سکاد اضافه شد.
- [x] fixture تراکنش ۷ ستونی اضافه شد.
- [x] خروج بدون `hfLogoutSSO` تست شد.
- [x] CHANGELOG/version/version.json به‌روز شد.
- [x] build و release انجام شد (`v3.0.0`، run `46428831122`، هر پنج asset + `sha256sums.txt`).
- [x] smoke test نصب تازه سبز شد (Android و Windows؛ جزئیات در گزارش فاز ۴، بخش ۵.۱).

---

**ارجاع‌ها:** [`10_structural-changes.md`](10_structural-changes.md) · [`20_app-impact.md`](20_app-impact.md) · [`30_critical.md`](30_critical.md) · [`40_non-critical.md`](40_non-critical.md) · [`50_uncertain.md`](50_uncertain.md)
