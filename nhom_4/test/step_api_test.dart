import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nhom_4/step_api.dart';
import 'package:nhom_4/lan_protocol.dart';

StepRecord row(int steps) => StepRecord(
  date: '2026-12-09',
  steps: steps,
  goal: 10000,
  hourly: [steps, ...List.filled(23, 0)],
);

http.Response health(http.Request req) => http.Response(
  jsonEncode({
    'status': 'ok',
    'proof': proof(req.url.queryParameters['nonce']!),
  }),
  200,
);

http.Response signed(http.Request req, Object data, {int status = 200}) {
  final body = jsonEncode(data);
  return http.Response(
    body,
    status,
    headers: {
      'x-step-reply': responseSignature(
        req.headers['x-step-id']!,
        status,
        body,
      ),
    },
  );
}

StepApi fake(Future<http.Response> Function(http.Request) fn) => StepApi(
  locate: () async => Uri.parse('http://localhost:8090'),
  client: MockClient(
    (req) async => req.url.path == '/api/health' ? health(req) : await fn(req),
  ),
);

void main() {
  test('loads step history from the API', () async {
    final api = fake((req) async {
      expect(req.method, 'GET');
      expect(req.url.path, '/api/history');
      return signed(req, {
        'days': [row(120).toJson()],
      });
    });
    final history = await api.getHistory();
    expect(history.single.steps, 120);
    api.close();
  });
  test('returns null when the API has no record for a day', () async {
    final api = fake((req) async => signed(req, {}, status: 404));
    expect(await api.getDay('2026-12-09'), isNull);
    api.close();
  });
  test('Đổi IP khi đang mở, bỏ địa chỉ cũ và xác minh lại', () async {
    var server = '192.0.2.10';
    final hits = <String>[];
    final api = StepApi(
      locate: () async => Uri.http('$server:8080', ''),
      client: MockClient((req) async {
        hits.add(req.url.host);
        if (req.url.path == '/api/health') return health(req);
        return signed(req, row(120).toJson());
      }),
    );
    await api.getDay(row(0).date);
    server = '192.0.2.20';
    api.invalidate();
    await api.putDay(row(120));
    expect(hits, ['192.0.2.10', '192.0.2.10', '192.0.2.20', '192.0.2.20']);
    api.close();
  });
  test('Không gửi bản ghi cho máy chỉ trả status ok', () async {
    final api = StepApi(
      locate: () async => Uri.parse('http://localhost:8080'),
      client: MockClient((req) async {
        expect(req.method, 'GET');
        return http.Response('{"status":"ok"}', 200);
      }),
    );
    await expectLater(api.putDay(row(8)), throwsA(isA<StepApiException>()));
    api.close();
  });
  test('Mất mạng rồi tìm lại được máy chủ', () async {
    var tries = 0;
    final api = StepApi(
      locate: () async =>
          (++tries == 1) ? null : Uri.parse('http://localhost:8080'),
      client: MockClient(
        (req) async => req.url.path == '/api/health'
            ? health(req)
            : signed(req, row(5).toJson()),
      ),
    );
    await expectLater(api.connect(), throwsA(isA<StepApiException>()));
    expect((await api.getDay(row(0).date))!.steps, 5);
    api.close();
  });
  test('Không nhận phản hồi cũ sau đổi mạng', () async {
    final ready = Completer<void>(), release = Completer<void>();
    final api = fake((req) async {
      ready.complete();
      await release.future;
      return signed(req, row(99).toJson());
    });
    final pending = api.putDay(row(99));
    await ready.future;
    api.invalidate();
    release.complete();
    await expectLater(pending, throwsA(isA<StepApiException>()));
    api.close();
  });
  test('Giới hạn chờ, không treo nếu server im lặng', () async {
    final api = StepApi(
      locate: () async => Uri.parse('http://localhost:8080'),
      timeout: const Duration(milliseconds: 80),
      client: MockClient((req) => Completer<http.Response>().future),
    );
    await expectLater(api.connect(), throwsA(isA<StepApiException>()));
    api.close();
  });
  test('Từ chối xác nhận PUT sai nội dung', () async {
    final api = fake((req) async => signed(req, row(1).toJson()));
    await expectLater(api.putDay(row(8)), throwsA(isA<StepApiException>()));
    api.close();
  });
  test('Từ chối sai ngày, số âm và thiếu giờ', () {
    for (final item in [
      {'date': '2026-02-29'},
      {'steps': -1},
      {'goal': 0},
      {
        'hourly': [1, 2],
      },
    ]) {
      expect(
        () => StepRecord.fromJson({...row(0).toJson(), ...item}),
        throwsA(isA<StepApiException>()),
      );
    }
  });
}
