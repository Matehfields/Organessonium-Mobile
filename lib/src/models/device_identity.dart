import 'dart:io';

import 'organessonium_file.dart';

class DeviceIdentity {
  const DeviceIdentity({required this.name, required this.type});

  final String name;
  final OrganessoniumDeviceType type;

  static DeviceIdentity platformFallback() {
    final type = Platform.isAndroid || Platform.isIOS
        ? OrganessoniumDeviceType.phone
        : OrganessoniumDeviceType.pc;
    var name = Platform.localHostname.trim();
    if (name.isEmpty || name.toLowerCase() == 'localhost') {
      name = type == OrganessoniumDeviceType.phone ? 'Android' : 'Computer';
    }
    return DeviceIdentity(name: name, type: type);
  }
}
