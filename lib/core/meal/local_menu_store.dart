/// The local store of bookable meal menus — the source of truth for offline menu viewing.
///
/// Keeps the weekly reservation table responsive (instant load) and functional offline.
///
/// ## Retention & Pruning Policy
///
/// University menus are kept up to [retentionDays] (default 28 days / 4 weeks)
/// so students can freely browse previous weeks even when offline.
/// A hard cap of [maxEntries] (default 120 slots) prevents pathological memory bloat.
library;

import 'models.dart';
import '../shared/persian.dart';

/// The local menu store.
///
/// Pure and synchronous: the platform layer owns the disk. That keeps the
/// retention policy and the digest logic testable on the VM with no device.
class LocalMenuStore {
  LocalMenuStore({
    this.retentionDays = 28,
    this.maxEntries = 120,
    Iterable<MealMenu> initial = const [],
  }) : assert(retentionDays > 0, 'retention must be positive'),
       assert(maxEntries > 0, 'maxEntries must be positive') {
    for (final menu in initial) {
      _bucket(null, create: true)![menuKey(menu)] = menu;
    }
  }

  /// How many days of menus to keep.
  final int retentionDays;

  /// Hard cap on stored menus.
  final int maxEntries;

  static const String _legacyScope = '';

  final Map<String, Map<String, MealMenu>> _byAccount = {};
  AccountId? _lastUpdatedAccountId;

  Map<String, MealMenu>? _bucket(AccountId? accountId, {bool create = false}) {
    final scope = accountId ?? _legacyScope;
    if (create) {
      return _byAccount.putIfAbsent(scope, () => <String, MealMenu>{});
    }
    return _byAccount[scope];
  }

  Map<String, MealMenu>? _readBucketFor(
    AccountId? accountId, {
    bool fallbackToLegacy = true,
  }) {
    if (accountId != null) {
      final own = _byAccount[accountId];
      if (own != null && own.isNotEmpty) return own;
      if (fallbackToLegacy) {
        final legacy = _byAccount[_legacyScope];
        if (legacy != null && legacy.isNotEmpty) return legacy;
      }
      return null;
    }

    final legacy = _byAccount[_legacyScope];
    if (legacy != null && legacy.isNotEmpty) return legacy;
    if (_lastUpdatedAccountId != null) {
      final last = _byAccount[_lastUpdatedAccountId];
      if (last != null && last.isNotEmpty) return last;
    }
    for (final bucket in _byAccount.values) {
      if (bucket.isNotEmpty) return bucket;
    }
    return null;
  }

  static List<MealMenu> _sortedValues(Map<String, MealMenu>? bucket) {
    if (bucket == null || bucket.isEmpty) return const [];
    final list = bucket.values.toList()
      ..sort((a, b) {
        final dateCmp = a.date.compareTo(b.date);
        if (dateCmp != 0) return dateCmp;
        return a.slot.index.compareTo(b.slot.index);
      });
    return list;
  }

  /// Whether any account-scoped menus have been stored.
  bool get hasAccountScopedMenus =>
      _byAccount.entries.any((e) => e.key.isNotEmpty && e.value.isNotEmpty);

  /// Whether [accountId] has its own stored menus (without legacy fallback).
  bool hasMenusForAccount(AccountId accountId) =>
      (_byAccount[accountId]?.isNotEmpty ?? false);

  /// Account IDs that currently hold stored menus.
  Set<AccountId> get accountIds => _byAccount.entries
      .where((e) => e.key.isNotEmpty && e.value.isNotEmpty)
      .map((e) => e.key)
      .toSet();

  int get count {
    if (hasAccountScopedMenus) {
      var total = 0;
      for (final entry in _byAccount.entries) {
        if (entry.key.isNotEmpty) total += entry.value.length;
      }
      return total;
    }
    return _byAccount[_legacyScope]?.length ?? 0;
  }

  /// Number of menus stored specifically for [accountId].
  int countForAccount(AccountId accountId) => _byAccount[accountId]?.length ?? 0;

