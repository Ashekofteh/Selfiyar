# موارد حیاتی

## خلاصه

در نسخهٔ `8.11.2.0` فقط **یک** مورد وجود دارد که اپ را عملاً از کار می‌اندازد: **ورود با رمزنگاری RSA**. اپ همچنان نام کاربری و گذرواژه را plaintext در `txtUsername`/`txtPassword` می‌فرستد، اما پورتال اکنون فقط ciphertext رمزنگاری‌شده با کلید عمومی `publicKeytxt` را می‌پذیرد. نتیجه این است که هیچ ورودی موفق نمی‌شود و در پی آن هیچ‌کدام از قابلیت‌های وابسته به نشست (رزرو، سبد، شارژ، تراکنش، فیش) قابل استفاده نیست.

## ۱. ورود با RSA شکسته است

### شاهد

**صفحهٔ ورود، قبل و بعد:**

| فیلد | `8.10.27.1` | `8.11.2.0` |
|---|---|---|
| `loginSecurtxt` | `False` | `True` |
| `publicKeytxt` | `pubTxt` | `-----BEGIN PUBLIC KEY-----…` (RSA 2048-bit) |
| `CanSaveloginPasstxt` | `True` | `True` |
| `txtUsername` / `txtPassword` | plaintext | ciphertext base64 |
| `txtUsernamePlain` / `txtPasswordPlain` | plaintext | plaintext (فقط برای ورودی مرورگر) |

مسیر شاهد: `scratch/portal_live/out/audit1129/00_login.html` و مقایسه با `scratch/portal_live/out/00_login.html`.

**آزمون رفتاری** (`scratch/portal_live/probe_login_exact.py`):

| بدنه | نتیجه | خطا |
|---|---|---|
| plaintext (قرارداد قدیمی) | ❌ رد | «خطا در دریافت اطلاعات کاربر» |
| RSA ciphertext، بدنهٔ دقیق اپ (بدون فلگ‌ها و فیلدهای plain، با فاصلهٔ انتهایی `btnLogin`) | ✅ قبول | — |
| RSA + `txtUsernamePlain`/`txtPasswordPlain` خالی | ✅ قبول | — |
| RSA + `loginSecurtxt`/`publicKeytxt` | ✅ قبول | — |

یعنی برای اصلاح، **فقط رمزنگاری** لازم است؛ ارسال `loginSecurtxt`/`publicKeytxt`/فیلدهای plain اجباری نیست.

**کد اپ:**

- `lib/adapter/cullinan/cullinan_auth.dart:92-93` — plaintext:

  ```dart
  'txtUsername': username,
  'txtPassword': password,
  ```

- `lib/adapter/cullinan/cullinan_auth.dart:46-53` — `_PendingLogin` فقط viewstate و session را نگه می‌دارد؛ کلید عمومی ذخیره نمی‌شود.
- `lib/adapter/cullinan/cullinan_auth.dart:107-110` — خطای پورتال درست تشخیص داده می‌شود و `LoginRejectedException` می‌دهد؛ مشکل در تشخیص نیست، در بدنهٔ ارسالی است.

### چرا حیاتی است

- ورود دستی، ورود خودکار هنگام شروع، و بازیابی نشست همگی از `completeLogin` می‌گذرند.
- بدون نشست، `rejectIfBounced` در همهٔ نواحی (`cullinan_forms.dart:50-54`) به `LoginRejectedException` می‌رسد و اپ هیچ صفحهٔ داده‌ای را بارگذاری نمی‌کند.
- برخلاف تغییرهای دیگر، این مورد **مسیر اصلی** را می‌بندد، نه یک قابلیت جانبی.

### اصلاح دقیق

#### ۱. افزودن وابستگی رمزنگاری

`pubspec.yaml:34-46` هیچ کتابخانهٔ RSA ندارد. یکی از این‌ها را اضافه کنید:

