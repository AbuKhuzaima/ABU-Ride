"""
ABU Ride - Real-Time Socket.IO Events & Room Authorization
Handles authenticated WebSocket connections, strictly authorized ride-room membership,
and secure state change/location event broadcasting with data minimization.
"""
import logging
from datetime import datetime, timezone
from flask import request, session, current_app
from flask_socketio import emit, join_room, leave_room, disconnect, ConnectionRefusedError
from bson import ObjectId

from app.auth import decode_token
from app.db import get_db

logger = logging.getLogger(__name__)

def register_socket_events(socketio):
    """
    Register all Socket.IO lifecycle and event handlers.
    """

    @socketio.on("connect")
    def handle_connect(auth=None):
        """
        Authenticate incoming WebSocket connection.
        Extracts token from auth dict, query string, or Authorization header.
        """
        # Prefer secure auth dictionary or Bearer header over query strings
        token = None
        guest_token = None

        if isinstance(auth, dict):
            token = auth.get("token")
            guest_token = auth.get("guest_token")

        if not token:
            auth_header = request.headers.get("Authorization", "")
            if auth_header.startswith("Bearer "):
                token = auth_header.split(" ", 1)[1].strip()

        if not token and not guest_token:
            logger.warning("Socket.IO connection rejected: No authentication token provided in auth payload or Bearer header.")
            raise ConnectionRefusedError("Authentication token or guest token required.")

        db = get_db(current_app)

        # Authenticate JWT token
        if token:
            try:
                payload = decode_token(token)
                user_id = payload.get("sub")
                role = payload.get("role")
                
                # Verify user in database
                user = db["users"].find_one({"_id": ObjectId(user_id)})
                if not user or not user.get("is_active", True):
                    raise ConnectionRefusedError("User account inactive or not found.")

                session["user_id"] = str(user_id)
                session["role"] = role
                session["email"] = user.get("email")
                session["is_guest"] = False
                # Notification rooms are derived from the verified identity, never
                # from a room name supplied by the client.
                if role == "DRIVER" and user.get("role") == "DRIVER":
                    profile = db["driver_profiles"].find_one({
                        "driver_id": str(user_id), "is_approved": True,
                        "approval_status": "APPROVED", "is_active": True,
                        "is_suspended": {"$ne": True},
                    })
                    if profile:
                        join_room(f"driver_{user_id}")
                logger.info(f"Socket.IO client connected: user={user_id}, role={role}")
                return True
            except Exception as ex:
                logger.warning(f"Socket.IO connection rejected: Invalid JWT: {ex}")
                raise ConnectionRefusedError("Invalid or expired authentication token.")

        # Authenticate Guest token
        if guest_token:
            try:
                payload = decode_token(guest_token)
                if payload.get("sub") != "guest" or not payload.get("quote_id"):
                    raise ConnectionRefusedError("Invalid guest token structure.")

                session["user_id"] = "guest"
                session["role"] = "GUEST"
                session["quote_id"] = payload.get("quote_id")
                session["is_guest"] = True
                logger.info(f"Socket.IO guest client connected for quote: {session['quote_id']}")
                return True
            except Exception as ex:
                logger.warning(f"Socket.IO connection rejected: Invalid guest token: {ex}")
                raise ConnectionRefusedError("Invalid or expired guest booking token.")

    @socketio.on("disconnect")
    def handle_disconnect():
        user_id = session.get("user_id", "anonymous")
        logger.info(f"Socket.IO client disconnected: user={user_id}")

    @socketio.on("join_ride_room")
    def handle_join_ride_room(data):
        """
        Server-side authorized room subscription.
        Only the passenger, assigned driver, or admin can join the ride's private room.
        """
        if not isinstance(data, dict):
            emit("error", {"code": "VALIDATION_ERROR", "message": "Payload must be a JSON object."})
            return

        ride_id = data.get("ride_id")
        if not ride_id:
            emit("error", {"code": "VALIDATION_ERROR", "message": "ride_id is required."})
            return

        db = get_db(current_app)
        try:
            ride_oid = ObjectId(str(ride_id).strip())
            ride = db["rides"].find_one({"_id": ride_oid})
        except Exception:
            emit("error", {"code": "INVALID_RIDE_ID", "message": "Invalid ride ID format."})
            return

        if not ride:
            emit("error", {"code": "RIDE_NOT_FOUND", "message": f"Ride '{ride_id}' not found."})
            return

        user_id = session.get("user_id")
        role = session.get("role")
        is_guest = session.get("is_guest", False)

        # Authorization check
        is_passenger = (ride.get("passenger_id") == user_id)
        is_driver = (ride.get("driver_id") == user_id)
        is_admin = (role == "ADMIN")

        # Guest check: either session quote matches or caller supplied matching guest_token in join payload
        guest_match = False
        if is_guest and session.get("quote_id") == ride.get("quote_id"):
            guest_match = True
        elif data.get("guest_token"):
            try:
                g_payload = decode_token(data["guest_token"])
                if g_payload.get("sub") == "guest" and g_payload.get("quote_id") == ride.get("quote_id"):
                    guest_match = True
            except Exception:
                guest_match = False

        if not (is_passenger or is_driver or is_admin or guest_match):
            logger.warning(f"Unauthorized room join attempt by user {user_id} for ride {ride_id}")
            emit("error", {
                "code": "FORBIDDEN",
                "message": "You are not authorized to subscribe to real-time events for this ride."
            })
            return

        room_name = f"ride_{str(ride_id)}"
        join_room(room_name)
        logger.info(f"User {user_id} ({role}) joined room {room_name}")
        emit("room_joined", {
            "status": "success",
            "ride_id": str(ride_id),
            "room": room_name
        })

    @socketio.on("leave_ride_room")
    def handle_leave_ride_room(data):
        ride_id = data.get("ride_id") if isinstance(data, dict) else None
        if ride_id:
            room_name = f"ride_{str(ride_id)}"
            leave_room(room_name)
            emit("room_left", {"status": "success", "ride_id": str(ride_id)})

    @socketio.on("get_ride_state")
    def handle_get_ride_state(data):
        """
        Authoritative current state retrieval over WebSocket (useful upon reconnection).
        """
        if not isinstance(data, dict):
            emit("error", {"code": "VALIDATION_ERROR", "message": "Payload must be a JSON object."})
            return

        ride_id = data.get("ride_id")
        if not ride_id:
            emit("error", {"code": "VALIDATION_ERROR", "message": "ride_id is required."})
            return

        db = get_db(current_app)
        try:
            ride = db["rides"].find_one({"_id": ObjectId(str(ride_id).strip())})
        except Exception:
            emit("error", {"code": "INVALID_RIDE_ID", "message": "Invalid ride ID format."})
            return

        if not ride:
            emit("error", {"code": "RIDE_NOT_FOUND", "message": f"Ride '{ride_id}' not found."})
            return

        user_id = session.get("user_id")
        role = session.get("role")
        is_guest = session.get("is_guest", False)

        # Guest match check: either session quote matches or caller supplied matching guest_token in data payload
        guest_match = False
        if is_guest and session.get("quote_id") == ride.get("quote_id"):
            guest_match = True
        elif data.get("guest_token"):
            try:
                g_payload = decode_token(data["guest_token"])
                if g_payload.get("sub") == "guest" and g_payload.get("quote_id") == ride.get("quote_id"):
                    guest_match = True
            except Exception:
                guest_match = False

        is_authorized = (
            (user_id and ride.get("passenger_id") == user_id) or
            (user_id and ride.get("driver_id") == user_id) or
            role == "ADMIN" or
            guest_match
        )
        if not is_authorized:
            emit("error", {"code": "FORBIDDEN", "message": "Unauthorized to view this ride state."})
            return

        from app.routes.rides import sanitize_ride
        emit("ride_state", {"ride": sanitize_ride(ride)})

