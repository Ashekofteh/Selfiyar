import Flutter
import LocalAuthentication
import Security
import UIKit
import UserNotifications
import WebKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var platformChannel: SelfiyarIosPlatformChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SelfiyarPlatformChannel") {
      platformChannel = SelfiyarIosPlatformChannel(messenger: registrar.messenger())
    }
  }
}

private final class SelfiyarIosPlatformChannel: NSObject {
  private let channel: FlutterMethodChannel
  private let credentialsService = "ir.ac.uk.bahonar_nut.credentials"
  private let vaultService = "ir.ac.uk.bahonar_nut.vault"
  private let defaultsSuiteName = "ir.ac.uk.bahonar_nut.store"
  private lazy var defaults: UserDefaults = UserDefaults(suiteName: defaultsSuiteName) ?? .standard

  init(messenger: FlutterBinaryMessenger) {
    self.channel = FlutterMethodChannel(
      name: "ir.ac.uk.bahonar_nut/platform",
      binaryMessenger: messenger
    )
    super.init()
    self.channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]

    switch call.method {
    // --- secure credential store (Keychain) ---
    case "secureRead":
      guard let accountId = args?["accountId"] as? String else {
        result(FlutterError(code: "INVALID_ARGS", message: "Missing accountId", details: nil))
        return
      }
      guard
        let data = keychainRead(service: credentialsService, account: accountId),
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let studentId = obj["studentId"] as? String,
        let password = obj["password"] as? String
      else {
        result(nil)
        return
      }
      result(["studentId": studentId, "password": password])

    case "secureWrite":
      guard
        let accountId = args?["accountId"] as? String,
        let studentId = args?["studentId"] as? String,
        let password = args?["password"] as? String,
        let data = try? JSONSerialization.data(withJSONObject: [
          "studentId": studentId,
          "password": password,
        ])
      else {
        result(FlutterError(code: "INVALID_ARGS", message: "Invalid secureWrite payload", details: nil))
        return
      }
      if keychainWrite(service: credentialsService, account: accountId, data: data) {
        result(nil)
      } else {
        result(FlutterError(code: "KEYCHAIN_ERROR", message: "Failed to store credentials", details: nil))
      }

    case "secureDelete":
      guard let accountId = args?["accountId"] as? String else {
        result(FlutterError(code: "INVALID_ARGS", message: "Missing accountId", details: nil))
        return
      }
      keychainDelete(service: credentialsService, account: accountId)
      result(nil)

    case "secureList":
      result(keychainListAccounts(service: credentialsService))

    // --- secure string store (Keychain) ---
    case "secureReadString":
      guard let key = args?["key"] as? String else {
        result(FlutterError(code: "INVALID_ARGS", message: "Missing key", details: nil))
        return
      }
      guard
        let data = keychainRead(service: vaultService, account: key),
        let value = String(data: data, encoding: .utf8)
      else {
        result(nil)
        return
      }
      result(value)

    case "secureWriteString":
      guard
        let key = args?["key"] as? String,
        let value = args?["value"] as? String,
        let data = value.data(using: .utf8)
      else {
        result(FlutterError(code: "INVALID_ARGS", message: "Invalid secureWriteString payload", details: nil))
        return
      }
      if keychainWrite(service: vaultService, account: key, data: data) {
        result(nil)
      } else {
        result(FlutterError(code: "KEYCHAIN_ERROR", message: "Failed to store secure string", details: nil))
      }

    case "secureDeleteString":
      guard let key = args?["key"] as? String else {
        result(FlutterError(code: "INVALID_ARGS", message: "Missing key", details: nil))
        return
      }
      keychainDelete(service: vaultService, account: key)
      result(nil)

    // --- biometric authentication ---
    case "authenticateBiometric":
      let reason = (args?["reason"] as? String) ?? "تأیید هویت برای استفاده از اطلاعات کارت بانکی"
      authenticateBiometric(reason: reason, result: result)

    // --- plain store (UserDefaults suite) ---
    case "plainReadString":
      guard let key = args?["key"] as? String else {
        result(nil)
        return
      }
      result(defaults.string(forKey: key))

    case "plainWriteString":
      guard let key = args?["key"] as? String else {
        result(FlutterError(code: "INVALID_ARGS", message: "Missing key", details: nil))
        return
      }
      if let value = args?["value"] as? String {
        defaults.set(value, forKey: key)
      } else {
        defaults.removeObject(forKey: key)
      }
      result(nil)

    case "plainReadInt":
      guard let key = args?["key"] as? String else {
        result(nil)
        return
      }
      guard
        let raw = defaults.object(forKey: key),
        let number = raw as? NSNumber,
        CFGetTypeID(number) != CFBooleanGetTypeID()
      else {
        result(nil)
        return
      }
      result(number.int64Value)

    case "plainWriteInt":
      guard
        let key = args?["key"] as? String,
        let number = args?["value"] as? NSNumber
      else {
        result(FlutterError(code: "INVALID_ARGS", message: "Invalid plainWriteInt payload", details: nil))
        return
      }
      defaults.set(number.int64Value, forKey: key)
      result(nil)

    case "plainReadBool":
      guard let key = args?["key"] as? String else {
        result(nil)
        return
      }
      guard
        let raw = defaults.object(forKey: key),
        let number = raw as? NSNumber,
        CFGetTypeID(number) == CFBooleanGetTypeID()
      else {
        result(nil)
        return
      }
      result(number.boolValue)

    case "plainWriteBool":
      guard
        let key = args?["key"] as? String,
        let value = args?["value"] as? Bool
      else {
        result(FlutterError(code: "INVALID_ARGS", message: "Invalid plainWriteBool payload", details: nil))
        return
      }
      defaults.set(value, forKey: key)
      result(nil)

    case "plainRemove":
      if let key = args?["key"] as? String {
        defaults.removeObject(forKey: key)
      }
      result(nil)

    case "plainKeys":
      let domain = defaults.persistentDomain(forName: defaultsSuiteName) ?? [:]
      result(Array(domain.keys))

    // --- URL launching ---
    case "openUrl":
      guard
        let urlString = args?["url"] as? String,
        isAllowedExternalUrl(urlString),
        let url = URL(string: urlString)
      else {
        result(FlutterError(code: "INVALID_URL", message: "Only http/https URLs are allowed", details: nil))
        return
      }
      DispatchQueue.main.async {
        UIApplication.shared.open(url, options: [:]) { _ in
          result(nil)
        }
      }

    // --- WebView cookies ---
    case "setWebViewCookies":
      guard
        let urlString = args?["url"] as? String,
        let url = URL(string: urlString),
        let host = url.host,
        !host.isEmpty,
        let cookies = args?["cookies"] as? [String: String]
      else {
        result(false)
        return
      }
      let clearFirst = (args?["clearFirst"] as? Bool) ?? true
      setWebViewCookies(host: host, cookies: cookies, clearFirst: clearFirst, result: result)

    // --- Notifications & alarms ---
    case "notificationPermission":
      UNUserNotificationCenter.current().getNotificationSettings { settings in
        let granted: Bool
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
          granted = true
        default:
          granted = false
        }
        DispatchQueue.main.async { result(granted) }
      }