  bool get isEmpty => _byAccount.values.every((m) => m.isEmpty);
  bool get isNotEmpty => !isEmpty;

  /// Returns stored menus sorted by date ascending, then slot order.
  List<MealMenu> get all => _sortedValues(_readBucketFor(null));

  /// Returns stored menus for [accountId], sorted by date ascending then slot.
  List<MealMenu> forAccount(
    AccountId accountId, {
    bool fallbackToLegacy = true,
  }) => _sortedValues(
    _readBucketFor(accountId, fallbackToLegacy: fallbackToLegacy),
  );

  /// Returns a snapshot of all account-scoped menus, keyed by account ID.
  Map<AccountId, List<MealMenu>> get allByAccount {
    final out = <AccountId, List<MealMenu>>{};
    for (final entry in _byAccount.entries) {
      if (entry.key.isEmpty || entry.value.isEmpty) continue;
      out[entry.key] = _sortedValues(entry.value);
    }
    return out;
  }

  /// Menus served on [date].
  List<MealMenu> forDate(DateTime date, {AccountId? accountId}) {
    final bucket = _readBucketFor(accountId);
    if (bucket == null || bucket.isEmpty) return const [];
    return bucket.values.where((m) => _sameDate(m.date, date)).toList()
      ..sort((a, b) => a.slot.index.compareTo(b.slot.index));
  }

  /// Menus served within the given collection of dates.
  List<MealMenu> forDates(Iterable<DateTime> dates, {AccountId? accountId}) {
    final bucket = _readBucketFor(accountId);
    if (bucket == null || bucket.isEmpty) return const [];
    final dateSet = dates.map(_dateOnly).toSet();
    return bucket.values
        .where((m) => dateSet.contains(_dateOnly(m.date)))
        .toList()
      ..sort((a, b) {
        final dateCmp = a.date.compareTo(b.date);
        if (dateCmp != 0) return dateCmp;
        return a.slot.index.compareTo(b.slot.index);
      });
  }

  /// Finds the menu for (date, slot), if any.
  MealMenu? find(
    DateTime date,
    MealSlot slot, {
    AccountId? accountId,
    bool fallbackToLegacy = true,
  }) => _readBucketFor(
    accountId,
    fallbackToLegacy: fallbackToLegacy,
  )?[keyFor(date, slot)];

  /// Records a menu, replacing any existing entry for that (date, slot).
  void put(MealMenu menu, {AccountId? accountId}) {
    _bucket(accountId, create: true)![menuKey(menu)] = menu;
    if (accountId != null) {
      _lastUpdatedAccountId = accountId;
    }
  }

  /// Upserts incoming menus into the store, updating dishes, halls, and
  /// reservable status to match current authoritative portal offerings.
  ///
  /// When [accountId] is supplied, menus are stored strictly in that
  /// account's own bucket so tariffs and halls from one student account never
  /// leak to another.
  void upsert(Iterable<MealMenu> menus, {AccountId? accountId}) {
    if (menus.isEmpty) return;
    final bucket = _bucket(accountId, create: true)!;
    if (accountId != null) {
      _lastUpdatedAccountId = accountId;
      _byAccount.remove(_legacyScope);
    }

    for (final incoming in menus) {
      final key = menuKey(incoming);
      final existing = bucket[key];
      if (existing == null) {
        bucket[key] = incoming;
      } else {
        final dishesChanged = _dishesOrPricesChanged(existing, incoming);

        final List<Hall> halls;
        if (accountId != null) {
          halls = incoming.halls.isNotEmpty
              ? incoming.halls.toList()
              : existing.halls;
        } else {
          // Merge halls by ID for legacy unscoped callers
          final hallsMap = {for (final h in existing.halls) h.id: h};
          for (final h in incoming.halls) {
            hallsMap[h.id] = h;
          }
          halls = hallsMap.values.toList();
        }

        // Dishes represent current offerings for this slot from the cafeteria.
        // Incoming authoritative dishes replace existing to avoid retaining obsolete/cancelled dishes.
        final dishes = incoming.dishes.isNotEmpty
            ? incoming.dishes.toList()
            : existing.dishes;

        // Drop stale per-hall caches when dish names or prices changed so old
        // prices never survive under a previously cached hall entry.
        final Map<String, List<MenuOption>> mergedOptionsByHall;
        if (dishesChanged) {
          mergedOptionsByHall = Map<String, List<MenuOption>>.from(
            incoming.optionsByHall,
          );
        } else {
          mergedOptionsByHall = <String, List<MenuOption>>{
            ...existing.optionsByHall,
            ...incoming.optionsByHall,
          };
          if (accountId != null && halls.isNotEmpty) {
            final validHallIds = {for (final h in halls) h.id};
            mergedOptionsByHall.removeWhere(
              (hallId, _) => !validHallIds.contains(hallId),
            );
          }
        }

        bucket[key] = MealMenu(
          date: incoming.date,
          slot: incoming.slot,
          halls: halls,
          dishes: dishes,
          optionsByHall: mergedOptionsByHall,
          reservable: incoming.reservable,
        );
      }
    }
  }

