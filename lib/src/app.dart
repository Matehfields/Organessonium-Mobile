import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'l10n/app_locale.dart';
import 'l10n/app_strings.dart';
import 'services/app_error_capture.dart';
import 'services/debug_log_service.dart';
import 'services/preview_diagnostics.dart';
import 'state/app_scope.dart';
import 'state/app_state.dart';
import 'theme/app_theme.dart';
import 'ui/about/bug_report_screen.dart';
import 'ui/setup/setup_screen.dart';
import 'ui/shell/organessonium_shell.dart';
import 'ui/splash/splash_screen.dart';
import 'ui/widgets/opening_logo_target.dart';
import 'ui/widgets/organessonium_logo.dart';
import 'utils/app_motion.dart';
import 'utils/android_scroll_physics.dart';

export 'state/app_scope.dart';

class OrganessoniumApp extends StatefulWidget {
  const OrganessoniumApp({super.key});

  @override
  State<OrganessoniumApp> createState() => _OrganessoniumAppState();
}

class _OrganessoniumAppState extends State<OrganessoniumApp> {
  final _diagnosticRouteObserver = DiagnosticRouteObserver();
  static const _bugReportChannel = MethodChannel('organessonium/bug_report');
  static const _dynamicColorsChannel = MethodChannel(
    'organessonium/dynamic_colors',
  );
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _paletteKey = GlobalKey<DynamicColorBuilderState>();
  bool _bugReportOpen = false;
  AppState? _state;
  ThemeMode _themeMode = ThemeMode.system;
  String _language = 'system';

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      _bugReportChannel.setMethodCallHandler(_onBugReportEvent);
      _dynamicColorsChannel.setMethodCallHandler((call) async {
        if (call.method == 'paletteChanged') {
          await _paletteKey.currentState?.initPlatformState();
        }
      });
    }
  }

  Future<void> _onBugReportEvent(MethodCall call) async {
    final navigator = _navigatorKey.currentState;
    if (call.method != 'shake' ||
        !mounted ||
        navigator == null ||
        _bugReportOpen) {
      return;
    }
    _bugReportOpen = true;
    try {
      await showModalBottomSheet<void>(
        context: navigator.context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (_) => const BugReportScreen.sheet(),
      );
    } finally {
      _bugReportOpen = false;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.watch(context, AppAspect.identity);
    if (identical(_state, state)) return;

    _state?.removeListener(_handleStateChanged);
    _state = state;
    _themeMode = state.themeMode;
    _language = state.settings.language;
    state.addListener(_handleStateChanged);
  }

  void _handleStateChanged() {
    final state = _state;
    if (state == null) return;

    final themeMode = state.themeMode;
    final language = state.settings.language;
    if (themeMode == _themeMode && language == _language) return;
    if (!mounted) return;

    setState(() {
      _themeMode = themeMode;
      _language = language;
    });
  }

  @override
  void dispose() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      _bugReportChannel.setMethodCallHandler(null);
      _dynamicColorsChannel.setMethodCallHandler(null);
    }
    _state?.removeListener(_handleStateChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DynamicColorBuilder(
      key: _paletteKey,
      builder: (lightDynamic, darkDynamic) => MaterialApp(
        navigatorObservers: [_diagnosticRouteObserver],
        navigatorKey: _navigatorKey,
        debugShowCheckedModeBanner: false,
        onGenerateTitle: (context) => AppLocalizations.of(context).appName,
        scrollBehavior: const _OrganessoniumScrollBehavior(),
        theme: AppTheme.light(lightDynamic),
        darkTheme: AppTheme.dark(darkDynamic),
        themeMode: _themeMode,
        locale: preferredAppLocale(_language),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        builder: (context, child) {
          final content = child ?? const SizedBox.shrink();
          if (!AppMotion.reduced(context)) {
            return Theme(
              data: Theme.of(
                context,
              ).copyWith(pageTransitionsTheme: _organessoniumPageTransitions),
              child: content,
            );
          }
          return Theme(
            data: Theme.of(context).copyWith(
              pageTransitionsTheme: _noPageTransitions,
              splashFactory: NoSplash.splashFactory,
              splashColor: Colors.transparent,
              highlightColor: Colors.transparent,
            ),
            child: content,
          );
        },
        home: const _AppHome(),
      ),
    );
  }
}

