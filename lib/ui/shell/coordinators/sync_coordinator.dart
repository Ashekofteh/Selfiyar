/// Coordinates portal synchronization, CAPTCHA fallback, portal messages,
/// and per-account menu hydration for `HomeShell`.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/auth/account.dart';
import '../../../core/auth/session.dart'
    show SessionNeedsCaptcha, SessionReady, SessionUnavailable;
import '../../../core/meal/local_menu_store.dart';
import '../../../core/meal/models.dart';
import '../../../core/portal/portal.dart';
import '../../../core/shared/persian.dart';
import '../../../core/shared/time.dart';
import '../../../platform/notification_ids.dart';
import '../../../platform/portal_sync.dart';
import '../../features/accounts/captcha_dialog.dart';
import '../../features/accounts/portal_message_dialog.dart';
import 'shell_host.dart';

/// Manages portal sync, menu hydration, CAPTCHA resolution, and portal messages.
class SyncCoordinator {
  SyncCoordinator(this.host);

  final HomeShellHost host;

  bool isRefreshing = false;
  final AsyncMutex _captchaDialogMutex = AsyncMutex();
  final List<PortalMessage> _pendingPortalMessages = [];
  Timer? _portalMessageFlushTimer;
  bool _isShowingPortalMessages = false;
  final Set<AccountId> _menuFetchInFlight = {};
  bool _hasAutoRefreshedOnLaunch = false;

  void dispose() {
    _portalMessageFlushTimer?.cancel();
    _portalMessageFlushTimer = null;
  }

  void triggerAutoRefreshOnStartup() {
    if (_hasAutoRefreshedOnLaunch) return;
    if (host.state.accounts.isEmpty) return;
    if (host.services.connectivity.isOffline) return;
    _hasAutoRefreshedOnLaunch = true;
    unawaited(_autoRefreshOnStartup());
  }

  /// Performs a non-blocking parallel refresh upon application startup.
  ///
  /// Spins the refresh button smoothly, refreshes all accounts in parallel,
  /// hydrates missing per-account weekly menus when multiple accounts are
  /// registered, and avoids opening disruptive blocking CAPTCHA modals.
  Future<void> _autoRefreshOnStartup() async {
    await host.menuRestoreFuture;
    if (!host.mounted) return;
    final accounts = host.state.accounts;
    final needsPerAccountMenuSync =
        accounts.length > 1 &&
        accounts.any(
          (a) => !host.services.menuStore.store.hasMenusForAccount(a.id),
        );
    await refreshFromPortal(
      isAutoRefresh: true,
      fetchTableMenu: needsPerAccountMenuSync ? true : null,
    );
  }

  /// The balance shown to the student, when it is fresh enough to stand in
  /// for a pre-write portal read.
  ///
  /// The window is deliberately short: a stale figure must not stand in for
  /// the portal's own answer.
  int? freshBalanceRial(AccountId accountId) {
    final balance = host.state.balanceFor(accountId);
    final readAt = host.state.balanceReadAtFor(accountId);
    if (balance == null || readAt == null) return null;
    final age = DateTime.now().toUtc().difference(readAt.toUtc());
    return age < const Duration(minutes: 2) ? balance : null;
  }

  /// Fetches the fresh balance for [accountId] directly from the portal and
  /// updates state, keeping the reservations header and accounts screen in sync.
  Future<void> fetchAccountBalance(AccountId accountId) async {
    try {
      final balance = await host.services.sessions.withSession(
        accountId,
        (session) => host.services.client.fetchBalance(session),
      );
      if (host.mounted) {
        host.state.setBalance(accountId, balance.amountRial);
        if (balance.profileName != null &&
            balance.profileName!.trim().isNotEmpty) {
          await host.state.setProfileName(
            accountId,
            balance.profileName!.trim(),
          );
        }
      }
    } catch (e) {
      host.services.diagLog.record(
        area: 'balance',
        code: 'fetch_balance_failed',
        detail: e.runtimeType.toString(),
      );
      try {
        final syncResult = await host.sync.sync(accountId);
        if (syncResult.ok && host.mounted && syncResult.balanceRial != null) {
          host.state.setBalance(accountId, syncResult.balanceRial!);
        }
      } catch (fallbackError) {
        host.services.diagLog.record(
          area: 'balance',
          code: 'sync_fallback_failed',
          detail: fallbackError.runtimeType.toString(),
        );
      }
    }
  }

