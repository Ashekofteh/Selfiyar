## سِلفیار نسخه ۳.۰.۳
### Selfiyar v3.0.3 — Sadad Referer preservation after Sekaad handoff

این نسخه مشکل خطای «آدرس هدایت شده برای پرداخت، در محدوده آدرس های اعلام شده از طرف پذیرنده نمی باشد» هنگام هدایت از درگاه سکاد به سداد را برطرف می‌کند.

### 🛠 اصلاحات

- **حفظ هدر `Referer` در ریدایرکت‌های `GET` سداد:** حذف `onNavigationRequest` از سطح پلاگین `webview_flutter_android` (که ناوبری‌های `GET` را با `loadUrl()` بدون `Referer` بازنویسی می‌کرد) و انتقال مسدودسازی امن اسکیماهای غیر وب (`intent://`، `tel:` و مشابه) به متد بومی `SafeRenderProcessWebViewClient.shouldOverrideUrlLoading`.
- **جلوگیری از ارسال تکراری فرم ترمینال سکاد:** تنظیم تاخیر جایگزین هنگام فعال بودن `autoSubmit` در مسیر `/terminal` تا فرم درگاه بانکی فقط یک بار توسط مرورگر ارسال شود.

---

### 🚀 بسته‌های رسمی این نسخه (All 5 Platforms):
- 📱 **اندروید (Android):** [selfiyar.apk](https://github.com/Ashekofteh/Selfiyar/releases/download/v3.0.3/selfiyar.apk)
- 🪟 **ویندوز (Windows Desktop x64):** [selfiyar-windows-x64.zip](https://github.com/Ashekofteh/Selfiyar/releases/download/v3.0.3/selfiyar-windows-x64.zip)
- 🍎 **مک (macOS):** [selfiyar-macos.zip](https://github.com/Ashekofteh/Selfiyar/releases/download/v3.0.3/selfiyar-macos.zip)
- 🐧 **لینوکس (Linux Desktop x64):** [selfiyar-linux-x64.tar.gz](https://github.com/Ashekofteh/Selfiyar/releases/download/v3.0.3/selfiyar-linux-x64.tar.gz)
- 📲 **آی‌او‌اس (Apple iOS):** [selfiyar-ios.ipa](https://github.com/Ashekofteh/Selfiyar/releases/download/v3.0.3/selfiyar-ios.ipa)

> ✅ **کدهای بررسی یکپارچگی:** در فایل `sha256sums.txt` همین نسخه در دسترس است.
