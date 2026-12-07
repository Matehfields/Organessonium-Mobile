import 'package:flutter/widgets.dart';

import '../../services/preview_diagnostics.dart';
import '../../state/file_selection_controller.dart';

typedef FileItemSelectionValue = ({bool active, bool selected});

/// Rebuilds the selection controls when this item's displayed state changes.
class FileItemSelection extends StatefulWidget {
  const FileItemSelection({
    required this.controller,
    required this.fileId,
    required this.builder,
    this.child,
    this.trackSelectedGroup = false,
    super.key,
  });

  final FileSelectionController controller;
  final String fileId;
  final Widget Function(BuildContext, FileItemSelectionValue, Widget?) builder;
  final Widget? child;

  /// Selected drag sources also need the latest group when its members change.
  final bool trackSelectedGroup;

  @override
  State<FileItemSelection> createState() => _FileItemSelectionState();
}

class _FileItemSelectionState extends State<FileItemSelection> {
  late FileItemSelectionValue _value;

  FileItemSelectionValue get _current => (
    active: widget.controller.active,
    selected: widget.controller.contains(widget.fileId),
  );

  @override
  void initState() {
    super.initState();
    _value = _current;
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(covariant FileItemSelection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
    _value = _current;
  }

  void _changed() {
    final next = _current;
    final changed = widget.trackSelectedGroup
        ? next.selected || next.selected != _value.selected
        : next != _value;
    if (changed && mounted) setState(() => _value = next);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    PreviewDiagnostics.instance.uiBuild(UiBuildRegion.fileSelection);
    return widget.builder(context, _value, widget.child);
  }
}
