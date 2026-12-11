# ABU Ride — Real-Time Socket.IO Protocol Specification

**Document Reference:** `research/abu_ride_socketio_contract.md`  
**Date:** 2026-10-28  
**Author:** Senior Backend & Mobile Architecture Specialist  
**Target:** ABU Ride Mobile Client & Real-Time Gateway  
**Status:** VERIFIED INSPECTED CONTRACT  

---

## 1. Overview & Protocol Specification

Because OpenAPI 3.1.0 specifies request-response HTTP endpoints and cannot natively describe bidirectional WebSocket events, this document serves as the authoritative, verified contract for real-time communication between the ABU Ride mobile client (Flutter) and the Flask-SocketIO backend gateway.

### Protocol Parameters
- **Gateway Server:** Flask-SocketIO (backed by `threading` async mode in development and test; Gunicorn/Eventlet in production).
- **Socket.IO Protocol Version:** Socket.IO v4 (Engine.IO v4).
- **Transport Preference:** `['websocket', 'polling']` (direct WebSocket upgrade preferred, falling back to long-polling if campus proxies or cellular firewalls block WebSocket handshakes).
- **Delivery Model:** **At-Most-Once Delivery**. Events are ephemeral. Events dropped during disconnections are **not** persisted or replayed by the WebSocket gateway. Authoritative state recovery occurs via REST HTTP polling.

---

## 2. Connection Handshake & Authentication

### 2.1 Handshake Payload Architecture
The server inspects credentials during the initial connection handshake. Credential extraction evaluates three mechanisms in order of security preference:

1. **`auth` Payload Dictionary (Standard & Required):**
   ```dart
   IO.Socket socket = IO.io('http://<host>:5000', <String, dynamic>{
     'transports': ['websocket', 'polling'],
     'autoConnect': false,
     'auth': {
       'token': userAccessToken,          // Authenticated Student, Staff, Driver, or Admin
       'guest_token': guestBookingToken,  // Unauthenticated Guest Rider (mutually exclusive)
     },
   });
   ```
2. **`Authorization: Bearer <token>` Header:**
   Supported for clients that permit setting HTTP headers during the initial WebSocket handshake.
3. **Query String Parameters (`?token=...` or `?guest_token=...`):**
   *DEPRECATED & INSECURE.* Logs a security warning on the server. Exposes sensitive tokens to proxy logs and web server access logs. Supported solely for backwards test compatibility.

### 2.2 Connection Refusal (`connect_error`)
If credentials are missing, expired, or invalid, the server raises `ConnectionRefusedError`, emitting a client-side `connect_error`:
- `"Authentication token or guest token required."` (No token provided)
- `"Invalid or expired authentication token."` (Malformed or expired JWT)
- `"User account inactive or not found."` (Deactivated account)
- `"Invalid guest token structure."` or `"Invalid or expired guest booking token."`

---

## 3. Room Membership & Subscription Rules

Real-time telemetry and state changes are segmented into private rooms named `ride_<ride_id>`.

### 3.1 Server-Side Authorization Invariant
Clients **cannot** subscribe to arbitrary rooms. When a client emits `join_ride_room`, the server queries the database and verifies caller eligibility:

| Caller Identity | Room Membership Permitted? | Criteria Enforced |
|---|---|---|
| **Ride Passenger** | **YES** | `ride.passenger_id == session["user_id"]` |
| **Assigned Driver** | **YES** | `ride.driver_id == session["user_id"]` |
| **System Administrator** | **YES** | `session["role"] == "ADMIN"` |
| **Guest Rider** | **YES** | `session["quote_id"] == ride.quote_id` OR `data["guest_token"]` matches `ride.quote_id` |
| **Unassigned Driver** | **NO (FORBIDDEN)** | Third-party drivers cannot monitor other operators' trips. |
| **Other Passenger** | **NO (FORBIDDEN)** | Passengers cannot monitor other students' trips. |

Unauthorized join attempts trigger an `error` event (`code: "FORBIDDEN"`), and the socket is denied room membership.

---

## 4. Complete Events Catalog

### 4.1 Client-to-Server Events

#### 1. `join_ride_room`
Requests subscription to real-time events for an active ride.
- **Payload:**
  ```json
  {
    "ride_id": "671fd6251410f8fa8bc3201f",
    "guest_token": "optional_guest_token_string"
  }
  ```
- **Responses:**
  - Success: Server emits `room_joined` back to the requesting socket.
  - Failure: Server emits `error` back to the requesting socket (`VALIDATION_ERROR`, `INVALID_RIDE_ID`, `RIDE_NOT_FOUND`, or `FORBIDDEN`).

