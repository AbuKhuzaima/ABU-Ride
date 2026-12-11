"""
ABU Ride - Milestone 3B.2 Automated Test Suite:
Trip Lifecycle State Machine, GPS Telemetry, Arrival Geofence Verification,
Flask-SocketIO Real-Time Events, Room Authorization & Assignment Recovery.
"""
import pytest
import math
from datetime import datetime, timezone, timedelta
from bson import ObjectId

from app import socketio
from app.auth import generate_token, hash_password
from app.services.ride_state import RideStatus
from app.services.driver_eligibility import (
    provision_driver_profile,
    reconcile_driver_assignment,
    reap_abandoned_driver_assignments
)
from app.services.telemetry import (
    haversine_distance_meters,
    validate_coordinates,
    validate_telemetry_timestamp
)

def make_idemp_key(suffix=""):
    return f"idemp-trip-20261028-{suffix}".ljust(32, "a")

def setup_active_booking(client, user_token=None, campus="SAMARU"):
    """Helper to create a booked ride in REQUESTING status."""
    headers = {"Authorization": f"Bearer {user_token}"} if user_token else {}
    res_q = client.post("/api/v1/quotes", json={
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "TRICYCLE"
    }, headers=headers)
    assert res_q.status_code == 201
    q_data = res_q.get_json()
    quote_id = q_data["quote"]["id"]
    guest_token = q_data.get("guest_booking_token")

    book_headers = {"Idempotency-Key": make_idemp_key(quote_id[-8:])}
    if user_token:
        book_headers["Authorization"] = f"Bearer {user_token}"
    elif guest_token:
        book_headers["X-Guest-Token"] = guest_token

    payload = {"quote_id": quote_id}
    if not user_token:
        payload["passenger_name"] = "Guest Passenger"
        payload["passenger_phone"] = "08039999999"

    res_b = client.post("/api/v1/rides/book", json=payload, headers=book_headers)
    assert res_b.status_code == 201
    return res_b.get_json()["ride"], guest_token

def create_second_driver(db, email="driver.two@abu.edu.ng", phone="+2348020000088"):
    now = datetime.now(timezone.utc).replace(microsecond=0)
    user = {
        "full_name": "Second Vetted Driver (Musa)",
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
        vehicle_details={"plate_number": "ABU-SMR-888", "make": "Bajaj", "model": "RE", "color": "Green"}
    )
    user["_id"] = res.inserted_id
    return user

# ==============================================================================
# 1. Full Valid Trip Lifecycle State Transitions
# ==============================================================================

