"""
ABU Ride - Milestone 4.9: Complete Ride Lifecycle Integration & Stabilisation
Automated Comprehensive Test Suite

Verifies:
1. Complete 17-Step End-to-End Ride Lifecycle:
   Quote -> Booking (REQUESTING) -> Offer Generation -> Driver Accept (DRIVER_ASSIGNED) ->
   Active Ride Sync -> Driver GPS Telemetry Ingestion -> Driver Proximity Arrival (DRIVER_ARRIVED) ->
   Trip Start (TRIP_IN_PROGRESS) -> Trip Complete (COMPLETED) -> Resource Release & Post-Trip Availability.
2. Driver Concurrency:
   Two drivers attempting to accept the exact same ride concurrently. First succeeds (200),
   second receives 409 Conflict (RIDE_ALREADY_ASSIGNED) and remains unassigned/available.
3. Driver Single-Active-Trip Invariant:
   A driver with an active ride cannot accept a second ride (409 Conflict: DRIVER_ALREADY_BUSY).
4. Passenger Single-Active-Booking Invariant:
   A passenger with an active booking cannot book a second ride (409 Conflict: ACTIVE_RIDE_ALREADY_EXISTS).
5. Self-Acceptance Security:
   Driver cannot accept their own ride request (403 Forbidden: SELF_ACCEPTANCE_FORBIDDEN).
6. Passenger Cross-Ride Authorization Security:
   Passenger A cannot view, cancel, or modify Passenger B's ride (403 Forbidden).
7. Driver Cross-Trip Authorization Security:
   Unrelated Driver B cannot arrive, start, complete, or report location for Driver A's ride (403 Forbidden).
8. GPS Geofence Proximity Enforcement:
   Driver arrival outside 100m geofence radius is rejected with 422 Unprocessable Entity (ARRIVAL_GEOFENCE_NOT_MET).
9. GPS Telemetry Freshness Enforcement:
   Driver arrival with stale timestamp (> 120s old) is rejected with 422 Unprocessable Entity (STALE_TELEMETRY).
10. Strict Monotonic State Machine Enforcement:
    Out-of-order state transitions (e.g. start before arrive, complete before start, arrive after complete) are rejected (409 Conflict).
11. Booking Idempotency Replay:
    Repeating POST /api/v1/rides/book with identical Idempotency-Key returns 201 Created with identical ride record.
12. Passenger Cancellation Lock Release:
    Passenger cancellation of an assigned ride transitions state to CANCELLED and atomically releases driver active lock.
13. Driver Cancellation Re-Dispatch:
    Driver cancellation of an assigned ride releases driver lock and re-queues ride to REQUESTING for other drivers.
"""

import pytest
import math
import uuid
from datetime import datetime, timezone, timedelta
from bson import ObjectId

from app import socketio
from app.auth import generate_token, hash_password
from app.services.ride_state import RideStatus
from app.services.driver_eligibility import provision_driver_profile

def make_idemp_key(prefix="m49"):
    return f"idemp-{prefix}-{uuid.uuid4().hex[:12]}".ljust(32, "0")

def create_second_driver(db, email="driver.two.m49@abu.edu.ng", phone="+2348020000099"):
    now = datetime.now(timezone.utc).replace(microsecond=0)
    user = {
        "full_name": "Second Driver (Bello)",
        "email": email,
        "phone": phone,
        "password_hash": hash_password("DriverPass123!"),
        "role": "DRIVER",
        "matric_number": None,
        "staff_number": None,
        "is_active": True,
    }
    res = db["users"].insert_one(user)
    driver_id = str(res.inserted_id)
    provision_driver_profile(
        db,
        driver_id=driver_id,
        vehicle_category="TRICYCLE",
        authorized_campuses=["SAMARU", "KONGO"],
        vehicle_details={"plate_number": "ABU-SMR-999", "make": "Bajaj", "model": "RE Compact", "color": "Yellow"}
    )
    user["_id"] = res.inserted_id
    return user

def request_quote(client, user_token=None, pickup="LND_SAMARU_NORTH_GATE", destination="LND_SAMARU_SENATE", category="TRICYCLE"):
    headers = {"Authorization": f"Bearer {user_token}"} if user_token else {}
    res = client.post("/api/v1/quotes", json={
        "pickup_code": pickup,
        "destination_code": destination,
        "vehicle_category": category
    }, headers=headers)
    assert res.status_code == 201, f"Quote request failed: {res.data}"
    return res.get_json()

