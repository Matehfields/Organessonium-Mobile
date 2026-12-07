import '../models/organessonium_file.dart';

class MockLibrary {
  static List<OrganessoniumFile> files() {
    final now = DateTime.now();
    return [
      OrganessoniumFile.folder('Projetos', '/').copyWith(
        id: 'mock_folder_projects',
        threadId: 'folder_mock_projects',
        namesMessageId: 'mock_folder_projects',
      ),
      OrganessoniumFile.folder('Imagens', '/').copyWith(
        id: 'mock_folder_images',
        threadId: 'folder_mock_images',
        namesMessageId: 'mock_folder_images',
        folderColor: '#6EE7B7',
      ),
      OrganessoniumFile(
        id: 'mock_1',
        name: 'Roadmap mobile.pdf',
        threadId: 'mock_thread_pdf',
        namesMessageId: 'mock_msg_pdf',
        path: '/',
        type: OrganessoniumEntryType.file,
        sizeBytes: 1842000,
        uploadedAt: now.subtract(const Duration(hours: 3)),
        mimeType: 'application/pdf',
        status: OrganessoniumFileStatus.metadataOnly,
      ),
      OrganessoniumFile(
        id: 'mock_2',
        name: 'screenshot-home.png',
        threadId: 'mock_thread_img',
        namesMessageId: 'mock_msg_img',
        path: '/Imagens',
        type: OrganessoniumEntryType.file,
        sizeBytes: 734000,
        uploadedAt: now.subtract(const Duration(days: 1)),
        mimeType: 'image/png',
        status: OrganessoniumFileStatus.metadataOnly,
      ),
      OrganessoniumFile(
        id: 'mock_3',
        name: 'notas.md',
        threadId: 'mock_thread_md',
        namesMessageId: 'mock_msg_md',
        path: '/Projetos',
        type: OrganessoniumEntryType.file,
        sizeBytes: 18200,
        uploadedAt: now.subtract(const Duration(days: 2)),
        mimeType: 'text/markdown',
        status: OrganessoniumFileStatus.metadataOnly,
      ),
      OrganessoniumFile(
        id: 'mock_4',
        name: 'backup-organessonium.zip',
        threadId: 'mock_thread_zip',
        namesMessageId: 'mock_msg_zip',
        path: '/',
        type: OrganessoniumEntryType.file,
        sizeBytes: 49800000,
        uploadedAt: now.subtract(const Duration(days: 5)),
        mimeType: 'application/zip',
        chunkCount: 5,
        status: OrganessoniumFileStatus.metadataOnly,
      ),
    ];
  }
}
