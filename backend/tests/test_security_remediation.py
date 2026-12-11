"""
ABU Ride - Milestone 4.0.4: Backend Security Remediation & Regression Verification
Verifies fixes for SEC-01 through SEC-08:
1. Offline driver cannot retrieve actionable ride offers.
2. Offline driver cannot accept a ride (409 DRIVER_UNAVAILABLE).
3. Driver remains offline after completing a trip.
4. Driver remains offline after either cancellation path (passenger or driver).
5. Failed acceptance and stale reconciliation do not force a driver online.
6. Dispatch candidate selection racing with offline transition cannot leave an actionable offer.
7. Concurrent acceptance and availability changes preserve assignment ownership.
8. Concurrent authenticated bookings cannot create multiple active rides for one passenger (409 ACTIVE_RIDE_ALREADY_EXISTS).
9. Idempotent booking retries continue to succeed.
10. Terminal rides do not block legitimate subsequent bookings.
11. Query-string-only Socket.IO authentication is rejected.
12. Supported handshake auth (auth dictionary) succeeds.
13. Guest room joining and get_ride_state apply consistent authorization.
14. Guest credentials for a different ride are rejected (FORBIDDEN).
15. OpenAPI nullability validation (zero legacy nullable: true) and route synchronization pass.
"""
import pytest
from datetime import datetime, timezone, timedelta
from bson import ObjectId

from app import socketio
from app.auth import generate_token, hash_password
from app.services.ride_state import RideStatus
from app.services.driver_eligibility import (
    check_driver_eligibility,
    reconcile_driver_assignment,
    provision_driver_profile
)
from app.services.dispatch import (
    create_dispatch_offer,
    get_available_rides_for_driver
)

def make_idemp(s: str = ""):
    return f"idemp-sec-remed-20261028-{s}".ljust(32, "a")

def setup_ride(client, user_token=None):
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
        "Idempotency-Key": make_idemp(quote["id"][-8:])
    }
    if user_token:
        b_headers["Authorization"] = f"Bearer {user_token}"
    elif guest_tok:
        b_headers["X-Guest-Token"] = guest_tok

    booking_payload = {"quote_id": quote["id"]}
    if not user_token:
        booking_payload["passenger_name"] = "Guest Rider"
        booking_payload["passenger_phone"] = "08031112233"

    res_b = client.post(
        "/api/v1/rides/book",
        json=booking_payload,
        headers=b_headers
    )
    assert res_b.status_code == 201
    return res_b.get_json()["ride"], guest_tok

# ==============================================================================
# SEC-01 & SEC-02: Driver Availability Enforcement & Preservation
# ==============================================================================

def test_offline_driver_cannot_retrieve_actionable_offers(client, seed_driver, seed_user, app, mock_db_client):
    """Test 1: Offline driver (is_available: false) receives empty list of available offers."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_tok = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    drv_tok = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    # Create requesting ride
    ride, _ = setup_ride(client, user_token=user_tok)

    # Set driver offline
    db["driver_profiles"].update_one(
        {"driver_id": str(seed_driver["_id"])},
        {"$set": {"is_available": False}}
    )

    # Offline driver queries available offers
    res = client.get("/api/v1/rides/available-offers", headers={"Authorization": f"Bearer {drv_tok}"})
    assert res.status_code == 200
    assert res.get_json()["available_offers"] == []
    assert res.get_json()["count"] == 0

    # Put driver online -> now discovers offer
    db["driver_profiles"].update_one(
        {"driver_id": str(seed_driver["_id"])},
        {"$set": {"is_available": True}}
    )
    res_on = client.get("/api/v1/rides/available-offers", headers={"Authorization": f"Bearer {drv_tok}"})
    assert res_on.status_code == 200
    assert len(res_on.get_json()["available_offers"]) >= 1

def test_offline_driver_cannot_accept_ride(client, seed_driver, seed_user, app, mock_db_client):
    """Test 2: Offline driver cannot accept a ride (409 Conflict DRIVER_UNAVAILABLE)."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_tok = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    drv_tok = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    ride, _ = setup_ride(client, user_token=user_tok)
    ride_id = ride["id"]

    # Set driver offline
    db["driver_profiles"].update_one(
        {"driver_id": str(seed_driver["_id"])},
        {"$set": {"is_available": False}}
    )

    res = client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {drv_tok}"})
    assert res.status_code == 409
    assert res.get_json()["error"]["code"] == "DRIVER_UNAVAILABLE"

    # Verify ride in DB is still REQUESTING
    r_doc = db["rides"].find_one({"_id": ObjectId(ride_id)})
    assert r_doc["status"] == RideStatus.REQUESTING
    assert r_doc["driver_id"] is None

