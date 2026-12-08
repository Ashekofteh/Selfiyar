import 'dart:async';

import 'package:flutter/material.dart';

import '../../theme/theme.dart';

import '../../../core/hunt/hunt_notify.dart' show mealSlotPersian;
import '../../../core/meal/models.dart';
import '../../../core/shared/persian.dart';
import 'reservation_table_model.dart';
import '../../theme/widgets.dart';

/// Bottom sheet for configuring and confirming batch reservations.
///
/// Allows the student to:
/// 1. Choose the dining hall (سلف) globally or per meal.
/// 2. Choose the desired dish for each meal (when multiple options exist).
/// 3. View the live financial summary and proceed to reserve or top-up.
class BatchBookingSheet extends StatefulWidget {
  const BatchBookingSheet({
    super.key,
    required this.menus,
    required this.selectedRows,
    required this.onConfirm,
    this.onLoadHallOptions,
    this.accountName,
    this.currentBalanceRial,
    this.onTopUp,
  });

  final List<MealMenu> menus;
  final List<MealRow> selectedRows;
  final Future<void> Function(List<MealOffering> offerings) onConfirm;
  final Future<Map<MealRef, List<MenuOption>>> Function(
    List<MealRef> meals,
    HallId hallId,
  )?
  onLoadHallOptions;
  final String? accountName;
  final int? currentBalanceRial;
  final void Function(int deficitRial, List<MealOffering> offerings)? onTopUp;

  static Future<void> show(
    BuildContext context, {
    required List<MealMenu> menus,
    required List<MealRow> selectedRows,
    required Future<void> Function(List<MealOffering> offerings) onConfirm,
    Future<Map<MealRef, List<MenuOption>>> Function(
      List<MealRef> meals,
      HallId hallId,
    )?
    onLoadHallOptions,
    String? accountName,
    int? currentBalanceRial,
    void Function(int deficitRial, List<MealOffering> offerings)? onTopUp,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (_) => BatchBookingSheet(
        menus: menus,
        selectedRows: selectedRows,
        onConfirm: onConfirm,
        onLoadHallOptions: onLoadHallOptions,
        accountName: accountName,
        currentBalanceRial: currentBalanceRial,
        onTopUp: onTopUp,
      ),
    );
  }

  @override
  State<BatchBookingSheet> createState() => _BatchBookingSheetState();
}

class _RemovedRowSnapshot {
  const _RemovedRowSnapshot({
    required this.row,
    this.hall,
    this.option,
    this.preferredDishKey,
  });

  final MealRow row;
  final Hall? hall;
  final MenuOption? option;
  final String? preferredDishKey;
}

class _UndoEntry {
  const _UndoEntry({required this.keys, this.slot});

  final List<String> keys;
  final MealSlot? slot;
}

class _BatchBookingSheetState extends State<BatchBookingSheet> {
  final Map<String, MealMenu> _menusByKey = {};
  final Map<String, MenuOption> _selectedOptions = {};
  final Map<String, String> _preferredDishKeys = {};
  final Map<String, Hall> _selectedHalls = {};
  final Set<String> _loadingKeys = {};
  final Map<String, String> _hallLoadErrors = {};
  final Map<String, int> _loadGeneration = {};
  final Set<String> _removedKeys = {};
  final Map<String, _RemovedRowSnapshot> _savedSnapshots = {};
  final List<_UndoEntry> _undoStack = [];
  Hall? _globalHall;
  bool _busy = false;

  late final List<MealRow> _allRows =
      List<MealRow>.from(widget.selectedRows)..sort((a, b) {
        final aDate = DateTime.utc(a.date.year, a.date.month, a.date.day);
        final bDate = DateTime.utc(b.date.year, b.date.month, b.date.day);
        final dateCmp = aDate.compareTo(bDate);
        if (dateCmp != 0) return dateCmp;
        return a.slot.index.compareTo(b.slot.index);
      });

  late final List<MealSlot> _availableSlots = MealSlot.values
      .where((slot) => _allRows.any((r) => r.slot == slot))
      .toList();

  List<MealRow> get _orderedRows => _allRows
      .where((r) => !_removedKeys.contains(_key(r.date, r.slot)))
      .toList();

  String _key(DateTime date, MealSlot slot) =>
      '${date.year}-${date.month}-${date.day}|${slot.name}';

