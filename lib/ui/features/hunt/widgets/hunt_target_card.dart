/// Target date, meal slot, start day, and time window pickers for the hunt UI.
library;

import 'package:flutter/material.dart';

import '../../../../core/hunt/hunt_config.dart';
import '../../../../core/hunt/hunt_notify.dart' show mealSlotPersian;
import '../../../../core/hunt/hunt_schedule.dart';
import '../../../../core/meal/models.dart';
import '../../../../core/shared/persian.dart';
import '../../../../core/shared/service_calendar.dart';
import '../../../../core/shared/time.dart';
import '../../../theme/jalali_date_picker.dart';
import '../../../theme/widgets.dart';
import 'hunt_status_cards.dart';

export 'hunt_status_cards.dart' show relativeDayTag;

/// The target date, with a picker over the dates the portal will still serve.
class HuntDateRow extends StatelessWidget {
  const HuntDateRow({
    super.key,
    required this.date,
    required this.dates,
    required this.slot,
    required this.onChanged,
    this.today,
  });

  final DateTime? date;
  final List<DateTime> dates;
  final MealSlot slot;
  final DateTime? today;
  final void Function(DateTime?) onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final String dateDisplay;
    if (date == null) {
      dateDisplay = 'انتخاب کنید';
    } else {
      final formatted = formatPersianDate(date!);
      final tag = relativeDayTag(date!, today);
      dateDisplay = tag != null ? '$formatted ($tag)' : formatted;
    }