class _OrganessoniumScrollBehavior extends MaterialScrollBehavior {
  const _OrganessoniumScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    if (getPlatform(context) == TargetPlatform.android) {
      return StretchingOverscrollIndicator(
        axisDirection: details.direction,
        child: child,
      );
    }
    return super.buildOverscrollIndicator(context, child, details);
  }

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    if (getPlatform(context) == TargetPlatform.android) {
      return const AndroidOverScrollerScrollPhysics(
        parent: RangeMaintainingScrollPhysics(),
      );
    }
    return super.getScrollPhysics(context);
  }
}

const _organessoniumPageTransitions = PageTransitionsTheme(
  builders: {
    TargetPlatform.android: _OrganessoniumPageTransitionsBuilder(),
    TargetPlatform.fuchsia: _OrganessoniumPageTransitionsBuilder(),
    TargetPlatform.iOS: _OrganessoniumPageTransitionsBuilder(),
    TargetPlatform.linux: _OrganessoniumPageTransitionsBuilder(),
    TargetPlatform.macOS: _OrganessoniumPageTransitionsBuilder(),
    TargetPlatform.windows: _OrganessoniumPageTransitionsBuilder(),
  },
);

const _noPageTransitions = PageTransitionsTheme(
  builders: {
    TargetPlatform.android: _NoPageTransitionsBuilder(),
    TargetPlatform.fuchsia: _NoPageTransitionsBuilder(),
    TargetPlatform.iOS: _NoPageTransitionsBuilder(),
    TargetPlatform.linux: _NoPageTransitionsBuilder(),
    TargetPlatform.macOS: _NoPageTransitionsBuilder(),
    TargetPlatform.windows: _NoPageTransitionsBuilder(),
  },
);

class _OrganessoniumPageTransitionsBuilder extends PageTransitionsBuilder {
  const _OrganessoniumPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curve = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    final fade = CurvedAnimation(
      parent: animation,
      curve: const Interval(0.08, 1, curve: Curves.easeOut),
      reverseCurve: Curves.easeIn,
    );
    final incomingOffset = Tween<Offset>(
      begin: const Offset(0.055, 0),
      end: Offset.zero,
    ).animate(curve);
    final outgoingOffset =
        Tween<Offset>(begin: Offset.zero, end: const Offset(-0.025, 0)).animate(
          CurvedAnimation(
            parent: secondaryAnimation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          ),
        );
    return FadeTransition(
      opacity: fade,
      child: SlideTransition(
        position: outgoingOffset,
        child: SlideTransition(position: incomingOffset, child: child),
      ),
    );
  }
}

class _NoPageTransitionsBuilder extends PageTransitionsBuilder {
  const _NoPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return child;
  }
}

class _AppHome extends StatefulWidget {
  const _AppHome();

  @override
  State<_AppHome> createState() => _AppHomeState();
}

class _AppHomeState extends State<_AppHome> {
  AppState? _state;
  bool _initialized = false;
  bool _shouldShowSetup = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.watch(context, AppAspect.identity);
    if (identical(_state, state)) return;

    _state?.removeListener(_handleStateChanged);
    _state = state;
    _initialized = state.initialized;
    _shouldShowSetup = state.shouldShowSetup;
    state.addListener(_handleStateChanged);
  }

  void _handleStateChanged() {
    final state = _state;
    if (state == null) return;

    final initialized = state.initialized;
    final shouldShowSetup = state.shouldShowSetup;
    if (initialized == _initialized && shouldShowSetup == _shouldShowSetup) {
      return;
    }
    if (!mounted) return;

    setState(() {
      _initialized = initialized;
      _shouldShowSetup = shouldShowSetup;
    });
  }

  @override
  void dispose() {
    _state?.removeListener(_handleStateChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_initialized) {
      DebugLogService.instance.screen = DiagnosticScreen.startup;
      return const SplashScreen();
    }
    final settingsReadError = _state?.settingsReadError;
    if (settingsReadError != null) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(settingsReadError, textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _state!.initialize,
                    child: Text(AppStrings.of(context).retry),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    PreviewDiagnostics.instance.homeReady();
    if (_shouldShowSetup) {
      DebugLogService.instance.screen = DiagnosticScreen.setup;
    }
    final child = _shouldShowSetup
        ? const SetupScreen()
        : const OrganessoniumShell();
    if (AppMotion.reduced(context)) {
      return child;
    }
    return _OpeningLogoTransition(
      targetColor: Theme.of(context).colorScheme.onSurfaceVariant.withValues(
        alpha: _shouldShowSetup ? 1 : 0.92,
      ),
      child: child,
    );
  }
}

