import 'organessonium_file.dart';

class SynchronizedDevice {
  const SynchronizedDevice({required this.folder});

  final OrganessoniumFile folder;

  String get id => folder.id;
  String get name => folder.name;
  OrganessoniumDeviceType? get type => folder.deviceType;
}

class DeviceFolderContents {
  DeviceFolderContents({
    required this.parent,
    required List<OrganessoniumFile> folders,
    required List<OrganessoniumFile> files,
  }) : folders = List.unmodifiable(folders),
       files = List.unmodifiable(files),
       entries = List.unmodifiable([...folders, ...files]);

  final OrganessoniumFile parent;
  final List<OrganessoniumFile> folders;
  final List<OrganessoniumFile> files;
  final List<OrganessoniumFile> entries;
}