  /// Checks whether [incoming] menus contain any differences or additions
  /// compared to what is currently held in this store for those dates/slots.
  bool hasChanges(Iterable<MealMenu> incoming, {AccountId? accountId}) {
    if (incoming.isEmpty) return false;
    for (final inc in incoming) {
      final existing = find(inc.date, inc.slot, accountId: accountId);
      // New slot/date not previously stored (e.g. next week published)
      if (existing == null) return true;
      if (existing.reservable != inc.reservable) return true;

      // Check dishes count and details
      if (existing.dishes.length != inc.dishes.length) return true;
      final existingDishes = {for (final d in existing.dishes) d.id: d};
      for (final d in inc.dishes) {
        final ex = existingDishes[d.id];
        if (ex == null || ex.name != d.name || ex.priceRial != d.priceRial) {
          return true;
        }
      }

      // Check if incoming introduced any new halls
      final existingHallIds = {for (final h in existing.halls) h.id};
      for (final h in inc.halls) {
        if (!existingHallIds.contains(h.id)) return true;
      }

      // Check optionsByHall
      if (existing.optionsByHall.length != inc.optionsByHall.length) return true;
      for (final entry in inc.optionsByHall.entries) {
        final existingOptions = existing.optionsByHall[entry.key];
        if (existingOptions == null ||
            existingOptions.length != entry.value.length) {
          return true;
        }
        final existingDishes = {for (final d in existingOptions) d.id: d};
        for (final d in entry.value) {
          final ex = existingDishes[d.id];
          if (ex == null || ex.name != d.name || ex.priceRial != d.priceRial) {
            return true;
          }
        }
      }
    }
    return false;
  }

  /// Compares [incoming] menus against currently stored menus.
  ///
  /// Only reports meaningful changes:
  ///   1. [nextWeekPublished]: Next week's meal schedule has been published for
  ///      the first time.
  ///   2. [changedMenus]: Existing (date, slot) menus whose dish types or
  ///      prices have changed.
  ///
  /// Hall differences across accounts or redundant identical menus do NOT
  /// produce changes.
  MenuDiffResult diff(
    Iterable<MealMenu> incoming,
    DateTime now, {
    AccountId? accountId,
  }) {
    final baseline = _readBucketFor(accountId);
    if (incoming.isEmpty || baseline == null || baseline.isEmpty) {
      return const MenuDiffResult();
    }

    final currentSat = weekStartSaturday(now);
    final nextSat = currentSat.add(const Duration(days: 7));

    final hadNextWeekBefore = baseline.values.any(
      (m) => !m.date.isBefore(nextSat),
    );
    final incomingHasNextWeek = incoming.any((m) => !m.date.isBefore(nextSat));

    final nextWeekPublished = !hadNextWeekBefore && incomingHasNextWeek;

    final changedMenus = <MealMenuChange>[];
    for (final inc in incoming) {
      final existing = baseline[keyFor(inc.date, inc.slot)];
      if (existing == null) {
        // New slot/date not previously stored; if it's next week, it's covered
        // by nextWeekPublished.
        continue;
      }

      if (_dishesOrPricesChanged(existing, inc)) {
        changedMenus.add(
          MealMenuChange(
            date: inc.date,
            slot: inc.slot,
            oldDishes: existing.dishes,
            newDishes: inc.dishes,
          ),
        );
      }
    }

    return MenuDiffResult(
      nextWeekPublished: nextWeekPublished,
      changedMenus: changedMenus,
    );
  }

