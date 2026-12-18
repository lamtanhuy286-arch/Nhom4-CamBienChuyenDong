import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:sensors_plus/sensors_plus.dart';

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

// Android: avoid requiring TYPE_LINEAR_ACCELERATION.
// Keep the public API used by main.dart and keep the web implementation separate.
Future<Stream<MotionSample>> startMotionStream() async {
  if (defaultTargetPlatform != TargetPlatform.android) {
    return userAccelerometerEventStream(
      samplingPeriod: SensorInterval.gameInterval,
    ).map((e) => MotionSample(e.x, e.y, e.z));
  }
  return _androidMotion();
}

Stream<MotionSample> _androidMotion() {
  final clock = Stopwatch()..start();
  int? previous;
  int warmUntil = 0;
  double gx = 0, gy = 0, gz = 0;
  final source = accelerometerEventStream(
    samplingPeriod: SensorInterval.gameInterval,
  );
  // A mapped stream cancels the underlying sensor listener immediately,
  // even if the phone is idle and no next sample is pending.
  return source.where((e) => e.x.isFinite && e.y.isFinite && e.z.isFinite).map((
    e,
  ) {
    final now = clock.elapsedMicroseconds;
    final last = previous;
    previous = now;
    if (last == null || now - last > 500000) {
      gx = e.x;
      gy = e.y;
      gz = e.z;
      warmUntil = now + 600000;
      return const MotionSample(0, 0, 0);
    }
    // Estimate gravity separately on each axis. Time constant 0.35 s.
    final k = 1.0 - math.exp(-(now - last) / 350000.0);
    gx += k * (e.x - gx);
    gy += k * (e.y - gy);
    gz += k * (e.z - gz);
    if (now < warmUntil) {
      return const MotionSample(0, 0, 0);
    } else {
      return MotionSample(e.x - gx, e.y - gy, e.z - gz);
    }
  });
}
