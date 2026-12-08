import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/auth/account.dart';
import '../../../core/meal/models.dart';
import '../../../core/shared/persian.dart';
import '../../../core/portal/portal.dart';
import '../../../core/shared/time.dart';
import '../../app_state.dart';
import 'reservation_table_model.dart';
import '../../theme/widgets.dart';
import 'batch_booking_sheet.dart';
import 'reservations_table.dart';

/// The reservations screen: the student's week, in one table.
///
/// ## What it shows
///
/// One grid, one row per (date, meal) across the days that can still be
/// acted on. Every row states one thing plainly — what is the state of this
/// meal — and offers exactly one action:
///
///   * **held** — a weekly reservation, with a cancel button;
///   * **bought** — a Food Basket purchase, which is irreversible (F16), so
///     the row says so and offers nothing;
///   * **bookable** — served, still open, with a book button;
///   * **locked** — served, but the cutoff has passed, so nothing is offered.
///
/// ## The account picker
///
/// The student may hold several accounts, and the table is about **one**
/// account's meals. So the screen names the account it is showing, and the
/// student can switch. The picker is a row of chips, because the choice is
/// between a handful of names and it must be visible at a glance.
class ReservationsScreen extends StatefulWidget {
  const ReservationsScreen({
    super.key,
    required this.state,
    this.onBook,
    this.onCancel,
    this.onSell,
    this.onRemoveFromSell,
    this.onForgotReceipt,
    this.onMealDetails,
    this.onBatchBook,
    this.onBatchBookOfferings,
    this.onLoadHallOptions,
    this.onTopUp,
    this.onTopUpOfferings,
    this.onRefresh,
    this.onAccountChanged,
    this.initialWeekOffset,
    this.onWeekOffsetChanged,
    this.menus = const [],
    this.menusForAccount,
    this.clock,
    this.busy = false,
    this.busyKey,
  });

  final AppState state;

  /// Initial week offset to display (e.g. 1 for next week).
  final int? initialWeekOffset;

  /// Called when the displayed week offset changes.
  final void Function(int offset)? onWeekOffsetChanged;

  /// Opens the booking sheet for a (date, slot).
  final void Function(DateTime date, MealSlot slot)? onBook;

  /// Cancels a held meal.
  final void Function(DateTime date, MealSlot slot)? onCancel;

  /// Lists a held meal for sale in the Food Basket.
  final void Function(DateTime date, MealSlot slot)? onSell;

  /// Removes a listed meal from the Food Basket sale.
  final void Function(DateTime date, MealSlot slot)? onRemoveFromSell;

  /// Requests a forgot receipt for a held meal.
  final void Function(
    DateTime date,
    MealSlot slot,
    String? dishName,
    ReserveType reserveType,
  )?
  onForgotReceipt;

  /// Opens the details sheet for an existing or past meal.
  final void Function(MealRow row)? onMealDetails;

  /// Books multiple offerings in sequence.
  final Future<dynamic> Function(List<MealRow> rows)? onBatchBook;

  /// Books multiple offerings with student-chosen dishes and halls.
  final Future<dynamic> Function(List<MealOffering> offerings)?
  onBatchBookOfferings;

  /// Loads dish options for [meals] in [hallId] on demand when missing.
  final Future<Map<MealRef, List<MenuOption>>> Function(
    List<MealRef> meals,
    HallId hallId,
  )?
  onLoadHallOptions;

  /// Directs student to increase balance when deficit is detected.
  final void Function(int deficitRial, {List<MealRow>? pendingRows})? onTopUp;

  /// Directs student to increase balance with specific meal offerings pending.
  final void Function(int deficitRial, List<MealOffering> pendingOfferings)?
  onTopUpOfferings;

  /// Re-reads the portal.
  final VoidCallback? onRefresh;

  /// Called when the selected account for reservations changes.
  final void Function(AccountId accountId)? onAccountChanged;

  /// The portal's menu for the days that can still be booked.
  final List<MealMenu> menus;

  /// Optional per-account menu resolver. When provided, overrides [menus]
  /// so accounts with distinct portal tariffs never share cached prices.
  final List<MealMenu> Function(AccountId accountId)? menusForAccount;

  /// The server's clock, for the cutoff.
  final ServerClock? clock;

  /// Whether an action is in flight.
  final bool busy;

  /// The (date, slot) the in-flight action belongs to.
  final String? busyKey;

  @override
  State<ReservationsScreen> createState() => _ReservationsScreenState();
}

class _ReservationsScreenState extends State<ReservationsScreen> {
  /// Offset in weeks from the current week (0 = current week, 1 = next week, -1 = last week).
  /// Navigation is unconstrained: tapping next week or previous week advances or rewinds freely.
  int _weekOffset = 0;