  static bool _dishesOrPricesChanged(MealMenu existing, MealMenu incoming) {
    if (existing.dishes.isEmpty || incoming.dishes.isEmpty) {
      return false;
    }
    if (existing.dishes.length != incoming.dishes.length) {
      return true;
    }
    final existingSorted = existing.dishes.toList()
      ..sort((a, b) {
        final nameCmp = a.name.compareTo(b.name);
        if (nameCmp != 0) return nameCmp;
        final priceCmp = a.priceRial.compareTo(b.priceRial);
        if (priceCmp != 0) return priceCmp;
        return a.id.compareTo(b.id);
      });
    final incomingSorted = incoming.dishes.toList()
      ..sort((a, b) {
        final nameCmp = a.name.compareTo(b.name);
        if (nameCmp != 0) return nameCmp;
        final priceCmp = a.priceRial.compareTo(b.priceRial);
        if (priceCmp != 0) return priceCmp;
        return a.id.compareTo(b.id);
      });

    for (var i = 0; i < existingSorted.length; i++) {
      final ex = existingSorted[i];
      final inc = incomingSorted[i];
      if (ex.name != inc.name || ex.priceRial != inc.priceRial) {
        return true;
      }
    }
    return false;
  }

  /// Replaces every stored menu with [menus] (for [accountId], or unscoped
  /// when [accountId] is null).
  void replaceAll(Iterable<MealMenu> menus, {AccountId? accountId}) {
    if (accountId == null) {
      _byAccount.clear();
      _lastUpdatedAccountId = null;
      final bucket = _bucket(null, create: true)!;
      for (final m in menus) {
        bucket[menuKey(m)] = m;
      }
    } else {
      _byAccount.remove(_legacyScope);
      replaceForAccount(accountId, menus);
    }
  }

  /// Replaces only [accountId]'s menus without touching other accounts.
  void replaceForAccount(AccountId accountId, Iterable<MealMenu> menus) {
    final bucket = <String, MealMenu>{};
    for (final m in menus) {
      bucket[menuKey(m)] = m;
    }
    if (bucket.isEmpty) {
      _byAccount.remove(accountId);
      if (_lastUpdatedAccountId == accountId) {
        _lastUpdatedAccountId = accountIds.firstOrNull;
      }
    } else {
      _byAccount[accountId] = bucket;
      _lastUpdatedAccountId = accountId;
    }
  }

  /// Replaces the entire store with per-account menu lists.
  void replaceAllByAccount(Map<AccountId, List<MealMenu>> byAccount) {
    _byAccount.clear();
    _lastUpdatedAccountId = null;
    for (final entry in byAccount.entries) {
      if (entry.key.isEmpty || entry.value.isEmpty) continue;
      final bucket = <String, MealMenu>{};
      for (final m in entry.value) {
        bucket[menuKey(m)] = m;
      }
      if (bucket.isNotEmpty) {
        _byAccount[entry.key] = bucket;
        _lastUpdatedAccountId = entry.key;
      }
    }
  }

  /// Removes the menu for (date, slot).
  bool remove(DateTime date, MealSlot slot, {AccountId? accountId}) {
    final bucket = _bucket(accountId);
    if (bucket == null) return false;
    final removed = bucket.remove(keyFor(date, slot)) != null;
    if (bucket.isEmpty) {
      _byAccount.remove(accountId ?? _legacyScope);
      if (accountId != null && _lastUpdatedAccountId == accountId) {
        _lastUpdatedAccountId = accountIds.firstOrNull;
      }
    }
    return removed;
  }

