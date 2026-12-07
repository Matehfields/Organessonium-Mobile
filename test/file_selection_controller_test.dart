import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/ui/files/file_selection_controller.dart';

void main() {
  test('selects, toggles, selects all and clears predictably', () {
    final controller = FileSelectionController();
    addTearDown(controller.dispose);

    controller.selectOnly('a');
    expect(controller.selectedIds, {'a'});

    controller.toggle('b');
    expect(controller.selectedIds, {'a', 'b'});

    controller.toggle('a');
    expect(controller.selectedIds, {'b'});

    controller.selectAll(const ['a', 'b', 'c']);
    expect(controller.selectedIds, {'a', 'b', 'c'});

    controller.selectRange(
      const ['a', 'b', 'c', 'd', 'e'],
      anchorId: 'b',
      targetId: 'e',
    );
    expect(controller.selectedIds, {'b', 'c', 'd', 'e'});

    controller.selectRange(
      const ['a', 'b', 'c', 'd', 'e'],
      anchorId: 'd',
      targetId: 'b',
    );
    expect(controller.selectedIds, {'b', 'c', 'd'});

    controller.retain(const ['a', 'c']);
    expect(controller.selectedIds, {'c'});

    controller.clear();
    expect(controller.active, isFalse);
  });
}