- **`basic_utils`** (ساده‌ترین؛ `CryptoUtils.rsaPublicKeyFromPem` + `pointycastle` را همراه دارد)، یا
- **`pointycastle` + `asn1lib`** (سبک‌تر از نظر API سطح بالا، اما پارس SPKI دستی‌تر است)، یا
- **`encrypt`** (`RSAKeyParser().parse(pem)` + `Encrypter(RSA(...))`).

پیشنهاد برنامهٔ اجرا: `pointycastle` + `asn1lib` (بخش ۴٫۳ از [`60_remediation-plan.md`](60_remediation-plan.md))؛ اگر `basic_utils` را انتخاب کردید، `CryptoUtils.rsaEncrypt` آن بدون padding است و باید `PKCS1Encoding` را خودتان بزنید. `encrypt` هم گزینهٔ سوم است.

#### ۲. خواندن کلید عمومی در `beginLogin`

`hiddenFieldValue` فقط `<input>` را می‌خواند (`lib/transport/html_parsing.dart:166-178`) و کلید در `<textarea name="publicKeytxt">` است. یک helper تازه لازم است:

```dart
/// Extracts the text of a <textarea> by name or id.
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

سپس در `cullinan_auth.dart:46-53`:

```dart
// هر دو کنترل <textarea> هستند، نه <input>؛ پس hiddenFieldValue کار نمی‌کند.
final publicKeyPem = textareaValue(response.body, 'publicKeytxt');
final secureLogin = textareaValue(response.body, 'loginSecurtxt') == 'True';

_pendingLogins[accountId] = _PendingLogin(
  viewState: hiddenFieldValue(response.body, '__VIEWSTATE'),
  viewStateGenerator: hiddenFieldValue(response.body, '__VIEWSTATEGENERATOR'),
  sessionId: sessionId,
  publicKeyPem: publicKeyPem,
  secureLogin: secureLogin,
);
```

`_PendingLogin` باید دو فیلد `publicKeyPem` و `secureLogin` بگیرد.

#### ۳. رمزنگاری در `completeLogin`

```dart
import 'dart:convert';

import 'package:basic_utils/basic_utils.dart'; // CryptoUtils
import 'package:pointycastle/export.dart'; // RSAEngine, PKCS1Encoding, ...