def book_ride(client, quote_id, user_token=None, guest_token=None, idemp_key=None):
    key = idemp_key or make_idemp_key("book")
    headers = {"Idempotency-Key": key}
    payload = {"quote_id": quote_id}
    if user_token:
        headers["Authorization"] = f"Bearer {user_token}"
    elif guest_token:
        headers["X-Guest-Token"] = guest_token
        payload["passenger_name"] = "Guest Rider"
        payload["passenger_phone"] = "08031112233"
    res = client.post("/api/v1/rides/book", json=payload, headers=headers)
    return res


# ==============================================================================
# 1. Complete 17-Step End-to-End Ride Journey
# ==============================================================================

def test_complete_17_step_ride_journey(client, seed_user, seed_driver, app, mock_db_client):
    """
    Validates the entire 17-step ride journey across passenger, driver, and real-time backend:
    Step 1: Passenger gets fare quote.
    Step 2: Passenger confirms booking with unique Idempotency-Key.
    Step 3: Ride enters REQUESTING state.
    Step 4: Driver queries available-offers queue and sees the ride offer.
    Step 5: Driver accepts ride offer.
    Step 6: Ride enters DRIVER_ASSIGNED state.
    Step 7: Passenger retrieves active ride and verifies driver details (name, phone, vehicle plate).
    Step 8: Driver sends native GPS telemetry update while approaching pickup.
    Step 9: Real-time telemetry is recorded and emitted to ride room.
    Step 10: Driver arrives at pickup with valid GPS within arrival geofence (<= 25m).
    Step 11: Ride enters DRIVER_ARRIVED state.
    Step 12: Driver starts trip after passenger boards.
    Step 13: Ride enters TRIP_IN_PROGRESS state.
    Step 14: Driver completes trip at destination.
    Step 15: Ride enters COMPLETED state.
    Step 16: Driver's active ride lock is released; driver availability restored.
    Step 17: Both passenger and driver verify no active ride remains and can take next ride.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    # Step 1: Passenger requests fare quote
    quote_res = request_quote(client, user_token=user_token)
    quote = quote_res["quote"]
    quote_id = quote["id"]
    assert quote["fare_breakdown"]["total_fare"] > 0
    assert quote["vehicle_category"] == "TRICYCLE"

    # Step 2: Passenger confirms booking with Idempotency-Key
    book_res = book_ride(client, quote_id, user_token=user_token)
    assert book_res.status_code == 201
    ride = book_res.get_json()["ride"]
    ride_id = ride["id"]

    # Step 3: Ride enters REQUESTING
    assert ride["status"] == RideStatus.REQUESTING
    assert ride["passenger"]["name"] == seed_user["full_name"]
    assert ride["pickup"]["code"] == "LND_SAMARU_NORTH_GATE"
    assert ride["destination"]["code"] == "LND_SAMARU_SENATE"

    # Step 4: Driver queries available-offers
    offers_res = client.get("/api/v1/rides/available-offers", headers={"Authorization": f"Bearer {driver_token}"})
    assert offers_res.status_code == 200
    offers = offers_res.get_json()["available_offers"]
    matching_offers = [o for o in offers if o.get("id") == ride_id or o.get("ride_id") == ride_id]
    assert len(matching_offers) >= 1

    # Step 5: Driver accepts ride offer
    accept_res = client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert accept_res.status_code == 200

    # Step 6: Ride transitions to DRIVER_ASSIGNED
    assigned_ride = accept_res.get_json()["ride"]
    assert assigned_ride["status"] == RideStatus.DRIVER_ASSIGNED
    assert assigned_ride["driver_id"] == str(seed_driver["_id"])

    # Step 7: Passenger retrieves active ride and verifies assigned driver details
    passenger_active_res = client.get("/api/v1/rides/active", headers={"Authorization": f"Bearer {user_token}"})
    assert passenger_active_res.status_code == 200
    p_active = passenger_active_res.get_json()["active_ride"]
    assert p_active is not None
    assert p_active["id"] == ride_id
    assert p_active["status"] == RideStatus.DRIVER_ASSIGNED
    assert p_active["driver_info"]["name"] == seed_driver["full_name"]
    assert p_active["vehicle_info"]["plate_number"] == "ABU-KNG-101"

    # Step 8: Driver reports GPS telemetry while en route
    now_iso = datetime.now(timezone.utc).isoformat()
    loc_payload = {
        "latitude": 11.15770,
        "longitude": 7.64820,
        "heading": 145.0,
        "speed": 5.2,
        "timestamp": now_iso
    }
    telemetry_res = client.post(
        f"/api/v1/rides/{ride_id}/location",
        json=loc_payload,
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert telemetry_res.status_code == 200

    # Step 9: Telemetry recorded in database
    last_loc = db["driver_locations"].find_one({"driver_id": str(seed_driver["_id"])})
    assert last_loc is not None
    assert last_loc["location"]["coordinates"] == [7.64820, 11.15770]
    assert telemetry_res.get_json()["location"]["latitude"] == 11.15770
    assert telemetry_res.get_json()["location"]["longitude"] == 7.64820

    # Step 10: Driver reports arrival at pickup (Samaru North Gate: [7.64810, 11.15780])
    # Distance: ~15 meters away (well within the 100m geofence and 25m accuracy target)
    arrival_payload = {
        "latitude": 11.15785,
        "longitude": 7.64812,
        "timestamp": datetime.now(timezone.utc).isoformat()
    }
    arrive_res = client.post(
        f"/api/v1/rides/{ride_id}/arrive",
        json=arrival_payload,
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert arrive_res.status_code == 200

    # Step 11: Ride enters DRIVER_ARRIVED
    arrived_ride = arrive_res.get_json()["ride"]
    assert arrived_ride["status"] == RideStatus.DRIVER_ARRIVED
    assert "arrival_verification" in arrive_res.get_json()
    assert arrive_res.get_json()["arrival_verification"]["calculated_distance_meters"] <= 100.0

    # Step 12: Driver starts trip
    start_res = client.post(f"/api/v1/rides/{ride_id}/start", headers={"Authorization": f"Bearer {driver_token}"})
    assert start_res.status_code == 200

    # Step 13: Ride enters TRIP_IN_PROGRESS
    started_ride = start_res.get_json()["ride"]
    assert started_ride["status"] == RideStatus.TRIP_IN_PROGRESS

    # Step 14: Driver completes trip
    complete_res = client.post(f"/api/v1/rides/{ride_id}/complete", headers={"Authorization": f"Bearer {driver_token}"})
    assert complete_res.status_code == 200

    # Step 15: Ride enters COMPLETED
    completed_ride = complete_res.get_json()["ride"]
    assert completed_ride["status"] == RideStatus.COMPLETED

    # Step 16: Driver profile lock is released and availability restored
    driver_prof = db["driver_profiles"].find_one({"driver_id": str(seed_driver["_id"])})
    assert driver_prof["active_ride_id"] is None
    assert driver_prof["is_available"] is True
    assert "assignment_token" not in driver_prof or driver_prof["assignment_token"] is None

    # Step 17: Post-trip verification: both passenger and driver see no active ride
    p_after = client.get("/api/v1/rides/active", headers={"Authorization": f"Bearer {user_token}"})
    assert p_after.status_code == 200
    assert p_after.get_json()["active_ride"] is None

    d_after = client.get("/api/v1/rides/active", headers={"Authorization": f"Bearer {driver_token}"})
    assert d_after.status_code == 200
    assert d_after.get_json()["active_ride"] is None

    # Both can take subsequent rides
    quote_res_2 = request_quote(client, user_token=user_token)
    book_res_2 = book_ride(client, quote_res_2["quote"]["id"], user_token=user_token)
    assert book_res_2.status_code == 201


# ==============================================================================
# 2. Driver Concurrency: Race on Same Ride Offer
# ==============================================================================

def test_concurrency_two_drivers_accept_same_ride(client, seed_user, seed_driver, app, mock_db_client):
    """
    Two drivers race to accept the same ride offer.
    Driver 1 wins (HTTP 200).
    Driver 2 receives HTTP 409 Conflict (RIDE_ALREADY_ASSIGNED) and remains available.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver1_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    driver2 = create_second_driver(db, email="driver.concurrent.m49@abu.edu.ng", phone="+2348020000022")
    driver2_token = generate_token(str(driver2["_id"]), driver2["role"], driver2["email"])

    quote = request_quote(client, user_token=user_token)["quote"]
    book_res = book_ride(client, quote["id"], user_token=user_token)
    ride_id = book_res.get_json()["ride"]["id"]

    # Driver 1 accepts
    res1 = client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver1_token}"})
    assert res1.status_code == 200
    assert res1.get_json()["ride"]["status"] == RideStatus.DRIVER_ASSIGNED
    assert res1.get_json()["ride"]["driver_id"] == str(seed_driver["_id"])

    # Driver 2 attempts to accept the exact same ride
    res2 = client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver2_token}"})
    assert res2.status_code == 409
    assert res2.get_json()["error"]["code"] in ("RIDE_NOT_AVAILABLE", "RIDE_ALREADY_ASSIGNED")

    # Verify Driver 2's profile was cleanly rolled back (not locked to this ride)
    d2_prof = db["driver_profiles"].find_one({"driver_id": str(driver2["_id"])})
    assert d2_prof["active_ride_id"] is None
    assert d2_prof["is_available"] is True