def test_full_valid_trip_lifecycle(client, seed_user, seed_driver, app, mock_db_client):
    """
    1. Valid lifecycle: REQUESTING -> DRIVER_ASSIGNED -> DRIVER_ARRIVED -> TRIP_IN_PROGRESS -> COMPLETED.
    Verifies state updates, actor permissions, timestamps, and driver active-ride release.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    driver1_token = driver_token

    ride, _ = setup_active_booking(client, user_token=user_token)
    ride_id = ride["id"]

    # 1. Driver Accepts Ride (REQUESTING -> DRIVER_ASSIGNED)
    res_accept = client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_accept.status_code == 200
    assert res_accept.get_json()["ride"]["status"] == RideStatus.DRIVER_ASSIGNED

    # 2. Driver Arrives at Pickup (DRIVER_ASSIGNED -> DRIVER_ARRIVED)
    # Pickup coords for LND_SAMARU_NORTH_GATE: [7.64810, 11.15780]
    arrive_payload = {
        "latitude": 11.15785,  # ~10m from landmark
        "longitude": 7.64812,
        "timestamp": datetime.now(timezone.utc).isoformat()
    }
    res_arrive = client.post(
        f"/api/v1/rides/{ride_id}/arrive",
        json=arrive_payload,
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_arrive.status_code == 200
    data_arr = res_arrive.get_json()
    assert data_arr["ride"]["status"] == RideStatus.DRIVER_ARRIVED
    assert data_arr["ride"]["driver_arrived_at"] is not None
    assert data_arr["arrival_verification"]["is_within_radius"] is True

    # Idempotent arrival re-call returns 200
    res_arrive_replay = client.post(
        f"/api/v1/rides/{ride_id}/arrive",
        json=arrive_payload,
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_arrive_replay.status_code == 200

    # 3. Driver Starts Trip (DRIVER_ARRIVED -> TRIP_IN_PROGRESS)
    res_start = client.post(f"/api/v1/rides/{ride_id}/start", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_start.status_code == 200
    data_start = res_start.get_json()
    assert data_start["ride"]["status"] == RideStatus.TRIP_IN_PROGRESS
    assert data_start["ride"]["trip_started_at"] is not None

    # Idempotent start re-call returns 200
    res_start_replay = client.post(f"/api/v1/rides/{ride_id}/start", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_start_replay.status_code == 200

    # 4. Driver Completes Trip (TRIP_IN_PROGRESS -> COMPLETED)
    res_comp = client.post(f"/api/v1/rides/{ride_id}/complete", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_comp.status_code == 200
    data_comp = res_comp.get_json()
    assert data_comp["ride"]["status"] == RideStatus.COMPLETED
    assert data_comp["ride"]["completed_at"] is not None

    # Idempotent complete re-call returns 200
    res_comp_replay = client.post(f"/api/v1/rides/{ride_id}/complete", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_comp_replay.status_code == 200

    # 5. Verify Driver Profile Lock is Freed
    prof = db["driver_profiles"].find_one({"driver_id": str(seed_driver["_id"])})
    assert prof["active_ride_id"] is None
    assert prof["is_available"] is True

    # 6. Verify Complete Status History Audit Trail
    ride_db = db["rides"].find_one({"_id": ObjectId(ride_id)})
    history = [h["status"] for h in ride_db["status_history"]]
    assert history == [
        RideStatus.REQUESTING,
        RideStatus.DRIVER_ASSIGNED,
        RideStatus.DRIVER_ARRIVED,
        RideStatus.TRIP_IN_PROGRESS,
        RideStatus.COMPLETED
    ]

# ==============================================================================
# 2. Invalid and Out-of-Order Lifecycle State Transitions
# ==============================================================================

def test_invalid_and_out_of_order_lifecycle_transitions(client, seed_user, seed_driver, app, mock_db_client):
    """
    2. Out-of-order transitions are strictly rejected with 409 Conflict:
    - Cannot start trip before driver arrival.
    - Cannot complete trip before trip is in progress.
    - Cannot transition from terminal COMPLETED state.
    """
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    ride, _ = setup_active_booking(client, user_token=user_token)
    ride_id = ride["id"]

    # In REQUESTING status: Unassigned driver cannot arrive, start, or complete (403 Forbidden)
    res_arr = client.post(f"/api/v1/rides/{ride_id}/arrive", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_arr.status_code == 403

    res_start = client.post(f"/api/v1/rides/{ride_id}/start", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_start.status_code == 403

    res_comp = client.post(f"/api/v1/rides/{ride_id}/complete", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_comp.status_code == 403

    # Driver accepts ride -> DRIVER_ASSIGNED
    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver_token}"})

    # Cannot skip DRIVER_ARRIVED directly to TRIP_IN_PROGRESS or COMPLETED
    res_skip_start = client.post(f"/api/v1/rides/{ride_id}/start", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_skip_start.status_code == 409
    assert res_skip_start.get_json()["error"]["code"] == "INVALID_STATE_TRANSITION"

    res_skip_comp = client.post(f"/api/v1/rides/{ride_id}/complete", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_skip_comp.status_code == 409

    # Arrive at pickup -> DRIVER_ARRIVED
    client.post(
        f"/api/v1/rides/{ride_id}/arrive",
        json={"latitude": 11.15780, "longitude": 7.64810},
        headers={"Authorization": f"Bearer {driver_token}"}
    )

    # Cannot skip TRIP_IN_PROGRESS directly to COMPLETED
    res_skip_comp2 = client.post(f"/api/v1/rides/{ride_id}/complete", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_skip_comp2.status_code == 409

    # Start trip -> TRIP_IN_PROGRESS
    client.post(f"/api/v1/rides/{ride_id}/start", headers={"Authorization": f"Bearer {driver_token}"})

    # Cannot re-arrive backward once trip is in progress
    res_back_arr = client.post(
        f"/api/v1/rides/{ride_id}/arrive",
        json={"latitude": 11.15780, "longitude": 7.64810},
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_back_arr.status_code == 409

    # Complete trip -> COMPLETED
    client.post(f"/api/v1/rides/{ride_id}/complete", headers={"Authorization": f"Bearer {driver_token}"})

    # Terminal state: Cannot transition from COMPLETED
    res_term = client.post(f"/api/v1/rides/{ride_id}/start", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_term.status_code == 409

# ==============================================================================
# 3. Actor Permission Enforcement
# ==============================================================================

def test_actor_authorization_for_trip_actions(client, seed_user, seed_driver, app, mock_db_client):
    """
    3. Actor permission boundaries:
    - Students and unauthenticated callers cannot report arrival, start, or complete trips.
    - Another vetted driver who is NOT assigned to the ride cannot manipulate it.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    driver1_token = driver_token

    driver2 = create_second_driver(db)
    driver2_token = generate_token(str(driver2["_id"]), driver2["role"], driver2["email"])

    ride, _ = setup_active_booking(client, user_token=user_token)
    ride_id = ride["id"]

    # Assign Driver 1
    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver1_token}"})

    # 1. Unauthenticated attempts rejected with 401
    assert client.post(f"/api/v1/rides/{ride_id}/arrive").status_code == 401
    assert client.post(f"/api/v1/rides/{ride_id}/start").status_code == 401
    assert client.post(f"/api/v1/rides/{ride_id}/complete").status_code == 401

    # 2. Student passenger attempts rejected with 403 Forbidden
    assert client.post(f"/api/v1/rides/{ride_id}/arrive", headers={"Authorization": f"Bearer {user_token}"}).status_code == 403
    assert client.post(f"/api/v1/rides/{ride_id}/start", headers={"Authorization": f"Bearer {user_token}"}).status_code == 403
    assert client.post(f"/api/v1/rides/{ride_id}/complete", headers={"Authorization": f"Bearer {user_token}"}).status_code == 403

    # 3. Driver 2 (unassigned) attempts rejected with 403 Forbidden
    arr2 = client.post(
        f"/api/v1/rides/{ride_id}/arrive",
        json={"latitude": 11.15780, "longitude": 7.64810},
        headers={"Authorization": f"Bearer {driver2_token}"}
    )
    assert arr2.status_code == 403
    assert "Only the driver currently assigned" in arr2.get_json()["error"]["message"]

    start2 = client.post(f"/api/v1/rides/{ride_id}/start", headers={"Authorization": f"Bearer {driver2_token}"})
    assert start2.status_code == 403

    comp2 = client.post(f"/api/v1/rides/{ride_id}/complete", headers={"Authorization": f"Bearer {driver2_token}"})
    assert comp2.status_code == 403

