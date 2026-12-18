import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhom_4/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

const platform = MethodChannel('nhom4/steps');
const steps = MethodChannel('step_count');
const sensor = MethodChannel('dev.fluttercommunity.plus/sensors/accelerometer');
const frequency = MethodChannel('dev.fluttercommunity.plus/sensors/method');

Future<void> start(WidgetTester tester, String mode) async {
  SharedPreferences.setMockInitialValues({});
  final bus = tester.binding.defaultBinaryMessenger;
  bus.setMockMethodCallHandler(platform, (call) async {
    if (call.method == 'start') {
      return call.arguments == false ? 'detector' : mode;
    }
    if (call.method == 'allowLan') return true;
    if (call.method == 'networkInfo') return {'allowed': false};
    return null;
  });
  for (final channel in [steps, sensor, frequency]) {
    bus.setMockMethodCallHandler(channel, (call) async => null);
  }
  await tester.pumpWidget(const MotionApp());
  await tester.pumpAndSettle();
  expect(find.text('Nhóm 4 - Theo dõi vận động'), findsOneWidget);
  expect(find.textContaining('Lưu trên máy'), findsOneWidget);
  await tap(tester, 'Bắt đầu');
}

Future<void> tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.pumpAndSettle();
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

Future<void> event(WidgetTester tester, String name, ByteData data) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    name,
    data,
    (_) {},
  );
  await tester.pump();
}

Future<void> end(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 1));
  expect(tester.takeException(), isNull);
}

void main() {
  const codec = StandardMethodCodec();
  testWidgets('pedometer thật qua kênh giả lập, tạm dừng và chống cộng đôi', (
    tester,
  ) async {
    await start(tester, 'pedometer');
    expect(find.textContaining('pedometer'), findsOneWidget);
    Future<void> emit(int v) =>
        event(tester, steps.name, codec.encodeSuccessEnvelope(v));
    await emit(12340);
    await emit(12345);
    await emit(12345);
    await event(
      tester,
      platform.name,
      codec.encodeMethodCall(const MethodCall('steps', 5)),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('5'), findsOneWidget);
    await tap(tester, 'Tạm dừng');
    await tap(tester, 'Bắt đầu');
    await emit(12365);
    await emit(12366);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('6'), findsOneWidget);
    await tap(tester, 'Đặt lại');
    await emit(12370);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('4'), findsOneWidget);
    await end(tester);
  });
  testWidgets('Khi plugin báo thiếu cảm biến, chuyển sang Step Detector', (
    tester,
  ) async {
    await start(tester, 'pedometer');
    await event(
      tester,
      steps.name,
      codec.encodeErrorEnvelope(code: '1', message: 'StepCount not available'),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Step Detector'), findsOneWidget);
    await event(
      tester,
      platform.name,
      codec.encodeMethodCall(const MethodCall('steps', 3)),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('3'), findsOneWidget);
    await end(tester);
  });
  testWidgets('Chỉ có gia tốc kế, không cần máy chủ', (tester) async {
    await start(tester, 'accelerometer');
    expect(find.textContaining('sensors_plus'), findsOneWidget);
    await event(
      tester,
      sensor.name,
      codec.encodeSuccessEnvelope([0.0, 0.0, 9.81]),
    );
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('0'), findsOneWidget);
    await tap(tester, 'Tạm dừng');
    await end(tester);
  });
  testWidgets('Không còn cảm biến sẽ dừng an toàn', (tester) async {
    await start(tester, 'accelerometer');
    await event(
      tester,
      sensor.name,
      codec.encodeErrorEnvelope(code: 'NO_SENSOR'),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Bắt đầu'), findsOneWidget);
    expect(find.textContaining('kiểm tra quyền'), findsOneWidget);
    await end(tester);
  });
  testWidgets('Giao diện điện thoại nhỏ, xem các tab khi không có API', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await start(tester, 'accelerometer');
    await tap(tester, 'Theo giờ');
    expect(find.text('Số bước theo từng giờ hôm nay'), findsOneWidget);
    await tap(tester, 'Lịch sử');
    expect(find.text('7 ngày gần nhất'), findsOneWidget);
    await tap(tester, 'Hôm nay');
    await tap(tester, 'Tạm dừng');
    await end(tester);
  });
}