  void _notifyMealStatusChange(MealStatusChange change) {
    // Eaten/consumed meals should not trigger user notifications.
    if (change.type == MealChangeType.consumed) {
      return;
    }

    final jDate = toJalali(change.date);
    final slotStr = change.slot.persianName;
    final dish = change.dishName ?? 'غذا';
    final String title;
    final String body;

    switch (change.type) {
      case MealChangeType.consumed:
        return;
      case MealChangeType.cancelled:
        title = 'لغو رزرو';
        body = 'رزرو وعده «$dish» ($slotStr ${jDate.dayMonth}) لغو شد.';
      case MealChangeType.booked:
        title = 'ثبت رزرو';
        body = 'رزرو وعده «$dish» ($slotStr ${jDate.dayMonth}) ثبت شد.';
    }

    unawaited(
      host.services.bridge.postNotification(
        id: NotificationIds.mealStatusId(
          day: change.date.day,
          slotIndex: change.slot.index,
        ),
        title: title,
        body: body,
        deepLink: 'reservations://${change.accountId}',
      ),
    );

    if (host.mounted) {
      ScaffoldMessenger.of(host.context).showSnackBar(
        SnackBar(
          content: Text(body),
          duration: const Duration(seconds: 4),
          action: SnackBarAction(
            label: 'مشاهده',
            onPressed: () {
              host.state.selectReservationsAccount(change.accountId);
              host.setTabIndex(1);
            },
          ),
        ),
      );
    }
  }

  void _handleMenuDiff(MenuDiffResult diff) {
    if (diff.nextWeekPublished) {
      const msg = 'برنامه غذایی هفته بعد در سامانه فعال شد.';
      unawaited(
        host.services.bridge.postNotification(
          id: NotificationIds.menuWeekPublished,
          title: 'برنامه غذایی جدید',
          body: msg,
          deepLink: 'reservations://week/1',
        ),
      );
      if (host.mounted) {
        ScaffoldMessenger.of(host.context).showSnackBar(
          SnackBar(
            content: const Text(msg),
            duration: const Duration(seconds: 4),
            action: SnackBarAction(
              label: 'مشاهده',
              onPressed: () {
                host.setReservationsWeekOffset(1);
                host.setTabIndex(1);
              },
            ),
          ),
        );
      }
    }
    if (diff.changedMenus.isNotEmpty) {
      final String msg;
      if (diff.changedMenus.length == 1) {
        final m = diff.changedMenus.first;
        final jDate = toJalali(m.date);
        final weekday =
            (m.date.weekday >= 1 && m.date.weekday < persianWeekdays.length)
            ? persianWeekdays[m.date.weekday]
            : '';
        final slotStr = m.slot.persianName;
        msg =
            'برنامه غذایی: قیمت یا منوی وعده $slotStr $weekday (${jDate.dayMonth}) تغییر یافت.';
      } else {
        msg =
            'برنامه غذایی: منو یا قیمت ${toPersianDigits(diff.changedMenus.length)} وعده تغییر یافت.';
      }

      unawaited(
        host.services.bridge.postNotification(
          id: NotificationIds.menuChanged,
          title: 'تغییر در برنامه غذایی',
          body: msg,
          deepLink: 'reservations://menus',
        ),
      );
      if (host.mounted) {
        ScaffoldMessenger.of(host.context).showSnackBar(
          SnackBar(
            content: const Text('برنامه غذایی به‌روزرسانی شد.'),
            duration: const Duration(seconds: 4),
            action: host.tabIndex != 1
                ? SnackBarAction(
                    label: 'مشاهده',
                    onPressed: () => host.setTabIndex(1),
                  )
                : null,
          ),
        );
      }
    }
  }

