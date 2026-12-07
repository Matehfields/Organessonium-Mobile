import '../models/organessonium_file.dart';
import '../storage/local_database.dart';

class FileRepository {
  FileRepository(this._database);

  final LocalDatabase _database;

  Future<List<OrganessoniumFile>> list({String? parentFolderId}) {
    return _database.listFiles(parentFolderId: parentFolderId);
  }

  Future<OrganessoniumFile?> byId(String id) => _database.fileById(id);

  Future<void> upsert(OrganessoniumFile file) {
    return _database.upsertFile(file);
  }

  Future<void> upsertAll(Iterable<OrganessoniumFile> files) {
    return _database.upsertFiles(files);
  }

  Future<void> replaceAll(Iterable<OrganessoniumFile> files) {
    return _database.replaceFiles(files);
  }

  Future<void> delete(String id) {
    return _database.deleteFile(id);
  }

  Future<void> deleteAll(Iterable<String> ids) {
    return _database.deleteFiles(ids);
  }
}
