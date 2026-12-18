import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';

// Identifies this project pair, not a personal password. Use a trusted LAN.
// Public classroom profile. Set the same private build parameter on both
// ends before using data outside a controlled demo.
const _pair = String.fromEnvironment(
  'NHOM4_PAIR_KEY',
  defaultValue: 'nhom4-classroom-public-demo-1.2',
);
const discoveryPort = 43817;
const _service = 'nhom4.steps/1.2';
final _random = Random.secure();
final _noncePattern = RegExp(r'^[0-9a-f]{32}$');

String newNonce() => List.generate(
  16,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

String _sign(String value) =>
    Hmac(sha256, utf8.encode(_pair)).convert(utf8.encode(value)).toString();

bool validNonce(String nonce) => _noncePattern.hasMatch(nonce);

String probe(String nonce) => '$_service find $nonce';

String? replyTo(String message, int port) {
  final parts = message.split(' ');
  if (parts.length != 3 ||
      parts[0] != _service ||
      parts[1] != 'find' ||
      !validNonce(parts[2])) {
    return null;
  }
  final prefix = '$_service here ${parts[2]} $port';
  return '$prefix ${_sign(prefix)}';
}

int? parseReply(String message, String nonce) {
  final parts = message.split(' ');
  if (parts.length != 5 || !validNonce(nonce)) return null;
  final port = int.tryParse(parts[3]);
  if (port == null || port < 1 || port > 65535) return null;
  return replyTo(probe(nonce), port) == message ? port : null;
}

String proof(String nonce) => _sign('health:$nonce');
String requestSignature(
  String nonce,
  String method,
  String target,
  String body,
) => _sign('request\n$nonce\n$method\n$target\n$body');
String responseSignature(String nonce, int status, String body) =>
    _sign('response\n$nonce\n$status\n$body');
