"""
ABU Ride — Comprehensive Socket.IO Room Authorization & Event Isolation Tests
Milestone 4.8 Final Security & Integration Validation

Tests the actual Flask-SocketIO event handlers and authorization logic:
1. Passenger A can join Passenger A's active ride.
2. Passenger A cannot join Passenger B's ride.
3. An assigned driver can join their assigned ride.
4. An unrelated driver cannot join another driver's ride.
5. A guest token can only authorize its corresponding ride.
6. An invalid or missing guest token is rejected.
7. An unauthenticated client cannot join a protected ride room.
8. Unauthorized clients cannot obtain driver location events through room access.
9. Verification of join_ride_room and leave_ride_room lifecycle.
"""
import pytest
from datetime import datetime, timezone
from bson import ObjectId

from app import socketio
from app.auth import generate_token, hash_password
from app.services.ride_state import RideStatus

def make_idemp(s: str = ""):
    return f"idemp-room-auth-20261105-{s}".ljust(32, "a")

def setup_ride(client, user_token=None):
    """Helper to create a quote and booked ride."""
    headers = {"Authorization": f"Bearer {user_token}"} if user_token else {}
    res_q = client.post("/api/v1/quotes", json={
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "TRICYCLE"
    }, headers=headers)
    assert res_q.status_code == 201
    q_data = res_q.get_json()
    quote = q_data["quote"]
    guest_tok = q_data.get("guest_booking_token")

    b_headers = {
        "Idempotency-Key": make_idemp(quote["id"][-12:])
    }
    if user_token:
        b_headers["Authorization"] = f"Bearer {user_token}"
    elif guest_tok:
        b_headers["X-Guest-Token"] = guest_tok

    booking_payload = {"quote_id": quote["id"]}
    if not user_token:
        booking_payload["passenger_name"] = "Guest Rider"
        booking_payload["passenger_phone"] = "08031112233"

    res_b = client.post("/api/v1/rides/book", json=booking_payload, headers=b_headers)
    assert res_b.status_code == 201
    return res_b.get_json()["ride"], guest_tok

def create_second_user(db):
    user = {
        "full_name": "Fatima Sani (Passenger B)",
        "email": "fatima.sani@abu.edu.ng",
        "phone": "+2348030000004",
        "password_hash": hash_password("SecurePass456!"),
        "role": "STUDENT",
        "matric_number": "U20CS1002",
        "staff_number": None,
        "is_active": True,
    }
    res = db["users"].insert_one(user)
    user["_id"] = res.inserted_id
    return user

def create_second_driver(db):
    driver = {
        "full_name": "Ibrahim Yakubu (Driver 2)",
        "email": "ibrahim.driver@abu.edu.ng",
        "phone": "+2348020000005",
        "password_hash": hash_password("DriverPass456!"),
        "role": "DRIVER",
        "is_active": True,
    }
    res = db["users"].insert_one(driver)
    driver["_id"] = res.inserted_id

    now = datetime.now(timezone.utc).replace(microsecond=0)
    db["driver_profiles"].insert_one({
        "driver_id": str(res.inserted_id),
        "is_approved": True,
        "approval_status": "APPROVED",
        "approved_by": "system_admin",
        "approved_at": now,
        "is_active": True,
        "is_suspended": False,
        "is_available": True,
        "vehicle_category": "TRICYCLE",
        "authorized_campuses": ["SAMARU", "KONGO"],
    })
    return driver


# ==============================================================================
# 1 & 2. Passenger Room Authorization (Isolation Between Passenger A and B)
# ==============================================================================

