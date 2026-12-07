import 'package:flutter/material.dart';

class EmptyState extends StatelessWidget {
  const EmptyState({
    required this.icon,
    required this.title,
    required this.message,
    super.key,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: theme.hintColor),
            const SizedBox(height: 12),
            Text(
              title,
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              message,
              style: TextStyle(color: theme.hintColor),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class IllustratedEmptyState extends StatelessWidget {
  const IllustratedEmptyState({
    required this.assetName,
    required this.title,
    required this.message,
    this.illustrationWidth = 240,
    this.illustrationCenterOffset = 0,
    super.key,
  });

  final String assetName;
  final String title;
  final String message;
  final double illustrationWidth;
  final double illustrationCenterOffset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontal =
            constraints.maxWidth >= 680 && constraints.maxHeight < 520;
        final width = horizontal ? 210.0 : illustrationWidth;
        final height = horizontal ? 170.0 : 220.0;
        final illustration = ExcludeSemantics(
          child: SizedBox(
            width: width,
            height: height,
            child: Image(
              image: ResizeImage(
                AssetImage(assetName),
                width: (width * devicePixelRatio).ceil(),
                height: (height * devicePixelRatio).ceil(),
                policy: ResizeImagePolicy.fit,
              ),
              fit: BoxFit.contain,
              alignment: Alignment.center,
              filterQuality: FilterQuality.medium,
            ),
          ),
        );
        final copy = ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                message,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        );

        if (horizontal) {
          return Center(
            child: SingleChildScrollView(
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  illustration,
                  const SizedBox(width: 28),
                  Flexible(child: copy),
                ],
              ),
            ),
          );
        }

        if (constraints.maxHeight >= 440) {
          return Center(
            child: Transform.translate(
              offset: Offset(0, illustrationCenterOffset),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: 24,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [illustration, const SizedBox(height: 18), copy],
                ),
              ),
            ),
          );
        }

        return Center(
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [illustration, const SizedBox(height: 18), copy],
            ),
          ),
        );
      },
    );
  }
}