def emit_ride_status_change(socketio, ride_id: str, status: str, actor: str, reason: str = None, ride_doc: dict = None):
    """
    Safely emit ride status change to authorized room members.
    Called ONLY after MongoDB state transition succeeds.
    """
    if not socketio:
        return

    now = datetime.now(timezone.utc).replace(microsecond=0)
    event_payload = {
        "ride_id": str(ride_id),
        "status": status,
        "actor": str(actor),
        "reason": reason,
        "timestamp": now.isoformat()
    }

    if ride_doc:
        # Include minimized public trip parameters
        event_payload["driver_info"] = ride_doc.get("driver_info")
        event_payload["vehicle_info"] = ride_doc.get("vehicle_info")

    room_name = f"ride_{str(ride_id)}"
    try:
        socketio.emit("ride_status_updated", event_payload, to=room_name)
        logger.info(f"Emitted ride_status_updated ({status}) to room {room_name}")
    except Exception as ex:
        # Socket.IO delivery failure must not abort or roll back successful database commits.
        # Logged and documented as at-most-once delivery.
        logger.warning(f"Failed to emit ride_status_updated to room {room_name}: {ex}")

def emit_driver_location_update(socketio, ride_id: str, latitude: float, longitude: float, heading: float = None):
    """
    Safely emit driver location updates to authorized room members.
    """
    if not socketio or not ride_id:
        return

    now = datetime.now(timezone.utc).replace(microsecond=0)
    event_payload = {
        "ride_id": str(ride_id),
        "latitude": latitude,
        "longitude": longitude,
        "heading": heading,
        "timestamp": now.isoformat()
    }

    room_name = f"ride_{str(ride_id)}"
    try:
        socketio.emit("driver_location_updated", event_payload, to=room_name)
    except Exception as ex:
        logger.warning(f"Failed to emit driver_location_updated to room {room_name}: {ex}")
