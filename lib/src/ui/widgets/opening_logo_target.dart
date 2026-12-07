import 'package:flutter/material.dart';

class OpeningLogoFlightScope extends InheritedWidget {
  const OpeningLogoFlightScope({
    required this.active,
    required this.targetKey,
    this.completion,
    required super.child,
    super.key,
  });

  final bool active;
  final GlobalKey targetKey;
  final Future<void>? completion;

  static OpeningLogoFlightScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<OpeningLogoFlightScope>();
  }

  static Future<void> waitForCompletion(BuildContext context) {
    final element = context
        .getElementForInheritedWidgetOfExactType<OpeningLogoFlightScope>();
    final scope = element?.widget as OpeningLogoFlightScope?;
    return scope?.completion ?? Future<void>.value();
  }

  @override
  bool updateShouldNotify(OpeningLogoFlightScope oldWidget) {
    return active != oldWidget.active || targetKey != oldWidget.targetKey;
  }
}

class OpeningLogoTarget extends StatelessWidget {
  const OpeningLogoTarget({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scope = OpeningLogoFlightScope.maybeOf(context);
    if (scope == null) {
      return child;
    }

    return KeyedSubtree(
      key: scope.targetKey,
      child: Opacity(opacity: scope.active ? 0 : 1, child: child),
    );
  }
}