def test_passenger_a_can_join_own_ride_and_cannot_join_passenger_b_ride(app, client, seed_user, mock_db_client):
    """
    Criterion 1: Passenger A can join Passenger A's active ride.
    Criterion 2: Passenger A cannot join Passenger B's ride.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_a = seed_user
    user_b = create_second_user(db)

    token_a = generate_token(str(user_a["_id"]), user_a["role"], user_a["email"])
    token_b = generate_token(str(user_b["_id"]), user_b["role"], user_b["email"])

    ride_a, _ = setup_ride(client, user_token=token_a)
    ride_b, _ = setup_ride(client, user_token=token_b)

    sc_a = socketio.test_client(app, auth={"token": token_a})
    assert sc_a.is_connected() is True

    # 1. Passenger A joins Ride A -> SUCCEEDS
    sc_a.emit("join_ride_room", {"ride_id": ride_a["id"]})
    received = sc_a.get_received()
    assert any(ev["name"] == "room_joined" and ev["args"][0]["ride_id"] == ride_a["id"] for ev in received)

    # 2. Passenger A attempts to join Ride B -> FORBIDDEN
    sc_a.emit("join_ride_room", {"ride_id": ride_b["id"]})
    received_b = sc_a.get_received()
    assert any(ev["name"] == "error" and ev["args"][0]["code"] == "FORBIDDEN" for ev in received_b)

    sc_a.disconnect()


# ==============================================================================
# 3 & 4. Driver Room Authorization (Assigned vs Unrelated Driver)
# ==============================================================================

def test_assigned_driver_can_join_and_unrelated_driver_rejected(app, client, seed_user, seed_driver, mock_db_client):
    """
    Criterion 3: An assigned driver can join their assigned ride.
    Criterion 4: An unrelated driver cannot join another driver's ride.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    driver1 = seed_driver
    driver2 = create_second_driver(db)

    token_u = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    token_d1 = generate_token(str(driver1["_id"]), driver1["role"], driver1["email"])
    token_d2 = generate_token(str(driver2["_id"]), driver2["role"], driver2["email"])

    ride, _ = setup_ride(client, user_token=token_u)
    ride_id = ride["id"]

    # Driver 1 accepts the ride
    res_accept = client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {token_d1}"})
    assert res_accept.status_code == 200

    sc_d1 = socketio.test_client(app, auth={"token": token_d1})
    assert sc_d1.is_connected() is True

    sc_d2 = socketio.test_client(app, auth={"token": token_d2})
    assert sc_d2.is_connected() is True

    # 3. Assigned driver (d1) joins room -> SUCCEEDS
    sc_d1.emit("join_ride_room", {"ride_id": ride_id})
    rec_d1 = sc_d1.get_received()
    assert any(ev["name"] == "room_joined" and ev["args"][0]["ride_id"] == ride_id for ev in rec_d1)

    # 4. Unrelated driver (d2) attempts to join room -> FORBIDDEN
    sc_d2.emit("join_ride_room", {"ride_id": ride_id})
    rec_d2 = sc_d2.get_received()
    assert any(ev["name"] == "error" and ev["args"][0]["code"] == "FORBIDDEN" for ev in rec_d2)

    sc_d1.disconnect()
    sc_d2.disconnect()


# ==============================================================================
# 5 & 6. Guest Token Authorization and Rejection
# ==============================================================================

def test_guest_token_authorization_and_invalid_token_rejection(app, client, mock_db_client):
    """
    Criterion 5: A guest token can only authorize its corresponding ride.
    Criterion 6: An invalid or missing guest token is rejected.
    """
    ride_a, guest_tok_a = setup_ride(client, user_token=None)
    ride_b, guest_tok_b = setup_ride(client, user_token=None)

    # Valid guest client connecting with guest_tok_a
    sc_guest_a = socketio.test_client(app, auth={"guest_token": guest_tok_a})
    assert sc_guest_a.is_connected() is True

    # 5a. Guest A can join Ride A -> SUCCEEDS
    sc_guest_a.emit("join_ride_room", {"ride_id": ride_a["id"]})
    rec_a = sc_guest_a.get_received()
    assert any(ev["name"] == "room_joined" and ev["args"][0]["ride_id"] == ride_a["id"] for ev in rec_a)

    # 5b. Guest A attempts to join Ride B -> FORBIDDEN
    sc_guest_a.emit("join_ride_room", {"ride_id": ride_b["id"]})
    rec_b = sc_guest_a.get_received()
    assert any(ev["name"] == "error" and ev["args"][0]["code"] == "FORBIDDEN" for ev in rec_b)

    sc_guest_a.disconnect()

    # 6. Malformed / corrupted guest token during handshake is rejected
    sc_invalid = socketio.test_client(app, auth={"guest_token": "malformed.guest.token"})
    assert sc_invalid.is_connected() is False