  @override
  void initState() {
    super.initState();
    if (widget.initialWeekOffset != null) {
      _weekOffset = widget.initialWeekOffset!;
    }
    _checkInitialState();
  }

  @override
  void didUpdateWidget(ReservationsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialWeekOffset != null &&
        widget.initialWeekOffset != oldWidget.initialWeekOffset) {
      _weekOffset = widget.initialWeekOffset!;
    }
    _checkInitialState();
  }

  List<MealMenu> _menusFor(AccountId accountId) =>
      widget.menusForAccount != null
      ? widget.menusForAccount!(accountId)
      : widget.menus;

  void _checkInitialState() {
    if (_weekOffset == 0) {
      final accountId =
          widget.state.selectedReservationsAccountId ??
          (widget.state.accounts.isNotEmpty
              ? widget.state.accounts.first.id
              : null);
      if (accountId != null) {
        final accountMenus = _menusFor(accountId);
        if (accountMenus.isEmpty) return;
        final currentSat = _currentSaturday();
        final allRows = buildMealRows(
          menus: accountMenus,
          held: widget.state.mealsFor(accountId),
          clock: widget.clock,
          isListedInBasket: (date, slot) =>
              widget.state.isListedInBasket(accountId, date, slot),
          receiptCodeFor: (date, slot) =>
              widget.state.receiptCodeFor(accountId, date, slot),
          now: (widget.clock != null && widget.clock!.isSynced)
              ? null
              : DateTime.now().toUtc(),
        );
        final currentWeekRows = filterRowsForWeek(allRows, currentSat);
        final nextSat = currentSat.add(const Duration(days: 7));
        final nextWeekRows = filterRowsForWeek(allRows, nextSat);

        final currentBookableCount = currentWeekRows
            .where((r) => r.status == MealRowStatus.bookable)
            .length;
        final nextBookableCount = nextWeekRows
            .where((r) => r.status == MealRowStatus.bookable)
            .length;

        if (currentBookableCount == 0 && nextBookableCount > 0) {
          _weekOffset = 1;
        }
      }
    }
  }

  DateTime _currentSaturday() {
    final now = widget.clock != null && widget.clock!.isSynced
        ? widget.clock!.portalTodayUtc
        : DateTime.now().toUtc();
    return weekStartSaturday(now);
  }

  DateTime _selectedSaturday() {
    final currentSat = _currentSaturday();
    return currentSat.add(Duration(days: _weekOffset * 7));
  }

  void _setWeekOffset(int offset) {
    if (_weekOffset != offset) {
      setState(() {
        _weekOffset = offset;
      });
      widget.onWeekOffsetChanged?.call(offset);
    }
  }

  void _previousWeek() {
    _setWeekOffset(_weekOffset - 1);
  }

  void _nextWeek() {
    _setWeekOffset(_weekOffset + 1);
  }

  void _resetToCurrentWeek() {
    _setWeekOffset(0);
  }

  String _rowKey(DateTime date, MealSlot slot) =>
      '${date.year}-${date.month}-${date.day}|${slot.name}';

  void _openBatchBookingSheet({
    required BuildContext context,
    required SavedAccount account,
    required AccountId accountId,
    required List<MealMenu> accountMenus,
    required List<MealRow> bookableRows,
  }) {
    unawaited(
      BatchBookingSheet.show(
        context,
        menus: accountMenus,
        selectedRows: bookableRows,
        accountName: account.resolvedName,
        currentBalanceRial: widget.state.balanceFor(accountId),
        onLoadHallOptions: widget.onLoadHallOptions,
        onConfirm: (offerings) async {
          if (widget.onBatchBookOfferings != null) {
            await widget.onBatchBookOfferings!(offerings);
          } else if (widget.onBatchBook != null) {
            final selectedKeys = offerings
                .map((o) => _rowKey(o.date, o.slot))
                .toSet();
            final remainingRows = bookableRows
                .where((r) => selectedKeys.contains(_rowKey(r.date, r.slot)))
                .toList();
            await widget.onBatchBook!(remainingRows);
          } else {
            for (final off in offerings) {
              widget.onBook?.call(off.date, off.slot);
            }
          }
        },
        onTopUp: (deficit, offerings) {
          if (widget.onTopUpOfferings != null) {
            widget.onTopUpOfferings!(deficit, offerings);
          } else {
            final selectedKeys = offerings
                .map((o) => _rowKey(o.date, o.slot))
                .toSet();
            final remainingRows = bookableRows
                .where((r) => selectedKeys.contains(_rowKey(r.date, r.slot)))
                .toList();
            widget.onTopUp?.call(deficit, pendingRows: remainingRows);
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final accounts = widget.state.accounts;

        if (accounts.isEmpty) {
          return Scaffold(
            appBar: AppBar(title: const Text('رزروها')),
            body: Column(
              children: [
                OfflineBanner(isOffline: widget.state.isOffline),
                const Expanded(
                  child: EmptyState(
                    icon: Icons.people_outline,
                    title: 'هنوز حسابی اضافه نشده است',
                    message: 'برای دیدن رزروها، ابتدا یک حساب اضافه کنید.',
                  ),
                ),
              ],
            ),
          );
        }

        final accountId =
            widget.state.selectedReservationsAccountId ?? accounts.first.id;
        final accountMenus = _menusFor(accountId);
        final allRows = buildMealRows(
          menus: accountMenus,
          held: widget.state.mealsFor(accountId),
          clock: widget.clock,
          isListedInBasket: (date, slot) =>
              widget.state.isListedInBasket(accountId, date, slot),
          receiptCodeFor: (date, slot) =>
              widget.state.receiptCodeFor(accountId, date, slot),
          now: (widget.clock != null && widget.clock!.isSynced)
              ? null
              : DateTime.now().toUtc(),
        );

        final currentSat = _currentSaturday();
        final currentWeekRows = filterRowsForWeek(allRows, currentSat);
        final nextSat = currentSat.add(const Duration(days: 7));
        final nextWeekRows = filterRowsForWeek(allRows, nextSat);

        final currentBookableCount = currentWeekRows
            .where((r) => r.status == MealRowStatus.bookable)
            .length;
        final nextBookableCount = nextWeekRows
            .where((r) => r.status == MealRowStatus.bookable)
            .length;

        final selectedSat = _selectedSaturday();
        final weekRows = filterRowsForWeek(allRows, selectedSat);
        final bookableWeekRows = weekRows
            .where((r) => r.status == MealRowStatus.bookable)
            .toList();

        return Scaffold(
          appBar: AppBar(
            title: const Text('رزروها'),
            actions: [
              if (bookableWeekRows.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.checklist_rtl),
                  tooltip: 'رزرو گروهی',
                  onPressed: () {
                    final account = accounts.firstWhere(
                      (a) => a.id == accountId,
                    );
                    _openBatchBookingSheet(
                      context: context,
                      account: account,
                      accountId: accountId,
                      accountMenus: accountMenus,
                      bookableRows: bookableWeekRows,
                    );
                  },
                ),
              if (widget.onRefresh != null)
                RotatingRefreshButton(
                  isSyncing: widget.state.isSyncing,
                  onPressed: widget.onRefresh,
                ),
            ],
          ),
          body: Column(
            children: [
              OfflineBanner(isOffline: widget.state.isOffline),
              if (accounts.length > 1)
                _AccountPicker(
                  accounts: accounts,
                  activeId: accountId,
                  balanceFor: (id) => widget.state.balanceFor(id),
                  onChanged: (id) {
                    widget.state.selectReservationsAccount(id);
                    widget.onAccountChanged?.call(id);
                  },
                )
              else if (accounts.length == 1 &&
                  widget.state.balanceFor(accountId) != null)
                _SingleAccountBalanceBar(
                  balanceRial: widget.state.balanceFor(accountId)!,
                  onTopUp: widget.onTopUp != null
                      ? () => widget.onTopUp!(0)
                      : null,
                ),
              _WeekNavigator(
                weekOffset: _weekOffset,
                saturday: selectedSat,
                onPrevious: _previousWeek,
                onNext: _nextWeek,
                onReset: _resetToCurrentWeek,
                onSelectOffset: _setWeekOffset,
                nextBookableCount: nextBookableCount,
              ),
              if (_weekOffset == 0 &&
                  currentBookableCount == 0 &&
                  nextBookableCount > 0)
                Container(
                  margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primaryContainer
                        .withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.primary
                          .withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.event_available,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${toPersianDigits(nextBookableCount)} وعده غذایی در «هفته بعد» باز و قابل رزرو است.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onPrimaryContainer,
                              ),
                        ),
                      ),
                      FilledButton.tonal(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        onPressed: () => _setWeekOffset(1),
                        child: const Text('مشاهده و رزرو'),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: ReservationsTable(
                  rows: weekRows,
                  busy: widget.busy,
                  busyKey: widget.busyKey,
                  emptyTitle: _weekOffset < 0
                      ? 'هیچ رزروی در این هفته ثبت نشده است'
                      : (_weekOffset > 1
                            ? 'برنامه غذایی این هفته هنوز ارائه نشده است'
                            : 'هنوز وعده‌ای برای نمایش نیست'),
                  emptyMessage: _weekOffset < 0
                      ? 'در این هفته هیچ وعده رزروشده یا خریداری‌شده‌ای برای این حساب وجود ندارد.'
                      : (_weekOffset > 1
                            ? 'سامانه دانشگاه معمولاً برنامه غذایی را حداکثر تا یک هفته قبل ارائه می‌دهد.'
                            : 'پس از دریافت برنامه غذایی یا رزرو، وعده‌ها اینجا نمایش داده می‌شوند.'),
                  onBook: (date, slot) => widget.onBook?.call(date, slot),
                  onCancel: (date, slot) => widget.onCancel?.call(date, slot),
                  onSell: widget.onSell != null
                      ? (date, slot) => widget.onSell!(date, slot)
                      : null,
                  onRemoveFromSell: widget.onRemoveFromSell != null
                      ? (date, slot) => widget.onRemoveFromSell!(date, slot)
                      : null,
                  onForgotReceipt: widget.onForgotReceipt != null
                      ? (date, slot, dishName, reserveType) =>
                            widget.onForgotReceipt!(
                              date,
                              slot,
                              dishName,
                              reserveType,
                            )
                      : null,
                  onMealDetails: widget.onMealDetails,
                  emptyAction:
                      (accountMenus.isEmpty && widget.onRefresh != null)
                      ? Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: FilledButton.icon(
                            onPressed: widget.state.isSyncing
                                ? null
                                : widget.onRefresh,
                            icon: const Icon(Icons.refresh),
                            label: const Text('دریافت برنامه غذایی دانشگاه'),
                          ),
                        )
                      : null,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Navigation bar allowing unconstrained forward/backward week paging
/// while showing the Persian week label and Jalali date range.
class _WeekNavigator extends StatelessWidget {
  const _WeekNavigator({
    required this.weekOffset,
    required this.saturday,
    required this.onPrevious,
    required this.onNext,
    required this.onReset,
    this.onSelectOffset,
    this.nextBookableCount = 0,
  });

  final int weekOffset;
  final DateTime saturday;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onReset;
  final void Function(int offset)? onSelectOffset;
  final int nextBookableCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final weekTitle = formatWeekTitle(weekOffset);
    final weekRange = formatWeekRange(saturday);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
            width: 1,
          ),
        ),
      ),
      child: Row(
        children: [
          // In Persian RTL: Next Week (future) progresses towards start/left.
          // Arrow forward is Icons.arrow_back in RTL, or chevron.
          IconButton(
            icon: const Icon(Icons.chevron_right),
            tooltip: 'هفته قبل',
            onPressed: onPrevious,
          ),
          Expanded(
            child: InkWell(
              onTap: weekOffset != 0 ? onReset : null,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          weekTitle,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: weekOffset == 0
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurface,
                          ),
                        ),
                        if (weekOffset != 0) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primaryContainer,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              'بازگشت به امروز',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      weekRange,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_left),
            tooltip: 'هفته بعد',
            onPressed: onNext,
          ),
        ],
      ),
    );
  }
}

