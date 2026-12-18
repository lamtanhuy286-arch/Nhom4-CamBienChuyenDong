import 'package:flutter_test/flutter_test.dart';
import 'package:nhom_4/step_detector.dart';

int simulate(int period, int width, double amplitude) {
  final sensor = StepDetector();
  var steps = 0;
  for (var i = 0; i < period * 20; i++) {
    if (sensor.add(i % period < width ? amplitude : 0.0, i * 20)) {
      steps++;
    }
  }
  return steps;
}

void main() {
  test('Đứng yên', () => expect(simulate(25, 6, 0), 0));
  test('Nhiễu nhẹ', () => expect(simulate(25, 6, 0.4), 0));
  test('Đi bộ 500 ms', () => expect(simulate(25, 6, 4), 20));
  test('Chạy 280 ms', () => expect(simulate(14, 9, 6), 20));
  test('Đi nhanh 240 ms', () => expect(simulate(12, 5, 5), 20));
  test('Xung cực mạnh', () => expect(simulate(25, 6, 25), 0));
  test('Không đếm hai lần trong 220 ms', () {
    expect(simulate(10, 3, 5), lessThanOrEqualTo(10));
  });
}