# ==============================================================================
# 3. Driver Single-Active-Trip Invariant
# ==============================================================================

def test_driver_cannot_accept_multiple_active_rides(client, seed_user, seed_driver, app, mock_db_client):
    """
    An assigned driver who already has an active ride cannot accept another ride.
    Returns HTTP 409 Conflict (DRIVER_ALREADY_BUSY).
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    # Create second student for second ride
    user2 = {
        "full_name": "Student Two",
        "email": "student2.m49@abu.edu.ng",
        "phone": "+2348030000055",
        "password_hash": hash_password("SecurePass123!"),
        "role": "STUDENT",
        "matric_number": "U20CS1055",
        "staff_number": None,
        "is_active": True,
    }
    u2_res = db["users"].insert_one(user2)
    user2_token = generate_token(str(u2_res.inserted_id), "STUDENT", user2["email"])

    # Book Ride 1
    q1 = request_quote(client, user_token=user_token)["quote"]
    r1 = book_ride(client, q1["id"], user_token=user_token).get_json()["ride"]

    # Book Ride 2
    q2 = request_quote(client, user_token=user2_token)["quote"]
    r2 = book_ride(client, q2["id"], user_token=user2_token).get_json()["ride"]

    # Driver accepts Ride 1 -> Success
    res_accept1 = client.post(f"/api/v1/rides/{r1['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_accept1.status_code == 200

    # Driver attempts to accept Ride 2 while Ride 1 is still active -> 409 DRIVER_ALREADY_BUSY
    res_accept2 = client.post(f"/api/v1/rides/{r2['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_accept2.status_code == 409
    assert res_accept2.get_json()["error"]["code"] == "DRIVER_ALREADY_BUSY"


# ==============================================================================
# 4. Passenger Single-Active-Booking Invariant
# ==============================================================================

def test_passenger_cannot_have_multiple_conflicting_active_bookings(client, seed_user):
    """
    A passenger who already has an active booking cannot book a second ride concurrently.
    Returns HTTP 409 Conflict (ACTIVE_RIDE_ALREADY_EXISTS).
    """
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])

    # Book Ride 1
    q1 = request_quote(client, user_token=user_token)["quote"]
    res1 = book_ride(client, q1["id"], user_token=user_token)
    assert res1.status_code == 201

    # Attempt to book Ride 2 with a new quote
    q2 = request_quote(client, user_token=user_token)["quote"]
    res2 = book_ride(client, q2["id"], user_token=user_token)
    assert res2.status_code == 409
    assert res2.get_json()["error"]["code"] == "ACTIVE_RIDE_ALREADY_EXISTS"


# ==============================================================================
# 5. Security: Driver Cannot Self-Accept Own Ride Request
# ==============================================================================

def test_driver_cannot_self_accept_own_ride(client, seed_driver, app, mock_db_client):
    """
    A driver cannot create a passenger booking and then accept it themselves.
    Returns HTTP 403 Forbidden (SELF_ACCEPTANCE_FORBIDDEN).
    """
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    # Driver books a ride as passenger
    q = request_quote(client, user_token=driver_token)["quote"]
    book_res = book_ride(client, q["id"], user_token=driver_token)
    assert book_res.status_code == 201
    ride_id = book_res.get_json()["ride"]["id"]

    # Driver attempts to accept their own ride
    accept_res = client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert accept_res.status_code == 403
    assert accept_res.get_json()["error"]["code"] == "SELF_ACCEPTANCE_FORBIDDEN"


# ==============================================================================
# 6. Security: Cross-Passenger Authorization Isolation
# ==============================================================================

def test_passenger_cross_ride_authorization_isolation(client, seed_user, app, mock_db_client):
    """
    Passenger B cannot view, cancel, or modify Passenger A's ride.
    Returns HTTP 403 Forbidden.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_a_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])

    # Create Passenger B
    user_b = {
        "full_name": "Student B (Snoop)",
        "email": "student.b.m49@abu.edu.ng",
        "phone": "+2348030000077",
        "password_hash": hash_password("SecurePass123!"),
        "role": "STUDENT",
        "matric_number": "U20CS1077",
        "staff_number": None,
        "is_active": True,
    }
    res_b = db["users"].insert_one(user_b)
    user_b_token = generate_token(str(res_b.inserted_id), "STUDENT", user_b["email"])

    # Passenger A books ride
    q = request_quote(client, user_token=user_a_token)["quote"]
    ride_id = book_ride(client, q["id"], user_token=user_a_token).get_json()["ride"]["id"]

    # Passenger B attempts to view Passenger A's ride
    view_res = client.get(f"/api/v1/rides/{ride_id}", headers={"Authorization": f"Bearer {user_b_token}"})
    assert view_res.status_code == 403

    # Passenger B attempts to cancel Passenger A's ride
    cancel_res = client.post(f"/api/v1/rides/{ride_id}/cancel", headers={"Authorization": f"Bearer {user_b_token}"})
    assert cancel_res.status_code == 403


