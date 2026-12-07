import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';

/// Bridges the setup form to Android's editor and its system selection menu.
class AndroidTokenInput extends StatefulWidget {
  const AndroidTokenInput({
    super.key,
    required this.initialValue,
    required this.obscureText,
    required this.decoration,
    required this.onChanged,
  });

  final String initialValue;
  final bool obscureText;
  final InputDecoration decoration;
  final ValueChanged<String> onChanged;

  @override
  State<AndroidTokenInput> createState() => _AndroidTokenInputState();
}

class _AndroidTokenInputState extends State<AndroidTokenInput> {
  static const _viewType = 'organessonium/token_input';
  MethodChannel? _channel;
  bool _focused = false;

  @override
  void didUpdateWidget(covariant AndroidTokenInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.obscureText != widget.obscureText) {
      unawaited(_channel?.invokeMethod<void>('obscure', widget.obscureText));
    }
  }

  void _bind(int id) {
    if (!mounted) return;
    final channel = MethodChannel('$_viewType/$id');
    channel.setMethodCallHandler((call) async {
      if (!mounted) return;
      switch (call.method) {
        case 'text':
          widget.onChanged(call.arguments as String);
        case 'focus':
          setState(() => _focused = call.arguments as bool);
      }
    });
    _channel = channel;
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InputDecorator(
      isFocused: _focused,
      decoration: widget.decoration,
      child: SizedBox(
        height: MediaQuery.textScalerOf(context).scale(24),
        child: PlatformViewLink(
          viewType: _viewType,
          onCreatePlatformView: (params) =>
              PlatformViewsService.initSurfaceAndroidView(
                  id: params.id,
                  viewType: _viewType,
                  layoutDirection: Directionality.of(context),
                  creationParams: {
                    'text': widget.initialValue,
                    'hint': widget.decoration.hintText,
                    'obscure': widget.obscureText,
                    'color': theme.colorScheme.onSurface.toARGB32(),
                    'hintColor': theme.hintColor.toARGB32(),
                  },
                  creationParamsCodec: const StandardMessageCodec(),
                  onFocus: () => params.onFocusChanged(true),
                )
                ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
                ..addOnPlatformViewCreatedListener(_bind)
                ..create(),
          surfaceFactory: (context, controller) => AndroidViewSurface(
            controller: controller as AndroidViewController,
            hitTestBehavior: PlatformViewHitTestBehavior.opaque,
            gestureRecognizers: {
              Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
            },
          ),
        ),
      ),
    );
  }
}