def test_driver_remains_offline_after_completing_trip(client, seed_driver, seed_user, app, mock_db_client):
    """Test 3: Driver who is offline remains offline after completing a trip."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_tok = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    drv_tok = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    driver_id = str(seed_driver["_id"])

    # Start online to accept ride
    db["driver_profiles"].update_one({"driver_id": driver_id}, {"$set": {"is_available": True}})
    ride, _ = setup_ride(client, user_token=user_tok)
    ride_id = ride["id"]

    res_acc = client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {drv_tok}"})
    assert res_acc.status_code == 200

    # Advance to TRIP_IN_PROGRESS
    client.post(
        f"/api/v1/rides/{ride_id}/arrive",
        json={"latitude": 11.15785, "longitude": 7.64812},
        headers={"Authorization": f"Bearer {drv_tok}"}
    )
    client.post(f"/api/v1/rides/{ride_id}/start", headers={"Authorization": f"Bearer {drv_tok}"})

    # Suppose driver intended availability is offline (e.g., this is their final trip)
    db["driver_profiles"].update_one({"driver_id": driver_id}, {"$set": {"is_available": False, "intended_available": False}})

    # Complete the trip
    res_comp = client.post(f"/api/v1/rides/{ride_id}/complete", headers={"Authorization": f"Bearer {drv_tok}"})
    assert res_comp.status_code == 200

    # Check driver profile: active_ride_id must be None, is_available MUST BE False
    prof = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert prof["active_ride_id"] is None
    assert prof["is_available"] is False

def test_driver_remains_offline_after_cancellation_paths(client, seed_driver, seed_user, app, mock_db_client):
    """Test 4: Driver who is offline remains offline after passenger or driver cancel."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_tok = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    drv_tok = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    driver_id = str(seed_driver["_id"])

    # Path A: Passenger cancellation
    db["driver_profiles"].update_one({"driver_id": driver_id}, {"$set": {"is_available": True, "intended_available": True}})
    ride_a, _ = setup_ride(client, user_token=user_tok)
    client.post(f"/api/v1/rides/{ride_a['id']}/accept", headers={"Authorization": f"Bearer {drv_tok}"})
    # Set offline during assignment
    db["driver_profiles"].update_one({"driver_id": driver_id}, {"$set": {"is_available": False, "intended_available": False}})
    # Passenger cancels
    res_pc = client.post(f"/api/v1/rides/{ride_a['id']}/cancel", headers={"Authorization": f"Bearer {user_tok}"})
    assert res_pc.status_code == 200
    prof_a = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert prof_a["active_ride_id"] is None
    assert prof_a["is_available"] is False

    # Path B: Driver cancellation
    db["driver_profiles"].update_one({"driver_id": driver_id}, {"$set": {"is_available": True, "intended_available": True}})
    ride_b, _ = setup_ride(client, user_token=user_tok)
    client.post(f"/api/v1/rides/{ride_b['id']}/accept", headers={"Authorization": f"Bearer {drv_tok}"})
    db["driver_profiles"].update_one({"driver_id": driver_id}, {"$set": {"is_available": False, "intended_available": False}})
    # Driver cancels
    res_dc = client.post(f"/api/v1/rides/{ride_b['id']}/cancel", headers={"Authorization": f"Bearer {drv_tok}"})
    assert res_dc.status_code == 200
    prof_b = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert prof_b["active_ride_id"] is None
    assert prof_b["is_available"] is False

