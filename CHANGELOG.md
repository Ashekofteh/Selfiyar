# Changelog

All notable changes to **Selfiyar (سِلفیار)** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [4.0.2] - 2026-12-09

### Fixed
- **Consecutive & Retry Android SMS OTP Autofill:** eliminated duplicate `startSmsUserConsent(null)` queueing in Google Play Services by reusing fresh active consent sessions (`force: false`) across gateway page loads, card autofill taps, OTP button clicks, and app resume events.
- **Stale `TIMEOUT` Broadcast Protection (`SmsConsentState` & `MainActivity`):** switched to monotonic `SystemClock.elapsedRealtime()` timing, ignored stale `CommonStatusCodes.TIMEOUT` broadcasts arriving from earlier orphaned GMS requests before start acknowledgement or `< 4 min`, and kept `smsVerificationReceiver` registered on timeout so trailing `SUCCESS` broadcasts arriving milliseconds later are not dropped.
- **Same-Session OTP Retry & Gateway JS Detection:** replaced `_receivedOtp == null` re-arm guards in `TopUpGatewayScreen` with an explicit `_awaitingOtp` flag; expanded `gateway_js_scripts.dart` to recurse into same-origin `<iframe>`s, cover additional Persian dynamic-OTP button labels while excluding pay/cancel controls, and detect fresh/cleared payment forms (`payment_form_ready`).
- **Gateway & Receiver Lifecycle Race Guards:** scoped `PlatformBridge` callbacks in `TopUpCoordinator` by session token so delayed `dispose()` on a popping route cannot stop a new session's receiver, verified `wasCurrent` in `onActivityResult` before unregistering, preserved deferred `pendingConsentIntent` / `pendingOtpMessage` across in-session starts, and added a 4-second dialog-launch watchdog against silently dropped `startActivityForResult` calls.

## [4.0.1] - 2026-12-09

### Added & Changed
- **One-Tap Direct Batch Booking Flow:** tapping the batch reserve button (`رزرو گروهی`) in `ReservationsScreen` now opens `BatchBookingSheet` directly pre-populated with all `bookable` meals of the displayed week, replacing the two-step multi-select mode and bottom summary bar.
- **Per-Meal Removal, Slot Filters & Undo Restore:** added a remove button (`حذف از لیست رزرو گروهی`) on each meal row inside `BatchBookingSheet` with real-time total price and balance deficit updates, quick meal-slot filter chips (`صبحانه` / `ناهار` / `شام`) to exclude or restore an entire slot in one tap, an inline undo strip (`بازگردانی`) preserving prior dish/hall choices, and an empty-state `بازگردانی همه وعده‌ها` action.

### Fixed & Added
- **On-Demand Per-Hall Dish Loading:** dynamically fetches and caches missing `drpFood` options (`fetchHallOptions` / `loadHallOptions`) per `AccountId` in `menuStore` when switching dining halls in `BookingSheet`, `MealDetailSheet`, and `BatchBookingSheet`, with generation-guarded stale-response protection.

## [4.0.0] - 2026-12-07

### Security
- **Hardened Portal TLS (`nut.uk.ac.ir`):** bundles official Certum DV TLS G2 R39 & Certum Trusted Root CA anchors across Dart (`portal_tls.dart`) and Android (`network_security_config.xml` + `@raw/certum_uk_ca`), enforces fail-closed certificate validation (`badCertificateCallback` never trusts unverified chains), and captures PII-free SHA-256 diagnostics only on TLS rejection.
- **Native Desktop Vault & Encrypted Storage:** upgrades desktop `FileSecureStore` and `FilePlainStore` with OS-backed encryption (Windows DPAPI, macOS Keychain, Linux Secret Service via `AES-256-GCM`), transparent migration of legacy stores, serialized writes with `.bak` crash recovery, and explicit opt-in CVV2 persistence controls.
- **Android Hardening & Safe External URL Policy:** adds explicit `data_extraction_rules.xml` / backup exclusions, `ExternalUrlPolicy.kt` (`https` + whitelisted host enforcement), and cross-platform `url_launcher.dart` sanitization.
- **Publishable `SECURITY.md`:** documents the application threat model, storage guarantees, and coordinated vulnerability reporting.