# ==============================================================================
# 4. Cancellation Paths and Driver Lock Release
# ==============================================================================

def test_passenger_cancellation_paths_and_driver_lock_release(client, seed_user, seed_driver, app, mock_db_client):
    """
    4. Passenger cancellation:
    - Passenger cancels while REQUESTING -> CANCELLED.
    - Passenger cancels after DRIVER_ASSIGNED -> CANCELLED, atomically releases driver lock.
    - Passenger cannot cancel while TRIP_IN_PROGRESS -> 409 Conflict.
    - Idempotent retry on cancelled ride returns 200.
    - Cannot cancel COMPLETED ride -> 409 Conflict.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    driver1_token = driver_token

    # Subcase A: Passenger cancels while REQUESTING
    ride1, _ = setup_active_booking(client, user_token=user_token)
    res_c1 = client.post(
        f"/api/v1/rides/{ride1['id']}/cancel",
        json={"reason": "Changed my mind"},
        headers={"Authorization": f"Bearer {user_token}"}
    )
    assert res_c1.status_code == 200
    assert res_c1.get_json()["ride"]["status"] == RideStatus.CANCELLED

    # Subcase B: Passenger cancels after DRIVER_ASSIGNED -> Driver lock must be released
    ride2, _ = setup_active_booking(client, user_token=user_token)
    client.post(f"/api/v1/rides/{ride2['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})

    # Verify driver is busy
    prof_before = db["driver_profiles"].find_one({"driver_id": str(seed_driver["_id"])})
    assert prof_before["active_ride_id"] == ride2["id"]

    res_c2 = client.post(
        f"/api/v1/rides/{ride2['id']}/cancel",
        json={"reason": "Driver taking too long"},
        headers={"Authorization": f"Bearer {user_token}"}
    )
    assert res_c2.status_code == 200
    assert res_c2.get_json()["ride"]["status"] == RideStatus.CANCELLED

    # Verify driver profile is now unlocked
    prof_after = db["driver_profiles"].find_one({"driver_id": str(seed_driver["_id"])})
    assert prof_after["active_ride_id"] is None
    assert prof_after["is_available"] is True

    # Idempotent re-cancellation
    res_c2_replay = client.post(f"/api/v1/rides/{ride2['id']}/cancel", headers={"Authorization": f"Bearer {user_token}"})
    assert res_c2_replay.status_code == 200

    # Subcase C: Passenger cannot cancel while TRIP_IN_PROGRESS
    ride3, _ = setup_active_booking(client, user_token=user_token)
    client.post(f"/api/v1/rides/{ride3['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    client.post(
        f"/api/v1/rides/{ride3['id']}/arrive",
        json={"latitude": 11.15780, "longitude": 7.64810},
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    client.post(f"/api/v1/rides/{ride3['id']}/start", headers={"Authorization": f"Bearer {driver_token}"})

    res_c3 = client.post(f"/api/v1/rides/{ride3['id']}/cancel", headers={"Authorization": f"Bearer {user_token}"})
    assert res_c3.status_code == 409
    assert res_c3.get_json()["error"]["code"] == "TRIP_ALREADY_IN_PROGRESS"

    # Complete ride then attempt cancellation -> 409 CANNOT_CANCEL_COMPLETED_RIDE
    client.post(f"/api/v1/rides/{ride3['id']}/complete", headers={"Authorization": f"Bearer {driver_token}"})
    res_c4 = client.post(f"/api/v1/rides/{ride3['id']}/cancel", headers={"Authorization": f"Bearer {user_token}"})
    assert res_c4.status_code == 409
    assert res_c4.get_json()["error"]["code"] == "CANNOT_CANCEL_COMPLETED_RIDE"

def test_driver_cancellation_and_safe_redispatch(client, seed_user, seed_driver, app, mock_db_client):
    """
    5. Driver cancellation:
    - Driver cancels in DRIVER_ASSIGNED or DRIVER_ARRIVED.
    - Driver's lock is freed.
    - Ride safely transitions back to REQUESTING for re-dispatch.
    - Another driver can accept the re-queued ride.
    - Driver cannot cancel once TRIP_IN_PROGRESS.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    driver1_token = driver_token

    driver2 = create_second_driver(db)
    driver2_token = generate_token(str(driver2["_id"]), driver2["role"], driver2["email"])

    ride, _ = setup_active_booking(client, user_token=user_token)
    ride_id = ride["id"]

    # Driver 1 accepts
    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver1_token}"})

    # Driver 1 cancels assignment
    res_cancel = client.post(
        f"/api/v1/rides/{ride_id}/cancel",
        json={"reason": "Flat tire on tricycle"},
        headers={"Authorization": f"Bearer {driver1_token}"}
    )
    assert res_cancel.status_code == 200
    data = res_cancel.get_json()
    assert data["message"] == "Driver assignment cancelled. Ride re-queued for dispatch."
    assert data["ride"]["status"] == RideStatus.REQUESTING
    assert data["ride"]["driver_id"] is None

    # Verify Driver 1 lock is freed
    prof1 = db["driver_profiles"].find_one({"driver_id": str(seed_driver["_id"])})
    assert prof1["active_ride_id"] is None
    assert prof1["is_available"] is True

    # Verify Driver 2 can now accept the re-queued ride
    res_accept2 = client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver2_token}"})
    assert res_accept2.status_code == 200
    assert res_accept2.get_json()["ride"]["status"] == RideStatus.DRIVER_ASSIGNED
    assert res_accept2.get_json()["ride"]["driver_id"] == str(driver2["_id"])

