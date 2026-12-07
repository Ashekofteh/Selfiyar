/// Dish priority, hall priority, and polling rate widgets for the hunt screen.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/hunt/hunt_config.dart';
import '../../../../core/meal/models.dart';
import '../../../../core/shared/persian.dart';
import '../../../theme/theme.dart';
import '../../../theme/widgets.dart';

/// A dish the portal offers, as the hunt screen sees it.
///
/// Carries the hall it is offered in, because the buy page lists the dishes
/// on offer *and* the halls the row is served in, and the user picks both.
class HuntDishOption {
  const HuntDishOption({
    required this.optionId,
    required this.name,
    required this.priceRial,
    required this.halls,
  });

  final String optionId;
  final String name;
  final int priceRial;

  /// The halls the market offers this dish in.
  final List<Hall> halls;
}

/// The dishes, in priority order.
class HuntDishesCard extends StatelessWidget {
  const HuntDishesCard({
    super.key,
    required this.config,
    required this.dishes,
    required this.onChanged,
    this.error,
  });

  final HuntConfig config;
  final List<HuntDishOption> dishes;
  final void Function(HuntConfig) onChanged;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SectionCard(
      title: 'غذاها',
      subtitle:
          'اولویت اول خریداری می‌شود؛ اگر موجود نبود، دومی خریداری '
          'می‌شود. انتخاب دومی اختیاری است.',
      child: dishes.isEmpty
          ? Text(
              error ?? 'برای این تاریخ و وعده غذایی در سامانه موجود نیست.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: error == null
                    ? theme.colorScheme.onSurfaceVariant
                    : theme.colorScheme.error,
              ),
            )
          : Column(
              children: [
                for (final dish in dishes)
                  _DishTile(
                    dish: dish,
                    position: _positionOf(dish),
                    onToggle: () => _toggle(dish),
                  ),
              ],
            ),
    );
  }

  int? _positionOf(HuntDishOption dish) {
    final key = normalizeDishName(dish.name);
    for (var i = 0; i < config.dishPriority.length; i++) {
      if (config.dishPriority[i].dishKey == key) return i + 1;
    }
    return null;
  }

  void _toggle(HuntDishOption dish) {
    final key = normalizeDishName(dish.name);
    final existing = config.dishPriority.indexWhere((d) => d.dishKey == key);

    if (existing >= 0) {
      final next = List<HuntDish>.from(config.dishPriority)..removeAt(existing);
      onChanged(config.copyWith(dishPriority: next));
      return;
    }

    if (config.dishPriority.length >= 2) return;

    onChanged(
      config.copyWith(
        dishPriority: [
          ...config.dishPriority,
          HuntDish(
            optionId: dish.optionId,
            name: dish.name,
            priceRial: dish.priceRial,
          ),
        ],
      ),
    );
  }
}

class _DishTile extends StatelessWidget {
  const _DishTile({
    required this.dish,
    required this.position,
    required this.onToggle,
  });

  final HuntDishOption dish;
  final int? position;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = position != null;

    return CheckboxListTile(
      value: selected,
      onChanged: (_) => onToggle(),
      title: Text(dish.name),
      subtitle: MoneyText(
        dish.priceRial,
        style: theme.textTheme.bodySmall,
        colour: theme.colorScheme.onSurfaceVariant,
      ),
      secondary: selected
          ? CircleAvatar(
              radius: 14,
              backgroundColor: theme.colorScheme.primaryContainer,
              child: Text(
                toPersianDigits(position!),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer,
                  fontWeight: FontWeight.w700,
                ),
              ),
            )
          : null,
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
    );
  }
}

/// The halls, in priority order.
class HuntHallsCard extends StatelessWidget {
  const HuntHallsCard({
    super.key,
    required this.config,
    required this.halls,
    required this.onChanged,
    this.error,
  });

  final HuntConfig config;
  final List<Hall> halls;
  final void Function(HuntConfig) onChanged;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SectionCard(
      title: 'سلف‌ها',
      subtitle: 'خالی گذاشتن یعنی «هر سلفی که سامانه پیشنهاد دهد».',
      child: halls.isEmpty
          ? Text(
              error ?? 'برای این تاریخ و وعده غذایی سلفی اعلام نشده است.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: error == null
                    ? theme.colorScheme.onSurfaceVariant
                    : theme.colorScheme.error,
              ),
            )
          : Column(
              children: [
                for (final hall in halls)
                  _HallTile(
                    hall: hall,
                    position: _positionOf(hall),
                    onToggle: () => _toggle(hall),
                  ),
              ],
            ),
    );
  }

  int? _positionOf(Hall hall) {
    for (var i = 0; i < config.hallPriority.length; i++) {
      if (config.hallPriority[i].id == hall.id) return i + 1;
    }
    return null;
  }

  void _toggle(Hall hall) {
    final existing = config.hallPriority.indexWhere((h) => h.id == hall.id);

    if (existing >= 0) {
      final next = List<HuntHall>.from(config.hallPriority)..removeAt(existing);
      onChanged(config.copyWith(hallPriority: next));
      return;
    }

    if (config.hallPriority.length >= 2) return;

    onChanged(
      config.copyWith(
        hallPriority: [
          ...config.hallPriority,
          HuntHall(id: hall.id, name: hall.name),
        ],
      ),
    );
  }
}

class _HallTile extends StatelessWidget {
  const _HallTile({
    required this.hall,
    required this.position,
    required this.onToggle,
  });

  final Hall hall;
  final int? position;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = position != null;

