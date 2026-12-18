import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:nhom_4/lan_discovery.dart';
import 'package:nhom_4/lan_protocol.dart';

const _maxRequestBytes = 64 * 1024;
final _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

Future<void> main(List<String> args) async {
  final portValue = args.isNotEmpty
      ? args.first
      : Platform.environment['PORT'] ?? '8080';
  final port = int.tryParse(portValue);
  if (port == null || port < 1 || port > 65535) {
    throw ArgumentError.value(portValue, 'port', 'Must be between 1 and 65535');
  }

  try {
    final server = await startHttp(await StepStore.open(), port);
    stdout.writeln(
      'Nhom 4 v1.2 | API http://localhost:${server.port}/api/health',
    );
    try {
      await serveDiscovery(server.port);
      stdout.writeln(
        'Tu tim may chu qua Wi-Fi (UDP $discoveryPort). Giu cua so nay mo.',
      );
    } on SocketException catch (error) {
      stderr.writeln(
        'UDP $discoveryPort khong kha dung. Kiem tra may chu da mo. $error',
      );
    }
  } on SocketException catch (e) {
    stderr.writeln(
      'Khong the mo TCP $port. Neu server da chay, khong mo lan thu hai. $e',
    );
    exitCode = 1;
  }
}

Future<HttpServer> startHttp(
  StepStore store,
  int port, {
  InternetAddress? address,
}) async {
  final server = await HttpServer.bind(
    address ?? InternetAddress.anyIPv4,
    port,
  );
  final seen = <String>{};
  server.listen((request) {
    unawaited(
      _handleRequest(request, store, seen).catchError((Object e) {
        stderr.writeln('Client disconnected: $e');
      }),
    );
  });
  return server;
}

Future<void> _handleRequest(
  HttpRequest request,
  StepStore store,
  Set<String> seen,
) async {
  final response = request.response;
  response.headers
    ..contentType = ContentType.json
    ..set('cache-control', 'no-store')
    ..set('access-control-allow-origin', '*')
    ..set('access-control-allow-methods', 'GET, PUT, OPTIONS')
    ..set(
      'access-control-allow-headers',
      'content-type, x-step-id, x-step-signature',
    )
    ..set('access-control-expose-headers', 'x-step-reply');
  final id = request.headers['x-step-id']?.first ?? '';
  void send(HttpResponse response, int status, Object payload) {
    final text = jsonEncode(payload);
    if (validNonce(id)) {
      response.headers.set('x-step-reply', responseSignature(id, status, text));
    }
    response.statusCode = status;
    response.write(text);
  }

  try {
    if (request.method == 'OPTIONS') {
      response.statusCode = HttpStatus.noContent;
      return;
    }
    final segments = request.uri.pathSegments;
    if (request.method == 'GET' && request.uri.path == '/api/health') {
      final challenge = request.uri.queryParameters['nonce'] ?? '';
      send(response, HttpStatus.ok, {
        'status': 'ok',
        if (validNonce(challenge)) 'proof': proof(challenge),
      });
      return;
    }

    final text = request.method == 'PUT' ? await _readBody(request) : '';
    // Keep read-only checks from the PC browser for the original demo.
    final localRead =
        request.method == 'GET' &&
        request.connectionInfo?.remoteAddress.isLoopback == true &&
        ['localhost', '127.0.0.1', '::1'].contains(request.headers.host) &&
        request.headers['origin'] == null &&
        id.isEmpty;
    if (!localRead) {
      final target = request.uri.toString();
      final signature = request.headers['x-step-signature']?.first;
      if (!validNonce(id) ||
          signature != requestSignature(id, request.method, target, text) ||
          !seen.add(id)) {
        send(response, HttpStatus.forbidden, {'error': 'Invalid request.'});
        return;
      }
      if (seen.length > 4096) seen.remove(seen.first);
    }
    if (segments.length == 2 &&
        segments[0] == 'api' &&
        segments[1] == 'history' &&
        request.method == 'GET') {
      final fromValue = request.uri.queryParameters['from'];
      final toValue = request.uri.queryParameters['to'];
      final from = fromValue == null ? null : _parseDate(fromValue);
      final to = toValue == null ? null : _parseDate(toValue);
      if (from != null && to != null && from.isAfter(to)) {
        throw const ApiException(
          HttpStatus.badRequest,
          'The from date must not be after the to date.',
        );
      }

      final days = store.history(from: from, to: to);
      send(request.response, HttpStatus.ok, {
        'days': days.map((day) => day.toJson()).toList(),
      });
      return;
    }

    if (segments.length == 3 &&
        segments[0] == 'api' &&
        segments[1] == 'steps') {
      final date = _parseDate(segments[2]);
      if (request.method == 'GET') {
        final day = store.get(date);
        if (day == null) {
          throw const ApiException(
            HttpStatus.notFound,
            'No data for this date.',
          );
        }
        send(request.response, HttpStatus.ok, day.toJson());
        return;
      }

      if (request.method == 'PUT') {
        final body = _readJsonObject(text);
        final day = StepDay.fromRequest(date, body);
        await store.put(day);
        send(request.response, HttpStatus.ok, day.toJson());
        return;
      }
    }

    send(request.response, HttpStatus.notFound, {
      'error': 'Endpoint not found.',
    });
  } on ApiException catch (error) {
    send(request.response, error.statusCode, {'error': error.message});
  } on FormatException catch (error) {
    send(request.response, HttpStatus.badRequest, {'error': error.message});
  } catch (error, stackTrace) {
    stderr
      ..writeln('Request failed: $error')
      ..writeln(stackTrace);
    send(request.response, HttpStatus.internalServerError, {
      'error': 'The request could not be completed.',
    });
  } finally {
    await request.response.close();
  }
}