  MealMenu? _findMenu(MealRow row) =>
      _menusByKey[_key(row.date, row.slot)];

  bool _needsHallLoad(MealMenu? menu, Hall hall) =>
      menu != null &&
      menu.hasHallOptions &&
      !menu.optionsByHall.containsKey(hall.id);

  Hall _defaultHallFor(MealMenu menu) {
    final defaultHallId = menu.optionsByHall.keys.firstOrNull;
    if (defaultHallId != null &&
        menu.halls.any((h) => h.id == defaultHallId)) {
      return menu.halls.firstWhere((h) => h.id == defaultHallId);
    }
    return menu.halls.isNotEmpty
        ? menu.halls.first
        : const Hall(id: '1', name: 'مرکزی');
  }

  void _reconcileGlobalHall() {
    final activeRows = _orderedRows;
    if (activeRows.isEmpty) {
      _globalHall = null;
      return;
    }
    final remainingSelectedHalls = <String, Hall>{};
    for (final r in activeRows) {
      final h = _selectedHalls[_key(r.date, r.slot)];
      if (h != null) {
        remainingSelectedHalls[h.id] = h;
      }
    }
    if (remainingSelectedHalls.length == 1) {
      _globalHall = remainingSelectedHalls.values.first;
    } else if (_globalHall != null &&
        !activeRows.any((r) {
          final menu = _findMenu(r);
          return menu != null &&
              menu.halls.any((h) => h.id == _globalHall!.id);
        })) {
      _globalHall = null;
    }
  }

  @override
  void initState() {
    super.initState();

    for (final m in widget.menus) {
      _menusByKey[_key(m.date, m.slot)] = m;
    }

    // 1. Gather all unique halls across selected meals
    final hallsSeen = <String, Hall>{};
    for (final row in _allRows) {
      final menu = _findMenu(row);
      if (menu != null) {
        for (final h in menu.halls) {
          hallsSeen.putIfAbsent(h.id, () => h);
        }
      }
    }

    Hall? preferredGlobal;
    for (final row in _allRows) {
      final menu = _findMenu(row);
      final renderedId = menu?.optionsByHall.keys.firstOrNull;
      if (renderedId != null && hallsSeen.containsKey(renderedId)) {
        preferredGlobal = hallsSeen[renderedId];
        break;
      }
    }
    _globalHall = preferredGlobal ?? hallsSeen.values.firstOrNull;

    // 2. Initialize default options and halls for each row
    final initialToLoad = <MealRow>[];
    for (final row in _allRows) {
      final key = _key(row.date, row.slot);
      final menu = _findMenu(row);
      if (menu != null) {
        final defaultHall = _defaultHallFor(menu);
        final hall =
            (_globalHall != null &&
                menu.halls.any((h) => h.id == _globalHall!.id))
            ? _globalHall!
            : defaultHall;
        _selectedHalls[key] = hall;

        // The dish must come from the same hall. A menu that has not read
        // this hall's `drpFood` yields no dishes, and no dish is better than
        // another hall's id (C3).
        final dishes = menu.dishesForHall(hall.id);
        if (dishes.isNotEmpty) {
          _selectedOptions[key] = dishes.first;
          _preferredDishKeys[key] = dishes.first.dishKey;
        } else if (_needsHallLoad(menu, hall)) {
          initialToLoad.add(row);
        }
      }
    }

    if (initialToLoad.isNotEmpty &&
        widget.onLoadHallOptions != null &&
        _globalHall != null) {
      final generations = <String, int>{};
      for (final row in initialToLoad) {
        final key = _key(row.date, row.slot);
        final gen = (_loadGeneration[key] ?? 0) + 1;
        _loadGeneration[key] = gen;
        generations[key] = gen;
        _loadingKeys.add(key);
        _hallLoadErrors.remove(key);
      }
      unawaited(_fetchHallOptions(initialToLoad, _globalHall!, generations));
    }
  }

  int get _totalPriceRial {
    var sum = 0;
    for (final row in _orderedRows) {
      final opt = _selectedOptions[_key(row.date, row.slot)];
      if (opt != null) {
        sum += opt.priceRial;
      }
    }
    return sum;
  }

  int? get _deficitRial {
    if (_orderedRows.isEmpty || widget.currentBalanceRial == null) return null;
    final deficit = _totalPriceRial - widget.currentBalanceRial!;
    return deficit > 0 ? deficit : null;
  }