# ==============================================================================
# 7. Unauthenticated Client Rejected
# ==============================================================================

def test_unauthenticated_client_cannot_connect_or_join_room(app, client, seed_user):
    """
    Criterion 7: An unauthenticated client cannot connect or join a protected ride room.
    """
    token_u = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    ride, _ = setup_ride(client, user_token=token_u)

    # Anonymous connection without auth dict or bearer header fails closed
    sc_anon = socketio.test_client(app)
    assert sc_anon.is_connected() is False

    # Connection with empty auth dictionary fails closed
    sc_empty = socketio.test_client(app, auth={})
    assert sc_empty.is_connected() is False


# ==============================================================================
# 8 & 9. Event Isolation and Room Lifecycle (join_ride_room / leave_ride_room)
# ==============================================================================

def test_unauthorized_clients_do_not_receive_location_events_and_leave_room(app, client, seed_user, seed_driver, mock_db_client):
    """
    Criterion 8: Unauthorized clients cannot obtain driver location events through room access.
    Criterion 9: Verify both join_ride_room and leave_ride_room behaviour.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token_u = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    token_d1 = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    unrelated_user = create_second_user(db)
    token_unrelated = generate_token(str(unrelated_user["_id"]), unrelated_user["role"], unrelated_user["email"])

    ride, _ = setup_ride(client, user_token=token_u)
    ride_id = ride["id"]

    # Driver accepts ride
    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {token_d1}"})

    # Connect authorized passenger
    sc_passenger = socketio.test_client(app, auth={"token": token_u})
    sc_passenger.emit("join_ride_room", {"ride_id": ride_id})
    rec_join = sc_passenger.get_received()
    assert any(ev["name"] == "room_joined" for ev in rec_join)

    # Connect unauthorized eavesdropper
    sc_eavesdropper = socketio.test_client(app, auth={"token": token_unrelated})
    sc_eavesdropper.emit("join_ride_room", {"ride_id": ride_id})
    rec_eaves = sc_eavesdropper.get_received()
    assert any(ev["name"] == "error" and ev["args"][0]["code"] == "FORBIDDEN" for ev in rec_eaves)

    # Clear buffers
    sc_passenger.get_received()
    sc_eavesdropper.get_received()

    # Driver emits location via REST API
    client.post(
        f"/api/v1/rides/{ride_id}/location",
        json={"latitude": 11.1542, "longitude": 7.6538},
        headers={"Authorization": f"Bearer {token_d1}"}
    )

    # Authorized passenger MUST receive location event
    pass_events = [ev for ev in sc_passenger.get_received() if ev["name"] == "driver_location_updated"]
    assert len(pass_events) == 1
    assert pass_events[0]["args"][0]["latitude"] == 11.1542
    assert pass_events[0]["args"][0]["longitude"] == 7.6538

    # Unauthorized eavesdropper MUST NOT receive location event
    eaves_events = [ev for ev in sc_eavesdropper.get_received() if ev["name"] == "driver_location_updated"]
    assert len(eaves_events) == 0

    # Test leave_ride_room: Passenger leaves room
    sc_passenger.emit("leave_ride_room", {"ride_id": ride_id})
    rec_leave = sc_passenger.get_received()
    assert any(ev["name"] == "room_left" and ev["args"][0]["ride_id"] == ride_id for ev in rec_leave)

    # Driver emits a second location
    client.post(
        f"/api/v1/rides/{ride_id}/location",
        json={"latitude": 11.1550, "longitude": 7.6545},
        headers={"Authorization": f"Bearer {token_d1}"}
    )

    # Passenger who left the room should no longer receive subsequent location events
    pass_events_after_leave = [ev for ev in sc_passenger.get_received() if ev["name"] == "driver_location_updated"]
    assert len(pass_events_after_leave) == 0

    sc_passenger.disconnect()
    sc_eavesdropper.disconnect()

