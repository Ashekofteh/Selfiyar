## سِلفیار نسخه ۳.۰.۲
### Selfiyar v3.0.2 — Direct bank gateway bridge & OTP autofill stability

این نسخه تجربهٔ پرداخت بانکی و پایداری درج خودکار رمز پویا در اندروید را بهبود می‌دهد.

### 🛠 اصلاحات

- **عبور خودکار و نامحسوس از صفحات میانی سکاد:** مراحل میانی `services.sekaad.ir` و `pay.sekaad.ir` پیش از ورود به درگاه بانک و هنگام بازگشت از بانک به‌صورت خودکار و در پس‌زمینه طی می‌شوند تا بدون نمایش صفحات میانی و شمارش معکوس، مستقیماً به درگاه بانک و سپس به برنامه منتقل شوید؛ همچنین زمان‌سنج بازگشت پورتال در برابر رویدادهای زودهنگام `onPageFinished` اصلاح شد.
- **رفع کرش دریافت خودکار رمز پویا در پرداخت‌های متوالی اندروید:** مدیریت ایمن خروج رندر WebView (`onRenderProcessGone`)، ماشین وضعیت نسل‌بندی‌شده برای SMS User Consent، همگام‌سازی ارسال رمز با `onPostResume()`، لغو امن Autofill و صفحه‌کلید پیش از باز شدن دیالوگ پیامک، پاک‌سازی کامل WebView هنگام خروج از صفحه پرداخت و جلوگیری از بازشدن هم‌زمان چند جریان پرداخت اضافه شد.

---

### 🚀 بسته‌های رسمی این نسخه (All 5 Platforms):
- 📱 **اندروید (Android):** [selfiyar.apk](https://github.com/Ashekofteh/Selfiyar/releases/download/v3.0.2/selfiyar.apk)
- 🪟 **ویندوز (Windows Desktop x64):** [selfiyar-windows-x64.zip](https://github.com/Ashekofteh/Selfiyar/releases/download/v3.0.2/selfiyar-windows-x64.zip)
- 🍎 **مک (macOS):** [selfiyar-macos.zip](https://github.com/Ashekofteh/Selfiyar/releases/download/v3.0.2/selfiyar-macos.zip)
- 🐧 **لینوکس (Linux Desktop x64):** [selfiyar-linux-x64.tar.gz](https://github.com/Ashekofteh/Selfiyar/releases/download/v3.0.2/selfiyar-linux-x64.tar.gz)
- 📲 **آی‌او‌اس (Apple iOS):** [selfiyar-ios.ipa](https://github.com/Ashekofteh/Selfiyar/releases/download/v3.0.2/selfiyar-ios.ipa)

> ✅ **کدهای بررسی یکپارچگی:** در فایل `sha256sums.txt` همین نسخه در دسترس است.
