import 'package:permission_handler/permission_handler.dart';
import 'package:photo_manager/photo_manager.dart';

class AppPermissionService {
  Future<bool> requestGallery({
    required bool photos,
    required bool videos,
  }) async {
    if (!photos && !videos) {
      return true;
    }
    final type = photos && videos
        ? RequestType.common
        : videos
        ? RequestType.video
        : RequestType.image;
    final state = await PhotoManager.requestPermissionExtend(
      requestOption: PermissionRequestOption(
        androidPermission: AndroidPermission(type: type, mediaLocation: false),
      ),
    );
    return state.hasAccess;
  }

  Future<bool> requestNotifications() async {
    final status = await Permission.notification.request();
    return status.isGranted || status.isLimited;
  }

  Future<void> openSettings() => openAppSettings();
}
