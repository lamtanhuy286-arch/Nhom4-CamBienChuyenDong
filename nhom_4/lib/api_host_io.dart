import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'lan_discovery.dart';

Future<Uri?> locateServer() async {
  if (const {
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
  }.contains(defaultTargetPlatform)) {
    return Uri.parse('http://127.0.0.1:8080');
  }
  if (defaultTargetPlatform != TargetPlatform.android) return null;
  final info = await const MethodChannel(
    'nhom4/steps',
  ).invokeMapMethod<String, dynamic>('networkInfo');
  if (info == null || info['allowed'] != true) return null;
  if (info['emulator'] == true) return Uri.parse('http://10.0.2.2:8080');
  final server = await discoverApi(
    broadcasts: {
      ...?(info['broadcasts'] as List?)?.whereType<String>(),
      '255.255.255.255',
    },
  );
  // Optional Android Studio reverse tunnel if a school Wi-Fi blocks UDP.
  return server ?? Uri.parse('http://127.0.0.1:18080');
}
