import 'organessonium_file.dart';

class SyncedDevice {
  SyncedDevice({
    required this.rootFolder,
    required List<SyncedFolder> folders,
    required List<OrganessoniumFile> files,
  }) : folders = List.unmodifiable(folders),
       files = List.unmodifiable(files);

  final OrganessoniumFile rootFolder;
  final List<SyncedFolder> folders;
  final List<OrganessoniumFile> files;

  String get id => rootFolder.id;
  String get name => rootFolder.name;
  OrganessoniumDeviceType? get type => rootFolder.deviceType;

  List<OrganessoniumFile> get entries => List.unmodifiable([
    ...folders.map((folder) => folder.metadata),
    ...files,
  ]);

  int get folderCount => folders.fold(
    0,
    (total, folder) => total + 1 + folder.descendantFolderCount,
  );

  int get fileCount =>
      files.length +
      folders.fold(0, (total, folder) => total + folder.descendantFileCount);
}

class SyncedFolder {
  SyncedFolder({
    required this.metadata,
    required List<SyncedFolder> childFolders,
    required List<OrganessoniumFile> files,
  }) : childFolders = List.unmodifiable(childFolders),
       files = List.unmodifiable(files);

  final OrganessoniumFile metadata;
  final List<SyncedFolder> childFolders;
  final List<OrganessoniumFile> files;

  List<OrganessoniumFile> get entries => List.unmodifiable([
    ...childFolders.map((folder) => folder.metadata),
    ...files,
  ]);

  int get descendantFolderCount => childFolders.fold(
    childFolders.length,
    (total, folder) => total + folder.descendantFolderCount,
  );

  int get descendantFileCount =>
      files.length +
      childFolders.fold(
        0,
        (total, folder) => total + folder.descendantFileCount,
      );
}
