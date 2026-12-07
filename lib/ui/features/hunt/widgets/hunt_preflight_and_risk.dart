/// Preflight readiness summary card and aggressive polling risk dialog.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/hunt/hunt_config.dart';
import '../../../../core/hunt/hunt_schedule.dart';
import '../../../../core/shared/persian.dart';
import '../../../theme/widgets.dart';
import 'hunt_status_cards.dart';

/// The pre-flight result card and primary start/schedule/stop action button.
class HuntPreflightCard extends StatefulWidget {
  const HuntPreflightCard({
    super.key,
    required this.config,
    required this.summary,
    required this.refusal,
    this.enableRefusal,
    required this.isRunning,
    required this.onStart,
    required this.onStop,
    this.schedule,
    this.onChanged,
  });

  final HuntConfig config;
  final String? summary;
  final String? refusal;
  final String? enableRefusal;
  final bool isRunning;
  final FutureOr<void> Function()? onStart;
  final FutureOr<void> Function()? onStop;
  final HuntScheduleResult? schedule;
  final FutureOr<void> Function(HuntConfig)? onChanged;

  @override
  State<HuntPreflightCard> createState() => _HuntPreflightCardState();
}

class _HuntPreflightCardState extends State<HuntPreflightCard> {
  bool _isLoading = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isOpenNow = widget.schedule?.isOpenNow ?? false;
    final isPassed = widget.schedule?.status == HuntScheduleStatus.windowPassed;
    final effectiveRefusal = widget.refusal ?? widget.enableRefusal;

    final String buttonLabel;
    final Widget buttonIcon;
    final VoidCallback? buttonAction;

    if (_isLoading) {
      buttonLabel = 'در حال بررسی و آماده‌سازی...';
      buttonIcon = SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: theme.colorScheme.onPrimary,
        ),
      );
      buttonAction = null;
    } else if (widget.isRunning) {
      buttonLabel = 'توقف شکار';
      buttonIcon = const Icon(Icons.stop);
      buttonAction = widget.onStop == null
          ? null
          : () async {
              setState(() => _isLoading = true);
              try {
                await widget.onStop!();
              } finally {
                if (mounted) setState(() => _isLoading = false);
              }
            };
    } else if (isPassed) {
      buttonLabel = 'مهلت زمانی شکار گذشته است';
      buttonIcon = const Icon(Icons.timer_off_outlined);
      buttonAction = null;
    } else if (isOpenNow) {
      buttonLabel = 'شروع شکار';
      buttonIcon = const Icon(Icons.play_arrow);
      buttonAction = (widget.onStart == null || effectiveRefusal != null)
          ? null
          : () async {
              setState(() => _isLoading = true);
              try {
                if (!widget.config.enabled && widget.onChanged != null) {
                  await widget.onChanged!(
                    widget.config.copyWith(enabled: true),
                  );
                }
                await widget.onStart!();
              } finally {
                if (mounted) setState(() => _isLoading = false);
              }
            };
    } else {
      if (widget.config.enabled) {
        buttonLabel = 'لغو زمان‌بندی شکار';
        buttonIcon = const Icon(Icons.alarm_off);
        buttonAction = widget.onChanged == null
            ? null
            : () async {
                setState(() => _isLoading = true);
                try {
                  await widget.onChanged!(
                    widget.config.copyWith(enabled: false),
                  );
                } finally {
                  if (mounted) setState(() => _isLoading = false);
                }
              };
      } else {
        buttonLabel = 'فعال‌سازی و زمان‌بندی خودکار';
        buttonIcon = const Icon(Icons.alarm_on);
        buttonAction = (effectiveRefusal != null || widget.onChanged == null)
            ? null
            : () async {
                setState(() => _isLoading = true);
                try {
                  await widget.onChanged!(
                    widget.config.copyWith(enabled: true),
                  );
                } finally {
                  if (mounted) setState(() => _isLoading = false);
                }
              };
      }
    }

    final String cardSubtitle = _isLoading
        ? 'در حال بررسی پیش‌نیازها و اتصال به سامانه...'
        : widget.isRunning
        ? 'شکار در حال اجراست.'
        : isPassed
        ? 'بازه زمانی این شکار به پایان رسیده است.'
        : isOpenNow
        ? 'بازه زمانی شکار باز است و می‌توانید همین حالا شکار را شروع کنید.'
        : widget.config.enabled
        ? 'شکار فعال و زمان‌بندی شده است.'
        : 'پیش از شروع، بررسی می‌شود که این وعده را ندارید و موجودی کافی است.';

    return SectionCard(
      title: 'آمادگی شکار',
      subtitle: cardSubtitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (effectiveRefusal != null)
            HuntBanner(
              icon: Icons.block,
              text: effectiveRefusal,
              background: theme.colorScheme.errorContainer,
              foreground: theme.colorScheme.onErrorContainer,
            )
          else if (widget.summary != null)
            HuntBanner(
              icon: Icons.check_circle_outline,
              text: widget.summary!,
              background: theme.colorScheme.secondaryContainer,
              foreground: theme.colorScheme.onSecondaryContainer,
            ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: widget.isRunning
                  ? FilledButton.styleFrom(
                      backgroundColor: theme.colorScheme.error,
                      foregroundColor: theme.colorScheme.onError,
                    )
                  : null,
              onPressed: buttonAction,
              icon: buttonIcon,
              label: Text(buttonLabel),
            ),
          ),
        ],
      ),
    );
  }
}

/// Asks the user to accept the ban risk of a fast polling rate.
Future<bool> confirmRiskAcknowledgement(
  BuildContext context, {
  required Duration interval,
  required int projectedRequests,
}) async {
  final accepted = await showDialog<bool>(
    context: context,
    builder: (context) =>
        _RiskDialog(interval: interval, projectedRequests: projectedRequests),
  );
  return accepted ?? false;
}

class _RiskDialog extends StatelessWidget {
  const _RiskDialog({required this.interval, required this.projectedRequests});

  final Duration interval;
  final int projectedRequests;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isInfinity = interval == Duration.zero;

    return AlertDialog(
      title: const Text('هشدار ریسک مسدود شدن حساب'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isInfinity
                ? 'حالت ∞ (حداکثر سرعت سرور): در این حالت هیچ تاخیر مصنوعی وجود ندارد و برنامه با سریع‌ترین سرعتی که سرور پاسخ می‌دهد درخواست‌ها را ارسال می‌کند. احتمال مسدود یا محدود شدن حساب در این حالت بسیار بالا است.'
                : 'بررسی با فاصله کمتر از ۱۰ ثانیه، احتمال مسدود شدن یا محدود شدن '
                    'حساب را به‌طور قابل توجهی بالا می‌برد.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 10),
          Text(
            'این ریسک روی خودِ حساب است: در صورت مسدود شدن، همه بخش‌های دیگر '
            'برنامه هم از کار می‌افتند، نه فقط شکار.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 10),
          Text(
            isInfinity || projectedRequests < 0
                ? 'در این حالت تعداد درخواست‌ها نامحدود بوده و با حداکثر توان فرستاده می‌شود.'
                : 'در این بازه حدود ${toPersianDigits(projectedRequests)} درخواست فرستاده می‌شود.',
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('انصراف'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('می‌پذیرم'),
        ),
      ],
    );
  }
}
