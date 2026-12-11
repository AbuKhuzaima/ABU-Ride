import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'socket_contract.dart';

/// Production implementation of [ISocketService] using `socket_io_client`.
/// Connects to the Flask-SocketIO backend (Engine.IO v4 / Socket.IO v4).
class SocketService implements ISocketService {
  final String socketBaseUrl;
  io.Socket? _socket;

  final StreamController<Map<String, dynamic>> _rideStatusController =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _driverLocationController =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<bool> _connectionStateController =
      StreamController<bool>.broadcast();

  String? _activeRideId;
  String? _activeGuestToken;
  bool _isConnected = false;

  SocketService({required this.socketBaseUrl});

  @override
  bool get isConnected => _isConnected;

  @override
  Stream<Map<String, dynamic>> get onRideStatusUpdated =>
      _rideStatusController.stream;

  @override
  Stream<Map<String, dynamic>> get onDriverLocationUpdated =>
      _driverLocationController.stream;

  @override
  Stream<bool> get onConnectionStateChanged =>
      _connectionStateController.stream;

  @override
  Future<void> connect({String? userToken, String? guestToken}) async {
    _activeGuestToken = guestToken;

    // If existing socket exists and connected with same token, reuse
    if (_socket != null && _socket!.connected) {
      return;
    }

    _socket?.dispose();

    final authMap = <String, dynamic>{};
    if (userToken != null && userToken.isNotEmpty) {
      authMap['token'] = userToken;
    } else if (guestToken != null && guestToken.isNotEmpty) {
      authMap['guest_token'] = guestToken;
    }

    final options = io.OptionBuilder()
        .setTransports(['websocket', 'polling'])
        .enableAutoConnect()
        .enableReconnection()
        .setReconnectionDelay(1000)
        .setReconnectionDelayMax(5000)
        .setAuth(authMap)
        .build();

    final socket = io.io(socketBaseUrl, options);
    _socket = socket;

    socket.onConnect((_) {
      _isConnected = true;
      _connectionStateController.add(true);
      debugPrint('[SocketService] Connected to $socketBaseUrl');

      // Auto-rejoin active ride room on connection / reconnection
      if (_activeRideId != null) {
        debugPrint(
            '[SocketService] Rejoining ride room for ride $_activeRideId');
        joinRideRoom(_activeRideId!, guestToken: _activeGuestToken);
        requestRideState(_activeRideId!, guestToken: _activeGuestToken);
      }
    });

    socket.onDisconnect((reason) {
      _isConnected = false;
      _connectionStateController.add(false);
      debugPrint('[SocketService] Disconnected: $reason');
    });

    socket.onConnectError((err) {
      _isConnected = false;
      _connectionStateController.add(false);
      debugPrint('[SocketService] Connect error: $err');
    });

    socket.onError((err) {
      debugPrint('[SocketService] Socket error: $err');
    });

    // Event listeners
    socket.on('driver_location_updated', (data) {
      if (data is Map<String, dynamic>) {
        _driverLocationController.add(data);
      } else if (data is Map) {
        _driverLocationController.add(Map<String, dynamic>.from(data));
      }
    });

    socket.on('ride_status_updated', (data) {
      if (data is Map<String, dynamic>) {
        _rideStatusController.add(data);
      } else if (data is Map) {
        _rideStatusController.add(Map<String, dynamic>.from(data));
      }
    });

    socket.on('room_joined', (data) {
      debugPrint('[SocketService] Room joined acknowledgment: $data');
      if (data is Map && data['ride_id'] != null) {
        // Close the race between booking/acceptance and joining the room.
        _rideStatusController.add({'ride_id': data['ride_id']});
      }
    });

    socket.on('room_left', (data) {
      debugPrint('[SocketService] Room left acknowledgment: $data');
    });

    socket.connect();
  }

  @override
  void joinRideRoom(String rideId, {String? guestToken}) {
    _activeRideId = rideId;
    if (guestToken != null) {
      _activeGuestToken = guestToken;
    }

    if (_socket != null && _socket!.connected) {
      final payload = <String, dynamic>{'ride_id': rideId};
      if (_activeGuestToken != null) {
        payload['guest_token'] = _activeGuestToken;
      }
      _socket!.emit('join_ride_room', payload);
      debugPrint('[SocketService] Emitted join_ride_room for ride $rideId');
    }
  }

  @override
  void leaveRideRoom(String rideId) {
    if (_activeRideId == rideId) {
      _activeRideId = null;
    }

    if (_socket != null && _socket!.connected) {
      _socket!.emit('leave_ride_room', {'ride_id': rideId});
      debugPrint('[SocketService] Emitted leave_ride_room for ride $rideId');
    }
  }

  @override
  void requestRideState(String rideId, {String? guestToken}) {
    if (_socket != null && _socket!.connected) {
      final payload = <String, dynamic>{'ride_id': rideId};
      if (guestToken != null || _activeGuestToken != null) {
        payload['guest_token'] = guestToken ?? _activeGuestToken;
      }
      _socket!.emit('get_ride_state', payload);
    }
  }

  @override
  void disconnect() {
    _activeRideId = null;
    _isConnected = false;
    _connectionStateController.add(false);
    _socket?.disconnect();
  }

  @override
  void dispose() {
    disconnect();
    _socket?.dispose();
    _socket = null;
    _rideStatusController.close();
    _driverLocationController.close();
    _connectionStateController.close();
  }
}