#### 2. `leave_ride_room`
Unsubscribes the socket from an active ride room (e.g. when navigating away from the active tracking screen).
- **Payload:**
  ```json
  {
    "ride_id": "671fd6251410f8fa8bc3201f"
  }
  ```
- **Response:** Server emits `room_left` back to the requesting socket.

#### 3. `get_ride_state`
Requests an immediate authoritative snapshot of the ride document over the open WebSocket. Primarily used upon reconnection.
- **Payload:**
  ```json
  {
    "ride_id": "671fd6251410f8fa8bc3201f"
  }
  ```
- **Response:** Server emits `ride_state` containing the sanitized ride document back to the requesting socket.

---

### 4.2 Server-to-Client Events

#### 1. `room_joined`
Emitted to the calling socket upon authorized room subscription.
- **Payload:**
  ```json
  {
    "status": "success",
    "ride_id": "671fd6251410f8fa8bc3201f",
    "room": "ride_671fd6251410f8fa8bc3201f"
  }
  ```

#### 2. `room_left`
Emitted to the calling socket upon leaving a room.
- **Payload:**
  ```json
  {
    "status": "success",
    "ride_id": "671fd6251410f8fa8bc3201f"
  }
  ```

#### 3. `ride_state`
Authoritative snapshot of the ride state emitted in response to `get_ride_state`.
- **Payload:**
  ```json
  {
    "ride": {
      "id": "671fd6251410f8fa8bc3201f",
      "ride_code": "ABU-RIDE-20261028-C3201F",
      "status": "DRIVER_ASSIGNED",
      "passenger_type": "AUTHENTICATED",
      "passenger": {
        "name": "Fatima Usman",
        "phone": "+2348031234567"
      },
      "driver_id": "660c1b4f1b8a9c0012a1b099",
      "driver_info": {
        "name": "Garba Usman",
        "phone": "+2348029876543"
      },
      "vehicle_info": {
        "plate_number": "ABU-SMR-204",
        "make": "TVS",
        "model": "King Deluxe",
        "color": "Green"
      },
      "pickup": {
        "name": "Samaru North Gate",
        "campus": "SAMARU",
        "coordinates": [7.64812, 11.15785]
      },
      "destination": {
        "name": "Senate Building Complex",
        "campus": "SAMARU",
        "coordinates": [7.65340, 11.15320]
      },
      "vehicle_category": "TRICYCLE",
      "fare": {
        "total_fare": 250.0,
        "currency": "NGN"
      },
      "created_at": "2026-10-28T14:10:30+00:00"
    }
  }
  ```

#### 4. `ride_status_updated`
Broadcast to all authorized members of `ride_<ride_id>` whenever the ride's lifecycle state transitions.
- **Payload:**
  ```json
  {
    "ride_id": "671fd6251410f8fa8bc3201f",
    "status": "DRIVER_ARRIVED",
    "actor": "660c1b4f1b8a9c0012a1b099",
    "reason": "Driver arrived at pickup (2.5m from landmark)",
    "timestamp": "2026-10-28T14:15:30+00:00",
    "driver_info": {
      "name": "Garba Usman",
      "phone": "+2348029876543"
    },
    "vehicle_info": {
      "plate_number": "ABU-SMR-204",
      "make": "TVS",
      "model": "King Deluxe",
      "color": "Green"
    }
  }
  ```

#### 5. `driver_location_updated`
Broadcast to all authorized members of `ride_<ride_id>` whenever the assigned driver transmits valid GPS telemetry.
- **Payload:**
  ```json
  {
    "ride_id": "671fd6251410f8fa8bc3201f",
    "latitude": 11.15782,
    "longitude": 7.64811,
    "heading": 182.5,
    "timestamp": "2026-10-28T14:15:35+00:00"
  }
  ```

#### 6. `error`
Emitted to the calling socket when an action cannot be completed.
- **Payload:**
  ```json
  {
    "code": "FORBIDDEN",
    "message": "You are not authorized to subscribe to real-time events for this ride."
  }
  ```

---

## 5. Mobile Client Reconnection & Resiliency Guidelines

Because university campus cellular networks experience packet drops and handover latency between Wi-Fi and mobile data:
1. **Re-join Room on Reconnect:** When the Socket.IO client receives a `connect` or `reconnect` event, it must immediately re-issue `join_ride_room` for any currently active ride.
2. **Authoritative REST Recovery:** The client must not rely solely on WebSocket events for critical state synchronizations. Upon `reconnect`, trigger a concurrent `GET /api/v1/rides/<ride_id>` to ensure the UI state aligns with the database.
3. **HTTP Polling Fallback:** If the WebSocket remains disconnected for more than 5 seconds during an active trip, activate a background timer polling `GET /api/v1/rides/<ride_id>` every 4–5 seconds until the socket connection is restored.

