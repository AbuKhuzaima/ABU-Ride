import 'package:socket_io_client/socket_io_client.dart' as io;

/// A private driver notification channel. Offers themselves are loaded via REST.
abstract class DriverOfferChannel {
  void connect();
  void dispose();
}

typedef DriverOfferChannelFactory = DriverOfferChannel Function(
  String url,
  String token,
  void Function() onConnected,
  void Function() onOffer,
);

class SocketDriverOfferChannel implements DriverOfferChannel {
  final io.Socket _socket;

  SocketDriverOfferChannel(String url, String token,
      void Function() onConnected, void Function() onOffer)
      : _socket = io.io(url, {
          'transports': ['websocket', 'polling'],
          'autoConnect': false,
          'forceNew': true,
          'reconnection': true,
          'auth': {'token': token},
        }) {
    _socket.onConnect((_) => onConnected());
    _socket.on('ride_offer_available', (data) {
      if (data is Map && data['ride_id'] is String) onOffer();
    });
  }

  @override
  void connect() => _socket.connect();

  @override
  void dispose() => _socket.dispose();
}