  /// Whether every selected meal has a dish **from its own hall**.
  ///
  /// A hall whose `drpFood` was not read has no dishes, and confirming would
  /// silently send fewer meals than the sheet says.
  bool get _canConfirm =>
      _orderedRows.isNotEmpty &&
      _loadingKeys.isEmpty &&
      _orderedRows.every((row) {
        return _selectedOptions[_key(row.date, row.slot)] != null;
      });

  void _removeRow(MealRow row) => _removeRows([row]);

  void _removeRows(List<MealRow> rows, {MealSlot? fromSlot}) {
    final toRemove = rows
        .where((r) => !_removedKeys.contains(_key(r.date, r.slot)))
        .toList();
    if (toRemove.isEmpty) return;

    setState(() {
      final removedKeysList = <String>[];
      for (final row in toRemove) {
        final key = _key(row.date, row.slot);
        _savedSnapshots[key] = _RemovedRowSnapshot(
          row: row,
          hall: _selectedHalls[key],
          option: _selectedOptions[key],
          preferredDishKey: _preferredDishKeys[key],
        );
        _removedKeys.add(key);
        removedKeysList.add(key);
        _selectedOptions.remove(key);
        _selectedHalls.remove(key);
        _preferredDishKeys.remove(key);
        _loadingKeys.remove(key);
        _hallLoadErrors.remove(key);
        _loadGeneration[key] = (_loadGeneration[key] ?? 0) + 1;
      }
      _undoStack.add(_UndoEntry(keys: removedKeysList, slot: fromSlot));
      _reconcileGlobalHall();
    });
  }

  void _restoreKeys(Iterable<String> keysToRestore) {
    final targetKeys = keysToRestore.toSet();
    final rowsToRestore = _allRows.where((row) {
      final key = _key(row.date, row.slot);
      return targetKeys.contains(key) && _removedKeys.contains(key);
    }).toList();
    if (rowsToRestore.isEmpty) return;

    final toLoadByHall = <String, (Hall, List<MealRow>)>{};

    setState(() {
      final currentGlobalHall = _globalHall;
      final restoredKeySet = <String>{};

      for (final row in rowsToRestore) {
        final key = _key(row.date, row.slot);
        _removedKeys.remove(key);
        restoredKeySet.add(key);
        final snap = _savedSnapshots.remove(key);
        if (snap?.preferredDishKey != null) {
          _preferredDishKeys[key] = snap!.preferredDishKey!;
        }

        final menu = _findMenu(row);
        if (menu != null) {
          final snapHall = snap?.hall;
          final snapHallValid =
              snapHall != null && menu.halls.any((h) => h.id == snapHall.id);
          final globalHallValid =
              currentGlobalHall != null &&
              menu.halls.any((h) => h.id == currentGlobalHall.id);

          final Hall hall;
          if (snapHallValid &&
              (currentGlobalHall == null ||
                  currentGlobalHall.id == snapHall.id)) {
            hall = snapHall;
          } else if (globalHallValid) {
            hall = currentGlobalHall;
          } else if (snapHallValid) {
            hall = snapHall;
          } else {
            hall = _defaultHallFor(menu);
          }

          _selectedHalls[key] = hall;
          _hallLoadErrors.remove(key);
          _loadingKeys.remove(key);

          final dishes = menu.dishesForHall(hall.id);
          if (snap?.option != null &&
              dishes.any((d) => d.id == snap!.option!.id)) {
            _selectedOptions[key] = dishes.firstWhere(
              (d) => d.id == snap!.option!.id,
            );
          } else {
            _reconcileDish(key, menu, hall);
          }

          if (_selectedOptions[key] == null && _needsHallLoad(menu, hall)) {
            toLoadByHall
                .putIfAbsent(hall.id, () => (hall, <MealRow>[]))
                .$2
                .add(row);
          }
        }
      }

      final prunedStack = <_UndoEntry>[];
      for (final entry in _undoStack) {
        final remaining = entry.keys
            .where((k) => !restoredKeySet.contains(k))
            .toList();
        if (remaining.isNotEmpty) {
          prunedStack.add(
            _UndoEntry(
              keys: remaining,
              slot: remaining.length == entry.keys.length ? entry.slot : null,
            ),
          );
        }
      }
      _undoStack
        ..clear()
        ..addAll(prunedStack);

      _reconcileGlobalHall();
    });

    for (final entry in toLoadByHall.values) {
      unawaited(_loadHallOptionsFor(entry.$2, entry.$1));
    }
  }

