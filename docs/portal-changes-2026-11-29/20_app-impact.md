# اثر تغییرات پورتال بر اپ

## خلاصه

از میان همهٔ تغییرات، فقط **ورود** به‌خاطر RSA شکسته است. شارژ و لیست پرداخت با یک درگاه همچنان کار می‌کنند، اما سقف مبلغ و نام درگاه در کد قدیمی مانده‌اند. تراکنش‌ها، رزرو، سبد خرید/فروش، فیش فراموشی و خروج از حساب هیچ تغییر رفتاری ندارند. صفحهٔ انتقال اعتبار و آپلود تصویر نظرسنجی قابلیت‌های تازه‌اند که اپ اصلاً پوشش نمی‌دهد.

## جدول اثر

| # | فایل:خط | چه چیزی می‌شکند / تغییر می‌کند | شدت |
|---|---|---|---|
| ۱ | `lib/adapter/cullinan/cullinan_auth.dart:92-93` | `txtUsername`/`txtPassword` plaintext فرستاده می‌شوند؛ پورتال ۸.۱۱.۲.۰ فقط ciphertext RSA را می‌پذیرد. ورود همیشه با «خطا در دریافت اطلاعات کاربر» رد می‌شود. | **حیاتی** |
| ۲ | `lib/adapter/cullinan/cullinan_auth.dart:46-53` | `_PendingLogin` فقط `viewState`/`viewStateGenerator`/`sessionId` را نگه می‌دارد؛ کلید عمومی `publicKeytxt` خوانده و ذخیره نمی‌شود. | **حیاتی** (بخشی از اصلاح #۱) |
| ۳ | `lib/core/finance/top_up.dart:31` | `maxTopUpRial = 5000000` در حالی که پورتال تا `15000000` می‌پذیرد. مبالغ ۵٬۰۰۰٬۰۰۱ تا ۱۵٬۰۰۰٬۰۰۰ ریال بی‌دلیل در سمت اپ رد می‌شوند. | غیرحیاتی (محدودیت کارکردی) |
| ۴ | `lib/core/finance/top_up.dart:293-296` | `_stableGatewayKeywords` فقط `سداد`/`sadad` را می‌شناسد؛ درگاه فعلی «سکاد» است. با یک درگاه، `banks.length <= 1` آن را برمی‌گرداند و فعلاً بی‌اثر است؛ با دو درگاه، fallback بی‌صدا اولی را انتخاب می‌کند. | غیرحیاتی / نهفته |
| ۵ | `lib/adapter/cullinan/cullinan_top_up.dart:143` | پیام خطای سقف مبلغ هنوز «بیشترین ۵۰۰٬۰۰۰ تومان» است؛ سقف واقعی ۱٬۵۰۰٬۰۰۰ تومان شده. | غیرحیاتی (متن گمراه‌کننده) |
| ۶ | `lib/adapter/cullinan/cullinan_top_up.dart:71-98` | پارس درگاه با `cphMain_dataLstBank_imgBankLogo_N` و `lblBankTitle_N` هنوز با صفحهٔ جدید می‌خواند؛ نام تازه «صندوق رفاه دانشجویان (سکاد)» و لوگوی `Swf.jpg` بدون مشکل خوانده می‌شوند. | بی‌اثر |
| ۷ | `lib/adapter/cullinan/cullinan_parser.dart:1965-1990` | وضعیت پرداخت از آیکون خوانده می‌شود؛ ردیف سکاد `Accept16.png` دارد، پس `paid` تشخیص داده می‌شود. پیام `charged` و بانک `-` فقط نمایش را خام می‌کنند. | بی‌اثر / جزئی |
| ۸ | `lib/adapter/cullinan/cullinan_parser.dart:1766-1831` | گرید تراکنش‌ها هنوز ۷ ستون دارد؛ `imgDetail_N` و `grdDetail_N` ساختار پارسر را عوض نمی‌کنند. | بی‌اثر |
| ۹ | `lib/transport/http_transport.dart:65` | `looksLikeLoginPage` به وجود `txtUsernamePlain` وابسته است؛ این کنترل هنوز در صفحهٔ ورود هست. | بی‌اثر |
| ۱۰ | `lib/adapter/cullinan/cullinan_forms.dart:50-54` | `rejectIfBounced` از همان `looksLikeLoginPage` استفاده می‌کند؛ رفتار bounce تغییر نکرده. | بی‌اثر |
| ۱۱ | `lib/adapter/cullinan/cullinan_auth.dart:120-134` | `refresh` فقط یک GET احرازشده به `Reservation.aspx` می‌زند؛ صفحهٔ رزرو همچنان همان سه گرید را دارد. | بی‌اثر |
| ۱۲ | `lib/adapter/cullinan/cullinan_client.dart:245` | `beginTopUp` فقط به `CullinanTopUp` واگذار می‌کند؛ مسیر و کنترل‌ها عوض نشده‌اند. | بی‌اثر |
| ۱۳ | `lib/adapter/cullinan/cullinan_forms.dart:21-31` | مسیرهای `Reservation`، `FoodBasket`، `MyCullinan`، `ePay`، `ForgotReceipt` همه هنوز معتبرند. | بی‌اثر |
| ۱۴ | `pubspec.yaml:34-46` | هیچ وابستگی رمزنگاری RSA (`pointycastle`، `basic_utils`، `encrypt`) وجود ندارد؛ اصلاح #۱ نیاز به افزودن یکی دارد. | **پیش‌نیاز اصلاح حیاتی** |
| ۱۵ | `test/core/finance/top_up_test.dart:13-18` | تست‌ها سقف `5,000,000` را تأیید می‌کنند؛ اگر سقف به‌روز شود، این تست‌ها باید عوض شوند. | غیرحیاتی (تست) |
| ۱۶ | `test/adapter/cullinan/` | تست مستقیمی برای بدنهٔ ورود `CullinanAuth` وجود ندارد؛ برای RSA باید تست تازه اضافه شود. | پیش‌نیاز اصلاح حیاتی |

## اثر به تفکیک ناحیه

### احراز هویت (`CullinanAuth`)

**وضعیت: شکسته.**

`beginLogin` صفحهٔ ورود را می‌گیرد و فقط `__VIEWSTATE` و `__VIEWSTATEGENERATOR` و `ASP.NET_SessionId` را نگه می‌دارد (`cullinan_auth.dart:23-60`). کلید عمومی `publicKeytxt` نه خوانده می‌شود و نه جایی ذخیره می‌شود. `completeLogin` بدنهٔ زیر را می‌سازد (`cullinan_auth.dart:84-96`):

```dart
final body = <String, String>{
  '__VIEWSTATE': pending?.viewState ?? '',
  '__VIEWSTATEGENERATOR': pending?.viewStateGenerator ?? '',
  '__VIEWSTATEENCRYPTED': '',
  '__EVENTTARGET': '',
  '__EVENTARGUMENT': '',
  'txtUsername': username,
  'txtPassword': password,
  'btnLogin': 'ورود سمت سرور ',
};
```

پورتال این بدنه را با `lblLoginError = «خطا در دریافت اطلاعات کاربر»` برمی‌گرداند و `completeLogin` هم به‌درستی `LoginRejectedException` می‌دهد (`cullinan_auth.dart:107-110`). نتیجه: ورود دستی، ورود خودکار هنگام شروع، و هر مسیری که به نشست تازه نیاز دارد شکست می‌خورد.

**نکتهٔ مهم:** آزمون با بدنهٔ دقیق اپ نشان داد که ارسال `loginSecurtxt`/`publicKeytxt`/`txtUsernamePlain`/`txtPasswordPlain` **لازم نیست**؛ فقط ciphertext شدن دو فیلد کافی است. همچنین فاصلهٔ انتهایی `btnLogin` مشکلی ایجاد نمی‌کند.

### شارژ اعتبار (`CullinanTopUp` + `top_up.dart`)

**وضعیت: کار می‌کند، با دو ناهم‌راستایی.**

- **درگاه:** صفحهٔ جدید یک درگاه دارد: «صندوق رفاه دانشجویان (سکاد)» با `Swf.jpg`. پارسر `_topUpBanks` با همان regex قبلی آن را می‌خواند و `bank.id` را `ctl00$cphMain$dataLstBank$ctl00$imgBankLogo` می‌سازد. پروب مبلغ+بانک به صفحهٔ تأیید با `btnPay` رسید. بنابراین قدم اول سالم است.
- **سقف:** `maxTopUpRial = 5000000` هنوز در کد است و `TopUpAmount.isValid` مبالغ بالاتر را رد می‌کند (`top_up.dart:104-117`). پورتال تا `15000000` را می‌پذیرد. این یک محدودیت کارکردی است، نه شکستن مسیر.
- **پیام:** متن خطای `beginTopUp` هنوز سقف قدیمی را می‌گوید (`cullinan_top_up.dart:141-145`).
- **قدم نهایی:** `beginTopUp` بعد از کلیک `btnPay` فقط هدر `Location` را می‌خواند (`cullinan_top_up.dart:147-174`). اگر سکاد به‌جای `302` با فرم یا JS به درگاه برود، این قدم می‌شکند. آزمایش نشده است.

### لیست پرداخت (`parseTopUpPayments`)

**وضعیت: کار می‌کند.**

ردیف سکاد ۱۰ سلول دارد، اما پارسر فقط ۰..۷ را می‌خواند و سلول ۷ پیام است. آیکون `Accept16.png` → `paid`. بانک `-` → `null`. پیام `charged` ناشناخته است اما چون آیکون موفق است، وضعیت درست می‌ماند. اگر UI پیام خام را نشان دهد، کاربر «charged» می‌بیند؛ این cosmetic است.

`imgbtnVerify`های فعال هنوز وجود دارند؛ کاهش تعدادشان فقط به‌خاطر دو ردیف تازه در بالای لیست و خارج‌شدن دو ردیف قدیمی است. استعلام همچنان قابل استفاده است.

### تراکنش‌ها (`parseTransactions`)

**وضعیت: بدون تغییر.**

گرید اصلی هنوز ۷ ستون دارد. `imgDetail_N` فقط یک آیکون داخل ردیف است و `grdDetail_N` همان زیرگریدی است که پارسر از قبل باز می‌کند. هیچ ستونی جابه‌جا نشده و هیچ کنترلی حذف نشده است.

### رزرو، سبد خرید/فروش، فیش فراموشی

**وضعیت: بدون تغییر ساختاری.**

- `Reservation.aspx` همان سه گرید `grdReservationBreakfast/Lunch/Dinner` و همان `btnSave*`ها را دارد. تغییر آیکون‌های `imgStaus_N` فقط دادهٔ روزانه است.
- `FoodBasketBuy.aspx` همان `grdFoodBasketReservation`، `chkReserve`، `drpFood`، `btnSave` را دارد. `__LASTFOCUS` فیلد استاندارد ASP.NET است و به فرم اپ مربوط نیست.
- `FoodBasketSale.aspx` همان کنترل‌ها را دارد.
- `ForgotReceipt.aspx` همان دو مرحله و همان کنترل‌ها را دارد.
- `CafeteriaReservation.aspx` از قبل هم پشتیبانی نمی‌شد.

### خروج از حساب

**وضعیت: بدون تغییر رفتاری.**

اپ postback `ctl00$logout` را بدون `hfLogoutSSO` می‌فرستد. آزمون نشان داد هم app-style (بدون `hfLogoutSSO`) و هم browser-style (با آن) کاربر را خارج می‌کنند. مودال جدید فقط سمت مرورگر است.

### پیام‌ها، اطلاعیه‌ها، نظرسنجی، انتقال اعتبار

**وضعیت: خارج از پوشش اپ.**

اپ صفحهٔ `MyMessage.aspx` را نمی‌خواند، نظرسنجی ندارد، و انتقال اعتبار را پشتیبانی نمی‌کند. این‌ها قابلیت‌های تازهٔ پورتال‌اند، نه شکستن قابلیت‌های موجود.

## اثر روی تست‌ها

- `test/core/finance/top_up_test.dart:13-18` سقف `5,000,000` را assert می‌کند. اگر `maxTopUpRial` به `15,000,000` تغییر کند، این تست باید عوض شود.
- هیچ تستی بدنهٔ واقعی `CullinanAuth.completeLogin` را با HTML صفحهٔ ورود بررسی نمی‌کند. برای RSA باید یک تست تازه با PEM ثابت و assert روی `txtUsername`/`txtPassword` (base64 و غیرplain) اضافه شود.
- تست‌های `top_up_write_path_test.dart` HTML ثابت با درگاه/ردیف قدیمی دارند؛ برای سکاد و پیام `charged` بهتر است یک fixture تازه اضافه شود، هرچند پارسر فعلی با آن کار می‌کند.

## نتیجه

| ناحیه | اثر | اقدام لازم |
|---|---|---|
| ورود | شکسته | رمزنگاری RSA (حیاتی) |
| شارژ | کار می‌کند | به‌روزرسانی سقف/پیام (غیرحیاتی) |
| لیست پرداخت | کار می‌کند | نمایش بانک/پیام (اختیاری) |
| تراکنش | بدون تغییر | هیچ |
| رزرو/سبد/فیش | بدون تغییر | هیچ |
| خروج | بدون تغییر | هیچ |
| انتقال اعتبار/نظرسنجی/پیام | پوشش‌نشده | قابلیت تازه، خارج از این اصلاح |