  /// Refreshes state by querying the portal for all saved accounts,
  /// updates all balances and transactions, and updates the weekly reservation table.
  /// If [isAutoRefresh] is true, challenging CAPTCHA prompts are suppressed
  /// to keep startup non-intrusive.
  Future<void> refreshFromPortal({
    bool isAutoRefresh = false,
    bool? fetchTableMenu,
  }) async {
    if (host.services.connectivity.isOffline) {
      final online = await host.services.connectivity.checkConnection();
      if (!online) {
        final ctx = host.mountedContext;
        if (!isAutoRefresh && ctx != null && ctx.mounted) {
          ScaffoldMessenger.of(ctx).showSnackBar(
            const SnackBar(
              content: Text(
                'اتصال به اینترنت برقرار نیست. آخرین اطلاعات ذخیره‌شده نمایش داده می‌شوند.',
              ),
              duration: Duration(seconds: 4),
            ),
          );
        }
        return;
      }
    }
    if (isRefreshing) return;
    final accounts = host.state.accounts;
    if (accounts.isEmpty) return;

    final shouldFetchTable = fetchTableMenu ?? !isAutoRefresh;

    isRefreshing = true;
    host.state.setSyncing(true);

    try {
      final activeAccount = accounts.firstWhere(
        (a) => a.id == host.state.selectedReservationsAccountId,
        orElse: () => accounts.first,
      );
      final activeAccountId = activeAccount.id;

      // Prioritize the active account first in the pool so that menu fetching
      // unblocks without waiting behind other background accounts.
      final orderedAccounts = [
        activeAccount,
        ...accounts.where((a) => a.id != activeAccountId),
      ];

      final activeSyncCompleter = Completer<AccountSyncResult>();
      final otherAccountMenus = <AccountId, BookableMenuResult>{};

      // 1. Concurrently sync all accounts in parallel with bounded pool,
      // and simultaneously fetch the weekly bookable menus for active account.
      final syncFuture = _runInPool<SavedAccount, AccountSyncResult>(
        orderedAccounts,
        (account) async {
          try {
            final result = await _readAccount(
              account.id,
              isAutoRefresh: isAutoRefresh,
            );
            if (account.id == activeAccountId &&
                !activeSyncCompleter.isCompleted) {
              activeSyncCompleter.complete(result);
            }
            if (shouldFetchTable &&
                account.id != activeAccountId &&
                result.ok) {
              otherAccountMenus[account.id] = await _fetchBookableMenus(
                account.id,
                isAutoRefresh: isAutoRefresh,
              );
            }
            return result;
          } catch (e) {
            final fallback = AccountSyncResult(
              accountId: account.id,
              ok: false,
              error: e.toString(),
            );
            if (account.id == activeAccountId &&
                !activeSyncCompleter.isCompleted) {
              activeSyncCompleter.complete(fallback);
            }
            return fallback;
          }
        },
        maxConcurrency: 3,
      );

      final menuFuture = shouldFetchTable
          ? _fetchBookableMenus(
              activeAccountId,
              activeAccountSync: activeSyncCompleter.future,
              isAutoRefresh: isAutoRefresh,
            )
          : Future<BookableMenuResult>.value(const BookableMenuResult());

      final results = await Future.wait([syncFuture, menuFuture]);

      if (!host.mounted) return;

      final syncResults = results[0] as List<AccountSyncResult>;
      final bookableResult = results[1] as BookableMenuResult;

      // 2. Update weekly bookable menus per account if queried.
      if (shouldFetchTable) {
        final menusByAccount = <AccountId, BookableMenuResult>{
          activeAccountId: bookableResult,
          ...otherAccountMenus,
        };
        final now = host.services.clock.isSynced
            ? host.services.clock.portalTodayUtc
            : DateTime.now().toUtc();
        final activeMenus = bookableResult.menus;
        final activeDiff = activeMenus != null
            ? host.services.menuStore.store.diff(
                activeMenus.menus,
                now,
                accountId: activeAccountId,
              )
            : null;
        final activePartial = activeMenus?.partial ?? true;

        var anyUpserted = false;
        for (final entry in menusByAccount.entries) {
          final read = entry.value.menus;
          if (read != null) {
            host.services.menuStore.store.upsert(
              read.menus,
              accountId: entry.key,
            );
            anyUpserted = true;
          }
        }

        if (anyUpserted) {
          await host.services.menuStore.persist();
          host.state.menusChanged();
          if (host.mounted) {
            host.markNeedsBuild();
          }
        }

        if (activeDiff != null && !activePartial) {
          _handleMenuDiff(activeDiff);
        } else if (activeMenus == null &&
            !isAutoRefresh &&
            bookableResult.error != null &&
            host.tabIndex == 1) {
          host.showBookingProblem(
            'ارتباط با سامانه برقرار نشد. اتصال را بررسی کنید و دوباره تلاش '
            'کنید.',
          );
        }
      }

      // 3. Process account sync results and isolate transaction updates.
      for (final result in syncResults) {
        if (result.ok) {
          host.state.setBalance(result.accountId, result.balanceRial ?? 0);
          if (result.profileName != null &&
              result.profileName!.trim().isNotEmpty) {
            await host.state.setProfileName(
              result.accountId,
              result.profileName!.trim(),
            );
          }
          host.state.updateTransactionsForAccount(
            result.accountId,
            result.transactions,
          );
          for (final change in result.statusChanges) {
            _notifyMealStatusChange(change);
          }
        } else {
          host.state.setSyncError(
            result.accountId,
            result.error ?? 'خطای نامشخص',
          );
        }
      }

      await host.services.mealStore.persist();
      host.state.mealsChanged();
    } finally {
      isRefreshing = false;
      if (host.mounted) host.state.setSyncing(false);
      if (host.mounted && _pendingPortalMessages.isNotEmpty) {
        unawaited(flushPendingPortalMessages());
      }
    }
  }

