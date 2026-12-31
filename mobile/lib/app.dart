import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:osmium_network/crash_reports.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/state/app_background.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/auth/captcha_webview_page.dart';
import 'package:osmium_mobile/ui/shell/home_shell.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/widgets/osmium_page_transitions.dart';

class OsmiumApp extends ConsumerStatefulWidget {
  const OsmiumApp({super.key, this.onHomeReady});

  final VoidCallback? onHomeReady;

  @override
  ConsumerState<OsmiumApp> createState() => _OsmiumAppState();
}

class _OsmiumAppState extends ConsumerState<OsmiumApp> {
  final _navigator = GlobalKey<NavigatorState>();
  final _crashObserver = CrashNavigationObserver();
  late final _account = ref.read(accountServiceProvider);
  bool _accountCaptchaOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(_crashObserver);
    _account.solveAccountCaptcha = _solveAccountCaptcha;
    _account.mailDelivery.onRejected = _showMailRejection;
  }

  void _showMailRejection() {
    final overlay = _navigator.currentState?.overlay;
    if (!mounted || overlay == null || !overlay.mounted) return;
    showMiuixToast(
      overlay.context,
      overlay.context.l10n.mailRejected,
      duration: const Duration(seconds: 6),
      targetOverlay: overlay,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(_crashObserver);
    if (_account.mailDelivery.onRejected == _showMailRejection) {
      _account.mailDelivery.onRejected = null;
      _account.mailDelivery.cancel();
    }
    if (_account.solveAccountCaptcha == _solveAccountCaptcha) {
      _account.solveAccountCaptcha = null;
    }
    super.dispose();
  }

  Future<bool> _solveAccountCaptcha(AccountChallengeInfo challenge) async {
    final navigator = _navigator.currentState;
    if (navigator == null || _accountCaptchaOpen) return false;
    _accountCaptchaOpen = true;
    try {
      final verified = await navigator.push<Map<String, dynamic>>(
        MaterialPageRoute(
          builder: (_) => CaptchaWebViewPage(challenge: challenge, accountService: _account),
        ),
      );
      return mounted && verified != null;
    } finally {
      _accountCaptchaOpen = false;
    }
  }

  static final PageTransitionsTheme _pageTransitions = PageTransitionsTheme(
    builders: {
      for (final platform in TargetPlatform.values) platform: const OsmiumPageTransitionsBuilder(),
    },
  );

  ThemeMode _resolveThemeMode(ThemePreference pref) {
    return switch (pref) {
      ThemePreference.light => ThemeMode.light,
      ThemePreference.dark => ThemeMode.dark,
      ThemePreference.system || ThemePreference.monetSystem => ThemeMode.system,
    };
  }

  /// `null` hands locale resolution to Flutter, which follows the system
  /// language and falls back to English for unsupported locales.
  Locale? _resolveLocale(AppLanguage pref) {
    return switch (pref) {
      AppLanguage.system => null,
      AppLanguage.zh => const Locale('zh'),
      AppLanguage.en => const Locale('en'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final pref = ref.watch(
      appControllerProvider.select((c) => c.settings.themePreference),
    );
    final themeColorArgb = ref.watch(effectiveAccentProvider);
    final hasBackground = ref.watch(
      appBackgroundProvider.select((state) => state.picture != null),
    );
    OsmiumColors.applyAccentArgb(themeColorArgb, overImage: hasBackground);
    final themeMode = _resolveThemeMode(pref);
    final language = ref.watch(
      appControllerProvider.select((c) => c.settings.languagePreference),
    );
    OsmiumHaptics.enabled = ref.watch(
      appControllerProvider.select((c) => c.settings.enableHaptics),
    );
    final lightColors = OsmiumTheme.lightColors();
    final darkColors = OsmiumTheme.darkColors();
    final textStyles = OsmiumTheme.textStyles();
    const inputTheme = InputDecorationThemeData(hintFadeDuration: Duration.zero);

    return MaterialApp(
      navigatorKey: _navigator,
      navigatorObservers: [_crashObserver],
      onGenerateTitle: (context) => context.l10n.appTitle,
      debugShowCheckedModeBanner: false,
      locale: _resolveLocale(language),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      themeMode: themeMode,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        inputDecorationTheme: inputTheme,
        fontFamily: OsmiumTheme.fontFamily,
        scaffoldBackgroundColor: OsmiumColors.pageBgLight,
        colorScheme: ColorScheme.fromSeed(
          seedColor: OsmiumColors.brandLight,
          primary: OsmiumColors.brandLight,
          onPrimary: OsmiumColors.onBrand,
          primaryContainer: lightColors.primaryContainer,
          onPrimaryContainer: lightColors.onPrimaryContainer,
          brightness: Brightness.light,
          surface: OsmiumColors.pageBgLight,
          surfaceContainer: lightColors.surfaceContainer,
          onSurface: lightColors.onSurface,
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: OsmiumColors.brandTextLight,
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: OsmiumColors.brandTextLight,
          ),
        ),
        pageTransitionsTheme: _pageTransitions,
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        inputDecorationTheme: inputTheme,
        fontFamily: OsmiumTheme.fontFamily,
        scaffoldBackgroundColor: OsmiumColors.pageBgDark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: OsmiumColors.brandDark,
          primary: OsmiumColors.brandDark,
          onPrimary: OsmiumColors.onBrandDark,
          primaryContainer: darkColors.primaryContainer,
          onPrimaryContainer: darkColors.onPrimaryContainer,
          brightness: Brightness.dark,
          surface: OsmiumColors.pageBgDark,
          surfaceContainer: darkColors.surfaceContainer,
          onSurface: darkColors.onSurface,
        ),
        pageTransitionsTheme: _pageTransitions,
      ),
      builder: (context, child) {
        // Keep the context-free accessor in sync with the resolved locale so
        // services and models can format user-facing text too.
        OsmiumI18n.install(context.l10n);
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final miuixData = MiuixThemeData(
          colors: isDark ? darkColors : lightColors,
          textStyles: textStyles,
          brightness: isDark ? Brightness.dark : Brightness.light,
          fontWeightAdjustment: MediaQuery.boldTextOf(context) ? 100 : 0,
        );
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: isDark
                ? Brightness.light
                : Brightness.dark,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarIconBrightness: isDark
                ? Brightness.light
                : Brightness.dark,
            systemNavigationBarContrastEnforced: false,
          ),
          child: MiuixTheme(
            data: miuixData,
            child: Material(
              type: MaterialType.transparency,
              child: DefaultTextStyle(
                style: TextStyle(
                  fontFamily: OsmiumTheme.fontFamily,
                  color: miuixData.colors.onSurface,
                  fontSize: 16,
                ),
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ),
        );
      },
      home: HomeShell(onReady: widget.onHomeReady),
    );
  }
}
