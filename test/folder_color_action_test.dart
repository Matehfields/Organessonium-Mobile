import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/app.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/state/app_state.dart';
import 'package:organessonium/src/ui/widgets/file_action_sheet.dart';
import 'package:organessonium/src/ui/widgets/file_icons.dart';

class _ColorState extends AppState {
  OrganessoniumFile folder = OrganessoniumFile(
    id: 'folder',
    name: 'Images',
    threadId: 'thread',
    namesMessageId: 'metadata',
    path: '/',
    parentFolderId: 'root',
    type: OrganessoniumEntryType.folder,
    sizeBytes: 0,
    uploadedAt: DateTime(2026),
    favorite: true,
  );

  @override
  Future<void> setFolderColor(OrganessoniumFile folder, String color) async {
    this.folder = folder.copyWith(folderColor: color);
    notifyListeners();
  }
}

void main() {
  testWidgets('folder menu saves arbitrary RGB and cancel keeps saved color', (
    tester,
  ) async {
    final state = _ColorState();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      AppScope(
        notifier: state,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                AppScope.of(context);
                return Column(
                  children: [
                    Icon(
                      Icons.folder,
                      key: const ValueKey('saved-folder-color'),
                      color: iconForFile(state.folder).color,
                    ),
                    TextButton(
                      onPressed: () =>
                          showFileActionSheet(context, state.folder),
                      child: const Text('Actions'),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );

    Future<void> openEditor() async {
      await tester.tap(find.text('Actions'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Change folder color'));
      await tester.tap(find.text('Change folder color'));
      await tester.pumpAndSettle();
    }

    await openEditor();
    final hex = find.byKey(const ValueKey('folder-color-hex'));
    final preview = find.byKey(const ValueKey('folder-color-preview'));
    await tester.enterText(hex, '#ZZZZZZ');
    await tester.pump();
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      null,
    );
    await tester.enterText(hex, '#8ab4f8');
    await tester.pump();
    expect(tester.widget<Icon>(preview).color, const Color(0xFF8AB4F8));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Icon>(find.byKey(const ValueKey('saved-folder-color')))
          .color,
      const Color(0xFF8AB4F8),
    );
    expect(state.folder.favorite, isTrue);
    expect(state.folder.namesMessageId, 'metadata');

    await openEditor();
    await tester.drag(find.byType(Slider).first, const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(tester.widget<Icon>(preview).color, isNot(const Color(0xFF8AB4F8)));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Icon>(find.byKey(const ValueKey('saved-folder-color')))
          .color,
      const Color(0xFF8AB4F8),
    );
  });
}