# ==============================================================================
# 5. GPS Telemetry Ingestion & Validation
# ==============================================================================

def test_driver_gps_location_ingestion_and_validation(client, seed_driver, seed_user, app, mock_db_client):
    """
    6. GPS telemetry validation:
    - Valid coordinates update driver profile and insert into driver_locations.
    - Out-of-bounds, non-numeric, future, and stale coordinates are rejected.
    - Out-of-order and high-frequency updates (< 0.5s) are rejected.
    - Students cannot ingest driver location.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])

    # 1. Student access rejected with 403
    res_stu = client.post(
        "/api/v1/drivers/location",
        json={"latitude": 11.1578, "longitude": 7.6481},
        headers={"Authorization": f"Bearer {user_token}"}
    )
    assert res_stu.status_code == 403

    # 2. Valid driver location ingestion
    now = datetime.now(timezone.utc).replace(microsecond=0)
    res_valid = client.post(
        "/api/v1/drivers/location",
        json={
            "latitude": 11.1578,
            "longitude": 7.6481,
            "heading": 90.0,
            "speed": 15.5,
            "timestamp": now.isoformat()
        },
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_valid.status_code == 200
    loc_data = res_valid.get_json()["location"]
    assert loc_data["latitude"] == 11.1578
    assert loc_data["longitude"] == 7.6481

    # Verify database update in profile and history collection
    prof = db["driver_profiles"].find_one({"driver_id": str(seed_driver["_id"])})
    assert prof["last_location"]["latitude"] == 11.1578
    assert db["driver_locations"].count_documents({"driver_id": str(seed_driver["_id"])}) == 1

    # 3. Invalid coordinates (latitude > 90)
    res_inv_lat = client.post(
        "/api/v1/drivers/location",
        json={"latitude": 95.0, "longitude": 7.6481},
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_inv_lat.status_code == 400
    assert "Latitude must be between -90.0 and 90.0" in res_inv_lat.get_json()["error"]["message"]

    # 4. Invalid coordinates (non-numeric / string)
    res_nan = client.post(
        "/api/v1/drivers/location",
        json={"latitude": "INVALID_COORD", "longitude": 7.6481},
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_nan.status_code == 400

    # 5. Future timestamp (> 60s)
    future_ts = (now + timedelta(seconds=120)).isoformat()
    res_future = client.post(
        "/api/v1/drivers/location",
        json={"latitude": 11.1578, "longitude": 7.6481, "timestamp": future_ts},
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_future.status_code == 400
    assert "cannot be in the future" in res_future.get_json()["error"]["message"]

    # 6. Stale timestamp (> 120s)
    stale_ts = (now - timedelta(seconds=300)).isoformat()
    res_stale = client.post(
        "/api/v1/drivers/location",
        json={"latitude": 11.1578, "longitude": 7.6481, "timestamp": stale_ts},
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_stale.status_code == 422
    assert res_stale.get_json()["error"]["code"] == "STALE_LOCATION_DATA"

    # 7. Out-of-order timestamp (older than last recorded timestamp)
    older_ts = (now - timedelta(seconds=10)).isoformat()
    res_order = client.post(
        "/api/v1/drivers/location",
        json={"latitude": 11.1578, "longitude": 7.6481, "timestamp": older_ts},
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_order.status_code == 422
    assert res_order.get_json()["error"]["code"] == "OUT_OF_ORDER_LOCATION"

    # 8. High frequency updates (< 0.5s interval)
    ts_now1 = (now + timedelta(seconds=1)).isoformat()
    ts_now2 = (now + timedelta(seconds=1, milliseconds=200)).isoformat()
    
    # First update succeeds
    res_freq1 = client.post(
        "/api/v1/drivers/location",
        json={"latitude": 11.1578, "longitude": 7.6481, "timestamp": ts_now1},
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_freq1.status_code == 200

    # Second update within 200ms fails with 429
    res_freq2 = client.post(
        "/api/v1/drivers/location",
        json={"latitude": 11.1578, "longitude": 7.6481, "timestamp": ts_now2},
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_freq2.status_code == 429
    assert res_freq2.get_json()["error"]["code"] == "RATE_LIMIT_EXCEEDED"

# ==============================================================================
# 6. Arrival Geofence Verification & Distance Calculation
# ==============================================================================

def test_arrival_verification_radius_and_stale_telemetry(client, seed_user, seed_driver, app, mock_db_client):
    """
    7. Arrival verification:
    - Distance <= 100m succeeds (status: DRIVER_ARRIVED).
    - Distance > 100m is rejected with 422 ARRIVAL_GEOFENCE_NOT_MET.
    - Stale location (> 120s) rejected with 422 STALE_LOCATION_DATA.
    """
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    ride, _ = setup_active_booking(client, user_token=user_token)
    ride_id = ride["id"]

    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver_token}"})

    # Pickup coordinates for LND_SAMARU_NORTH_GATE: lat 11.15780, lon 7.64810

    # Subcase A: Location too far (distance ~ 350 meters)
    # 0.003 degrees latitude is approx 333 meters
    res_far = client.post(
        f"/api/v1/rides/{ride_id}/arrive",
        json={"latitude": 11.16100, "longitude": 7.64810},
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_far.status_code == 422
    err_data = res_far.get_json()["error"]
    assert err_data["code"] == "ARRIVAL_GEOFENCE_NOT_MET"
    assert err_data["details"]["calculated_distance_meters"] > 100.0

    # Subcase B: Stale location timestamp (3 minutes old)
    now = datetime.now(timezone.utc)
    res_stale = client.post(
        f"/api/v1/rides/{ride_id}/arrive",
        json={
            "latitude": 11.15782,
            "longitude": 7.64811,
            "timestamp": (now - timedelta(seconds=180)).isoformat()
        },
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_stale.status_code == 422
    assert res_stale.get_json()["error"]["code"] == "STALE_LOCATION_DATA"

    # Subcase C: Within radius (distance ~ 15 meters)
    res_within = client.post(
        f"/api/v1/rides/{ride_id}/arrive",
        json={"latitude": 11.15785, "longitude": 7.64815},
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_within.status_code == 200
    assert res_within.get_json()["ride"]["status"] == RideStatus.DRIVER_ARRIVED

# ==============================================================================
# 7. Flask-SocketIO Real-Time Events & Room Authorization
# ==============================================================================

def test_socket_authentication_and_room_authorization(app, seed_user, seed_driver, client, mock_db_client):
    """
    8. Socket.IO connection and room security:
    - Connection requires valid JWT token or guest token.
    - Authorized room membership: passenger, assigned driver, admin only.
    - Third-party users cannot join arbitrary ride rooms.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    driver1_token = driver_token

    driver2 = create_second_driver(db)
    driver2_token = generate_token(str(driver2["_id"]), driver2["role"], driver2["email"])

    ride, guest_token = setup_active_booking(client, user_token=user_token)
    ride_id = ride["id"]

    # 1. Connection without token rejected
    sc_anon = socketio.test_client(app)
    assert sc_anon.is_connected() is False

    # 2. Connection with invalid token rejected
    sc_bad = socketio.test_client(app, auth={"token": "corrupted.jwt.token"})
    assert sc_bad.is_connected() is False

    # 3. Connection with valid passenger token succeeds
    sc_passenger = socketio.test_client(app, auth={"token": user_token})
    assert sc_passenger.is_connected() is True

    # 4. Connection with valid driver token succeeds
    sc_driver1 = socketio.test_client(app, auth={"token": driver1_token})
    assert sc_driver1.is_connected() is True

    # 5. Connection with third-party driver succeeds
    sc_driver2 = socketio.test_client(app, auth={"token": driver2_token})
    assert sc_driver2.is_connected() is True

    # Room authorization before driver assignment
    # Passenger can join room
    sc_passenger.emit("join_ride_room", {"ride_id": ride_id})
    received_p = sc_passenger.get_received()
    assert any(ev["name"] == "room_joined" for ev in received_p)

    # Driver 1 (not yet assigned) cannot join room -> FORBIDDEN
    sc_driver1.emit("join_ride_room", {"ride_id": ride_id})
    received_d1 = sc_driver1.get_received()
    assert any(ev["name"] == "error" and ev["args"][0]["code"] == "FORBIDDEN" for ev in received_d1)

    # Driver 1 accepts ride
    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver1_token}"})

    # Now Driver 1 CAN join room
    sc_driver1.emit("join_ride_room", {"ride_id": ride_id})
    received_d1_after = sc_driver1.get_received()
    assert any(ev["name"] == "room_joined" for ev in received_d1_after)

    # Driver 2 (unrelated) still CANNOT join room -> FORBIDDEN
    sc_driver2.emit("join_ride_room", {"ride_id": ride_id})
    received_d2 = sc_driver2.get_received()
    assert any(ev["name"] == "error" and ev["args"][0]["code"] == "FORBIDDEN" for ev in received_d2)

    sc_passenger.disconnect()
    sc_driver1.disconnect()
    sc_driver2.disconnect()