  /// Removes all menus stored for [accountId].
  bool removeAccount(AccountId accountId) {
    final removed = _byAccount.remove(accountId) != null;
    if (removed && _lastUpdatedAccountId == accountId) {
      _lastUpdatedAccountId = accountIds.firstOrNull;
    }
    return removed;
  }

  /// Clears all menus.
  void clear() {
    _byAccount.clear();
    _lastUpdatedAccountId = null;
  }

  /// Drops menus that fall outside the retention window or exceed the hard cap.
  int prune(DateTime now) {
    final cutoff = DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).subtract(Duration(days: retentionDays));

    var removedTotal = 0;
    final emptyScopes = <String>[];

    for (final entry in _byAccount.entries) {
      final bucket = entry.value;
      final before = bucket.length;

      // 1. Drop menus older than the retention cutoff.
      bucket.removeWhere((_, menu) => menu.date.isBefore(cutoff));

      // 2. Cap-based: drop the oldest by date if still exceeding maxEntries.
      if (bucket.length > maxEntries) {
        final sortedByDate = bucket.values.toList()
          ..sort((a, b) => a.date.compareTo(b.date));
        final excess = bucket.length - maxEntries;
        for (var i = 0; i < excess; i++) {
          bucket.remove(menuKey(sortedByDate[i]));
        }
      }

      removedTotal += before - bucket.length;
      if (bucket.isEmpty) {
        emptyScopes.add(entry.key);
      }
    }

    for (final scope in emptyScopes) {
      _byAccount.remove(scope);
      if (_lastUpdatedAccountId == scope) {
        _lastUpdatedAccountId = accountIds.firstOrNull;
      }
    }

    return removedTotal;
  }

  /// The date after which a menu is obsolete.
  DateTime retentionCutoff(DateTime now) => DateTime.utc(
    now.year,
    now.month,
    now.day,
  ).subtract(Duration(days: retentionDays));

  static String keyFor(DateTime date, MealSlot slot) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}|${slot.name}';

  static String menuKey(MealMenu menu) => keyFor(menu.date, menu.slot);

  static bool _sameDate(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static String _dateOnly(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// Compares two lists of menus for equality.
bool menusEqual(List<MealMenu> a, List<MealMenu> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  final mapB = {for (final m in b) LocalMenuStore.menuKey(m): m};
  for (final ma in a) {
    final mb = mapB[LocalMenuStore.menuKey(ma)];
    if (mb == null) return false;
    if (ma.reservable != mb.reservable) return false;
    if (ma.halls.length != mb.halls.length) return false;
    if (ma.dishes.length != mb.dishes.length) return false;
    for (var i = 0; i < ma.halls.length; i++) {
      if (ma.halls[i].id != mb.halls[i].id ||
          ma.halls[i].name != mb.halls[i].name) {
        return false;
      }
    }
    for (var i = 0; i < ma.dishes.length; i++) {
      if (ma.dishes[i].id != mb.dishes[i].id ||
          ma.dishes[i].name != mb.dishes[i].name ||
          ma.dishes[i].priceRial != mb.dishes[i].priceRial) {
        return false;
      }
    }
  }
  return true;
}

/// The result of comparing incoming menus with locally stored menus.
class MenuDiffResult {
  const MenuDiffResult({
    this.nextWeekPublished = false,
    this.changedMenus = const [],
  });

  /// True when incoming menus contain meals for next week (or beyond) that
  /// were not previously in the store.
  final bool nextWeekPublished;

  /// Existing menus whose dish types (names, count) or prices changed.
  final List<MealMenuChange> changedMenus;

  bool get hasMeaningfulChanges => nextWeekPublished || changedMenus.isNotEmpty;
}

/// A specific change in dishes or prices for a (date, slot).
class MealMenuChange {
  const MealMenuChange({
    required this.date,
    required this.slot,
    this.oldDishes = const [],
    this.newDishes = const [],
  });

  final DateTime date;
  final MealSlot slot;
  final List<MenuOption> oldDishes;
  final List<MenuOption> newDishes;
}
