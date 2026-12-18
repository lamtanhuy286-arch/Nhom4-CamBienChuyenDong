import 'dart:async';
import 'dart:convert';

import 'lan_protocol.dart';
import 'api_host_web.dart' if (dart.library.io) 'api_host_io.dart';
import 'package:http/http.dart' as http;

class StepApiException implements Exception {
  const StepApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

class StepRecord {
  const StepRecord({
    required this.date,
    required this.steps,
    required this.goal,
    required this.hourly,
  });

  final String date;
  final int steps;
  final int goal;
  final List<int> hourly;

  Map<String, Object> toJson() => {
    'date': date,
    'steps': steps,
    'goal': goal,
    'hourly': hourly,
  };

  factory StepRecord.fromJson(Object? value) {
    if (value is! Map) {
      throw const StepApiException('API trả về dữ liệu không hợp lệ.');
    }

    final date = value['date'];
    final steps = value['steps'];
    final goal = value['goal'];
    final hourly = value['hourly'];
    if (date is! String ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
        DateTime.tryParse(date)?.toIso8601String().split('T').first != date ||
        steps is! int ||
        steps < 0 ||
        goal is! int ||
        goal < 1 ||
        hourly is! List ||
        hourly.length != 24 ||
        hourly.any((value) => value is! int || value < 0)) {
      throw const StepApiException(
        'API trả về dữ liệu bước chân không hợp lệ.',
      );
    }

    return StepRecord(
      date: date,
      steps: steps,
      goal: goal,
      hourly: List<int>.from(hourly),
    );
  }
}

typedef ServerLocator = Future<Uri?> Function();

class StepApi {
  StepApi({
    http.Client? client,
    ServerLocator? locate,
    this.timeout = const Duration(seconds: 3),
  }) : _client = client ?? http.Client(),
       _locate = locate ?? _defaultServer;

  final http.Client _client;
  final ServerLocator _locate;
  final Duration timeout;
  Uri? _base;
  int _network = 0;
  bool _closed = false;

  static Future<Uri?> _defaultServer() async {
    const configured = String.fromEnvironment('API_BASE_URL');
    if (configured.trim().isNotEmpty) return Uri.tryParse(configured.trim());
    return locateServer();
  }

  void invalidate() {
    _network++;
    _base = null;
  }

  void close() {
    invalidate();
    _closed = true;
    _client.close();
  }

  // One new discovery for each sync batch. Never store the old Wi-Fi address.
  Future<void> connect() async {
    final generation = _network;
    _base = null;
    try {
      final candidate = await _locate().timeout(timeout);
      if (candidate == null ||
          !['http', 'https'].contains(candidate.scheme) ||
          candidate.host.isEmpty ||
          generation != _network ||
          _closed) {
        throw const StepApiException('Chưa tìm thấy máy chủ của nhóm.');
      }
      final nonce = newNonce();
      final health = candidate.resolve('/api/health?nonce=$nonce');
      final response = await _send(http.Request('GET', health));
      final data = _decode(response.body);
      if (response.statusCode != 200 ||
          data['status'] != 'ok' ||
          data['proof'] != proof(nonce) ||
          generation != _network ||
          _closed) {
        throw const StepApiException(
          'Không xác nhận được máy chủ phiên bản 1.2.',
        );
      }
      _base = candidate;
    } on StepApiException {
      rethrow;
    } catch (_) {
      throw const StepApiException(
        'Chưa kết nối được máy chủ trong mạng nội bộ.',
      );
    }
  }

  Future<StepRecord?> getDay(String date) async {
    final response = await _request('GET', '/api/steps/$date');
    if (response.statusCode == 404) return null;
    _ensureSuccess(response);
    final day = StepRecord.fromJson(_decode(response.body));
    if (day.date != date) throw const StepApiException('Sai ngày trả về.');
    return day;
  }

  Future<List<StepRecord>> getHistory() async {
    final response = await _request('GET', '/api/history');
    _ensureSuccess(response);
    final days = _decode(response.body)['days'];
    if (days is! List) {
      throw const StepApiException('API trả về lịch sử không hợp lệ.');
    }
    return days.map(StepRecord.fromJson).toList();
  }

  Future<void> putDay(StepRecord record) async {
    final response = await _request(
      'PUT',
      '/api/steps/${record.date}',
      jsonEncode(record.toJson()),
    );
    _ensureSuccess(response);
    final saved = StepRecord.fromJson(_decode(response.body));
    if (jsonEncode(saved.toJson()) != jsonEncode(record.toJson())) {
      throw const StepApiException('Máy chủ chưa xác nhận đúng bản ghi.');
    }
  }

  Future<http.Response> _request(
    String method,
    String path, [
    String body = '',
  ]) async {
    if (_base == null) await connect();
    final base = _base;
    if (base == null || _closed) throw const StepApiException('Đang đổi mạng.');
    final nonce = newNonce();
    final request = http.Request(method, base.resolve(path));
    request.headers['x-step-id'] = nonce;
    request.headers['x-step-signature'] = requestSignature(
      nonce,
      method,
      path,
      body,
    );
    if (body.isNotEmpty) {
      request.headers['content-type'] = 'application/json';
      request.bodyBytes = utf8.encode(body);
    }
    final response = await _send(request);
    if (response.headers['x-step-reply'] !=
        responseSignature(nonce, response.statusCode, response.body)) {
      invalidate();
      throw const StepApiException('Phản hồi API chưa được xác minh.');
    }
    return response;
  }

  Future<http.Response> _send(http.Request request) async {
    final generation = _network;
    request.followRedirects = false;
    try {
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
      if (_closed || generation != _network) {
        throw const StepApiException('Kết nối đã thay đổi.');
      }
      return response;
    } on TimeoutException {
      invalidate();
      throw const StepApiException('Máy chủ chưa phản hồi.');
    } on StepApiException {
      rethrow;
    } catch (_) {
      invalidate();
      throw const StepApiException('Chưa liên lạc được với máy chủ.');
    }
  }

  void _ensureSuccess(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    final body = _decode(response.body);
    final message = body['error'];
    throw StepApiException(
      message is String ? message : 'API lỗi HTTP ${response.statusCode}.',
    );
  }

  Map<String, dynamic> _decode(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } on FormatException {
      throw const StepApiException('API trả về JSON không hợp lệ.');
    }
    throw const StepApiException('API trả về dữ liệu không hợp lệ.');
  }
}
