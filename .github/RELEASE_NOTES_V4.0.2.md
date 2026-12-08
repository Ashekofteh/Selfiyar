## سِلفیار نسخه ۴.۰.۲
### Selfiyar v4.0.2 — Reliable Consecutive & Retry Android SMS OTP Autofill

نسخه ۴.۰.۲ مشکل از کار افتادن پاپ‌آپ اتوفیل پیامک رمز دوم پویا پس از اولین پرداخت (در حالی که اپلیکیشن باز مانده است) را به‌صورت ریشه‌ای برطرف می‌کند.

### 🐛 رفع مشکل اتوفیل پیامک رمز دوم (Android)
- **رفع انباشت صف Google Play Services و حذف `TIMEOUT`های قدیمی:** جلوگیری از ثبت درخواست‌های تکراری `startSmsUserConsent` در طول یک پرداخت و نادیده‌گرفتن برودکست‌های منقضی‌شده‌ای که پیش‌تر چند میلی‌ثانیه قبل از پیامک رمز جدید باعث قطع‌شدن گیرنده و نمایش ندادن پاپ‌آپ می‌شدند.
- **پشتیبانی از تلاش مجدد درون همان صفحه درگاه:** پس از دریافت اولین رمز دوم، در صورت تغییر کارت ذخیره‌شده، انقضای رمز، خطای کد امنیتی یا درخواست مجدد رمز، شنونده پیامک به‌صورت خودکار دوباره فعال می‌شود.
- **بهبود تشخیص فرم‌ها و دکمه‌های درگاه بانکی:** پشتیبانی از `<iframe>`های هم‌دامنه، پوشش کامل‌تر عبارات فارسی دکمه‌های درخواست رمز پویا (بدون فعال‌سازی اشتباه هنگام لمس دکمه پرداخت/انصراف) و تشخیص ریست یا بارگذاری مجدد فیلد رمز.
- **ایمن‌سازی چرخه حیات جلسات پرداخت:** ایزوله‌کردن هر جلسه پرداخت با توکن اختصاصی تا بسته شدن تأخیری صفحه قبلی روی پرداخت جدید اثر نگذارد، حفظ پیامک/دیالوگ معوق هنگام بازگشت از احراز هویت بیومتریک و افزودن watchdog برای جلوگیری از قفل‌شدن وضعیت دیالوگ.

---

### 🚀 بسته‌های رسمی این نسخه (All 5 Platforms):
- 📱 **اندروید (Android):** [selfiyar-v4.0.2.apk](https://github.com/Ashekofteh/Selfiyar/releases/download/v4.0.2/selfiyar-v4.0.2.apk)
- 🪟 **ویندوز (Windows Desktop x64):** [selfiyar-v4.0.2-windows-x64.zip](https://github.com/Ashekofteh/Selfiyar/releases/download/v4.0.2/selfiyar-v4.0.2-windows-x64.zip)
- 🍎 **مک (macOS):** [selfiyar-v4.0.2-macos.zip](https://github.com/Ashekofteh/Selfiyar/releases/download/v4.0.2/selfiyar-v4.0.2-macos.zip)
- 🐧 **لینوکس (Linux x64):** [selfiyar-v4.0.2-linux-x64.tar.gz](https://github.com/Ashekofteh/Selfiyar/releases/download/v4.0.2/selfiyar-v4.0.2-linux-x64.tar.gz)
- 📲 **آی‌او‌اس (Apple iOS):** [selfiyar-v4.0.2-ios.ipa](https://github.com/Ashekofteh/Selfiyar/releases/download/v4.0.2/selfiyar-v4.0.2-ios.ipa)

> ✅ **کدهای بررسی یکپارچگی:** در فایل `sha256sums.txt` همین نسخه در دسترس است.
