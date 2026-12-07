import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_strings.dart';
import '../../utils/app_motion.dart';
import '../widgets/organessonium_logo.dart';

/// Colors of the native launch window in Android's day and night resources.
({Color background, Color foreground}) nativeLaunchColors(Brightness mode) =>
    mode == Brightness.dark
    ? (background: const Color(0xFF101010), foreground: const Color(0xFFF2F2F2))
    : (
        background: const Color(0xFFFAFAFA),
        foreground: const Color(0xFF202124),
      );

SystemUiOverlayStyle launchSystemUi(Color surface, Brightness brightness) {
  final icons = brightness == Brightness.dark
      ? Brightness.light
      : Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: surface,
    systemNavigationBarColor: surface,
    statusBarIconBrightness: icons,
    systemNavigationBarIconBrightness: icons,
    statusBarBrightness: brightness,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarContrastEnforced: false,
  );
}

Rect nativeCenteredLaunchLogoRect(Size viewport, double pixelRatio) {
  // Match Android's integer-pixel gravity and the bitmap's raster origin.
  final logoPixels = (92 * pixelRatio).round();
  final leftPixels =
      ((viewport.width * pixelRatio).round() - logoPixels) ~/ 2 - 1;
  final topPixels =
      ((viewport.height * pixelRatio).round() - logoPixels) ~/ 2 - 1;
  return Rect.fromLTWH(
    leftPixels / pixelRatio,
    topPixels / pixelRatio,
    logoPixels / pixelRatio,
    logoPixels / pixelRatio,
  );
}

class SplashScreen extends StatelessWidget {
  const SplashScreen({this.message, super.key});

  final String? message;

  @override
  Widget build(BuildContext context) {
    if (message == null) {
      return const _SplashLogoOnly();
    }
    return _SplashLayout(message: message!);
  }
}

class LoadingScreen extends StatelessWidget {
  const LoadingScreen({required this.message, this.logoKey, super.key});

  final String message;
  final Key? logoKey;

  @override
  Widget build(BuildContext context) {
    return _SplashLayout(message: message, logoKey: logoKey);
  }
}

class _SplashLogoOnly extends StatelessWidget {
  const _SplashLogoOnly();

  @override
  Widget build(BuildContext context) {
    final brightness = MediaQuery.platformBrightnessOf(context);
    final colors = nativeLaunchColors(brightness);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: launchSystemUi(colors.background, brightness),
      child: Scaffold(
        backgroundColor: colors.background,
        body: LayoutBuilder(
          builder: (context, constraints) {
            final rect = nativeCenteredLaunchLogoRect(
              constraints.biggest,
              MediaQuery.devicePixelRatioOf(context),
            );
            return Stack(
              children: [
                Positioned.fromRect(
                  rect: rect,
                  child: OrganessoniumLogo(
                    size: rect.width,
                    color: colors.foreground,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SplashLayout extends StatelessWidget {
  const _SplashLayout({required this.message, this.logoKey});

  final String message;
  final Key? logoKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: launchSystemUi(theme.scaffoldBackgroundColor, theme.brightness),
      child: Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              OrganessoniumLogo(
                size: 68,
                color: scheme.onSurface,
                key: logoKey,
              ),
              const SizedBox(height: 22),
              Text(
                AppStrings.of(context).appName,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 20),
              AppMotion.progressIndicator(context),
              const SizedBox(height: 16),
              Text(
                message,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
