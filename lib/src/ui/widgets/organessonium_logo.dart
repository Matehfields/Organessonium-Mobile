import 'package:flutter/material.dart';

class OrganessoniumLogo extends StatelessWidget {
  const OrganessoniumLogo({
    this.size = 24,
    this.color,
    this.backgroundColor,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  final double size;
  final Color? color;
  final Color? backgroundColor;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final effectiveColor =
        color ?? Theme.of(context).colorScheme.onSurfaceVariant;
    // Use the same decoded image for the splash, the flight and its target.
    final decodeWidth =
        ((size < 92 ? 92 : size) * MediaQuery.devicePixelRatioOf(context))
            .ceil()
            .clamp(1, 1359);
    final logo = Padding(
      padding: padding,
      child: SizedBox(
        width: size,
        height: size,
        child: Image.asset(
          'assets/images/logo.png',
          cacheWidth: decodeWidth,
          fit: BoxFit.contain,
          color: effectiveColor,
          colorBlendMode: BlendMode.srcIn,
          filterQuality: FilterQuality.medium,
        ),
      ),
    );

    if (backgroundColor == null) {
      return logo;
    }

    return Container(
      width: size + 18,
      height: size + 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: backgroundColor,
        shape: BoxShape.circle,
        border: Border.all(color: Theme.of(context).dividerColor),
      ),
      child: logo,
    );
  }
}