class _OpeningLogoTransition extends StatefulWidget {
  const _OpeningLogoTransition({
    required this.targetColor,
    required this.child,
  });

  final Color targetColor;
  final Widget child;

  @override
  State<_OpeningLogoTransition> createState() => _OpeningLogoTransitionState();
}

class _OpeningLogoTransitionState extends State<_OpeningLogoTransition>
    with SingleTickerProviderStateMixin {
  static const _duration = Duration(milliseconds: 760);

  final _targetKey = GlobalKey();
  final _completion = Completer<void>();
  late final AnimationController _controller;
  Rect? _targetRect;
  bool _visible = true;
  int _measureAttempts = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: _duration)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _completeOpening();
        }
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _visible = false);
        }
      });
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureAndStart());
  }

  @override
  void dispose() {
    _completeOpening();
    _controller.dispose();
    super.dispose();
  }

  void _completeOpening() {
    if (!_completion.isCompleted) {
      _completion.complete();
    }
  }

  void _measureAndStart() {
    if (!mounted || _controller.isAnimating || _controller.isCompleted) {
      return;
    }

    final stackBox = context.findRenderObject();
    final targetBox = _targetKey.currentContext?.findRenderObject();
    if (stackBox is! RenderBox ||
        targetBox is! RenderBox ||
        !stackBox.hasSize ||
        !targetBox.hasSize) {
      _retryMeasure();
      return;
    }

    final stackOrigin = stackBox.localToGlobal(Offset.zero);
    final targetOrigin = targetBox.localToGlobal(Offset.zero) - stackOrigin;
    final targetRect = targetOrigin & targetBox.size;
    if (targetRect.width <= 0 || targetRect.height <= 0) {
      _retryMeasure();
      return;
    }

    setState(() => _targetRect = targetRect);
    _controller.forward(from: 0);
  }

  void _retryMeasure() {
    _measureAttempts += 1;
    if (_measureAttempts > 8) {
      _completeOpening();
      setState(() => _visible = false);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureAndStart());
  }

  @override
  Widget build(BuildContext context) {
    return OpeningLogoFlightScope(
      active: _visible,
      targetKey: _targetKey,
      completion: _completion.future,
      child: Stack(
        children: [
          RepaintBoundary(child: widget.child),
          if (_visible)
            Positioned.fill(
              child: IgnorePointer(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final startRect = nativeCenteredLaunchLogoRect(
                      constraints.biggest,
                      MediaQuery.devicePixelRatioOf(context),
                    );
                    final theme = Theme.of(context);
                    final systemBrightness = MediaQuery.platformBrightnessOf(
                      context,
                    );
                    final launchColors = nativeLaunchColors(systemBrightness);
                    final sourceSystemUi = launchSystemUi(
                      launchColors.background,
                      systemBrightness,
                    );
                    final targetSystemUi = launchSystemUi(
                      theme.scaffoldBackgroundColor,
                      theme.brightness,
                    );

                    return AnimatedBuilder(
                      animation: _controller,
                      builder: (context, _) {
                        final targetRect = _targetRect ?? startRect;
                        final move = Curves.easeInOutCubicEmphasized.transform(
                          _controller.value,
                        );
                        final fadeProgress = ((_controller.value - 0.06) / 0.78)
                            .clamp(0.0, 1.0)
                            .toDouble();
                        final backgroundOpacity =
                            1 - Curves.easeOutCubic.transform(fadeProgress);
                        final rect = Rect.lerp(startRect, targetRect, move)!;

                        return AnnotatedRegion<SystemUiOverlayStyle>(
                          value: _controller.value <= 0.06
                              ? sourceSystemUi
                              : targetSystemUi,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (backgroundOpacity > 0)
                                ColoredBox(
                                  color: launchColors.background.withValues(
                                    alpha: backgroundOpacity,
                                  ),
                                ),
                              Positioned.fromRect(
                                rect: startRect,
                                child: Transform.translate(
                                  offset: rect.topLeft - startRect.topLeft,
                                  child: Transform.scale(
                                    alignment: Alignment.topLeft,
                                    scale: rect.width / startRect.width,
                                    child: OrganessoniumLogo(
                                      size: startRect.width,
                                      color: Color.lerp(
                                        launchColors.foreground,
                                        widget.targetColor,
                                        move,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}