    return InkWell(
      onTap: () async {
        const calendar = ServiceCalendar();
        if (dates.isEmpty) return;

        final first = dates.first;
        final last = dates.last;
        final nonClosed = dates.where((d) => !calendar.isClosedOn(d)).toList();

        final initialDate =
            (date != null &&
                !date!.isBefore(first) &&
                !date!.isAfter(last) &&
                !calendar.isClosedOn(date!))
            ? date!
            : (nonClosed.isNotEmpty ? nonClosed.first : (date ?? first));

        final picked = await showJalaliDatePicker(
          context: context,
          initial: initialDate,
          first: first,
          last: last,
          isSelectable: (d) => !calendar.isClosedOn(d),
          helpText: 'تاریخ غذا',
        );
        if (picked == null) return;
        if (calendar.isClosedOn(picked)) return;

        onChanged(DateTime.utc(picked.year, picked.month, picked.day));
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(
              Icons.event,
              size: 20,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Text('تاریخ', style: theme.textTheme.bodyMedium),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                dateDisplay,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Displays unambiguous scheduling information showing when the hunt will run.
class HuntWindowExecutionSummary extends StatelessWidget {
  const HuntWindowExecutionSummary({
    super.key,
    required this.config,
    required this.collectionDate,
    required this.todayUtc,
    this.schedule,
  });

  final HuntConfig config;
  final DateTime? collectionDate;
  final DateTime? todayUtc;
  final HuntScheduleResult? schedule;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final target = config.targetDate;
    if (target == null) return const SizedBox.shrink();

    final startStr = formatClockTimePersian(
      config.windowStart.hour,
      config.windowStart.minute,
    );
    final endStr = formatClockTimePersian(
      config.windowEnd.hour,
      config.windowEnd.minute,
    );

    final String message;
    final bool isWarning;

    final status = schedule?.status;

    final startDay =
        schedule?.schedule?.startDate ??
        config.startDate ??
        config.effectiveStartDate ??
        collectionDate;

    final isCrossDay =
        startDay != null &&
        collectionDate != null &&
        (startDay.year != collectionDate!.year ||
            startDay.month != collectionDate!.month ||
            startDay.day != collectionDate!.day);

    final startRel = startDay != null
        ? relativeDayTag(startDay, todayUtc)
        : null;
    final startWeekday = startDay != null
        ? persianWeekdays[startDay.weekday]
        : null;
    final startDayLabel = startRel != null
        ? '$startRel ($startWeekday)'
        : startWeekday;

    final endRel = collectionDate != null
        ? relativeDayTag(collectionDate!, todayUtc)
        : null;
    final endWeekday = collectionDate != null
        ? persianWeekdays[collectionDate!.weekday]
        : null;
    final endDayLabel = endRel != null ? '$endRel ($endWeekday)' : endWeekday;

    final timeSpanLabel = isCrossDay
        ? 'از $startDayLabel ساعت $startStr تا $endDayLabel ساعت $endStr'
        : '$endDayLabel از ساعت $startStr تا $endStr';

    if (collectionDate == null || status == HuntScheduleStatus.mealNotServed) {
      isWarning = true;
      message =
          'این وعده (${mealSlotPersian(config.targetSlot)}) در تاریخ انتخاب‌شده ارائه نمی‌شود، بنابراین شکاری اجرا نخواهد شد.';
    } else if (status == HuntScheduleStatus.windowInvalid) {
      isWarning = true;
      message = 'بازه زمانی معتبر نیست: ساعت پایان باید پس از ساعت شروع باشد.';
    } else if (status == HuntScheduleStatus.windowPassed) {
      isWarning = true;
      message =
          'بازه زمانی این شکار ($timeSpanLabel) گذشته است. لطفاً تاریخ یا بازه را تغییر دهید.';
    } else if (status == HuntScheduleStatus.windowOpen) {
      isWarning = false;
      message =
          'بازه زمانی شکار برای ${mealSlotPersian(config.targetSlot)} ($timeSpanLabel) هم‌اکنون باز است!';
    } else {
      isWarning = false;
      if (config.targetSlot == MealSlot.breakfast) {
        message =
            'زمان اجرای شکار: $timeSpanLabel (با توجه به توزیع صبحانه همزمان با شام روز قبل).';
      } else {
        message =
            'زمان اجرای شکار برای ${mealSlotPersian(config.targetSlot)}: $timeSpanLabel.';
      }
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: isWarning
            ? theme.colorScheme.errorContainer.withValues(alpha: 0.5)
            : theme.colorScheme.primaryContainer.withValues(alpha: 0.4),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isWarning ? Icons.warning_amber_rounded : Icons.info_outline,
            size: 20,
            color: isWarning
                ? theme.colorScheme.error
                : theme.colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: isWarning
                    ? theme.colorScheme.onErrorContainer
                    : theme.colorScheme.onPrimaryContainer,
                fontWeight: FontWeight.w600,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Quick date selection chips for today, tomorrow, and the day after tomorrow.
class HuntQuickDateChips extends StatelessWidget {
  const HuntQuickDateChips({
    super.key,
    required this.currentDate,
    required this.dates,
    required this.slot,
    required this.today,
    required this.onSelected,
  });

  final DateTime? currentDate;
  final List<DateTime> dates;
  final MealSlot slot;
  final DateTime today;
  final void Function(DateTime) onSelected;

  @override
  Widget build(BuildContext context) {
    const calendar = ServiceCalendar();
    final items = <_QuickDateOption>[];

    const labels = ['امروز', 'فردا', 'پس‌فردا'];
    for (var i = 0; i < 3; i++) {
      final target = DateTime.utc(today.year, today.month, today.day + i);
      final match = dates
          .where(
            (d) =>
                d.year == target.year &&
                d.month == target.month &&
                d.day == target.day,
          )
          .firstOrNull;
      if (match != null) {
        final isServed = !calendar.isClosedOn(match);
        items.add(
          _QuickDateOption(date: match, label: labels[i], isServed: isServed),
        );
      }
    }

    if (items.isEmpty) return const SizedBox.shrink();

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final item in items)
          ChoiceChip(
            label: Text(item.isServed ? item.label : '${item.label} (تعطیل)'),
            selected:
                currentDate != null &&
                currentDate!.year == item.date.year &&
                currentDate!.month == item.date.month &&
                currentDate!.day == item.date.day,
            onSelected: item.isServed
                ? (selected) {
                    if (selected) onSelected(item.date);
                  }
                : null,
          ),
      ],
    );
  }
}

class _QuickDateOption {
  const _QuickDateOption({
    required this.date,
    required this.label,
    required this.isServed,
  });

  final DateTime date;
  final String label;
  final bool isServed;
}

/// Start date options when the target meal's collection date is in the future.
class HuntStartDateChips extends StatelessWidget {
  const HuntStartDateChips({
    super.key,
    required this.currentStartDate,
    required this.todayUtc,
    required this.collectionDate,
    required this.windowStart,
    required this.windowEnd,
    required this.onSelected,
  });

  final DateTime? currentStartDate;
  final DateTime todayUtc;
  final DateTime collectionDate;
  final ClockTime windowStart;
  final ClockTime windowEnd;
  final void Function(DateTime) onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isOvernight = windowEnd <= windowStart;

    final effectiveSelected =
        currentStartDate ?? (isOvernight ? todayUtc : collectionDate);

    final days = <DateTime>[];
    var cur = todayUtc;
    while (!cur.isAfter(collectionDate)) {
      days.add(cur);
      cur = cur.add(const Duration(days: 1));
    }

    if (days.length <= 1) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.play_circle_outline,
              size: 16,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(
              'تاریخ شروع عملیات:',
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final day in days) _buildChip(theme, day, effectiveSelected),
          ],
        ),
      ],
    );
  }

  Widget _buildChip(ThemeData theme, DateTime day, DateTime effectiveSelected) {
    final isSelected =
        day.year == effectiveSelected.year &&
        day.month == effectiveSelected.month &&
        day.day == effectiveSelected.day;

    final isToday =
        day.year == todayUtc.year &&
        day.month == todayUtc.month &&
        day.day == todayUtc.day;

    final isCollection =
        day.year == collectionDate.year &&
        day.month == collectionDate.month &&
        day.day == collectionDate.day;

    final rel = relativeDayTag(day, todayUtc);
    final weekday = persianWeekdays[day.weekday];

    final String label;
    if (isToday) {
      label = 'امروز ($weekday - از الان)';
    } else if (isCollection) {
      label = rel != null
          ? '$rel ($weekday - روز وعده)'
          : '$weekday (روز وعده)';
    } else {
      label = rel != null ? '$rel ($weekday)' : weekday;
    }

    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) {
        onSelected(day);
      },
    );
  }
}