Future<String> _readBody(HttpRequest request) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in request) {
    if (bytes.length + chunk.length > _maxRequestBytes) {
      throw const ApiException(
        HttpStatus.requestEntityTooLarge,
        'Request body exceeds 64 KB.',
      );
    }
    bytes.add(chunk);
  }

  return utf8.decode(bytes.takeBytes());
}

Map<String, dynamic> _readJsonObject(String text) {
  final decoded = jsonDecode(text);
  if (decoded is! Map) {
    throw const FormatException('Request body must be a JSON object.');
  }
  return Map<String, dynamic>.from(decoded);
}

DateTime _parseDate(String value) {
  if (!_datePattern.hasMatch(value)) {
    throw const ApiException(
      HttpStatus.badRequest,
      'Date must use the YYYY-MM-DD format.',
    );
  }

  final date = DateTime.tryParse(value);
  if (date == null ||
      '${date.year.toString().padLeft(4, '0')}-'
              '${date.month.toString().padLeft(2, '0')}-'
              '${date.day.toString().padLeft(2, '0')}' !=
          value) {
    throw const ApiException(HttpStatus.badRequest, 'Date is not valid.');
  }
  return DateTime.utc(date.year, date.month, date.day);
}

class ApiException implements Exception {
  const ApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;
}

class StepDay {
  const StepDay({
    required this.date,
    required this.steps,
    required this.goal,
    required this.hourly,
  });

  final DateTime date;
  final int steps;
  final int goal;
  final List<int> hourly;

  Map<String, Object> toJson() => {
    'date': _formatDate(date),
    'steps': steps,
    'goal': goal,
    'hourly': hourly,
  };

  factory StepDay.fromRequest(DateTime date, Map<String, dynamic> body) {
    final steps = _readInt(body, 'steps', minimum: 0);
    final goal = _readInt(body, 'goal', minimum: 1);
    final rawHourly = body['hourly'];
    if (rawHourly is! List || rawHourly.length != 24) {
      throw const FormatException(
        'hourly must be an array containing 24 non-negative integers.',
      );
    }
    final hourly = <int>[];
    for (final value in rawHourly) {
      if (value is! int || value < 0) {
        throw const FormatException(
          'hourly must be an array containing 24 non-negative integers.',
        );
      }
      hourly.add(value);
    }
    return StepDay(date: date, steps: steps, goal: goal, hourly: hourly);
  }

  factory StepDay.fromJson(String key, Object? value) {
    if (value is! Map) {
      throw FormatException('Stored data for $key must be an object.');
    }
    final date = _parseDate(key);
    final body = Map<String, dynamic>.from(value);
    return StepDay.fromRequest(date, body);
  }
}

int _readInt(Map<String, dynamic> body, String key, {required int minimum}) {
  final value = body[key];
  if (value is! int || value < minimum) {
    throw FormatException('$key must be an integer of at least $minimum.');
  }
  return value;
}

String _formatDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

class StepStore {
  StepStore(this._file);

  final File _file;
  final Map<String, StepDay> _days = {};
  Future<void> _pendingWrite = Future<void>.value();

  static Future<StepStore> open() async {
    final file = File.fromUri(Platform.script.resolve('../data/steps.json'));
    final store = StepStore(file);
    if (await file.exists()) {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) {
        throw const FormatException('Stored step data must be a JSON object.');
      }
      for (final entry in decoded.entries) {
        final key = entry.key;
        if (key is! String) {
          throw const FormatException('Stored date keys must be strings.');
        }
        store._days[key] = StepDay.fromJson(key, entry.value);
      }
    }
    return store;
  }

  StepDay? get(DateTime date) => _days[_formatDate(date)];

  List<StepDay> history({DateTime? from, DateTime? to}) {
    final results = _days.values.where((day) {
      final afterStart = from == null || !day.date.isBefore(from);
      final beforeEnd = to == null || !day.date.isAfter(to);
      return afterStart && beforeEnd;
    }).toList()..sort((a, b) => a.date.compareTo(b.date));
    return results;
  }

  Future<void> put(StepDay day) {
    final write = _pendingWrite.then((_) async {
      final key = _formatDate(day.date);
      final snapshot = jsonEncode({
        for (final entry in _days.entries) entry.key: entry.value.toJson(),
        key: day.toJson(),
      });
      await _file.parent.create(recursive: true);
      final temporary = File('${_file.path}.tmp');
      await temporary.writeAsString(snapshot, flush: true);
      await temporary.rename(_file.path);
      _days[key] = day;
    });
    _pendingWrite = write.catchError((Object _) {});
    return write;
  }
}