  /// Concurrently executes tasks with a bounded pool size to avoid overwhelming
  /// the network or server.
  static Future<List<R>> _runInPool<T, R>(
    List<T> items,
    Future<R> Function(T) worker, {
    int maxConcurrency = 3,
  }) async {
    if (items.isEmpty) return [];
    final results = List<R?>.filled(items.length, null);
    var index = 0;

    Future<void> runWorker() async {
      while (true) {
        final i = index++;
        if (i >= items.length) break;
        results[i] = await worker(items[i]);
      }
    }

    final workers = List.generate(
      math.min(maxConcurrency, items.length),
      (_) => runWorker(),
    );
    await Future.wait(workers);
    return results.cast<R>();
  }

  /// Fetches the weekly bookable menus for [accountId].
  Future<BookableMenuResult> _fetchBookableMenus(
    AccountId accountId, {
    Future<AccountSyncResult>? activeAccountSync,
    bool isAutoRefresh = false,
  }) async {
    try {
      // If the active account has no live session and is actively syncing,
      // wait for it to complete authentication first so we don't issue
      // conflicting concurrent CAPTCHA login challenges.
      if (host.services.sessions.sessionFor(accountId) == null &&
          activeAccountSync != null) {
        final timeout = isAutoRefresh
            ? const Duration(seconds: 35)
            : const Duration(seconds: 90);
        final syncResult = await activeAccountSync.timeout(
          timeout,
          onTimeout: () => AccountSyncResult(
            accountId: accountId,
            ok: false,
            error: 'Session sync timed out',
          ),
        );
        if (!syncResult.ok) {
          return BookableMenuResult(error: syncResult.error);
        }
      }

      final menus = await host.services.sessions.withSession(
        accountId,
        (session) => host.services.client.fetchBookableMenus(session),
      );
      return BookableMenuResult(menus: menus);
    } catch (e) {
      return BookableMenuResult(error: e);
    }
  }

  /// Reads one account, asking the student for the CAPTCHA when it is needed.
  ///
  /// ## Why the answer is asked for twice
  ///
  /// The solver declined, so the student was asked and gave an answer. The
  /// login then succeeded — and the read that followed was **bounced** by the
  /// portal, because the session had been replaced while the student was
  /// reading. The read is retried with a fresh login, and that fresh login
  /// needs a CAPTCHA again.
  ///
  /// So a second question is legitimate, and the loop here handles it. The
  /// loop is bounded: the student can cancel, and a refusal ends it.
  ///
  /// ## Why the reported error is the last one
  ///
  /// The first sync's error says the solver could not read the code. That is
  /// true, and it is **no longer what happened** once the student answered.
  /// Reporting it would blame the app's own reader for a failure that came
  /// after the student did their part. So the error that reaches the screen
  /// is the one from the last attempt — the one that describes where things
  /// actually stopped.
  Future<AccountSyncResult> _readAccount(
    AccountId accountId, {
    bool isAutoRefresh = false,
  }) async {
    var result = await host.sync.sync(accountId);
    if (!host.mounted) return result;

    // The solver declined and the portal wants the student to read the
    // CAPTCHA. That is not a dead end — it is a question — so the
    // student is asked, and the account is read again with their answer.
    var challenge = result.needsCaptcha;
    while (challenge != null) {
      final outcome = await _askForCaptcha(
        challenge,
        isAutoRefresh: isAutoRefresh,
      );
      if (!host.mounted) return result;

      if (outcome.declined) {
        // The student gave up. The first error is the truthful one: the code
        // was never read.
        return result;
      }

      if (outcome.refusalReason != null) {
        // The portal refused the answer, and it said why. That reason is the
        // one the student can act on — a wrong password, or a portal that
        // could not be reached — so it is the one that is reported.
        return AccountSyncResult(
          accountId: accountId,
          ok: false,
          error: outcome.refusalReason,
        );
      }

      // The session is now live, so the read goes through.
      result = await host.sync.sync(accountId);
      if (!host.mounted) return result;
      challenge = result.needsCaptcha;
    }

    return result;
  }