  void _undoLastRemoval() {
    if (_undoStack.isEmpty) return;
    final last = _undoStack.last;
    _restoreKeys(last.keys);
  }

  void _restoreAll() {
    if (_removedKeys.isEmpty) return;
    _restoreKeys(_removedKeys.toList());
  }

  String _undoBannerText(_UndoEntry entry) {
    if (entry.slot != null) {
      return '${toPersianDigits(entry.keys.length)} وعده ${mealSlotPersian(entry.slot!)} حذف شد';
    }
    if (entry.keys.length == 1) {
      final targetKey = entry.keys.first;
      final row = _allRows
          .where((r) => _key(r.date, r.slot) == targetKey)
          .firstOrNull;
      if (row != null) {
        return '«${mealSlotPersian(row.slot)} ${formatPersianDate(row.date)}» حذف شد';
      }
    }
    return '${toPersianDigits(entry.keys.length)} وعده حذف شد';
  }

  List<MealOffering> _buildOfferings() {
    final list = <MealOffering>[];
    for (final row in _orderedRows) {
      final key = _key(row.date, row.slot);
      final opt = _selectedOptions[key];
      final hall = _selectedHalls[key];
      if (opt != null && hall != null) {
        list.add(
          MealOffering(
            date: row.date,
            slot: row.slot,
            hall: hall,
            option: opt,
            reservable: true,
          ),
        );
      }
    }
    return list;
  }

  /// Keeps the row's dish when the new hall offers it (by exact ID or by
  /// normalized dish name), and otherwise takes the new hall's first dish.
  ///
  /// Dish ids belong to one hall, so an id the new hall does not list is the
  /// previous hall's and must never be carried over (C3).
  void _reconcileDish(String key, MealMenu? menu, Hall hall) {
    final previous = _selectedOptions[key];
    if (previous != null) {
      _preferredDishKeys[key] = previous.dishKey;
    }
    final dishes = menu?.dishesForHall(hall.id) ?? const <MenuOption>[];
    if (dishes.isEmpty) {
      _selectedOptions.remove(key);
      return;
    }
    if (previous != null) {
      for (final dish in dishes) {
        if (dish.id == previous.id) {
          _selectedOptions[key] = dish;
          _preferredDishKeys[key] = dish.dishKey;
          return;
        }
      }
    }
    final preferredKey = _preferredDishKeys[key];
    if (preferredKey != null) {
      for (final dish in dishes) {
        if (dish.dishKey == preferredKey) {
          _selectedOptions[key] = dish;
          return;
        }
      }
    }
    _selectedOptions[key] = dishes.first;
  }

  Future<void> _loadHallOptionsFor(List<MealRow> rows, Hall hall) async {
    final loader = widget.onLoadHallOptions;
    if (loader == null || rows.isEmpty) return;

    final generations = <String, int>{};
    setState(() {
      for (final row in rows) {
        final key = _key(row.date, row.slot);
        final gen = (_loadGeneration[key] ?? 0) + 1;
        _loadGeneration[key] = gen;
        generations[key] = gen;
        _loadingKeys.add(key);
        _hallLoadErrors.remove(key);
      }
    });

    await _fetchHallOptions(rows, hall, generations);
  }

