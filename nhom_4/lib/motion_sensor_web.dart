import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

@JS('requestDeviceMotionPermission')
external JSPromise<JSString> _requestDeviceMotionPermission();

class MotionSample {
  const MotionSample(this.x, this.y, this.z);

  final double x;
  final double y;
  final double z;
}

class MotionSensorException implements Exception {
  const MotionSensorException(this.message);

  final String message;

  @override
  String toString() => message;
}

Future<Stream<MotionSample>> startMotionStream() async {
  if (!web.window.isSecureContext) {
    throw const MotionSensorException(
      'Safari cần địa chỉ HTTPS để đọc cảm biến chuyển động.',
    );
  }

  final permission = (await _requestDeviceMotionPermission().toDart).toDart;
  if (permission != 'granted') {
    throw const MotionSensorException(
      'Bạn chưa cấp quyền cảm biến chuyển động cho Safari.',
    );
  }

  final controller = StreamController<MotionSample>();
  var gravityX = 0.0;
  var gravityY = 0.0;
  var gravityZ = 0.0;
  var hasGravity = false;

  final web.EventListener listener = ((web.Event event) {
    final motion = event as web.DeviceMotionEvent;
    final acceleration = motion.acceleration;
    final raw = acceleration ?? motion.accelerationIncludingGravity;
    if (raw == null || raw.x == null || raw.y == null || raw.z == null) {
      return;
    }

    var x = raw.x!;
    var y = raw.y!;
    var z = raw.z!;
    if (acceleration == null) {
      if (!hasGravity) {
        gravityX = x;
        gravityY = y;
        gravityZ = z;
        hasGravity = true;
      } else {
        gravityX = 0.9 * gravityX + 0.1 * x;
        gravityY = 0.9 * gravityY + 0.1 * y;
        gravityZ = 0.9 * gravityZ + 0.1 * z;
      }
      x -= gravityX;
      y -= gravityY;
      z -= gravityZ;
    }

    controller.add(MotionSample(x, y, z));
  }).toJS;

  web.window.addEventListener('devicemotion', listener);
  controller.onCancel = () {
    web.window.removeEventListener('devicemotion', listener);
  };
  return controller.stream;
}