  /// Asks the student to read the CAPTCHA, and logs in with their answer.
  ///
  /// Serialized through [_captchaDialogMutex] so that if multiple accounts
  /// require CAPTCHA entry concurrently, dialogs are presented sequentially
  /// rather than stacking over each other.
  Future<CaptchaOutcome> _askForCaptcha(
    SessionNeedsCaptcha challenge, {
    bool isAutoRefresh = false,
  }) async {
    if (isAutoRefresh) {
      return const CaptchaOutcome.declined();
    }

    return _captchaDialogMutex.protect(() => _askForCaptchaGuarded(challenge));
  }

  void onPortalMessagesReceived(List<PortalMessage> incoming) {
    if (!host.mounted || incoming.isEmpty) return;
    _pendingPortalMessages.addAll(incoming);
    if (isRefreshing || host.isTopUpFlowOpen) return;
    _portalMessageFlushTimer?.cancel();
    _portalMessageFlushTimer = Timer(const Duration(milliseconds: 250), () {
      unawaited(flushPendingPortalMessages());
    });
  }

  Future<void> flushPendingPortalMessages() async {
    if (!host.mounted ||
        _isShowingPortalMessages ||
        isRefreshing ||
        host.isTopUpFlowOpen ||
        _pendingPortalMessages.isEmpty) {
      return;
    }
    _portalMessageFlushTimer?.cancel();
    _portalMessageFlushTimer = null;

    await _captchaDialogMutex.protect(() async {
      _isShowingPortalMessages = true;
      try {
        while (host.mounted &&
            !isRefreshing &&
            !host.isTopUpFlowOpen &&
            _pendingPortalMessages.isNotEmpty) {
          final batch = List<PortalMessage>.from(_pendingPortalMessages);
          _pendingPortalMessages.clear();
          final entries = PortalMessageDialog.groupMessages(
            batch,
            (accountId) =>
                host.state.accountFor(accountId)?.resolvedName ?? accountId,
          );
          if (entries.isEmpty) continue;
          await PortalMessageDialog.show(host.context, entries: entries);
        }
      } finally {
        _isShowingPortalMessages = false;
      }
    });
  }

  Future<CaptchaOutcome> _askForCaptchaGuarded(
    SessionNeedsCaptcha challenge,
  ) async {
    final account = host.state.accountFor(challenge.accountId);
    final label = account?.alias ?? account?.studentId;

    final answer = await CaptchaDialog.show(
      host.context,
      imageBytes: challenge.imageBytes,
      previousAttempts: challenge.previousAttempts,
      accountLabel: label,
    );
    if (answer == null) return const CaptchaOutcome.declined();

    // The session the image was fetched in is passed with the answer: the
    // portal judges the answer against that session, and it mints a new one
    // whenever it renders the login page. So an answer posted in the wrong
    // session is refused however correct the digits are.
    final result = await host.services.sessions.loginWithCaptcha(
      challenge.accountId,
      answer,
      sessionId: challenge.sessionId,
    );

    if (result is SessionReady) return const CaptchaOutcome.accepted();

    // A refused answer brings a **fresh** challenge, because the portal has
    // rotated the one the student answered. Showing the old image again
    // would invite the same wrong answer.
    if (result is SessionNeedsCaptcha) {
      if (!host.mounted) return const CaptchaOutcome.declined();
      return _askForCaptchaGuarded(result);
    }

    // A plain refusal — a wrong password, or the portal unreachable. The
    // student has to fix that, and the sync reports it.
    return CaptchaOutcome.refused((result as SessionUnavailable).reason);
  }

