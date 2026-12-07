/// Status, account selection, activation, and live monitoring cards for the hunt UI.
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../../../../core/auth/account.dart';
import '../../../../core/hunt/hunt_config.dart';
import '../../../../core/hunt/hunt_notify.dart' show mealSlotPersian;
import '../../../../core/hunt/hunt_schedule.dart';
import '../../../../core/hunt/hunt_success.dart';
import '../../../../core/hunt/snipe.dart';
import '../../../../core/meal/models.dart';
import '../../../../core/shared/persian.dart';
import '../../../../core/shared/time.dart';
import '../../../theme/theme.dart';
import '../../../theme/widgets.dart';

/// Returns a human-friendly relative label for [target] relative to [today],
/// such as "امروز", "فردا", or "پس‌فردا".
String? relativeDayTag(DateTime target, DateTime? today) {
  if (today == null) return null;
  final targetDay = DateTime.utc(target.year, target.month, target.day);
  final currentDay = DateTime.utc(today.year, today.month, today.day);
  final diff = targetDay.difference(currentDay).inDays;
  if (diff == 0) return 'امروز';
  if (diff == 1) return 'فردا';
  if (diff == 2) return 'پس‌فردا';
  return null;
}

/// Displays the details of the last successful basket snipe purchase:
/// dish name, dining hall, purchase price in Toman, and meal slot + date.
class LastHuntSuccessCard extends StatelessWidget {
  const LastHuntSuccessCard({
    super.key,
    required this.success,
    this.onDismiss,
  });

