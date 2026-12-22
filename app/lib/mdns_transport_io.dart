import 'dart:async';
import 'dart:io';

import 'mdns_transport_base.dart';

class _IoMdnsTransport implements MdnsTransport {
  _IoMdnsTransport(this._socket) {
    _socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      var datagram = _socket.receive();
      while (datagram != null) {
        _controller.add(datagram.data);
        datagram = _socket.receive();
      }
    });
  }

  final RawDatagramSocket _socket;
  final StreamController<List<int>> _controller =
      StreamController<List<int>>.broadcast();

  @override
  void send(List<int> data) =>
      _socket.send(data, InternetAddress('224.0.0.251'), 5353);

  @override
  Stream<List<int>> get messages => _controller.stream;

  @override
  Future<void> close() async {
    _socket.close();
    await _controller.close();
  }
}

/// Apre un socket UDP su una porta qualsiasi: le risposte tornano dirette a
/// noi (mDNS "legacy unicast"), senza dover ascoltare il gruppo multicast.
Future<MdnsTransport?> openMdnsTransport() async {
  try {
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    return _IoMdnsTransport(socket);
  } catch (_) {
    return null;
  }
}
