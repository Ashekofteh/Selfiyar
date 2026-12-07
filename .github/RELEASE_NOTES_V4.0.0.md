## سِلفیار نسخه ۴.۰.۰
### Selfiyar v4.0.0 — Security Hardening, Full iOS/Desktop Vault Parity, Stability & DOM Architecture Overhaul

نسخه ۴.۰.۰ یک جهش بنیادی در **امنیت ارتباطات و ذخیره‌سازی**، **یکپارچگی بومی در همه ۵ پلتفرم**، **پایداری چرخه حیات و عیب‌یابی** و **معماری ماژولار کد** سِلفیار است.

### 🔐 امنیت و حفاظت از داده
- **تأیید سخت‌گیرانه TLS سامانه دانشگاه (`nut.uk.ac.ir`):** افزودن زنجیره گواهی رسمی Certum CA در Dart و اندروید (`network_security_config.xml`) به‌صورت fail-closed همراه با ثبت مشخصات غیرحساس خطای TLS (بدون رمز، کوکی یا اطلاعات کاربری).
- **رمزنگاری بومی دسکتاپ و خزانه اختیاری CVV2:** ارتقای ذخیره‌سازی امن در ویندوز، مک و لینوکس با AES-256-GCM متکی بر DPAPI / Keychain / Secret Service، نوشتن سریالی اتمیک با بازیابی `.bak` و انتخاب صریح ذخیرهٔ CVV2.
- **سیاست امن لینک‌های خارجی و مستندات امنیتی:** اعتبارسنجی پیوندهای خروجی در همه پلتفرم‌ها و انتشار راهنمای امنیتی [SECURITY.md](SECURITY.md).

### 📱 پلتفرم‌ها، پایداری و معماری
- **پیاده‌سازی کامل بریج بومی iOS:** پشتیبانی بومی از Keychain، اعلان‌ها، احراز هویت بیومتریک (Face ID / Touch ID)، اشتراک‌گذاری و پیکربندی `AppServices.forIos`.
- **گزارش تشخیصی بدون داده‌های شخصی (No-PII `DiagLog`):** امکان کپی گزارش فنی وضعیت TLS و رخدادها از پنجره «درباره سِلفیار» برای ارسال دقیق خطاها بدون افشای هیچ داده شخصی.
- **مهاجرت کامل پارسر HTML به `package:html`:** جایگزینی Regexهای شکننده با پارسر استاندارد DOM HTML5 و حفظ کارایی بالا با کش `identical` روی صفحات.
- **بازآرایی ماژولار کد (Refactor):** تفکیک `CullinanParser` بر اساس صفحات پورتال، تفکیک `TopUpGatewayScreen` و `HuntScreen` به ماژول‌های مجزا و جداسازی مسئولیت‌های `HomeShell` به هماهنگ‌کننده‌های مستقل (`coordinators`).

---

### 🚀 بسته‌های رسمی این نسخه (All 5 Platforms):
- 📱 **اندروید (Android):** [selfiyar-v4.0.0.apk](https://github.com/Ashekofteh/Selfiyar/releases/download/v4.0.0/selfiyar-v4.0.0.apk)
- 🪟 **ویندوز (Windows Desktop x64):** [selfiyar-v4.0.0-windows-x64.zip](https://github.com/Ashekofteh/Selfiyar/releases/download/v4.0.0/selfiyar-v4.0.0-windows-x64.zip)
- 🍎 **مک (macOS):** [selfiyar-v4.0.0-macos.zip](https://github.com/Ashekofteh/Selfiyar/releases/download/v4.0.0/selfiyar-v4.0.0-macos.zip)
- 🐧 **لینوکس (Linux Desktop x64):** [selfiyar-v4.0.0-linux-x64.tar.gz](https://github.com/Ashekofteh/Selfiyar/releases/download/v4.0.0/selfiyar-v4.0.0-linux-x64.tar.gz)
- 📲 **آی‌او‌اس (Apple iOS):** [selfiyar-v4.0.0-ios.ipa](https://github.com/Ashekofteh/Selfiyar/releases/download/v4.0.0/selfiyar-v4.0.0-ios.ipa)

> ✅ **کدهای بررسی یکپارچگی:** در فایل `sha256sums.txt` همین نسخه در دسترس است.
