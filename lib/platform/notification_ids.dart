/// The notification ids the app posts, and the bands they occupy.
///
/// ## Why one registry
///
/// Android identifies a notification by its id alone: posting an id that is
/// already on screen *replaces* that notification. So two features that pick
/// the same number do not merely look alike — one silently erases the other,
/// and the student never learns the message existed. The hunt outcome and the
/// basket-sale notice did exactly that, both at 4150.
///
/// Every id therefore belongs to one band, and the bands do not touch:
///
/// ```
/// 4001        the hunt's foreground service (posted by HuntService.kt)
/// 4050        the basket-sale notice
/// 4101–4103   reminder digests: lunch, evening, next-week nudge
/// 4150–5149   hunt outcomes, one slot per account
/// 5151–6150   headless hunt refusals, one slot per account
/// 6201–6749   portal notices: a new week, a menu change, each meal's status
/// ```
///
/// A per-account feature reserves [perAccountSlots] ids so two accounts can
/// both report and neither replaces the other; a single-instance feature takes
/// one fixed id.
///
/// `test/platform/notification_ids_test.dart` asserts the bands stay disjoint,
/// so a new notice has to claim a free band instead of quietly landing on one.
library;

abstract final class NotificationIds {
  /// The foreground-service notice, posted by Android's `HuntService`.
  ///
  /// The platform posts it before any Dart side is reachable, so Kotlin owns
  /// the value; this constant mirrors `HuntService.FOREGROUND_ID` and
  /// `NotificationBandTest` (JVM) pins the Kotlin side to it.
  static const int foregroundService = 4001;

  /// The notice posted when a listed meal is sold.
  static const int basketSale = 4050;

  /// The lunch reminder digest.
  static const int reminderLunch = 4101;

  /// The evening (breakfast + dinner) reminder digest.
  static const int reminderEvening = 4102;

  /// The next-week booking nudge.
  static const int reminderNudge = 4103;

  /// The first id of the per-account hunt outcome band.
  static const int huntOutcomeBase = 4150;

  /// The first id of the per-account headless refusal band.
  static const int huntRefusalBase = 5151;

  /// The ids each per-account band reserves per account.
  static const int perAccountSlots = 1000;

  /// The slot [accountId] owns inside a per-account band.
  ///
  /// The remainder is taken **before** the absolute value. `%` keeps the sign
  /// of the dividend, and `abs()` on the extreme negative hash returns that
  /// same negative number — either would put an account's id below its band,
  /// or below zero, where Android still posts it as a notification of its own.
  static int slotFor(String accountId) =>
      (accountId.hashCode % perAccountSlots).abs();

  /// The notice that the coming week's menu has been published.
  static const int menuWeekPublished = 6201;

  /// The notice that a menu or one of its prices changed.
  static const int menuChanged = 6202;

  /// The first id of the per-meal status band.
  static const int mealStatusBase = 6250;

  /// The ids the per-meal status band reserves.
  static const int mealStatusSlots = 500;

  /// The id of the notice that [day]'s [slotIndex] meal was booked or
  /// cancelled.
  ///
  /// Keyed by the meal itself, not by the account: the notice says what
  /// happened to that meal, and posting the same one twice should replace it
  /// rather than stack a second copy. [day] is the Jalali day of the meal
  /// (1–31) and [slotIndex] is 0–2, so the offset stays within the band.
  static int mealStatusId({required int day, required int slotIndex}) =>
      mealStatusBase + (day * 10 + slotIndex) % mealStatusSlots;
}