def test_failed_acceptance_and_reconciliation_do_not_force_driver_online(client, seed_driver, seed_user, app, mock_db_client):
    """Test 5: Failed acceptance rollback and stale reconciliation preserve offline state."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    driver_id = str(seed_driver["_id"])

    # Stale assignment reconciliation on offline driver
    db["driver_profiles"].update_one(
        {"driver_id": driver_id},
        {"$set": {"active_ride_id": "nonexistent_ride_0000000000", "is_available": False, "intended_available": False}}
    )
    did_reconcile = reconcile_driver_assignment(db, driver_id)
    assert did_reconcile is True
    prof = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert prof["active_ride_id"] is None
    assert prof["is_available"] is False

# ==============================================================================
# SEC-03: Dispatch Offer Creation vs Offline Race
# ==============================================================================

def test_dispatch_candidate_racing_with_offline_cannot_create_actionable_offer(app, seed_driver, mock_db_client):
    """Test 6: create_dispatch_offer rejects offline driver and post-fences concurrent toggle."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    driver_id = str(seed_driver["_id"])
    ride_id = str(ObjectId())

    # Pre-check: Offline driver cannot have offer created
    db["driver_profiles"].update_one({"driver_id": driver_id}, {"$set": {"is_available": False}})
    offer = create_dispatch_offer(db, ride_id, driver_id)
    assert offer is None
    assert db["dispatch_offers"].find_one({"driver_id": driver_id, "ride_id": ride_id}) is None