    case "requestNotificationPermission":
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
        DispatchQueue.main.async { result(granted) }
      }

    case "postNotification":
      guard
        let id = args?["id"] as? Int,
        let title = args?["title"] as? String,
        let body = args?["body"] as? String
      else {
        result(FlutterError(code: "INVALID_ARGS", message: "Invalid postNotification payload", details: nil))
        return
      }
      let content = UNMutableNotificationContent()
      content.title = title
      content.body = body
      content.sound = .default
      if let deepLink = args?["deepLink"] as? String {
        content.userInfo = ["deepLink": deepLink]
      }
      let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.1, repeats: false)
      let request = UNNotificationRequest(
        identifier: "selfiyar.notice.\(id)",
        content: content,
        trigger: trigger
      )
      UNUserNotificationCenter.current().add(request) { _ in
        DispatchQueue.main.async { result(nil) }
      }

    case "cancelNotification":
      if let id = args?["id"] as? Int {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["selfiyar.notice.\(id)"])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["selfiyar.notice.\(id)"])
      }
      result(nil)

    case "scheduleAlarm":
      guard
        let requestCode = args?["requestCode"] as? Int,
        let triggerNumber = args?["triggerAtMillis"] as? NSNumber
      else {
        result(FlutterError(code: "INVALID_ARGS", message: "Invalid scheduleAlarm payload", details: nil))
        return
      }
      let triggerSeconds = (triggerNumber.doubleValue / 1000.0) - Date().timeIntervalSince1970
      let interval = max(1.0, triggerSeconds)
      let content = UNMutableNotificationContent()
      content.title = "سِلفیار"
      content.body = "یادآور زمانبندی‌شده سِلفیار"
      content.sound = .default
      if let payload = args?["payload"] as? String {
        content.userInfo = ["payload": payload]
      }
      let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
      let request = UNNotificationRequest(
        identifier: "selfiyar.alarm.\(requestCode)",
        content: content,
        trigger: trigger
      )
      UNUserNotificationCenter.current().add(request) { _ in
        DispatchQueue.main.async { result(nil) }
      }

    case "cancelAlarm":
      if let requestCode = args?["requestCode"] as? Int {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["selfiyar.alarm.\(requestCode)"])
      }
      result(nil)

    // --- Sharing & SMS ---
    case "shareText":
      let text = (args?["text"] as? String) ?? ""
      let title = args?["title"] as? String
      DispatchQueue.main.async { [weak self] in
        guard let topVc = self?.topViewController() else {
          UIPasteboard.general.string = text
          result(nil)
          return
        }
        let activity = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        if let title = title {
          activity.setValue(title, forKey: "subject")
        }
        if let popover = activity.popoverPresentationController {
          popover.sourceView = topVc.view
          popover.sourceRect = CGRect(
            x: topVc.view.bounds.midX,
            y: topVc.view.bounds.midY,
            width: 0,
            height: 0
          )
          popover.permittedArrowDirections = []
        }
        topVc.present(activity, animated: true) {
          result(nil)
        }
      }

    case "sendSms":
      let text = (args?["text"] as? String) ?? ""
      let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
      DispatchQueue.main.async {
        if let smsUrl = URL(string: "sms:&body=\(encoded)"),
           UIApplication.shared.canOpenURL(smsUrl) {
          UIApplication.shared.open(smsUrl, options: [:]) { _ in
            result(nil)
          }
        } else {
          UIPasteboard.general.string = text
          result(nil)
        }
      }

    // --- Android-only methods handled gracefully ---
    case "pendingDeliveries", "pendingRequests":
      result([String]())

    case "clearPendingDeliveries",
         "clearPendingRequests",
         "getInitialDeepLink",
         "reminderSyncFinished",
         "scheduleHuntAlarm",
         "cancelHuntAlarm",
         "startHuntService",
         "stopHuntService",
         "stopSmsUserConsent",
         "cleanupPaymentWebView":
      result(nil)

    case "canScheduleExactAlarms",
         "requestExactAlarmPermission",
         "isIgnoringBatteryOptimizations",
         "requestIgnoreBatteryOptimizations":
      result(true)

    case "startSmsUserConsent", "protectWebViewRenderer":
      result(false)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func authenticateBiometric(reason: String, result: @escaping FlutterResult) {
    let context = LAContext()
    var authError: NSError?
    if !context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) {
      if let nsErr = authError,
         nsErr.domain == LAError.errorDomain,
         let code = LAError.Code(rawValue: nsErr.code),
         (code == .passcodeNotSet || code == .biometryNotAvailable) {
        result(true)
      } else {
        result(false)
      }
      return
    }
    context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
      DispatchQueue.main.async {
        result(success)
      }
    }
  }

  private func setWebViewCookies(
    host: String,
    cookies: [String: String],
    clearFirst: Bool,
    result: @escaping FlutterResult
  ) {
    DispatchQueue.main.async {
      let store = WKWebsiteDataStore.default().httpCookieStore
      let applyCookies = {
        let group = DispatchGroup()
        for (name, value) in cookies where !name.trimmingCharacters(in: .whitespaces).isEmpty {
          let props: [HTTPCookiePropertyKey: Any] = [
            .domain: host,
            .path: "/",
            .name: name,
            .value: value,
            .secure: "TRUE",
            HTTPCookiePropertyKey("SameSite"): "None",
          ]
          if let cookie = HTTPCookie(properties: props) {
            group.enter()
            store.setCookie(cookie) {
              group.leave()
            }
          }
        }
        group.notify(queue: .main) {
          result(true)
        }
      }

      if clearFirst {
        store.getAllCookies { existing in
          let group = DispatchGroup()
          for cookie in existing {
            group.enter()
            store.delete(cookie) {
              group.leave()
            }
          }
          group.notify(queue: .main) {
            applyCookies()
          }
        }
      } else {
        applyCookies()
      }
    }
  }

  private func isAllowedExternalUrl(_ rawUrl: String) -> Bool {
    guard !rawUrl.isEmpty else { return false }
    let forbidden: Set<Character> = ["\"", "'", "`", "\\", "<", ">", "|", "^"]
    for scalar in rawUrl.unicodeScalars {
      if scalar.value <= 0x20 || scalar.value == 0x7F {
        return false
      }
    }
    for ch in rawUrl where forbidden.contains(ch) {
      return false
    }
    guard
      let components = URLComponents(string: rawUrl),
      let scheme = components.scheme?.lowercased(),
      (scheme == "http" || scheme == "https"),
      let host = components.host,
      !host.isEmpty,
      components.user == nil,
      components.password == nil,
      URL(string: rawUrl) != nil
    else {
      return false
    }
    return true
  }

  private func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let keyWindow = scenes
      .flatMap { $0.windows }
      .first(where: { $0.isKeyWindow })
      ?? scenes.flatMap { $0.windows }.first
    var current = keyWindow?.rootViewController
    while let presented = current?.presentedViewController {
      current = presented
    }
    return current
  }

  private func keychainRead(service: String, account: String) -> Data? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status == errSecSuccess else { return nil }
    return item as? Data
  }

  private func keychainWrite(service: String, account: String, data: Data) -> Bool {
    keychainDelete(service: service, account: account)
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
  }

  private func keychainDelete(service: String, account: String) {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    SecItemDelete(query as CFDictionary)
  }

  private func keychainListAccounts(service: String) -> [String] {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecReturnAttributes as String: true,
      kSecMatchLimit as String: kSecMatchLimitAll,
    ]
    var items: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &items)
    guard status == errSecSuccess, let list = items as? [[String: Any]] else {
      return []
    }
    return list.compactMap { $0[kSecAttrAccount as String] as? String }
  }
}