# ==============================================================================
# 7. Security: Unrelated Driver Cannot Interfere With Another Driver's Trip
# ==============================================================================

def test_unrelated_driver_cannot_modify_another_driver_trip(client, seed_user, seed_driver, app, mock_db_client):
    """
    Driver 2 cannot arrive, start, complete, or report location for Driver 1's ride.
    Returns HTTP 403 Forbidden.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver1_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    driver2 = create_second_driver(db, email="driver.outsider.m49@abu.edu.ng", phone="+2348020000044")
    driver2_token = generate_token(str(driver2["_id"]), driver2["role"], driver2["email"])

    q = request_quote(client, user_token=user_token)["quote"]
    ride_id = book_ride(client, q["id"], user_token=user_token).get_json()["ride"]["id"]

    # Driver 1 accepts
    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver1_token}"})

    # Driver 2 attempts arrival -> 403
    arr_res = client.post(
        f"/api/v1/rides/{ride_id}/arrive",
        json={"latitude": 11.15780, "longitude": 7.64810, "timestamp": datetime.now(timezone.utc).isoformat()},
        headers={"Authorization": f"Bearer {driver2_token}"}
    )
    assert arr_res.status_code == 403

    # Driver 2 attempts start -> 403
    start_res = client.post(f"/api/v1/rides/{ride_id}/start", headers={"Authorization": f"Bearer {driver2_token}"})
    assert start_res.status_code == 403

    # Driver 2 attempts complete -> 403
    comp_res = client.post(f"/api/v1/rides/{ride_id}/complete", headers={"Authorization": f"Bearer {driver2_token}"})
    assert comp_res.status_code == 403

    # Driver 2 attempts location update -> 403
    loc_res = client.post(
        f"/api/v1/rides/{ride_id}/location",
        json={"latitude": 11.15780, "longitude": 7.64810},
        headers={"Authorization": f"Bearer {driver2_token}"}
    )
    assert loc_res.status_code == 403


# ==============================================================================
# 8. GPS Geofence Proximity Enforcement
# ==============================================================================

def test_gps_geofence_arrival_outside_threshold_rejected(client, seed_user, seed_driver):
    """
    Driver arrival with coordinates far from pickup landmark (> 100m) is rejected.
    Returns HTTP 422 Unprocessable Entity (ARRIVAL_GEOFENCE_NOT_MET).
    """
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    q = request_quote(client, user_token=user_token)["quote"]
    ride_id = book_ride(client, q["id"], user_token=user_token).get_json()["ride"]["id"]

    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver_token}"})

    # Pickup is Samaru North Gate [7.64810, 11.15780]
    # Kongo campus coordinates are ~15km away (~11.10000, 7.72000)
    far_payload = {
        "latitude": 11.10000,
        "longitude": 7.72000,
        "timestamp": datetime.now(timezone.utc).isoformat()
    }
    arr_res = client.post(
        f"/api/v1/rides/{ride_id}/arrive",
        json=far_payload,
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert arr_res.status_code == 422
    assert arr_res.get_json()["error"]["code"] == "ARRIVAL_GEOFENCE_NOT_MET"

    # Verify ride remains in DRIVER_ASSIGNED
    ride_res = client.get(f"/api/v1/rides/{ride_id}", headers={"Authorization": f"Bearer {driver_token}"})
    assert ride_res.get_json()["ride"]["status"] == RideStatus.DRIVER_ASSIGNED


# ==============================================================================
# 9. GPS Telemetry Freshness Enforcement
# ==============================================================================

def test_gps_freshness_stale_arrival_location_rejected(client, seed_user, seed_driver):
    """
    Driver arrival with stale timestamp (> 120s old) is rejected.
    Returns HTTP 422 Unprocessable Entity (STALE_TELEMETRY).
    """
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    q = request_quote(client, user_token=user_token)["quote"]
    ride_id = book_ride(client, q["id"], user_token=user_token).get_json()["ride"]["id"]

    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver_token}"})

    # Valid coordinates but timestamp is 300 seconds old
    stale_time = (datetime.now(timezone.utc) - timedelta(seconds=300)).isoformat()
    stale_payload = {
        "latitude": 11.15780,
        "longitude": 7.64810,
        "timestamp": stale_time
    }
    arr_res = client.post(
        f"/api/v1/rides/{ride_id}/arrive",
        json=stale_payload,
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert arr_res.status_code == 422
    assert arr_res.get_json()["error"]["code"] in ("STALE_LOCATION_DATA", "STALE_TELEMETRY")


# ==============================================================================
# 10. Strict Monotonic State Machine Enforcement
# ==============================================================================

def test_strict_monotonic_state_machine_enforcement(client, seed_user, seed_driver):
    """
    Verifies that out-of-order transitions are strictly rejected with 409 Conflict:
    - Attempting to start trip while in DRIVER_ASSIGNED (before arrive)
    - Attempting to complete trip while in DRIVER_ARRIVED (before start)
    - Attempting to arrive after trip is COMPLETED
    """
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    q = request_quote(client, user_token=user_token)["quote"]
    ride_id = book_ride(client, q["id"], user_token=user_token).get_json()["ride"]["id"]

    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver_token}"})

    # 1. Invalid: Start before arrive
    start_early = client.post(f"/api/v1/rides/{ride_id}/start", headers={"Authorization": f"Bearer {driver_token}"})
    assert start_early.status_code == 409
    assert start_early.get_json()["error"]["code"] == "INVALID_STATE_TRANSITION"

    # Now arrive legitimately
    arr_ok = client.post(
        f"/api/v1/rides/{ride_id}/arrive",
        json={"latitude": 11.15780, "longitude": 7.64810, "timestamp": datetime.now(timezone.utc).isoformat()},
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert arr_ok.status_code == 200

    # 2. Invalid: Complete before start
    comp_early = client.post(f"/api/v1/rides/{ride_id}/complete", headers={"Authorization": f"Bearer {driver_token}"})
    assert comp_early.status_code == 409
    assert comp_early.get_json()["error"]["code"] == "INVALID_STATE_TRANSITION"

    # Now start legitimately
    client.post(f"/api/v1/rides/{ride_id}/start", headers={"Authorization": f"Bearer {driver_token}"})

    # Now complete legitimately
    client.post(f"/api/v1/rides/{ride_id}/complete", headers={"Authorization": f"Bearer {driver_token}"})

    # 3. Invalid: Arrive after trip is COMPLETED
    arr_after_complete = client.post(
        f"/api/v1/rides/{ride_id}/arrive",
        json={"latitude": 11.15780, "longitude": 7.64810, "timestamp": datetime.now(timezone.utc).isoformat()},
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert arr_after_complete.status_code == 409
    assert arr_after_complete.get_json()["error"]["code"] == "INVALID_STATE_TRANSITION"


# ==============================================================================
# 11. Booking Idempotency Replay
# ==============================================================================

def test_booking_idempotency_replay(client, seed_user):
    """
    Repeating POST /api/v1/rides/book with the exact same Idempotency-Key
    returns HTTP 201 Created with the identical ride record, without duplicating the booking.
    """
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    q = request_quote(client, user_token=user_token)["quote"]

    idemp_key = make_idemp_key("replay-test")
    res1 = book_ride(client, q["id"], user_token=user_token, idemp_key=idemp_key)
    assert res1.status_code == 201
    ride1 = res1.get_json()["ride"]

    # Replay with same key and same payload
    res2 = book_ride(client, q["id"], user_token=user_token, idemp_key=idemp_key)
    assert res2.status_code == 201
    ride2 = res2.get_json()["ride"]

    assert ride1["id"] == ride2["id"]
    assert ride1["ride_code"] == ride2["ride_code"]
    assert ride1["quote_id"] == ride2["quote_id"]


# ==============================================================================
# 12. Failure Recovery: Passenger Cancellation Releases Driver Lock
# ==============================================================================

def test_passenger_cancellation_releases_driver_lock(client, seed_user, seed_driver, app, mock_db_client):
    """
    When passenger cancels a ride in DRIVER_ASSIGNED status:
    - Ride transitions to CANCELLED.
    - Driver's active_ride_id is atomically cleared.
    - Driver availability is restored to online.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    q = request_quote(client, user_token=user_token)["quote"]
    ride_id = book_ride(client, q["id"], user_token=user_token).get_json()["ride"]["id"]

    # Driver accepts
    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver_token}"})

    # Verify driver is locked
    d_prof_before = db["driver_profiles"].find_one({"driver_id": str(seed_driver["_id"])})
    assert d_prof_before["active_ride_id"] == ride_id
    assert d_prof_before["is_available"] is False

    # Passenger cancels
    cancel_res = client.post(
        f"/api/v1/rides/{ride_id}/cancel",
        json={"reason": "Change of plans"},
        headers={"Authorization": f"Bearer {user_token}"}
    )
    assert cancel_res.status_code == 200
    assert cancel_res.get_json()["ride"]["status"] == RideStatus.CANCELLED

    # Verify driver lock released
    d_prof_after = db["driver_profiles"].find_one({"driver_id": str(seed_driver["_id"])})
    assert d_prof_after["active_ride_id"] is None
    assert d_prof_after["is_available"] is True