/// The row of chips that picks the account the table shows.
class _AccountPicker extends StatelessWidget {
  const _AccountPicker({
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

    return Container(
      width: double.infinity,
      color: theme.colorScheme.surface,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.switch_account_outlined,
                size: 16,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Text(
                'رزرو برای حساب:',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final account in accounts) ...[
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Builder(
                      builder: (context) {
                        final balance = balanceFor?.call(account.id);
                        final labelText = balance != null
                            ? '${account.resolvedName} • ${formatTomanPersian(balance)}'
                            : account.resolvedName;

                        return ChoiceChip(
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
                          label: Text(labelText),
                          selected: account.id == activeId,
                          onSelected: (selected) {
                            if (selected) onChanged(account.id);
                          },
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A compact real-time balance indicator when exactly one account exists.
class _SingleAccountBalanceBar extends StatelessWidget {
  const _SingleAccountBalanceBar({required this.balanceRial, this.onTopUp});

  final int balanceRial;
  final VoidCallback? onTopUp;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      width: double.infinity,
      color: theme.colorScheme.surface,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(
                Icons.account_balance_wallet_outlined,
                size: 16,
                color: theme.colorScheme.secondary,
              ),
              const SizedBox(width: 6),
              Text(
                'اعتبار: ${formatTomanPersian(balanceRial)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.secondary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          if (onTopUp != null)
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: onTopUp,
              icon: const Icon(Icons.add, size: 14),
              label: const Text(
                'افزایش اعتبار',
                style: TextStyle(fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}
