import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'lan_protocol.dart';

// Uses one service-specific broadcast, never a scan of addresses or ports.
Future<RawDatagramSocket> serveDiscovery(
  int httpPort, {
  int udpPort = discoveryPort,
  InternetAddress? bindAddress,
}) async {
  final socket = await RawDatagramSocket.bind(
    bindAddress ?? InternetAddress.anyIPv4,
    udpPort,
    reuseAddress: false,
  );
  socket.listen((event) {
    if (event != RawSocketEvent.read) return;
    Datagram? packet;
    while ((packet = socket.receive()) != null) {
      final datagram = packet!;
      if (datagram.data.length > 128) continue;
      final reply = replyTo(
        utf8.decode(datagram.data, allowMalformed: true),
        httpPort,
      );
      if (reply == null) continue;
      try {
        socket.send(utf8.encode(reply), datagram.address, datagram.port);
      } on SocketException {
        // Sender may already have changed networks.
      }
    }
  }, onError: (Object _) {});
  return socket;
}

Future<Uri?> discoverApi({
  Iterable<String> broadcasts = const ['255.255.255.255'],
  int udpPort = discoveryPort,
  Duration timeout = const Duration(milliseconds: 1500),
}) async {
  final nonce = newNonce();
  final data = utf8.encode(probe(nonce));
  final result = Completer<Uri?>();
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  Timer? retry;
  try {
    socket.broadcastEnabled = true;
    socket.listen((event) {
      if (event != RawSocketEvent.read || result.isCompleted) return;
      Datagram? packet;
      while ((packet = socket.receive()) != null) {
        final datagram = packet!;
        if (datagram.port != udpPort || datagram.data.length > 200) continue;
        final port = parseReply(
          utf8.decode(datagram.data, allowMalformed: true),
          nonce,
        );
        if (port != null) {
          result.complete(
            Uri(scheme: 'http', host: datagram.address.address, port: port),
          );
          return;
        }
      }
    }, onError: (Object _) {});
    void send() {
      for (final address in broadcasts.toSet()) {
        final ip = InternetAddress.tryParse(address);
        if (ip == null || ip.type != InternetAddressType.IPv4) continue;
        try {
          socket.send(data, ip, udpPort);
        } on SocketException {
          // A Wi-Fi interface can disappear while the app is sending.
        }
      }
    }

    send();
    retry = Timer(timeout ~/ 2, send);
    return await result.future.timeout(timeout, onTimeout: () => null);
  } finally {
    retry?.cancel();
    socket.close();
  }
}
