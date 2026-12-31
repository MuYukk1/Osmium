import 'dart:async';

import 'package:flutter/material.dart' show Material, MaterialType, ThemeMode;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:macos_glass/macos_glass.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:osmium_network/crash_reports.dart';

import 'core/models/osmium_settings.dart';
import 'core/strings.dart';
import 'ui/shell/window_language.dart';
import 'state/app_controller.dart';
import 'ui/shell/mac_shell.dart';
import 'ui/theme/osmium_mac_theme.dart';

class OsmiumMacApp extends ConsumerStatefulWidget {
  const OsmiumMacApp({
    super.key,
    this.disableWallpaperTinting = false,
    this.sessionPage,
    this.sessionTheme,
  });

  final bool disableWallpaperTinting;
  final Widget? sessionPage;
  final ThemePreference? sessionTheme;

  @override
  ConsumerState<OsmiumMacApp> createState() => _OsmiumMacAppState();
}

class _OsmiumMacAppState extends ConsumerState<OsmiumMacApp>
    with WidgetsBindingObserver {
  bool? _nativeEnglish;
  final _crashObserver = CrashNavigationObserver();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addObserver(_crashObserver);
    windowLanguage.addListener(_refresh);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WidgetsBinding.instance.removeObserver(_crashObserver);
    windowLanguage.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() => setState(() {});
  @override
  void didChangeLocales(List<Locale>? locales) => _refresh();
  @override
  Widget build(BuildContext context) {
    final sessionTheme = widget.sessionTheme;
    final launchMode = ref.watch(unattendedLaunchModeProvider);
    if (sessionTheme == null && launchMode.isLoginWindow) {
      return const _LoginWindowAgentHost();
    }
    final language = sessionTheme == null
        ? ref.watch(
            appControllerProvider.select((c) => c.settings.languagePreference),
          )
        : windowLanguage.value;
    final locale = language.resolve(
      WidgetsBinding.instance.platformDispatcher.locales,
    );
    setAppLocale(locale);
    // AppKit currently ships only Chinese and English menus.
    final nativeEnglish = locale.languageCode != 'zh';
    if (sessionTheme == null && _nativeEnglish != nativeEnglish) {
      _nativeEnglish = nativeEnglish;
      ref.read(platformBridgeProvider).setEnglish(nativeEnglish);
    }

    final pref =
        sessionTheme ??
        ref.watch<ThemePreference>(
          appControllerProvider.select((c) => c.settings.themePreference),
        );
    final accentSeed = sessionTheme == null
        ? ref.watch<Color?>(
            appControllerProvider.select((c) => c.effectiveAccentSeed),
          )
        : null;
    return MacosApp(
      navigatorObservers: [_crashObserver],
      title: 'Osmium',
      debugShowCheckedModeBanner: false,
      theme: OsmiumMacTheme.light(accentSeed: accentSeed),
      darkTheme: OsmiumMacTheme.dark(accentSeed: accentSeed),
      themeMode: switch (pref) {
        ThemePreference.light => ThemeMode.light,
        ThemePreference.dark => ThemeMode.dark,
        ThemePreference.system => ThemeMode.system,
      },
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      // Material ancestor so the few material primitives (selection areas,
      // tooltips) render without a Scaffold.
      builder: (context, child) => GlassTheme(
        data: switch (pref) {
          ThemePreference.dark => GlassThemeData.dark(),
          ThemePreference.light => GlassThemeData.light(),
          ThemePreference.system =>
            MediaQuery.platformBrightnessOf(context) == Brightness.dark
                ? GlassThemeData.dark()
                : GlassThemeData.light(),
        },
        child: ColoredBox(
          // Linux has no macOS vibrancy layer behind the window: without an
          // explicit backdrop the transparent Material below shows black.
          color: switch (pref) {
            ThemePreference.dark => OsmiumMacTheme.windowBackdropDark,
            ThemePreference.light => OsmiumMacTheme.windowBackdropLight,
            ThemePreference.system =>
              MediaQuery.platformBrightnessOf(context) == Brightness.dark
                  ? OsmiumMacTheme.windowBackdropDark
                  : OsmiumMacTheme.windowBackdropLight,
          },
          child: Material(
            type: MaterialType.transparency,
            // Without this, Material applies the fallback light theme's text color.
            textStyle: MacosTheme.of(context).typography.body,
            child: child ?? const SizedBox.shrink(),
          ),
        ),
      ),
      home:
          widget.sessionPage ??
          MacShell(disableWallpaperTinting: widget.disableWallpaperTinting),
    );
  }
}

class _LoginWindowAgentHost extends ConsumerStatefulWidget {
  const _LoginWindowAgentHost();

  @override
  ConsumerState<_LoginWindowAgentHost> createState() =>
      _LoginWindowAgentHostState();
}

class _LoginWindowAgentHostState extends ConsumerState<_LoginWindowAgentHost> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(appControllerProvider).initialize());
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