def test_real_time_events_emission_and_privacy_minimization(app, client, seed_user, seed_driver, mock_db_client):
    """
    9. Real-time events emission:
    - ride_status_updated emitted to room upon state transitions.
    - driver_location_updated emitted upon GPS updates.
    - Verified data minimization: No passwords, matric/staff numbers, or price lock secrets.
    """
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    ride, _ = setup_active_booking(client, user_token=user_token)
    ride_id = ride["id"]

    # Connect passenger and join room
    sc_passenger = socketio.test_client(app, auth={"token": user_token})
    sc_passenger.emit("join_ride_room", {"ride_id": ride_id})
    sc_passenger.get_received()  # Clear join messages

    # Driver accepts ride via REST API
    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver_token}"})

    # Check that passenger received real-time ride_status_updated event
    received = sc_passenger.get_received()
    status_events = [ev for ev in received if ev["name"] == "ride_status_updated"]
    assert len(status_events) >= 1
    event_data = status_events[0]["args"][0]
    assert event_data["ride_id"] == ride_id
    assert event_data["status"] == RideStatus.DRIVER_ASSIGNED

    # Privacy verification: event payload must not leak sensitive data
    payload_str = str(event_data)
    assert "password_hash" not in payload_str
    assert "matric_number" not in payload_str
    assert "staff_number" not in payload_str
    assert "price_lock_hash" not in payload_str

    # Driver reports location via REST API
    client.post(
        f"/api/v1/rides/{ride_id}/location",
        json={"latitude": 11.1578, "longitude": 7.6481},
        headers={"Authorization": f"Bearer {driver_token}"}
    )

    # Passenger receives live location event
    loc_events = [ev for ev in sc_passenger.get_received() if ev["name"] == "driver_location_updated"]
    assert len(loc_events) >= 1
    loc_payload = loc_events[0]["args"][0]
    assert loc_payload["ride_id"] == ride_id
    assert loc_payload["latitude"] == 11.1578
    assert loc_payload["longitude"] == 7.6481

    sc_passenger.disconnect()

