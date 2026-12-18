import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:nhom_4/lan_protocol.dart';
import 'package:nhom_4/lan_discovery.dart';
import 'package:nhom_4/step_api.dart';
import '../api/bin/server.dart' as server;

void main() {
  final loopback = InternetAddress.loopbackIPv4;
  test('Gói UDP không đúng phiên hoặc bị sửa', () {
    final nonce = newNonce();
    final message = replyTo(probe(nonce), 8080)!;
    expect(parseReply(message, nonce), 8080);
    expect(parseReply(message, newNonce()), isNull);
    expect(parseReply(message.replaceFirst('8080', '1234'), nonce), isNull);
    expect(replyTo('other service', 8080), isNull);
    expect(parseReply('', nonce), isNull);
  });
  test('UDP thật không có máy chủ sẽ hết thời gian chờ', () async {
    final silent = await RawDatagramSocket.bind(loopback, 0);
    addTearDown(silent.close);
    expect(
      await discoverApi(
        broadcasts: [loopback.address],
        udpPort: silent.port,
        timeout: const Duration(milliseconds: 100),
      ),
      isNull,
    );
  });
  test('UDP và HTTP thật, đổi máy chủ, ghi đọc lịch sử JSON', () async {
    final dir = await Directory.systemTemp.createTemp('nhom4-test-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/steps.json');
    final store = server.StepStore(file);
    var port = 0;
    var active = loopback;
    // Keep test requests on loopback, even on hosts with an HTTP proxy.
    final localHttp = IOClient(
      HttpClient()
        ..findProxy = (uri) {
          if (uri.host != '127.0.0.1' && uri.host != '127.0.0.2') {
            throw StateError('Test only allows loopback');
          }
          return 'DIRECT';
        },
    );
    final api = StepApi(
      client: localHttp,
      locate: () => discoverApi(broadcasts: [active.address], udpPort: port),
    );
    addTearDown(api.close);
    const date = '2026-12-17';
    for (final n in [11, 19]) {
      if (n == 19 && Platform.isLinux) active = InternetAddress('127.0.0.2');
      final srv = await server.startHttp(store, 0, address: active);
      final udp = await serveDiscovery(
        srv.port,
        udpPort: 0,
        bindAddress: active,
      );
      port = udp.port;
      try {
        await api.connect();
        final old = await api.getDay(date);
        expect(old?.steps, n == 11 ? null : 11);
        await api.putDay(
          StepRecord(
            date: date,
            steps: n,
            goal: 7000,
            hourly: [n, ...List.filled(23, 0)],
          ),
        );
        expect((await api.getDay(date))!.steps, n);
        expect((await api.getHistory()).single.steps, n);
        expect(jsonDecode(await file.readAsString())[date]['steps'], n);
        final uri = Uri.parse(
          'http://${active.address}:${srv.port}/api/steps/$date',
        );
        expect((await localHttp.put(uri, body: '{}')).statusCode, 403);
      } finally {
        udp.close();
        await srv.close(force: true);
      }
      api.invalidate();
    }
  });
  test('API từ chối ghi lặp và ngày không hợp lệ', () async {
    final dir = await Directory.systemTemp.createTemp('nhom4-test-');
    addTearDown(() => dir.delete(recursive: true));
    final srv = await server.startHttp(
      server.StepStore(File('${dir.path}/steps.json')),
      0,
      address: loopback,
    );
    addTearDown(() => srv.close(force: true));
    final nonce = newNonce();
    const path = '/api/steps/2026-02-30';
    final uri = Uri.parse('http://127.0.0.1:${srv.port}$path');
    final headers = {
      'x-step-id': nonce,
      'x-step-signature': requestSignature(nonce, 'PUT', path, '{}'),
    };
    expect((await http.put(uri, headers: headers, body: '{}')).statusCode, 400);
    expect((await http.put(uri, headers: headers, body: '{}')).statusCode, 403);
  });
  if (Platform.isLinux) {
    test('UDP broadcast thực trên mạng vòng lặp Linux', () async {
      final udp = await serveDiscovery(8080, udpPort: 0);
      addTearDown(udp.close);
      final host = await discoverApi(
        broadcasts: ['127.255.255.255'],
        udpPort: udp.port,
      );
      expect(host?.host, '127.0.0.1');
      expect(host?.port, 8080);
    });
  }
}
