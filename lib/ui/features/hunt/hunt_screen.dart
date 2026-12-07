/// The hunt screen: "تعیین بازه زمانی و وعده غذایی" — the portal's own phrase
/// for this feature, used here so the app speaks the same language as the
/// thing it automates.
///
/// ## Why a wizard
///
/// Each step depends on the one before it. The date and the meal decide which
/// dishes the portal is serving; the dishes and the halls decide what the
/// hunt buys; the rate decides what the hunt costs in requests. Showing them
/// as one flat form would mean the user picks a dish before knowing whether
/// the portal serves it that day.
///
/// ## The number that matters
///
/// The projected request count is the figure the user is actually trading
/// against, so it sits next to the slider and moves as the slider moves. A
/// label saying "fast" is not information; a count that changes is.
library;

import 'package:flutter/material.dart';

import '../../../core/auth/account.dart';
import '../../../core/hunt/hunt_config.dart';
import '../../../core/hunt/hunt_schedule.dart';
import '../../../core/hunt/hunt_success.dart';
import '../../../core/hunt/snipe.dart';
import '../../../core/meal/models.dart';
import 'widgets/hunt_preferences_cards.dart';
import 'widgets/hunt_preflight_and_risk.dart';
import 'widgets/hunt_status_cards.dart';
import 'widgets/hunt_target_card.dart';

export 'widgets/hunt_preferences_cards.dart' show HuntDishOption;
export 'widgets/hunt_preflight_and_risk.dart' show confirmRiskAcknowledgement;

/// The screen's view of the hunt, so the widget can be driven from a test.
class HuntScreen extends StatefulWidget {
  const HuntScreen({
    super.key,
    required this.dishes,
    required this.halls,
    required this.config,
    required this.onConfigChanged,
    this.accounts = const [],
    this.activeAccountId,
    this.onAccountChanged,
    this.balanceFor,
    this.preflightSummary,
    this.preflightRefusal,
    this.onStart,
    this.onStop,
    this.isRunning = false,
    this.huntStatus,
    this.marketError,
    this.targetDates = const [],
    this.schedule,
    this.enableRefusal,
    this.onTopUp,
    this.lastSuccess,
    this.onDismissSuccess,
  });

  /// The accounts available in the app.
  final List<SavedAccount> accounts;

  /// The account currently active for hunting.
  final AccountId? activeAccountId;

  /// Called when the user switches the active account.
  final void Function(AccountId)? onAccountChanged;

  /// Balance lookup for an account, in Rial.
  final int? Function(AccountId)? balanceFor;

  /// The dates the portal will serve that the hunt may target.
  final List<DateTime> targetDates;

  /// The dishes the portal offers for the chosen date and slot.
  final List<HuntDishOption> dishes;

  /// The halls the portal named for this account.
  final List<Hall> halls;

  /// Why the market could not be read, when it could not.
  final String? marketError;

  /// The configuration being edited.
  final HuntConfig config;

  /// Called whenever the user changes the configuration.
  final void Function(HuntConfig) onConfigChanged;

  /// The pre-flight verdict, when the hunt is ready to start.
  final String? preflightSummary;

  /// Why the hunt was refused, when it was.
  final String? preflightRefusal;

  /// Starts the hunt. Null when the screen cannot start one.
  final VoidCallback? onStart;

  /// Stops a running hunt.
  final VoidCallback? onStop;

  /// Whether a hunt is currently running.
  final bool isRunning;

  /// The live status of the running hunt, when one is active.
  final SnipeRunStatus? huntStatus;

  /// When the hunt will start by itself, and whether it will.
  final HuntScheduleResult? schedule;

  /// Why the hunt could not be switched **on**, when it could not.
  final String? enableRefusal;

  /// Offers the top-up that would clear an insufficient-funds refusal.
  final VoidCallback? onTopUp;

  /// The last successful hunt purchase for the active account, if any.
  final HuntSuccess? lastSuccess;

  /// Called when the student dismisses the last success card.
  final VoidCallback? onDismissSuccess;

  @override
  State<HuntScreen> createState() => _HuntScreenState();
}

class _HuntScreenState extends State<HuntScreen> {
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    if (widget.isRunning) _scrollToMonitor();
  }

  @override
  void didUpdateWidget(covariant HuntScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isRunning && widget.isRunning) _scrollToMonitor();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToMonitor() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final config = widget.config;

    final showAccountPicker =
        widget.accounts.length > 1 &&
        widget.activeAccountId != null &&
        widget.onAccountChanged != null;

    return Scaffold(
      appBar: AppBar(title: const Text('شکار')),
      body: ListView(
        controller: _scrollController,
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          if (widget.lastSuccess != null) ...[
            LastHuntSuccessCard(
              success: widget.lastSuccess!,
              onDismiss: widget.onDismissSuccess,
            ),
            const SizedBox(height: 12),
          ],
          if (showAccountPicker) ...[
            HuntAccountPicker(
              accounts: widget.accounts,
              activeId: widget.activeAccountId!,
              balanceFor: widget.balanceFor,
              onChanged: widget.onAccountChanged!,
            ),
            const SizedBox(height: 12),
          ],
          if (widget.isRunning) ...[
            LiveHuntMonitorCard(
              status: widget.huntStatus,
              config: config,
              onStop: widget.onStop,
            ),
            const SizedBox(height: 12),
          ],
          HuntEnabledCard(
            config: config,
            isRunning: widget.isRunning,
            schedule: widget.schedule,
            enableRefusal: widget.enableRefusal,
            onTopUp: widget.onTopUp,
            today: widget.targetDates.isNotEmpty
                ? widget.targetDates.first
                : null,
            onChanged: widget.onConfigChanged,
          ),
          const SizedBox(height: 12),
          HuntTargetCard(
            config: config,
            dates: widget.targetDates,
            schedule: widget.schedule,
            onChanged: widget.onConfigChanged,
          ),
          const SizedBox(height: 12),
          HuntDishesCard(
            config: config,
            dishes: widget.dishes,
            error: widget.marketError,
            onChanged: widget.onConfigChanged,
          ),
          const SizedBox(height: 12),
          HuntHallsCard(
            config: config,
            halls: widget.halls,
            error: widget.marketError,
            onChanged: widget.onConfigChanged,
          ),
          const SizedBox(height: 12),
          HuntRateCard(config: config, onChanged: widget.onConfigChanged),
          const SizedBox(height: 12),
          HuntPreflightCard(
            config: config,
            summary: widget.preflightSummary,
            refusal: widget.preflightRefusal,
            enableRefusal: widget.enableRefusal,
            isRunning: widget.isRunning,
            schedule: widget.schedule,
            onStart: widget.onStart,
            onStop: widget.onStop,
            onChanged: widget.onConfigChanged,
          ),
        ],
      ),
    );
  }
}