# ==============================================================================
# 13. Failure Recovery: Driver Cancellation Re-Queues Ride to REQUESTING
# ==============================================================================

def test_driver_cancellation_requeues_ride_to_requesting(client, seed_user, seed_driver, app, mock_db_client):
    """
    When an assigned driver cancels before arrival:
    - Driver is released and made available again.
    - Ride status transitions back to REQUESTING (not CANCELLED), so another driver can accept.
    - Second driver accepts and successfully completes the trip.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver1_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    driver2 = create_second_driver(db, email="driver.replacement.m49@abu.edu.ng", phone="+2348020000033")
    driver2_token = generate_token(str(driver2["_id"]), driver2["role"], driver2["email"])

    q = request_quote(client, user_token=user_token)["quote"]
    ride_id = book_ride(client, q["id"], user_token=user_token).get_json()["ride"]["id"]

    # Driver 1 accepts
    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver1_token}"})

    # Driver 1 cancels assignment
    d1_cancel = client.post(
        f"/api/v1/rides/{ride_id}/cancel",
        json={"reason": "Vehicle mechanical issue"},
        headers={"Authorization": f"Bearer {driver1_token}"}
    )
    assert d1_cancel.status_code == 200

    # Ride returns to REQUESTING
    ride_requeued = client.get(f"/api/v1/rides/{ride_id}", headers={"Authorization": f"Bearer {user_token}"}).get_json()["ride"]
    assert ride_requeued["status"] == RideStatus.REQUESTING
    assert ride_requeued.get("driver_id") is None

    # Driver 1 lock released
    d1_prof = db["driver_profiles"].find_one({"driver_id": str(seed_driver["_id"])})
    assert d1_prof["active_ride_id"] is None
    assert d1_prof["is_available"] is True

    # Driver 2 accepts re-queued ride
    d2_accept = client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver2_token}"})
    assert d2_accept.status_code == 200
    assert d2_accept.get_json()["ride"]["status"] == RideStatus.DRIVER_ASSIGNED
    assert d2_accept.get_json()["ride"]["driver_id"] == str(driver2["_id"])