  final HuntSuccess success;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.check_circle_rounded,
                  color: isDark ? AppColors.closingDark : AppColors.closing,
                  size: 24,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'شکار موفق',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
                if (onDismiss != null)
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    tooltip: 'بستن',
                    visualDensity: VisualDensity.compact,
                    onPressed: onDismiss,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            _infoRow(
              context,
              label: 'غذای خریداری‌شده',
              value: success.dishName,
              icon: Icons.restaurant_rounded,
            ),
            const SizedBox(height: 8),
            _infoRow(
              context,
              label: 'سلف سرویس',
              value: success.hallName,
              icon: Icons.storefront_rounded,
            ),
            const SizedBox(height: 8),
            _infoRow(
              context,
              label: 'قیمت پرداختی',
              value: formatTomanPersian(success.priceRial),
              icon: Icons.payments_outlined,
            ),
            const SizedBox(height: 8),
            _infoRow(
              context,
              label: 'وعده و تاریخ',
              value:
                  '${mealSlotPersian(success.slot)} • ${formatPersianDate(success.date)}',
              icon: Icons.calendar_today_rounded,
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(
    BuildContext context, {
    required String label,
    required String value,
    required IconData icon,
  }) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Text(
          '$label: ',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// The row of chips that picks the account the hunt targets.
class HuntAccountPicker extends StatelessWidget {
  const HuntAccountPicker({
    super.key,
    required this.accounts,
    required this.activeId,
    required this.onChanged,
    this.balanceFor,
  });

  final List<SavedAccount> accounts;
  final AccountId activeId;
  final void Function(AccountId) onChanged;
  final int? Function(AccountId)? balanceFor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.switch_account_outlined,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  'شکار برای حساب:',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final account in accounts) ...[
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: ChoiceChip(
                        avatar: CircleAvatar(
                          radius: 12,
                          backgroundColor: account.id == activeId
                              ? theme.colorScheme.primary
                              : theme.colorScheme.surfaceContainerHighest,
                          child: Text(
                            account.resolvedName.isNotEmpty
                                ? account.resolvedName.characters.first
                                : '؟',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: account.id == activeId
                                  ? theme.colorScheme.onPrimary
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        label: Text(
                          balanceFor?.call(account.id) != null
                              ? '${account.resolvedName} • ${formatTomanPersian(balanceFor!(account.id)!)}'
                              : account.resolvedName,
                        ),
                        selected: account.id == activeId,
                        onSelected: (selected) {
                          if (selected) onChanged(account.id);
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The opt-in activation switch card with projected cost and schedule preview.
class HuntEnabledCard extends StatelessWidget {
  const HuntEnabledCard({
    super.key,
    required this.config,
    required this.isRunning,
    required this.schedule,
    required this.onChanged,
    this.enableRefusal,
    this.onTopUp,
    this.today,
  });

  final HuntConfig config;
  final bool isRunning;
  final HuntScheduleResult? schedule;
  final void Function(HuntConfig) onChanged;
  final String? enableRefusal;
  final VoidCallback? onTopUp;
  final DateTime? today;

  bool get isOpenNow => schedule?.isOpenNow ?? false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final projected = config.projectedRequests();
    final start = _startText();

    final subtitle = config.enabled
        ? (start == null
              ? 'این شکار روشن است.'
              : 'این شکار روشن است و $start به‌طور خودکار شروع می‌شود.')
        : 'شکار خاموش است. تا آن را روشن نکنید، شکاری اجرا نمی‌شود.';

    final String activeSubtitle;
    if (isOpenNow) {
      activeSubtitle = config.enabled
          ? 'این شکار روشن است و بازه زمانی آن همین حالا باز است، '
                'پس بیدرنگ شروع می‌شود.'
          : 'بازه زمانی این شکار هم‌اکنون باز است؛ '
                'با روشن کردن، شکار بیدرنگ شروع می‌شود.';
    } else {
      activeSubtitle = subtitle;
    }

    return SectionCard(
      title: 'فعال‌سازی شکار',
      subtitle: activeSubtitle,
      trailing: Switch(
        value: config.enabled,
        onChanged: (value) => onChanged(config.copyWith(enabled: value)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                config.enabled
                    ? Icons.play_circle_outline
                    : Icons.pause_circle_outline,
                size: 20,
                color: config.enabled
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  config.enabled
                      ? 'با روشن بودن، برنامه در بازه زمانی مشخص‌شده به‌طور خودکار '
                            'جست‌وجو می‌کند و در صورت یافتن، غذا را می‌خرد.'
                      : 'روشن کردن این گزینه به معنی اجازه خرید خودکار است.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          if (config.enabled &&
              start == null &&
              !isOpenNow &&
              _noScheduleReason().isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              _noScheduleReason(),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (enableRefusal != null) ...[
            const SizedBox(height: 10),
            HuntBanner(
              icon: Icons.error_outline,
              text: enableRefusal!,
              background: theme.colorScheme.errorContainer,
              foreground: theme.colorScheme.onErrorContainer,
            ),
            if (onTopUp != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.tonalIcon(
                  onPressed: onTopUp,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('افزایش اعتبار'),
                ),
              ),
            ],
          ],
          const SizedBox(height: 10),
          Text(
            'هزینه تقریبی این شکار در بازه فعلی: '
            '${projected < 0 ? 'نامحدود (با حداکثر سرعت پاسخ‌دهی سرور)' : '${toPersianDigits(projected)} درخواست'}',
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: config.rate.needsRiskAcknowledgement
                  ? theme.colorScheme.error
                  : theme.colorScheme.onSurface,
            ),
          ),
          if (isRunning) ...[
            const SizedBox(height: 6),
            Text(
              'یک شکار هم‌اکنون در حال اجراست.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  String? _startText() {
    final result = schedule;
    if (result == null) return null;
    if (!result.isScheduled) return null;

    final wakeAt = result.schedule!.wakeAtUtc;
    final local = wakeAt.add(ServerClock.portalUtcOffset);
    final formatted = formatPersianDate(local);
    final rel = relativeDayTag(local, today);
    final dateStr = rel != null ? '$formatted ($rel)' : formatted;

    return 'در ساعت ${formatClockTimePersian(local.hour, local.minute)} '
        'در $dateStr';
  }

  String _noScheduleReason() {
    final result = schedule;
    if (result == null) {
      return 'زمان شروع خودکار هنوز مشخص نشده است.';
    }

    switch (result.status) {
      case HuntScheduleStatus.disabled:
        return '';
      case HuntScheduleStatus.noTargetDate:
        return 'برای شروع خودکار، ابتدا تاریخ این وعده را انتخاب کنید.';
      case HuntScheduleStatus.mealNotServed:
        return 'این وعده در این تاریخ ارائه نمی‌شود، پس شکاری برای آن معنا '
            'ندارد.';
      case HuntScheduleStatus.windowPassed:
        return 'بازه زمانی این شکار گذشته است. برای شروع خودکار، تاریخ یا '
            'بازه را تغییر دهید.';
      case HuntScheduleStatus.windowOpen:
        return 'بازه زمانی این شکار هم‌اکنون باز است. برای شروع خودکار، '
            'تاریخ این وعده را تغییر دهید.';
      case HuntScheduleStatus.windowInvalid:
        return 'بازه زمانی معتبر نیست: ساعت پایان باید پس از ساعت شروع '
            'باشد.';
      case HuntScheduleStatus.clockUnsynced:
        return 'ساعت سرور همگام نشده است، پس زمان شروع خودکار مشخص نیست.';
      case HuntScheduleStatus.scheduled:
        return '';
    }
  }
}

/// The peak distribution window banner for a meal slot.
class HuntPeakNote extends StatelessWidget {
  const HuntPeakNote({super.key, required this.slot});

  final MealSlot slot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final peak = distributionWindows[slot]!;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.5),
      ),
      child: Row(
        children: [
          Icon(Icons.bolt, size: 20, color: theme.colorScheme.secondary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'بازه اوج ${mealSlotPersian(slot)}: '
              '${formatClockTimePersian(peak.start.hour, peak.start.minute)}'
              ' تا '
              '${formatClockTimePersian(peak.end.hour, peak.end.minute)}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.secondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A coloured message block shown inside hunt cards.
class HuntBanner extends StatelessWidget {
  const HuntBanner({
    super.key,
    required this.icon,
    required this.text,
    required this.background,
    required this.foreground,
  });

  final IconData icon;
  final String text;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: background,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: foreground),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(color: foreground),
            ),
          ),
        ],
      ),
    );
  }
}

/// A live status card shown while a hunt is actively running.
class LiveHuntMonitorCard extends StatefulWidget {
  const LiveHuntMonitorCard({
    super.key,
    required this.status,
    required this.config,
    this.onStop,
  });

  final SnipeRunStatus? status;
  final HuntConfig config;
  final VoidCallback? onStop;

  @override
  State<LiveHuntMonitorCard> createState() => _LiveHuntMonitorCardState();
}

class _LiveHuntMonitorCardState extends State<LiveHuntMonitorCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnimation;
  Timer? _relativeTimeTicker;

  static bool get _isInTest => Platform.environment.containsKey('FLUTTER_TEST');

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    if (!_isInTest) {
      _pulseController.repeat(reverse: true);
    } else {
      _pulseController.value = 1.0;
    }
    _pulseAnimation = CurvedAnimation(
      parent: _pulseController,
      curve: Curves.easeInOut,
    );

    if (!_isInTest) {
      _relativeTimeTicker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _relativeTimeTicker?.cancel();
    super.dispose();
  }

  String _formatRelativeTime(DateTime? time) {
    if (time == null) return 'در صف بررسی...';
    final diff = DateTime.now().toUtc().difference(time);
    final sec = diff.isNegative ? 0 : diff.inSeconds;
    if (sec < 2) return 'همین لحظه';
    if (sec < 60) return '${toPersianDigits(sec)} ثانیه پیش';
    final min = diff.inMinutes;
    return '${toPersianDigits(min)} دقیقه پیش';
  }

  String _formatClockTime(DateTime time) {
    final local = time.toLocal();
    final h = toPersianDigits(local.hour.toString().padLeft(2, '0'));
    final m = toPersianDigits(local.minute.toString().padLeft(2, '0'));
    final s = toPersianDigits(local.second.toString().padLeft(2, '0'));
    return '$h:$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final pollCount = widget.status?.pollCount ?? 0;
    final lastPollAt = widget.status?.lastPollAt;
    final lastError = widget.status?.lastError;

    final borderColor = isDark
        ? const Color(0xFF2E7D32).withValues(alpha: 0.6)
        : const Color(0xFF81C784);
    final cardBg = isDark ? const Color(0xFF132219) : const Color(0xFFF1F8F3);

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: (isDark ? Colors.black : Colors.green).withValues(
              alpha: 0.08,
            ),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AnimatedBuilder(
                animation: _pulseAnimation,
                builder: (context, _) {
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(
                        width: 14 + 10 * _pulseAnimation.value,
                        height: 14 + 10 * _pulseAnimation.value,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.green.withValues(
                            alpha: 0.35 * (1.0 - _pulseAnimation.value * 0.6),
                          ),
                        ),
                      ),
                      Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(0xFF2E7D32),
                        ),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'پایش زنده شکار غذا',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: isDark
                            ? const Color(0xFFA5D6A7)
                            : const Color(0xFF1B5E20),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'سرویس شکار فعال و در حال رصد ظرفیت‌های آزاد شده است',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF1B5E20)
                      : const Color(0xFFE8F5E9),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isDark
                        ? const Color(0xFF81C784)
                        : const Color(0xFF4CAF50),
                    width: 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.flash_on,
                      size: 14,
                      color: Color(0xFF2E7D32),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'فعال',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: isDark
                            ? const Color(0xFFA5D6A7)
                            : const Color(0xFF1B5E20),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _buildMetricTile(
                  context,
                  icon: Icons.radar_rounded,
                  iconColor: isDark
                      ? const Color(0xFFA5D6A7)
                      : const Color(0xFF2E7D32),
                  title: '${toPersianDigits(pollCount)} بار',
                  subtitle: 'تعداد استعلام',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildMetricTile(
                  context,
                  icon: Icons.access_time_rounded,
                  iconColor: theme.colorScheme.primary,
                  title: _formatRelativeTime(lastPollAt),
                  subtitle: lastPollAt != null
                      ? _formatClockTime(lastPollAt)
                      : 'آخرین بررسی',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildMetricTile(
                  context,
                  icon: Icons.speed_rounded,
                  iconColor: theme.colorScheme.tertiary,
                  title:
                      'هر ${toPersianDigits(widget.config.rate.peakInterval.inSeconds)} ثانیه',
                  subtitle: 'ریتم بررسی',
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (lastError != null && lastError.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: Colors.amber.shade700.withValues(alpha: 0.5),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 18,
                    color: Colors.amber.shade800,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'پاسخ سامانه: $lastError (در حال تلاش مجدد...)',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: isDark
                            ? Colors.amber.shade200
                            : Colors.amber.shade900,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: _isInTest ? 0.5 : null,
                minHeight: 4,
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
                color: isDark
                    ? const Color(0xFF81C784)
                    : const Color(0xFF2E7D32),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'در حال ارسال درخواست استعلام به سامانه دانشگاه و جستجوی ظرفیت آزاد...',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 11,
              ),
            ),
          ],
          if (widget.onStop != null) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                onPressed: widget.onStop,
                style: FilledButton.styleFrom(
                  backgroundColor: theme.colorScheme.errorContainer.withValues(
                    alpha: 0.8,
                  ),
                  foregroundColor: theme.colorScheme.onErrorContainer,
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.stop_rounded, size: 18),
                label: const Text(
                  'توقف سریع شکار',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMetricTile(
    BuildContext context, {
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? theme.colorScheme.surface : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20, color: iconColor),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              title,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 10,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
