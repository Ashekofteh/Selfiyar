import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

// The headless hunt's entrypoint, imported for its existence and nothing else.
//
// The native side starts a second engine and names this file as a **string**;
// no Dart code is supposed to call it. That is exactly the problem: a name
// that exists only in Kotlin is invisible to the Dart compiler, and a library
// that nothing imports is never compiled into the app. The native call then
// asks the VM to run a library that is not there — at 16:30, in the
// background, with no screen to say so.
//
// This import is the only edge that puts the file in the program. The
// function's own `@pragma('vm:entry-point')` is what keeps it, and everything
// it reaches, from being shaken out of a release build.
//
// ignore: unused_import
import 'background/hunt_entrypoint.dart';

// The headless reminder sync's entrypoint, imported for the same reason: the
// native alarm receiver names the library as a string in Kotlin, so only an
// import puts it into the compiled program.
//
// ignore: unused_import
import 'background/reminder_entrypoint.dart';

import 'platform/platform_services.dart';
import 'ui/app_state.dart';
import 'ui/shell/home_shell.dart';
import 'ui/theme/theme.dart';

void main() {
  runApp(const SelfiyarApp());
}

/// The application root.
class SelfiyarApp extends StatefulWidget {
  const SelfiyarApp({super.key, this.services});

  /// Injected in tests; built for Android in the app.
  final AppServices? services;

  @override
  State<SelfiyarApp> createState() => _SelfiyarAppState();
}

class _SelfiyarAppState extends State<SelfiyarApp> {
  late final AppServices _services;
  late final AppState _state;
  late final ThemeData _lightTheme = buildLightTheme();
  late final ThemeData _darkTheme = buildDarkTheme();
  bool _disposed = false;

  @override
  void initState() {
    super.initState();

    // On a device this is the Keystore-backed, preference-backed set. On desktop
    // this is backed by persistent file storage. In a test the services can be
    // supplied, so the UI can be driven without a platform.
    _services = widget.services ?? AppServices.forCurrentPlatform();

    _state = AppState(
      accountStore: _services.accountStore,
      reminderConfigStore: _services.reminderConfigStore,
      huntConfigStore: _services.huntConfigStore,
      credentialStore: _services.credentialStore,
      bankCardStore: _services.bankCardStore,
      plainStore: _services.plainStore,
      // The **shared** mirror: the same store the portal sync writes, the
      // reservations screen reads, and the reminder service digests. A second
      // instance here would leave every one of them looking at an empty store.
      mealStore: _services.mealStore.store,
      menuStore: _services.menuStore.store,
      diagLog: _services.diagLog,
      clock: _services.clock,
    );

    // The load is started here and deliberately **not awaited**, so the first
    // frame is not held up by the disk. `unawaited` marks the fire-and-forget
    // intent explicitly: the shell arms the reminder alarms when the load
    // finishes, because the configuration only exists then.
    unawaited(_state.load());

    // The mirror is restored before anything reads it, so the app can answer
    // "what am I collecting" with no network — which is the whole point of
    // the offline-first design. Like the load above, this is a deliberate
    // fire-and-forget call so the first frame never waits on disk; `HomeShell`
    // owns the menu store restore.
    unawaited(
      _services.mealStore.restore().then(
        (_) {
          if (!_disposed && mounted) {
            _state.mealsChanged();
          }
        },
        onError: (Object error, StackTrace _) {
          _services.diagLog.record(
            area: 'startup',
            code: 'meal_store_restore_failed',
            detail: error.runtimeType.toString(),
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _state.dispose();
    _services.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: _state.themeModeListenable,
      builder: (context, themeMode, child) => MaterialApp(
        title: 'سِلفیار',
        debugShowCheckedModeBanner: false,
        theme: _lightTheme,
        darkTheme: _darkTheme,
        themeMode: themeMode,
        // Persian is right-to-left, and the layout must follow: an RTL app with an
        // LTR layout mirrors the navigation bar, the back gesture and the text
        // alignment, which is not a detail.
        locale: const Locale('fa', 'IR'),
        supportedLocales: const [Locale('fa', 'IR')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: child,
      ),
      child: HomeShell(state: _state, services: _services),
    );
  }
}