  /// Opens the booking screen, with the menu for the targetable dates.
  ///
  /// The menu is read for the whole week at once, because the weekly page
  /// carries a whole week of grids. Reading a page per date would mean
  /// seven reads — and fourteen once the week boundary is crossed — for a
  /// question one read answers.
  ///
  /// The read is also what fills the **table**: the reservations screen shows
  /// every meal that can still be acted on, and the menu is what says which
  /// of those are bookable.
  Future<void> refreshTable({
    bool quiet = false,
    AccountId? targetAccount,
    bool refreshMenus = true,
  }) async {
    final accounts = host.state.accounts;
    if (accounts.isEmpty) return;

    final accountId =
        targetAccount ??
        host.state.selectedReservationsAccountId ??
        accounts.first.id;

    if (host.services.connectivity.isOffline) {
      final online = await host.services.connectivity.checkConnection();
      if (!online) {
        final ctx = host.mountedContext;
        if (!quiet && ctx != null && ctx.mounted) {
          ScaffoldMessenger.of(ctx).showSnackBar(
            const SnackBar(
              content: Text(
                'اتصال به اینترنت برقرار نیست. آخرین اطلاعات ذخیره‌شده نمایش داده می‌شوند.',
              ),
              duration: Duration(seconds: 4),
            ),
          );
        }
        return;
      }
    }

    if (!quiet) host.state.setSyncing(true);
    BookableMenus read = const BookableMenus(dates: [], menus: []);
    Object? failure;
    if (refreshMenus) {
      try {
        read = await host.services.sessions.withSession(
          accountId,
          (session) => host.services.client.fetchBookableMenus(session),
        );
      } catch (error) {
        failure = error;
      }
    }

    try {
      final syncResult = quiet
          ? await host.sync.sync(accountId)
          : await _readAccount(accountId);
      if (syncResult.ok) {
        host.state.setBalance(accountId, syncResult.balanceRial ?? 0);
        if (syncResult.profileName != null &&
            syncResult.profileName!.trim().isNotEmpty) {
          await host.state.setProfileName(
            accountId,
            syncResult.profileName!.trim(),
          );
        }
        host.state.updateTransactionsForAccount(
          accountId,
          syncResult.transactions,
        );
        for (final change in syncResult.statusChanges) {
          _notifyMealStatusChange(change);
        }
      }
    } catch (_) {}

    await host.services.mealStore.persist();
    host.state.mealsChanged();

    if (host.mounted && !quiet && !isRefreshing) host.state.setSyncing(false);
    if (!host.mounted) return;

    if (read.menus.isNotEmpty) {
      final now = host.services.clock.isSynced
          ? host.services.clock.portalTodayUtc
          : DateTime.now().toUtc();
      final diff = host.services.menuStore.store.diff(
        read.menus,
        now,
        accountId: accountId,
      );
      host.services.menuStore.store.upsert(read.menus, accountId: accountId);
      await host.services.menuStore.persist();
      host.state.menusChanged();
      host.markNeedsBuild();
      if (!read.partial) {
        _handleMenuDiff(diff);
      }
    }

    if (!quiet && refreshMenus && (failure != null || read.menus.isEmpty)) {
      if (failure != null) {
        host.showBookingProblem(
          'ارتباط با سامانه برقرار نشد. اتصال را بررسی کنید و دوباره تلاش '
          'کنید.',
        );
      } else if (!host.services.clock.isSynced) {
        host.showBookingProblem(
          'ساعت سرور همگام نشد. اتصال سامانه را بررسی کنید و دوباره تلاش '
          'کنید.',
        );
      } else {
        host.showBookingProblem('هنوز تاریخی برای رزرو در دسترس نیست.');
      }
    }
  }

  void onReservationsAccountChanged(AccountId accountId) {
    host.state.selectReservationsAccount(accountId);
    if (host.mounted) {
      host.markNeedsBuild();
    }
    if (!host.services.menuStore.store.hasMenusForAccount(accountId) &&
        !host.services.connectivity.isOffline &&
        !isRefreshing) {
      unawaited(_fetchMenusOnlyForAccount(accountId));
    }
  }

  Future<void> _fetchMenusOnlyForAccount(AccountId accountId) async {
    if (!_menuFetchInFlight.add(accountId)) return;
    try {
      final read = await host.services.sessions.withSession(
        accountId,
        (session) => host.services.client.fetchBookableMenus(session),
      );
      if (read.menus.isNotEmpty) {
        host.services.menuStore.store.upsert(
          read.menus,
          accountId: accountId,
        );
        await host.services.menuStore.persist();
        host.state.menusChanged();
        if (host.mounted) {
          host.markNeedsBuild();
        }
      }
    } catch (_) {
      // Quiet background hydration on account switch; never disrupt browsing.
    } finally {
      _menuFetchInFlight.remove(accountId);
    }
  }
}