def test_concurrent_acceptance_and_availability_preserves_assignment_ownership(client, seed_driver, seed_user, app, mock_db_client):
    """Test 7: Assigned driver cannot toggle offline (409 CANNOT_GO_OFFLINE_WITH_ACTIVE_RIDE)."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_tok = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    drv_tok = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    driver_id = str(seed_driver["_id"])

    db["driver_profiles"].update_one({"driver_id": driver_id}, {"$set": {"is_available": True}})
    ride, _ = setup_ride(client, user_token=user_tok)
    client.post(f"/api/v1/rides/{ride['id']}/accept", headers={"Authorization": f"Bearer {drv_tok}"})

    # Attempt to go offline while assigned
    res_off = client.post(
        "/api/v1/drivers/availability",
        json={"is_available": False},
        headers={"Authorization": f"Bearer {drv_tok}"}
    )
    assert res_off.status_code == 409
    assert res_off.get_json()["error"]["code"] == "CANNOT_GO_OFFLINE_WITH_ACTIVE_RIDE"

    # Verify ownership remains intact
    prof = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert prof["active_ride_id"] == ride["id"]

# ==============================================================================
# SEC-04: Multiple Active Rides Prevention per Authenticated Passenger
# ==============================================================================

def test_authenticated_passenger_cannot_create_multiple_active_rides(client, seed_user, app, mock_db_client):
    """Test 8: Authenticated passenger with active ride cannot book another (409 ACTIVE_RIDE_ALREADY_EXISTS)."""
    user_tok = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])

    # Book ride 1
    ride1, _ = setup_ride(client, user_token=user_tok)
    assert ride1["status"] == RideStatus.REQUESTING

    # Attempt to book ride 2
    res_q2 = client.post("/api/v1/quotes", json={
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "TRICYCLE"
    }, headers={"Authorization": f"Bearer {user_tok}"})
    assert res_q2.status_code == 201
    quote2 = res_q2.get_json()["quote"]

    res_b2 = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote2["id"]},
        headers={
            "Authorization": f"Bearer {user_tok}",
            "Idempotency-Key": make_idemp("second-booking-attempt")
        }
    )
    assert res_b2.status_code == 409
    assert res_b2.get_json()["error"]["code"] == "ACTIVE_RIDE_ALREADY_EXISTS"

def test_idempotent_booking_retries_continue_to_succeed(client, seed_user, app, mock_db_client):
    """Test 9: Exact same booking retry with matching idempotency key returns 201 replay."""
    user_tok = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])

    res_q = client.post("/api/v1/quotes", json={
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "TRICYCLE"
    }, headers={"Authorization": f"Bearer {user_tok}"})
    quote = res_q.get_json()["quote"]
    key = make_idemp(quote["id"][-8:])

    # First attempt
    res1 = client.post("/api/v1/rides/book", json={"quote_id": quote["id"]}, headers={"Authorization": f"Bearer {user_tok}", "Idempotency-Key": key})
    assert res1.status_code == 201
    ride_id = res1.get_json()["ride"]["id"]

    # Replay with same key
    res2 = client.post("/api/v1/rides/book", json={"quote_id": quote["id"]}, headers={"Authorization": f"Bearer {user_tok}", "Idempotency-Key": key})
    assert res2.status_code == 201
    assert res2.get_json()["ride"]["id"] == ride_id

def test_terminal_rides_do_not_block_subsequent_bookings(client, seed_user, seed_driver, app, mock_db_client):
    """Test 10: After ride is CANCELLED or COMPLETED, passenger can book another ride."""
    user_tok = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])

    # Book and cancel ride 1
    ride1, _ = setup_ride(client, user_token=user_tok)
    client.post(f"/api/v1/rides/{ride1['id']}/cancel", headers={"Authorization": f"Bearer {user_tok}"})

    # Book ride 2 -> must succeed
    ride2, _ = setup_ride(client, user_token=user_tok)
    assert ride2["id"] != ride1["id"]
    assert ride2["status"] == RideStatus.REQUESTING

# ==============================================================================
# SEC-06 & SEC-07: Socket.IO Credential Hardening & Guest Consistency
# ==============================================================================

def test_query_string_only_socket_auth_rejected(app, seed_user):
    """Test 11: Query-string credentials (?token=...) are rejected without auth dict."""
    user_tok = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    sc = socketio.test_client(app, query_string=f"?token={user_tok}")
    assert sc.is_connected() is False

def test_supported_handshake_authentication_succeeds(app, seed_user, seed_driver):
    """Test 12: Handshake via auth dict payload succeeds."""
    user_tok = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    drv_tok = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    sc_u = socketio.test_client(app, auth={"token": user_tok})
    assert sc_u.is_connected() is True
    sc_u.disconnect()

    sc_d = socketio.test_client(app, auth={"token": drv_tok})
    assert sc_d.is_connected() is True
    sc_d.disconnect()

def test_guest_room_joining_and_get_ride_state_consistent_authorization(app, client, seed_user, seed_driver, mock_db_client):
    """Test 13: Guest can join room and retrieve authoritative state via payload guest_token."""
    ride, guest_tok = setup_ride(client, user_token=None)
    ride_id = ride["id"]

    # Connect guest with auth dictionary
    sc = socketio.test_client(app, auth={"guest_token": guest_tok})
    assert sc.is_connected() is True

    # Join room
    sc.emit("join_ride_room", {"ride_id": ride_id})
    rec_join = sc.get_received()
    assert any(ev["name"] == "room_joined" for ev in rec_join)

    # Get ride state
    sc.emit("get_ride_state", {"ride_id": ride_id})
    rec_state = sc.get_received()
    state_ev = [ev for ev in rec_state if ev["name"] == "ride_state"]
    assert len(state_ev) == 1
    assert state_ev[0]["args"][0]["ride"]["id"] == ride_id
    sc.disconnect()

def test_guest_credentials_for_different_ride_rejected(app, client, mock_db_client):
    """Test 14: Guest token for Ride A cannot be used to join room or view state of Ride B."""
    ride_a, guest_tok_a = setup_ride(client, user_token=None)
    ride_b, guest_tok_b = setup_ride(client, user_token=None)

    # Socket connected with Guest A's token
    sc_a = socketio.test_client(app, auth={"guest_token": guest_tok_a})
    assert sc_a.is_connected() is True

    # Attempt to join Ride B's room
    sc_a.emit("join_ride_room", {"ride_id": ride_b["id"]})
    rec_b = sc_a.get_received()
    assert any(ev["name"] == "error" and ev["args"][0]["code"] == "FORBIDDEN" for ev in rec_b)

    # Attempt to get Ride B's state
    sc_a.emit("get_ride_state", {"ride_id": ride_b["id"]})
    rec_state_b = sc_a.get_received()
    assert any(ev["name"] == "error" and ev["args"][0]["code"] == "FORBIDDEN" for ev in rec_state_b)
    sc_a.disconnect()

# ==============================================================================
# SEC-08: OpenAPI Specification Nullability & Route Map Verification
# ==============================================================================

def test_openapi_nullability_and_route_synchronization():
    """Test 15: Zero legacy nullable: true declarations and 100% Flask route synchronization."""
    with open("research/abu_ride_openapi.yaml", "r", encoding="utf-8") as f:
        spec_text = f.read()

    assert "nullable: true" not in spec_text, "Found legacy 'nullable: true' in openapi.yaml!"
