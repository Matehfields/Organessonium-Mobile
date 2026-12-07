import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

/// Clips the Files surface and the tab glow to the same moving panel bounds.
class DrivePanelClip extends StatelessWidget {
  const DrivePanelClip({
    super.key,
    required this.margin,
    required this.radius,
    required this.topInset,
    required this.hiddenOffset,
    required this.child,
  });

  static double marginFor({required bool landscape}) => landscape ? 14 : 8;

  static Radius radiusFor({required bool wide}) =>
      Radius.circular(wide ? 22 : 18);

  final double margin;
  final Radius radius;
  final double topInset;
  final ValueListenable<double> hiddenOffset;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(margin, 0, margin, margin),
    child: ClipRRect(
      clipper: _DrivePanelClipper(topInset, hiddenOffset, radius),
      child: child,
    ),
  );
}

class _DrivePanelClipper extends CustomClipper<RRect> {
  _DrivePanelClipper(this.topInset, this.hiddenOffset, this.radius)
    : super(reclip: hiddenOffset);

  final double topInset;
  final ValueListenable<double> hiddenOffset;
  final Radius radius;

  @override
  RRect getClip(Size size) {
    final top = (topInset - hiddenOffset.value)
        .clamp(0.0, topInset)
        .clamp(0.0, size.height)
        .toDouble();
    return RRect.fromRectAndRadius(
      Rect.fromLTWH(0, top, size.width, size.height - top),
      radius,
    );
  }

  @override
  bool shouldReclip(_DrivePanelClipper oldClipper) =>
      topInset != oldClipper.topInset ||
      hiddenOffset != oldClipper.hiddenOffset ||
      radius != oldClipper.radius;
}
