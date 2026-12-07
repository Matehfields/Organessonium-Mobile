import 'package:flutter/material.dart';

import '../../state/app_scope.dart';
import '../../l10n/app_strings.dart';
import '../preview/preview_screen.dart';
import '../widgets/empty_state.dart';
import '../widgets/file_action_sheet.dart';
import '../widgets/file_item_tile.dart';

class RecentScreen extends StatelessWidget {
  const RecentScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final items = AppScope.watch(context, AppAspect.catalog).recentFiles;
    final strings = AppStrings.of(context);
    if (items.isEmpty) {
      return EmptyState(
        icon: Icons.schedule,
        title: strings.noRecent,
        message: strings.noRecentMessage,
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
      itemCount: items.length,
      separatorBuilder: (context, index) => const Divider(height: 1),
      itemBuilder: (context, index) => FileItemTile(
        file: items[index],
        onOpen: () => Navigator.of(
          context,
        ).push(previewRoute(file: items[index], files: items)),
        onMore: () => showFileActionSheet(context, items[index]),
      ),
    );
  }
}