    return CheckboxListTile(
      value: selected,
      onChanged: (_) => onToggle(),
      title: Text(hall.name),
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      secondary: selected
          ? CircleAvatar(
              radius: 14,
              backgroundColor: theme.colorScheme.primaryContainer,
              child: Text(
                toPersianDigits(position!),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer,
                  fontWeight: FontWeight.w700,
                ),
              ),
            )
          : null,
    );
  }
}

/// The polling rate sliders and estimated request count card.
class HuntRateCard extends StatelessWidget {
  const HuntRateCard({
    super.key,
    required this.config,
    required this.onChanged,
  });

  final HuntConfig config;
  final void Function(HuntConfig) onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rate = config.rate;
    final projected = config.projectedRequests();

    return SectionCard(
      title: 'سرعت بررسی',
      subtitle:
          'هرچه فاصله کمتر باشد، شکار سریع‌تر است و درخواست بیشتری '
          'فرستاده می‌شود.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _IntervalSlider(
            label: 'در بازه اوج',
            value: rate.peakInterval,
            min: HuntBounds.minPeakInterval,
            max: HuntBounds.maxPeakInterval,
            accent: _accentFor(rate.peakInterval, context),
            allowInfinity: true,
            onChanged: (d) => onChanged(
              config.copyWith(rate: rate.copyWith(peakInterval: d)),
            ),
          ),
          const SizedBox(height: 16),
          _IntervalSlider(
            label: 'بیرون از بازه اوج',
            value: rate.offPeakInterval,
            min: HuntBounds.minOffPeakInterval,
            max: HuntBounds.maxOffPeakInterval,
            accent: _accentFor(rate.offPeakInterval, context),
            onChanged: (d) => onChanged(
              config.copyWith(rate: rate.copyWith(offPeakInterval: d)),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: theme.colorScheme.surfaceContainerHighest,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.cloud_upload_outlined,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    projected < 0
                        ? 'نامحدود (با حداکثر سرعت پاسخ‌دهی سرور)'
                        : 'حدود ${toPersianDigits(projected)} درخواست در این بازه',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static Color _accentFor(Duration interval, [BuildContext? context]) {
    final isDark =
        context != null && Theme.of(context).brightness == Brightness.dark;
    if (interval == Duration.zero ||
        interval < HuntBounds.riskAcknowledgementThreshold) {
      return isDark ? AppColors.releasedDark : AppColors.released;
    }
    if (interval < const Duration(seconds: 20)) {
      return isDark ? AppColors.closingDark : AppColors.closing;
    }
    return isDark ? AppColors.heldDark : AppColors.held;
  }
}

class _IntervalSlider extends StatelessWidget {
  const _IntervalSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.accent,
    required this.onChanged,
    this.allowInfinity = false,
  });

  final String label;
  final Duration value;
  final Duration min;
  final Duration max;
  final Color accent;
  final void Function(Duration) onChanged;
  final bool allowInfinity;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final clamped = allowInfinity && value == Duration.zero
        ? Duration.zero
        : (value < min ? min : (value > max ? max : value));
    final position = _positionOf(clamped);
    final steps = _steps();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label, style: theme.textTheme.bodyMedium),
            const Spacer(),
            Text(
              _formatInterval(clamped),
              style: theme.textTheme.titleMedium?.copyWith(
                color: accent,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        Slider(
          value: position,
          min: 0,
          max: 1,
          divisions: steps,
          activeColor: accent,
          label: _formatInterval(clamped),
          onChanged: (p) => onChanged(_durationAt(p)),
        ),
      ],
    );
  }

  int _steps() {
    if (allowInfinity) {
      return (max.inSeconds - min.inSeconds) + 1;
    }
    final span = max.inSeconds - min.inSeconds;
    if (span <= 60) return span;
    return (span / 5).ceil();
  }

  double _positionOf(Duration d) {
    if (allowInfinity) {
      if (d == Duration.zero) return 0.0;
      final step = 1 + (d.inSeconds - min.inSeconds);
      final total = _steps();
      return (step / total).clamp(0.0, 1.0);
    }
    final lo = _log(min.inSeconds.toDouble());
    final hi = _log(max.inSeconds.toDouble());
    final v = _log(d.inSeconds.toDouble());
    if (hi <= lo) return 0;
    return ((v - lo) / (hi - lo)).clamp(0.0, 1.0);
  }

  Duration _durationAt(double position) {
    if (allowInfinity) {
      final total = _steps();
      final step = (position * total).round();
      if (step == 0) return Duration.zero;
      final seconds = min.inSeconds + (step - 1);
      return Duration(seconds: seconds);
    }
    final lo = _log(min.inSeconds.toDouble());
    final hi = _log(max.inSeconds.toDouble());
    final seconds = math.pow(10, lo + (hi - lo) * position).toDouble();
    return Duration(milliseconds: (seconds * 1000).round());
  }

  static double _log(double x) => math.log(x) / math.ln10;

  static String _formatInterval(Duration d) {
    if (d == Duration.zero) {
      return '∞ (حداکثر سرعت)';
    }
    if (d.inSeconds < 60) {
      return '${toPersianDigits(d.inSeconds)} ثانیه';
    }
    if (d.inSeconds < 3600) {
      final minutes = d.inSeconds ~/ 60;
      final seconds = d.inSeconds % 60;
      if (seconds == 0) return '${toPersianDigits(minutes)} دقیقه';
      return '${toPersianDigits(minutes)} دقیقه و ${toPersianDigits(seconds)} ثانیه';
    }
    return '${toPersianDigits(d.inMinutes)} دقیقه';
  }
}