/// The target: date, meal, time window, and execution schedule.
class HuntTargetCard extends StatelessWidget {
  const HuntTargetCard({
    super.key,
    required this.config,
    required this.onChanged,
    this.dates = const [],
    this.schedule,
  });

  final HuntConfig config;
  final List<DateTime> dates;
  final HuntScheduleResult? schedule;
  final void Function(HuntConfig) onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final collection = HuntSchedules.collectionDate(
      targetDate: config.targetDate,
      slot: config.targetSlot,
    );

    final today = dates.isNotEmpty ? dates.first : null;
    final todayUtc = today != null
        ? DateTime.utc(today.year, today.month, today.day)
        : () {
            final now = DateTime.now().toUtc().add(ServerClock.portalUtcOffset);
            return DateTime.utc(now.year, now.month, now.day);
          }();

    return SectionCard(
      title: 'تاریخ، وعده و بازه زمانی',
      subtitle:
          'تعیین تاریخ غذا، وعده و بازه زمانی جست‌وجو؛ شکار فقط در این تاریخ و '
          'بازه زمانی اجرا می‌شود.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HuntDateRow(
            date: config.targetDate,
            dates: dates,
            slot: config.targetSlot,
            today: todayUtc,
            onChanged: (d) {
              if (d == null) return;
              const calendar = ServiceCalendar();
              var slot = config.targetSlot;
              if (!calendar.isServedOn(d, slot)) {
                final served = calendar.servedSlots(Weekday.fromDateTime(d));
                if (served.isNotEmpty) {
                  slot = served.contains(MealSlot.lunch)
                      ? MealSlot.lunch
                      : served.first;
                }
              }
              onChanged(config.retargeted(targetDate: d, targetSlot: slot));
            },
          ),
          if (dates.isNotEmpty) ...[
            const SizedBox(height: 8),
            HuntQuickDateChips(
              currentDate: config.targetDate,
              dates: dates,
              slot: config.targetSlot,
              today: todayUtc,
              onSelected: (d) {
                const calendar = ServiceCalendar();
                var slot = config.targetSlot;
                if (!calendar.isServedOn(d, slot)) {
                  final served = calendar.servedSlots(Weekday.fromDateTime(d));
                  if (served.isNotEmpty) {
                    slot = served.contains(MealSlot.lunch)
                        ? MealSlot.lunch
                        : served.first;
                  }
                }
                onChanged(config.retargeted(targetDate: d, targetSlot: slot));
              },
            ),
          ],
          if (dates.isEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'هنوز هیچ تاریخی برای شکار در دسترس نیست. این معمولاً یعنی '
              'ساعت سرور همگام نشده است یا مهلت رزرو همه تاریخ‌ها گذشته است.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final slot in MealSlot.values)
                ChoiceChip(
                  label: Text(mealSlotPersian(slot)),
                  selected: config.targetSlot == slot,
                  onSelected: (_) =>
                      onChanged(config.retargeted(targetSlot: slot)),
                ),
            ],
          ),
          if (collection != null && collection.isAfter(todayUtc)) ...[
            const SizedBox(height: 10),
            HuntStartDateChips(
              currentStartDate: config.startDate,
              todayUtc: todayUtc,
              collectionDate: collection,
              windowStart: config.windowStart,
              windowEnd: config.windowEnd,
              onSelected: (d) => onChanged(config.copyWith(startDate: d)),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: HuntTimeRow(
                  label: 'شروع',
                  value: config.windowStart,
                  onChanged: (t) {
                    final newConfig = config.copyWith(windowStart: t);
                    if (newConfig.windowEnd <= t &&
                        newConfig.startDate == null &&
                        collection != null &&
                        collection.isAfter(todayUtc)) {
                      onChanged(newConfig.copyWith(startDate: todayUtc));
                    } else {
                      onChanged(newConfig);
                    }
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HuntTimeRow(
                  label: 'پایان',
                  value: config.windowEnd,
                  onChanged: (t) {
                    final newConfig = config.copyWith(windowEnd: t);
                    if (t <= newConfig.windowStart &&
                        newConfig.startDate == null &&
                        collection != null &&
                        collection.isAfter(todayUtc)) {
                      onChanged(newConfig.copyWith(startDate: todayUtc));
                    } else {
                      onChanged(newConfig);
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          HuntPeakNote(slot: config.targetSlot),
          if (config.targetDate != null) ...[
            const SizedBox(height: 10),
            HuntWindowExecutionSummary(
              config: config,
              collectionDate: collection,
              todayUtc: todayUtc,
              schedule: schedule,
            ),
          ],
          if (config.peakOverlapSeconds == 0) ...[
            const SizedBox(height: 10),
            Text(
              'این بازه با بازه اوج هم‌پوشانی ندارد، پس شکار همیشه با نرخ '
              'بیرون از اوج بررسی می‌کند.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One editable time field inside [HuntTargetCard].
class HuntTimeRow extends StatelessWidget {
  const HuntTimeRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final ClockTime value;
  final void Function(ClockTime) onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return InkWell(
      onTap: () async {
        final picked = await showTimePicker(
          context: context,
          initialTime: TimeOfDay(hour: value.hour, minute: value.minute),
          helpText: label,
          builder: (context, child) => Directionality(
            textDirection: TextDirection.rtl,
            child: MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(alwaysUse24HourFormat: true),
              child: child!,
            ),
          ),
        );
        if (picked == null) return;
        onChanged(ClockTime(picked.hour, picked.minute));
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(
              Icons.schedule,
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(label, style: theme.textTheme.bodyMedium),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                formatClockTimePersian(value.hour, value.minute),
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