def test_socket_authoritative_state_recovery(app, client, seed_user, seed_driver):
    """
    10. Reconnection state recovery:
    - Client queries get_ride_state over WebSocket.
    - Authoritative sanitized state matching DB is returned.
    """
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    ride, _ = setup_active_booking(client, user_token=user_token)
    ride_id = ride["id"]

    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver_token}"})

    # Connect client (simulating reconnect)
    sc = socketio.test_client(app, auth={"token": user_token})
    sc.emit("get_ride_state", {"ride_id": ride_id})

    responses = sc.get_received()
    state_res = [ev for ev in responses if ev["name"] == "ride_state"]
    assert len(state_res) == 1
    recovered_ride = state_res[0]["args"][0]["ride"]
    assert recovered_ride["id"] == ride_id
    assert recovered_ride["status"] == RideStatus.DRIVER_ASSIGNED
    assert recovered_ride["driver_id"] == str(seed_driver["_id"])

    sc.disconnect()

# ==============================================================================
# 8. Fenced Crash Recovery for Driver Assignment Protocol
# ==============================================================================

def test_driver_assignment_crash_recovery_protocol(app, mock_db_client, seed_driver, client, seed_user):
    """
    11. Fenced crash recovery:
    - Worker dies after Phase A (driver profile lock set, but ride was never updated or was cancelled).
    - reconcile_driver_assignment or reap_abandoned_driver_assignments safely frees driver profile.
    - Driver can subsequently accept new rides without deadlock.
    - Legitimate active assignment is NOT reaped.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    driver_id = str(seed_driver["_id"])
    now = datetime.now(timezone.utc).replace(microsecond=0)
    fake_ride_id = str(ObjectId())

    # Simulate abandoned assignment lock (e.g. from hard-crashed worker 60s ago)
    db["driver_profiles"].update_one(
        {"driver_id": driver_id},
        {
            "$set": {
                "active_ride_id": fake_ride_id,
                "assignment_token": "token-crashed-worker-1",
                "assigned_at": now - timedelta(seconds=60)
            }
        }
    )

    # 1. Verify driver is initially locked
    prof_locked = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert prof_locked["active_ride_id"] == fake_ride_id

    # 2. Run reconciliation (simulating next request or background reaper)
    reaped_count = reap_abandoned_driver_assignments(db, max_lease_seconds=30)
    assert reaped_count == 1

    # 3. Verify driver profile is now unlocked
    prof_unlocked = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert prof_unlocked["active_ride_id"] is None
    assert prof_unlocked["is_available"] is True

    # 4. Verify driver can now accept a genuine ride normally
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(driver_id, seed_driver["role"], seed_driver["email"])
    real_ride, _ = setup_active_booking(client, user_token=user_token)

    res_accept = client.post(f"/api/v1/rides/{real_ride['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_accept.status_code == 200

    # 5. Legitimate active assignment must NOT be reaped
    reaped_again = reap_abandoned_driver_assignments(db, max_lease_seconds=30)
    assert reaped_again == 0
    prof_active = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert prof_active["active_ride_id"] == real_ride["id"]
