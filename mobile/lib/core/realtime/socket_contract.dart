/// Authoritative Socket.IO contract specification for ABU Ride mobile client.
/// Conforms to `research/abu_ride_socketio_contract.md` and `backend/app/events.py`.
///
/// PROTOCOL COMPATIBILITY:
/// - Server: Flask-SocketIO (Engine.IO v4 / Socket.IO v4)
/// - Recommended Client Package: `socket_io_client: ^3.0.1`
/// - Transports: ['websocket', 'polling'] (WebSocket preferred with long-polling fallback)
///
/// HANDSHAKE AUTHENTICATION RULES (SEC-06 & SEC-07):
/// - NEVER pass credentials in URL query strings (e.g. `?token=...`). Insecure query parameters
///   are rejected or stripped by the backend gateway.
/// - Registered Users (Student, Staff, Driver, Admin): Pass JWT inside `auth: {'token': userToken}`.
/// - Guest Riders: Pass guest booking token inside `auth: {'guest_token': guestToken}`.
///
/// EVENT CATALOG:
/// - Client to Server:
///   - `join_ride_room`: `{"ride_id": "...", "guest_token": "..."}`
///   - `leave_ride_room`: `{"ride_id": "..."}`
///   - `get_ride_state`: `{"ride_id": "...", "guest_token": "..."}`
/// - Server to Client:
///   - `room_joined`: `{"ride_id": "...", "room": "..."}`
///   - `room_left`: `{"ride_id": "..."}`
///   - `ride_status_updated`: `{"ride_id": "...", "status": "...", "ride": {...}}`
///   - `driver_location_updated`: `{"ride_id": "...", "latitude": ..., "longitude": ..., "heading": ...}`
///   - `error`: `{"code": "...", "message": "..."}`
abstract class ISocketService {
  /// Establish real-time connection using handshake auth dictionary.
  Future<void> connect({String? userToken, String? guestToken});

  /// Subscribe to room events for an active ride.
  void joinRideRoom(String rideId, {String? guestToken});

  /// Unsubscribe from active ride room.
  void leaveRideRoom(String rideId);

  /// Request current state of a ride via WebSocket.
  void requestRideState(String rideId, {String? guestToken});

  /// Stream of ride status change events.
  Stream<Map<String, dynamic>> get onRideStatusUpdated;

  /// Stream of driver location telemetry updates.
  Stream<Map<String, dynamic>> get onDriverLocationUpdated;

  /// Stream of socket connection state transitions (true = connected, false = disconnected).
  Stream<bool> get onConnectionStateChanged;

  /// Whether the real-time socket is currently connected.
  bool get isConnected;

  /// Disconnect socket.
  void disconnect();

  /// Release streams and disconnect socket cleanly.
  void dispose();
}
