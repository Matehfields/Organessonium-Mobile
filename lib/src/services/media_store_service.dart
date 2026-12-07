import 'dart:io';

import 'package:photo_manager/photo_manager.dart';

class GalleryAlbum {
  const GalleryAlbum({
    required this.id,
    required this.name,
    required this.count,
  });

  final String id;
  final String name;
  final int count;
}

class MediaStoreService {
  static bool isOrganessoniumDownload(String path) {
    final normalized =
        '/${path.replaceAll('\\', '/').toLowerCase().replaceAll(RegExp(r'^/+|/+$'), '')}/';
    return normalized.contains('/download/organessonium/');
  }

  Future<bool> _isDownloadAlbum(AssetPathEntity path) async {
    if (!Platform.isAndroid) return false;
    return isOrganessoniumDownload(await path.relativePathAsync ?? '');
  }

  static final FilterOptionGroup _scanFilter = FilterOptionGroup(
    orders: const [OrderOption(type: OrderOptionType.createDate)],
  );

  Future<List<GalleryAlbum>> listAlbums({
    required bool photos,
    required bool videos,
  }) async {
    final type = _requestType(photos: photos, videos: videos);
    final paths = await PhotoManager.getAssetPathList(
      hasAll: false,
      type: type,
      filterOption: _scanFilter,
    );
    final albums = <GalleryAlbum>[];
    for (final path in paths) {
      if (await _isDownloadAlbum(path)) continue;
      albums.add(
        GalleryAlbum(
          id: path.id,
          name: path.name,
          count: await path.assetCountAsync,
        ),
      );
    }
    albums.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return albums;
  }

  Future<List<AssetPathEntity>> pathsForScan({
    required bool photos,
    required bool videos,
    required List<String> selectedAlbumIds,
    DateTime? modifiedSince,
  }) async {
    final type = _requestType(photos: photos, videos: videos);
    final all = await PhotoManager.getAssetPathList(
      hasAll: false,
      type: type,
      filterOption: modifiedSince == null
          ? _scanFilter
          : _scanFilter.copyWith(
              updateTimeCond: DateTimeCond(
                min: modifiedSince,
                max: DateTime(9999),
              ),
            ),
    );
    final selected = selectedAlbumIds.toSet();
    final paths = <AssetPathEntity>[];
    for (final path in all) {
      if ((selected.isEmpty || selected.contains(path.id)) &&
          !await _isDownloadAlbum(path)) {
        paths.add(path);
      }
    }
    return paths;
  }

  Future<File?> resolveFile(String mediaId, {AssetEntity? asset}) async =>
      (asset ?? await resolveAsset(mediaId))?.file;

  Future<AssetEntity?> resolveAsset(String mediaId) {
    return AssetEntity.fromId(mediaId);
  }

  RequestType _requestType({required bool photos, required bool videos}) {
    if (photos && videos) {
      return RequestType.common;
    }
    if (videos) {
      return RequestType.video;
    }
    return RequestType.image;
  }
}
