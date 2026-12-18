import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:nhom_4/step_journal.dart';
import 'package:nhom_4/step_api.dart';
import 'package:nhom_4/step_source.dart';
import 'package:shared_preferences/shared_preferences.dart';

const day = '2026-12-17';
const yesterday = '2026-12-16';
StepRecord row(int n, [String date = day]) => StepRecord(
  date: date,
  steps: n,
  goal: 6000,
  hourly: [n, ...List.filled(23, 0)],
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('Đếm phần tăng, bỏ số tích lũy, sự kiện lặp và lần khởi động lại', () {
    final counter = SessionCounter();
    expect([12003, 12003, 12006, 12009, 2, 5, -1, 6].map(counter.add), [
      0,
      0,
      3,
      3,
      0,
      3,
      0,
      1,
    ]);
    counter.reset();
    expect(counter.add(38), 0);
    expect(counter.add(40), 2);
  });
  test('Nhập dữ liệu đang có từ bản 1.1', () async {
    SharedPreferences.setMockInitialValues({
      'goal': 8000,
      'steps_$day': 40,
      'hourly_$day': ['40', ...List.filled(23, '0')],
      'pending_$day': true,
    });
    final journal = StepJournal(await SharedPreferences.getInstance());
    expect(journal[day]!.steps, 40);
    expect(journal[day]!.hourly.first, 40);
    expect(journal.goal, 8000);
    expect(journal.hasPending, true);
  });
  test('Đóng mở lại sau mất mạng và đồng bộ cả ngày hôm qua', () async {
    final prefs = await SharedPreferences.getInstance();
    final a = StepJournal(prefs);
    await a.save(row(30, yesterday));
    await a.save(row(19));
    await expectLater(
      a.upload((_) async => throw const StepApiException('offline')),
      throwsA(isA<StepApiException>()),
    );
    final b = StepJournal(prefs);
    expect(b.history, {day: 19, yesterday: 30});
    final written = <int>[];
    await b.upload((record) async {
      written.add(record.steps);
    });
    expect(written, [30, 19]);
    expect(StepJournal(prefs).hasPending, false);
  });
  test('Không bỏ sót bước mới khi PUT cũ vừa kết thúc', () async {
    final prefs = await SharedPreferences.getInstance();
    final journal = StepJournal(prefs);
    await journal.save(row(41));
    final inFlight = Completer<void>(), finish = Completer<void>();
    final sending = journal.upload((record) async {
      expect(record.steps, 41);
      inFlight.complete();
      await finish.future;
    });
    await inFlight.future;
    await journal.save(row(42));
    finish.complete();
    await sending;
    final reloaded = StepJournal(prefs);
    expect(reloaded.hasPending, true);
    expect(reloaded[day]!.steps, 42);
  });
  test('Không phục hồi số bước trước khi người dùng đặt lại', () async {
    final prefs = await SharedPreferences.getInstance();
    final journal = StepJournal(prefs);
    await journal.save(row(0), reset: true);
    journal.reconcile([row(900)], day);
    expect(journal[day]!.steps, 0);
    await journal.upload((record) async => expect(record.steps, 0));
    expect(journal.hasPending, false);
  });
  test('Mất file máy chủ, tự khôi phục từ lịch sử máy', () async {
    final journal = StepJournal(await SharedPreferences.getInstance());
    journal.reconcile([row(35), row(28, yesterday)], day);
    await journal.flushed;
    expect(journal.hasPending, false);
    journal.reconcile([], day);
    final restored = <int>[];
    await journal.upload((record) async {
      restored.add(record.steps);
    });
    expect(restored, [28, 35]);
  });
  test('Không ghi đè số mới bằng dữ liệu của máy chủ cũ', () async {
    final journal = StepJournal(await SharedPreferences.getInstance());
    await journal.save(row(96));
    await journal.upload((_) async {});
    journal.reconcile([row(42)], day);
    expect(journal[day]!.steps, 96);
    expect(journal.hasPending, true);
    await journal.flushed;
  });
  test('Giữ các giờ cũ khi bắt đầu đếm trước lần đồng bộ đầu tiên', () async {
    final prefs = await SharedPreferences.getInstance();
    final journal = StepJournal(prefs);
    await journal.save(
      StepRecord(
        date: day,
        steps: 4,
        goal: 5000,
        hourly: [0, 4, ...List.filled(22, 0)],
      ),
    );
    journal.reconcile([row(200)], day);
    expect(journal[day]!.steps, 204);
    expect(journal[day]!.goal, 5000);
    await journal.flushed;
  });
  test('Đặt lại khi mất Wi-Fi rồi đếm tiếp và mở lại ứng dụng', () async {
    final prefs = await SharedPreferences.getInstance();
    final journal = StepJournal(prefs);
    await journal.save(row(0), reset: true);
    await journal.save(row(8));
    final next = StepJournal(prefs);
    next.reconcile([row(1200)], day);
    expect(next[day]!.steps, 8);
    await next.upload((record) async => expect(record.steps, 8));
  });
}