### Added & Platform
- **Full Native iOS Bridge & Factory Wiring:** implements native Keychain storage, UserNotifications, Face ID / Touch ID biometric gate, native share sheet, URL validation, and `AppServices.forIos` wiring inside `ios/Runner/AppDelegate.swift` and `lib/platform/platform_services.dart`.
- **PII-Free Diagnostic Report (`DiagLog`):** captures bounded sanitized runtime/TLS telemetry exposed from the "درباره سِلفیار" dialog (`copy` button) without student IDs, passwords, cookies, or card PAN/CVV2 values.

### Fixed
- **State, Concurrency, Lifecycle & Hunt Robustness:** resolves async `dispose()` races, per-account hunt state/cooldown isolation (`hunt_optimization_test.dart`, `hunt_state_isolation_test.dart`), stale menu/balance edge cases, and startup/background entrypoint resilience (`SelfiyarApp` lifecycle tests).

### Changed (Architecture)
- **Standards-Compliant DOM HTML Parser (`package:html`):** replaces regex HTML table/form/option scraping in `lib/transport/html_parsing.dart` with `package:html` DOM parsing + bounded 32-entry `identical()` cache (maintaining ZWNJ preservation and sub-7ms full-basket parsing speed).
- **Modular Codebase Decomposition:** splits `CullinanParser` by portal page (`lib/adapter/cullinan/parsers/`), extracts `TopUpGatewayScreen` sub-modules (`gateway_url_rules.dart`, `gateway_js_scripts.dart`, `bank_card_vault_sheet.dart`), extracts `HuntScreen` widget cards (`lib/ui/features/hunt/widgets/`), and decomposes `HomeShell` into focused coordinators (`lib/ui/shell/coordinators/`).

## [3.0.5] - 2026-12-07

### Fixed
- **Per-account bookable menu isolation:** stores, persists (`menus.bookable.by_account`), refreshes, and resolves bookable meal menus strictly per `AccountId` so multi-account users with differing university dining tariffs (e.g. subsidized vs. senior/non-dormitory rates) or halls never overwrite or display each other's prices across the reservations table, booking sheet, batch booking, edit/cancel flows, or hunt market load.
- **Stale per-hall price cache invalidation:** drops outdated `optionsByHall` cache entries whenever dish names or prices change on the portal, and cleans up persisted menu entries when an account is removed.

### Changed
- **Price range display in reservations table:** meals with multiple options at differing prices now display a clear two-line range (`از ... تومان` / `تا ... تومان`) instead of showing only the lowest price.

## [3.0.4] - 2026-12-07

### Fixed
- **Automatic expired-session recovery across all workflows:** transparently restores persisted session cookies, serializes and coalesces concurrent per-account re-authentication (`reauthenticate`), retries silent auto-CAPTCHA misreads, and propagates `LoginRejectedException` instead of swallowing session expiry in forgot-card receipt requests, Food Basket sale listing/removal, weekly menu pagination, top-up gateway handoff & payment verification, portal transaction sync, and hunt claim/reconciliation.
- **Consecutive Android OTP autofill prompt:** refreshes SMS User Consent readiness cleanly after payment navigation/completion (`onPostResume` & fresh start without false stale rejection) so second and subsequent back-to-back payments reliably receive the one-tap OTP popup.

### Changed
- **Versioned release artifact filenames:** release builds now embed the release version tag in all multi-platform package names (`selfiyar-v3.0.4.apk`, `selfiyar-v3.0.4-windows-x64.zip`, `selfiyar-v3.0.4-linux-x64.tar.gz`, `selfiyar-v3.0.4-macos.zip`, `selfiyar-v3.0.4-ios.ipa`).

## [3.0.3] - 2026-12-06