  Future<void> _fetchHallOptions(
    List<MealRow> targets,
    Hall hall,
    Map<String, int> generations,
  ) async {
    final loader = widget.onLoadHallOptions;
    if (loader == null || targets.isEmpty) return;

    final refs = [
      for (final row in targets) MealRef(date: row.date, slot: row.slot),
    ];

    try {
      final fetched = await loader(refs, hall.id);
      if (!mounted) return;

      setState(() {
        for (var i = 0; i < targets.length; i++) {
          final row = targets[i];
          final ref = refs[i];
          final key = _key(row.date, row.slot);
          final options = fetched[ref];
          final existing = _menusByKey[key];
          if (options != null && existing != null) {
            _menusByKey[key] = MealMenu(
              date: existing.date,
              slot: existing.slot,
              halls: existing.halls,
              dishes: existing.dishes,
              reservable: existing.reservable,
              optionsByHall: {...existing.optionsByHall, hall.id: options},
            );
          }

          if (_loadGeneration[key] == generations[key]) {
            _loadingKeys.remove(key);
            if (options == null) {
              _hallLoadErrors[key] =
                  'لیست غذای این سلف دریافت نشد. دوباره تلاش کنید.';
            } else {
              _hallLoadErrors.remove(key);
              final activeHall = _selectedHalls[key];
              if (activeHall != null && activeHall.id == hall.id) {
                _reconcileDish(key, _menusByKey[key], activeHall);
              }
            }
          }
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        for (final row in targets) {
          final key = _key(row.date, row.slot);
          if (_loadGeneration[key] == generations[key]) {
            _loadingKeys.remove(key);
            _hallLoadErrors[key] =
                'خطا در دریافت لیست غذای این سلف. اتصال را بررسی کنید.';
          }
        }
      });
    }
  }

  void _applyGlobalHall(Hall hall) {
    final toLoad = <MealRow>[];
    setState(() {
      _globalHall = hall;
      for (final row in _orderedRows) {
        final key = _key(row.date, row.slot);
        final menu = _findMenu(row);
        if (menu != null && menu.halls.any((h) => h.id == hall.id)) {
          _selectedHalls[key] = hall;
          _loadGeneration[key] = (_loadGeneration[key] ?? 0) + 1;
          _loadingKeys.remove(key);
          _hallLoadErrors.remove(key);
          _reconcileDish(key, menu, hall);
          if (_needsHallLoad(menu, hall)) {
            toLoad.add(row);
          }
        }
      }
    });
    if (toLoad.isNotEmpty) {
      unawaited(_loadHallOptionsFor(toLoad, hall));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = _totalPriceRial;
    final deficit = _deficitRial;

    // Unique halls available across all selected meals
    final hallsSeen = <String, Hall>{};
    for (final row in _orderedRows) {
      final menu = _findMenu(row);
      if (menu != null) {
        for (final h in menu.halls) {
          hallsSeen.putIfAbsent(h.id, () => h);
        }
      }
    }
    final uniqueHalls = hallsSeen.values.toList();

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.85,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'رزرو دسته‌ای ${toPersianDigits(_orderedRows.length)} وعده',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'سلف و نوع غذای دلخواه هر وعده را انتخاب کنید.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.accountName != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer.withValues(
                          alpha: 0.7,
                        ),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: theme.colorScheme.primary.withValues(
                            alpha: 0.3,
                          ),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.person,
                            size: 14,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            widget.accountName!,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onPrimaryContainer,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),

              // Global Hall Selector (if multiple halls exist)
              if (uniqueHalls.length > 1) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withValues(
                      alpha: 0.5,
                    ),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.5,
                      ),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.restaurant,
                            size: 16,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'سلف تحویل برای همه وعده‌ها:',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: uniqueHalls.map((hall) {
                          final isSelected = _globalHall?.id == hall.id;
                          return ChoiceChip(
                            label: Text(hall.name),
                            selected: isSelected,
                            onSelected: (_) => _applyGlobalHall(hall),
                            visualDensity: VisualDensity.compact,
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],

              // Quick Meal Slot Filter Chips (if multiple meal slots exist)
              if (_availableSlots.length > 1) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: _availableSlots.map((slot) {
                    final activeInSlot = _orderedRows
                        .where((r) => r.slot == slot)
                        .toList();
                    final isSelected = activeInSlot.isNotEmpty;
                    final labelText = isSelected
                        ? '${mealSlotPersian(slot)} (${toPersianDigits(activeInSlot.length)})'
                        : mealSlotPersian(slot);
                    return FilterChip(
                      label: Text(labelText),
                      selected: isSelected,
                      visualDensity: VisualDensity.compact,
                      onSelected: _busy
                          ? null
                          : (selected) {
                              if (selected) {
                                final slotKeys = _allRows
                                    .where((r) => r.slot == slot)
                                    .map((r) => _key(r.date, r.slot));
                                _restoreKeys(slotKeys);
                              } else {
                                _removeRows(activeInSlot, fromSlot: slot);
                              }
                            },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
              ],

              // Meal Items List
              Expanded(
                child: _orderedRows.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.playlist_remove_rounded,
                                size: 40,
                                color: theme.colorScheme.outline,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'وعده‌ای در لیست رزرو باقی نمانده است.',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 8),
                              TextButton.icon(
                                onPressed: _busy ? null : _restoreAll,
                                icon: const Icon(
                                  Icons.restore_rounded,
                                  size: 18,
                                ),
                                label: const Text('بازگردانی همه وعده‌ها'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: _orderedRows.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final row = _orderedRows[index];
                          final key = _key(row.date, row.slot);
                          final menu = _findMenu(row);
                          final selectedOption = _selectedOptions[key];
                          final selectedHall = _selectedHalls[key];
                          final isLoading = _loadingKeys.contains(key);
                          final loadError = _hallLoadErrors[key];
                          final dishes = menu == null
                              ? const <MenuOption>[]
                              : menu.dishesForHall(selectedHall?.id ?? '');
                          final halls = menu?.halls ?? const [];

                          return Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: theme.colorScheme.outlineVariant
                                    .withValues(alpha: 0.4),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Day and Slot Title
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${mealSlotPersian(row.slot)} — ${formatPersianDate(row.date)}',
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.bold,
                                            ),
                                      ),
                                    ),
                                    if (selectedOption != null)
                                      MoneyText(
                                        selectedOption.priceRial,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.bold,
                                              color: theme.colorScheme.primary,
                                            ),
                                      ),
                                    const SizedBox(width: 4),
                                    IconButton(
                                      onPressed: _busy
                                          ? null
                                          : () => _removeRow(row),
                                      icon: const Icon(
                                        Icons.delete_outline,
                                        size: 20,
                                      ),
                                      tooltip: 'حذف از لیست رزرو گروهی',
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 32,
                                        minHeight: 32,
                                      ),
                                      style: IconButton.styleFrom(
                                        foregroundColor:
                                            theme.colorScheme.error,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),

                          // Dish choices (loading / error / options / empty)
                          if (isLoading) ...[
                            Row(
                              children: [
                                const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'در حال دریافت لیست غذای این سلف...',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ] else if (loadError != null) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.errorContainer
                                    .withValues(alpha: 0.5),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.error_outline,
                                    size: 16,
                                    color: theme.colorScheme.error,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      loadError,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onErrorContainer,
                                          ),
                                    ),
                                  ),
                                  if (selectedHall != null &&
                                      widget.onLoadHallOptions != null)
                                    TextButton(
                                      onPressed: () => unawaited(
                                        _loadHallOptionsFor(
                                          [row],
                                          selectedHall,
                                        ),
                                      ),
                                      style: TextButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                      ),
                                      child: const Text('تلاش مجدد'),
                                    ),
                                ],
                              ),
                            ),
                          ] else if (dishes.length > 1) ...[
                            Text(
                              'انتخاب غذا:',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 4),
                            ...dishes.map((opt) {
                              final isChosen = selectedOption?.id == opt.id;
                              return InkWell(
                                onTap: () {
                                  setState(() {
                                    _selectedOptions[key] = opt;
                                    _preferredDishKeys[key] = opt.dishKey;
                                  });
                                },
                                borderRadius: BorderRadius.circular(8),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                    horizontal: 4,
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 18,
                                        height: 18,
                                        margin: const EdgeInsets.only(left: 8),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: isChosen
                                                ? theme.colorScheme.primary
                                                : theme.colorScheme.outline,
                                            width: 2,
                                          ),
                                        ),
                                        child: isChosen
                                            ? Center(
                                                child: Container(
                                                  width: 9,
                                                  height: 9,
                                                  decoration: BoxDecoration(
                                                    shape: BoxShape.circle,
                                                    color: theme
                                                        .colorScheme
                                                        .primary,
                                                  ),
                                                ),
                                              )
                                            : null,
                                      ),
                                      Expanded(
                                        child: Text(
                                          opt.name,
                                          style: TextStyle(
                                            fontWeight: isChosen
                                                ? FontWeight.bold
                                                : FontWeight.normal,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        formatTomanPersian(opt.priceRial),
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: isChosen
                                                  ? theme.colorScheme.primary
                                                  : theme
                                                        .colorScheme
                                                        .onSurfaceVariant,
                                              fontSize: 12,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }),
                          ] else if (dishes.isNotEmpty) ...[
                            Row(
                              children: [
                                Icon(
                                  Icons.check_circle_outline,
                                  size: 16,
                                  color: AppColors.heldOf(context),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    dishes.first.name,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ] else if (selectedHall != null &&
                              _needsHallLoad(menu, selectedHall)) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.surfaceContainerHighest
                                    .withValues(alpha: 0.5),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'لیست غذای این سلف خوانده نشده است.',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                    ),
                                  ),
                                  if (widget.onLoadHallOptions != null)
                                    TextButton(
                                      onPressed: () => unawaited(
                                        _loadHallOptionsFor(
                                          [row],
                                          selectedHall,
                                        ),
                                      ),
                                      style: TextButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                      ),
                                      child: const Text('دریافت لیست غذا'),
                                    ),
                                ],
                              ),
                            ),
                          ] else if (menu != null) ...[
                            Text(
                              'برای این وعده در این سلف غذایی تعریف نشده است.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],

                          // Per-meal hall override (if multiple halls for this slot)
                          if (halls.length > 1) ...[
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Text(
                                  'سلف این وعده: ',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                DropdownButton<String>(
                                  value:
                                      (selectedHall != null &&
                                          halls.any(
                                            (h) => h.id == selectedHall.id,
                                          ))
                                      ? selectedHall.id
                                      : halls.first.id,
                                  isDense: true,
                                  underline: const SizedBox(),
                                  items: halls.map((h) {
                                    return DropdownMenuItem<String>(
                                      value: h.id,
                                      child: Text(
                                        h.name,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                  onChanged: (val) {
                                    if (val != null) {
                                      final chosen = halls.firstWhere(
                                        (h) => h.id == val,
                                      );
                                      setState(() {
                                        _selectedHalls[key] = chosen;
                                        final selectedIds = _selectedHalls
                                            .values
                                            .map((h) => h.id)
                                            .toSet();
                                        _globalHall = selectedIds.length == 1
                                            ? chosen
                                            : null;
                                        _loadGeneration[key] =
                                            (_loadGeneration[key] ?? 0) + 1;
                                        _loadingKeys.remove(key);
                                        _hallLoadErrors.remove(key);
                                        // The new hall has its own option ids.
                                        // Keep the dish only if this hall lists
                                        // it; otherwise match by name or take
                                        // this hall's first.
                                        _reconcileDish(key, menu, chosen);
                                      });
                                      if (_needsHallLoad(menu, chosen)) {
                                        unawaited(
                                          _loadHallOptionsFor([row], chosen),
                                        );
                                      }
                                    }
                                  },
                                ),
                              ],
                            ),
                          ] else if (halls.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              'سلف: ${halls.first.name}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.outline,
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),

              if (_undoStack.isNotEmpty && _orderedRows.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondaryContainer.withValues(
                      alpha: 0.45,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.history_rounded,
                        size: 16,
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _undoBannerText(_undoStack.last),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSecondaryContainer,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TextButton(
                        onPressed: _busy ? null : _undoLastRemoval,
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        child: const Text('بازگردانی'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ] else
                const SizedBox(height: 12),

              // Bottom Summary & Actions
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('مجموع مبلغ:'),
                        Text(
                          formatTomanPersian(total),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                    if (widget.currentBalanceRial != null) ...[
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'موجودی حساب:',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          Text(
                            formatTomanPersian(widget.currentBalanceRial!),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (deficit != null) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 18,
                              color: theme.colorScheme.error,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'کسری موجودی: ${formatTomanPersian(deficit)}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onErrorContainer,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 12),

              // Action Buttons
              if (deficit != null)
                FilledButton.icon(
                  onPressed: (_busy || !_canConfirm)
                      ? null
                      : () {
                          Navigator.of(context).pop();
                          final offerings = _buildOfferings();
                          widget.onTopUp?.call(deficit, offerings);
                        },
                  icon: const Icon(Icons.account_balance_wallet_outlined),
                  label: Text(
                    'شارژ حساب (${formatTomanPersian(deficit)}) و رزرو خودکار',
                  ),
                )
              else
                FilledButton.icon(
                  onPressed: (_busy || !_canConfirm)
                      ? null
                      : () async {
                          setState(() => _busy = true);
                          final offerings = _buildOfferings();
                          Navigator.of(context).pop();
                          await widget.onConfirm(offerings);
                        },
                  icon: _busy
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: theme.colorScheme.onPrimary,
                          ),
                        )
                      : const Icon(Icons.check),
                  label: Text(
                    'تایید و ثبت رزرو (${toPersianDigits(_orderedRows.length)} وعده)',
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