String _encryptForPortal(String pem, String value) {
  final publicKey = CryptoUtils.rsaPublicKeyFromPem(pem); // RSAPublicKey
  final engine = PKCS1Encoding(RSAEngine())
    ..init(true, PublicKeyParameter<RSAPublicKey>(publicKey));
  final cipher = engine.process(utf8.encode(value));
  return base64.encode(cipher);
}
```

اگر `basic_utils` را نمی‌خواهید، `pointycastle` + `asn1lib` هم کافی است؛ فقط پارس SPKI دستی‌تر می‌شود. `encrypt` هم گزینهٔ سوم است و پارس PEM را خودش انجام می‌دهد.

و در بدنه (`cullinan_auth.dart:84-95`):

```dart
final secure = pending?.secureLogin ?? false;
final key = pending?.publicKeyPem ?? '';
if (secure && key.isNotEmpty) {
  body['txtUsername'] = _encryptForPortal(key, username);
  body['txtPassword'] = _encryptForPortal(key, password);
} else {
  // پورتال قدیمی یا صفحهٔ بدون کلید: رفتار قبلی
  body['txtUsername'] = username;
  body['txtPassword'] = password;
}
```

نکات:

- `base64.encode` استاندارد است؛ `Uri.encodeQueryComponent` در `http_transport.dart:447-452` کاراکترهای `+`، `/` و `=` را درست percent-encode می‌کند. پس نیازی به base64 URL-safe نیست.
- `PKCS1Encoding` همان چیزی است که JSEncrypt استفاده می‌کند؛ **نه OAEP**.
- کلید را در هر `beginLogin` از صفحهٔ تازه بخوانید؛ hardcode نکنید (ممکن است بچرخد).
- اگر `secureLogin=True` است اما کلید خالی/نامعتبر است، **به plaintext برنگردید**؛ یک خطای فارسی روشن بدهید (مثلاً «کلید امنیتی ورود از سمت سامانه دریافت نشد. دوباره تلاش کنید.»). fallback plaintext فقط برای پورتال قدیمی (`secureLogin=False`) مجاز است.
- `txtUsernamePlain`/`txtPasswordPlain` را نفرستید؛ آزمون نشان داد لازم نیستند.
- `btnLogin` را با همان مقدار `'ورود سمت سرور '` نگه دارید؛ آزمون با همین مقدار موفق بود.

#### ۴. به‌روزرسانی مدل و تست‌ها

- `_PendingLogin` در `cullinan_auth.dart:178-193` دو فیلد تازه می‌گیرد.
- تست تازه در `test/adapter/cullinan/` (فایل فعلی `cullinan_auth_test.dart` وجود ندارد):
  - یک PEM ثابت و یک جفت‌کلید تستی؛
  - HTML ورود با `loginSecurtxt=True` و `publicKeytxt`؛
  - assert کند `txtUsername`/`txtPassword` base64 معتبرند، با plaintext برابر نیستند، و با کلید خصوصی تستی به مقدار اصلی decrypt می‌شوند.
- تست منفی: `loginSecurtxt=True` + کلید خالی → باید خطای روشن بدهد و هیچ‌وقت plaintext نفرستد.
- تست سازگاری: `loginSecurtxt=False` (پورتال قدیمی) → باید مثل قبل plaintext بفرستد.
- تست خطای پورتال: پاسخ با `lblLoginError` → `LoginRejectedException` با همان پیام.

### معیار پذیرش

1. ورود با حساب واقعی روی `8.11.2.0` موفق می‌شود و به `Reservation.aspx` می‌رسد.
2. بدنهٔ ارسالی هیچ‌جا نام کاربری/گذرواژهٔ plaintext ندارد.
3. گذرواژهٔ اشتباه همچنان خطای پورتال («خطا در دریافت اطلاعات کاربر» یا مشابه) را نشان می‌دهد، نه crash.
4. کپچا و قید نشست (`ASP.NET_SessionId` + viewstate) مثل قبل کار می‌کند.
5. ورود خودکار/بازیابی نشست هنگام شروع اپ کار می‌کند.
6. هیچ کلید خصوصی یا گذرواژه‌ای در لاگ‌ها نوشته نمی‌شود.

### ریسک‌ها و نکات

| ریسک | کاهش |
|---|---|
| چرخش کلید عمومی | خواندن `publicKeytxt` در هر `beginLogin`؛ عدم hardcode |
| newline/space در PEM | `trim()` و پارسر PEM کتابخانه |
| base64 و form encoding | استفاده از `base64.encode` استاندارد + `Uri.encodeQueryComponent` موجود |
| پلتفرم وب | `pointycastle`/`basic_utils` pure Dart هستند؛ `dart:io` لازم نیست |
| تست‌های غیرقطعی | جفت‌کلید ثابت تستی، نه کلید واقعی پورتال |
| fallback ناامن | فقط وقتی `loginSecurtxt=False` است؛ در حالت `True` هرگز plaintext |

### ارجاع‌ها

- `lib/adapter/cullinan/cullinan_auth.dart:23-60` — `beginLogin`
- `lib/adapter/cullinan/cullinan_auth.dart:62-118` — `completeLogin`
- `lib/adapter/cullinan/cullinan_auth.dart:178-193` — `_PendingLogin`
- `lib/transport/html_parsing.dart:166-178` — `hiddenFieldValue` (فقط input)
- `lib/transport/http_transport.dart:447-452` — form encoding
- `pubspec.yaml:34-46` — وابستگی‌ها
- `scratch/portal_live/out/audit1129/00_login.html` — صفحهٔ ورود جدید
- `scratch/portal_live/probe_login_exact.py` — آزمون بدنهٔ دقیق

> **برنامهٔ اجرا:** [`60_remediation-plan.md`](60_remediation-plan.md) — فازبندی، تست‌ها، معیار پذیرش و چک‌لیست.