### Fixed
- **Sadad redirect Referer preservation after Sekaad handoff:** removes `NavigationDelegate.onNavigationRequest` interception in `webview_flutter_android` (which re-invoked `loadUrl()` without `Referer` on main-frame `GET` forms such as `sadad.shaparak.ir/VPG/Purchase`), moves non-web scheme blocking (`intent://`, `tel:`, `mailto:`, etc.) into `SafeRenderProcessWebViewClient.shouldOverrideUrlLoading`, and avoids duplicate `/terminal` form submission when `autoSubmit` is present.

## [3.0.2] - 2026-12-06

### Fixed
- **Bypass Sekaad intermediate UI during top-up:** automatically bridges `services.sekaad.ir` and `pay.sekaad.ir` entry and post-payment return steps behind an inline transition view so students go straight to the bank gateway and straight back into the app, and fixes the premature return fallback timer triggered by pre-navigation `onPageFinished` callbacks.
- **Consecutive Android OTP autofill crash:** hardens WebView renderer-crash handling (`onRenderProcessGone`), generation-guarded SMS User Consent dispatch after `onPostResume()`, Autofill/IME cancellation before opening the consent dialog, sequential WebView controller initialization/teardown, and top-up flow re-entrancy guards so multiple back-to-back payments with OTP autofill succeed reliably.

## [3.0.1] - 2026-12-02

### Fixed
- **Balance after a successful hunt:** the purchase is now debited immediately and the portal is re-read, and opening the app from the success notification refreshes it too, so the accounts, reservations and hunt screens no longer show the pre-hunt figure.

## [3.0.0] - 2026-11-30

### Changed
- **Major version bump:** the portal moved login to RSA and 2.x clients can no longer sign in, so this release is versioned 3.0.0 instead of the planned 2.1.0 minor. The unreleased 2.0.9 hotfix is folded into this single release.

### Fixed
- **Login to portal 8.11.2.0:** `txtUsername` and `txtPassword` are now encrypted with RSA PKCS#1 v1.5 when the portal advertises `loginSecurtxt=True`. The legacy plaintext path is preserved when `loginSecurtxt=False`, missing or invalid keys produce clear Persian errors, and an unknown security flag never falls back to plaintext.
- **Top-up upper bound:** the cap is raised from 5,000,000 to 15,000,000 Rial, and the refusal message is derived from the shared range constants instead of a hardcoded amount.
- **Sakad gateway:** the portal's «صندوق رفاه دانشجویان (سکاد)» gateway is detected by title and logo before Sadad, which stays as a fallback for older portal pages.

### Tests
- Regression fixtures lock Sakad `charged` rows, 7-column transactions with `imgDetail_N` sub-grids, and logout without `hfLogoutSSO`.

## [1.0.0] - 2026-11-01

### Added
- **Official Stable Release:** First non-beta production release supporting Android, iOS, Windows, macOS, and Linux.
- **Smart Background Food Basket Monitor:** Autonomous 15-minute periodic monitor that tracks active basket listings with zero battery drain when idle, automatic distribution cutoff detection, and instant Persian notifications when a meal is sold.
- **Multi-Account Hunt Picker:** Instant account switching within the Hunt screen, preserving independent configurations, target dates, and meal schedules for each student account.
- **Context-Aware Hunt Action Button:** Intelligent bottom action button adapting between immediate execution, automatic scheduling, schedule cancellation, and expiration alerts based on the meal's time window.
- **Dedicated Meal Reminder Screen:** Rich reminder view with direct deep-linking from system notifications.
- **Automatic SQL Server Deadlock Recovery:** Transient error classification and exponential backoff retry mechanism for university server database deadlocks.

### Fixed
- **Two-Step Food Basket Sale:** Implemented complete WebForms postback lifecycle (`btnFoodReload` followed by `btnFoodSell` and `btnCancel`), ensuring listings reliably register on the Cullinan portal.
- **Receipt Code Locking:** Disabled receipt issuance while a meal is listed in the Food Basket to prevent invalid portal voucher states.
- **Pre-Cancellation Sale Check:** Validated current reservation state before cancelling sale listings to notify users if a meal was already purchased.

### Changed
- Refactored repository structure to international open-source standards with streamlined root files, clean CI/CD workflows, and zero analyzer warnings.
