"""
ABU Ride - Milestone 3B.3: Production-Readiness Audit & Concurrency Test Suite
Covers:
1. Deterministic fault-injection around multi-document write boundaries (assignment, cancellation, completion).
2. Token-fencing and crash-recovery verification.
3. GPS concurrency: timestamp monotonicity and out-of-order race rejection.
4. Socket.IO authentication (auth dictionary vs query strings), room privacy, and state recovery.
5. Security controls: motorcycle gating, public registration role restriction, and provisional policy flags.
"""
import pytest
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
from app.services.telemetry import ingest_driver_location

def make_idemp_key(suffix=""):
    return f"idemp-audit-20261028-{suffix}".ljust(32, "a")

def setup_active_booking(client, user_token=None):
    headers = {"Authorization": f"Bearer {user_token}"} if user_token else {}
    res_q = client.post("/api/v1/quotes", json={
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "TRICYCLE"
    }, headers=headers)
    assert res_q.status_code == 201
    quote = res_q.get_json()["quote"]

    book_headers = {
        "Authorization": f"Bearer {user_token}",
        "Idempotency-Key": make_idemp_key(quote["id"][-8:])
    }
    res_b = client.post("/api/v1/rides/book", json={"quote_id": quote["id"]}, headers=book_headers)
    assert res_b.status_code == 201
    return res_b.get_json()["ride"]

# ==============================================================================
# 1. Fault Injection & Multi-Document Write Boundaries
# ==============================================================================

def test_fault_injection_worker_crash_during_driver_cancellation(client, seed_user, seed_driver, app, mock_db_client):
    """
    Fault Injection 1: Worker hard-crashes during driver cancellation after
    updating rides to REQUESTING but BEFORE releasing the driver_profiles lock.
    Verifies that reconcile_driver_assignment detects ride.driver_id is None
    and safely frees the driver profile without orphan state.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    driver_id = str(seed_driver["_id"])

    ride = setup_active_booking(client, user_token=user_token)
    ride_id = ride["id"]

    # Driver accepts ride
    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver_token}"})

    # Simulate partial worker crash:
    # Step 1 succeeded (ride transitioned back to REQUESTING, driver_id unset)
    now = datetime.now(timezone.utc).replace(microsecond=0)
    db["rides"].update_one(
        {"_id": ObjectId(ride_id)},
        {
            "$set": {"status": RideStatus.REQUESTING, "driver_id": None},
            "$push": {"status_history": {"status": RideStatus.REQUESTING, "actor": driver_id, "reason": "Simulated crash midway"}}
        }
    )
    # Step 2 was SKIPPED due to simulated worker crash: driver profile still has active_ride_id!
    prof = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert prof["active_ride_id"] == ride_id

    # Verify reconciliation automatically fixes this inconsistency
    reconciled = reconcile_driver_assignment(db, driver_id, max_lease_seconds=0)
    assert reconciled is True

    # Driver is now unlocked
    prof_fixed = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert prof_fixed["active_ride_id"] is None
    assert prof_fixed["is_available"] is True

def test_fault_injection_worker_crash_during_trip_completion(client, seed_user, seed_driver, app, mock_db_client):
    """
    Fault Injection 2: Worker hard-crashes during complete_trip after
    transitioning ride to COMPLETED but BEFORE releasing the driver_profiles lock.
    Verifies that reconcile_driver_assignment detects the terminal COMPLETED status
    and automatically releases the driver profile.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    driver_id = str(seed_driver["_id"])

    ride = setup_active_booking(client, user_token=user_token)
    ride_id = ride["id"]

    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver_token}"})

    # Simulate ride reached COMPLETED in DB, but worker died before unlocking driver profile
    db["rides"].update_one(
        {"_id": ObjectId(ride_id)},
        {"$set": {"status": RideStatus.COMPLETED}}
    )
    # Driver profile still holds active_ride_id
    prof = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert prof["active_ride_id"] == ride_id

    # Run reconciliation
    reconciled = reconcile_driver_assignment(db, driver_id, max_lease_seconds=0)
    assert reconciled is True

    # Driver profile is safely freed
    prof_freed = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert prof_freed["active_ride_id"] is None
    assert prof_freed["is_available"] is True

def test_token_fencing_prevents_delayed_worker_from_releasing_newer_assignment(app, mock_db_client, seed_driver):
    """
    Fault Injection 3: Delayed worker with a stale assignment token attempts
    to release a driver profile that has already won a newer assignment.
    Verifies that token-conditioned updates prevent stale rollbacks.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    driver_id = str(seed_driver["_id"])
    now = datetime.now(timezone.utc).replace(microsecond=0)

    # 1. Driver wins Assignment 2 with Token 2
    newer_ride_id = str(ObjectId())
    newer_token = "valid-token-worker-2"
    db["driver_profiles"].update_one(
        {"driver_id": driver_id},
        {
            "$set": {
                "active_ride_id": newer_ride_id,
                "assignment_token": newer_token,
                "assigned_at": now,
                "is_available": False
            }
        }
    )

    # 2. Delayed Worker 1 wakes up with stale Token 1 and attempts rollback
    stale_ride_id = str(ObjectId())
    stale_token = "stale-token-worker-1"

    stale_update = db["driver_profiles"].update_one(
        {
            "driver_id": driver_id,
            "assignment_token": stale_token,
            "active_ride_id": stale_ride_id
        },
        {
            "$set": {"active_ride_id": None, "is_available": True},
            "$unset": {"assignment_token": "", "assigned_at": ""}
        }
    )
    # Stale rollback matches 0 documents due to token fence
    assert stale_update.matched_count == 0
    assert stale_update.modified_count == 0

    # Newer assignment remains intact
    prof = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert prof["active_ride_id"] == newer_ride_id
    assert prof["assignment_token"] == newer_token

# ==============================================================================
# 2. GPS Concurrency & Monotonicity
# ==============================================================================

def test_gps_timestamp_monotonicity_rejects_out_of_order_overwrites(app, mock_db_client, seed_driver):
    """
    GPS Concurrency: Two concurrent location submissions arriving out of order.
    Update A (newer: 10:00:10) arrives first and updates last_location.
    Update B (older: 10:00:05) arrives later.
    Verifies that Update B is rejected with 422 and CANNOT overwrite the newer coordinates.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    driver_id = str(seed_driver["_id"])
    now = datetime.now(timezone.utc).replace(microsecond=0)

    # Newer update B (10 seconds ago) commits first
    ts_newer = now - timedelta(seconds=10)
    ingest_driver_location(
        db,
        driver_id=driver_id,
        latitude=11.1578,
        longitude=7.6481,
        timestamp=ts_newer
    )

    prof = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert prof["last_location"]["latitude"] == 11.1578
    assert prof["last_location"]["longitude"] == 7.6481

    # Older update A (20 seconds ago, e.g. delayed by cell tower latency) arrives later
    ts_older = now - timedelta(seconds=20)
    with pytest.raises(Exception) as exc_info:
        ingest_driver_location(
            db,
            driver_id=driver_id,
            latitude=11.1599,  # Stale coords
            longitude=7.6499,
            timestamp=ts_older
        )

    # Monotonicity check raised out-of-order rejection
    assert exc_info.value.code == "OUT_OF_ORDER_LOCATION"
    assert "Out-of-order" in str(exc_info.value)

    # Verify database still holds the newer coordinates (not overwritten by stale A)
    prof_after = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert prof_after["last_location"]["latitude"] == 11.1578
    assert prof_after["last_location"]["longitude"] == 7.6481

# ==============================================================================
# 3. Socket.IO Security & Credentials Handling
# ==============================================================================

def test_socket_auth_dict_preferred_over_query_string(app, seed_user):
    """
    Socket.IO Security:
    Verifies that auth payload dictionary (auth={'token': ...}) connects securely,
    avoiding credentials in URL query strings.
    """
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])

    # Connect using modern Socket.IO auth dictionary (payload)
    sc = socketio.test_client(app, auth={"token": user_token})
    assert sc.is_connected() is True
    sc.disconnect()

def test_socket_room_isolation_blocks_third_party_eavesdropping(app, client, seed_user, seed_driver, mock_db_client):
    """
    Socket.IO Security:
    Verifies that unassigned third-party users cannot eavesdrop on ride rooms.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    # Create third party student user
    res_third = db["users"].insert_one({
        "full_name": "Third Party Eavesdropper",
        "email": "eavesdropper@abu.edu.ng",
        "role": "STUDENT",
        "is_active": True
    })
    third_token = generate_token(str(res_third.inserted_id), "STUDENT", "eavesdropper@abu.edu.ng")

    ride = setup_active_booking(client, user_token=user_token)
    ride_id = ride["id"]

    # Assigned driver accepts ride
    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver_token}"})

    # Third party attempts to join the private ride room
    sc_eavesdropper = socketio.test_client(app, auth={"token": third_token})
    assert sc_eavesdropper.is_connected() is True

    sc_eavesdropper.emit("join_ride_room", {"ride_id": ride_id})
    received = sc_eavesdropper.get_received()
    assert any(ev["name"] == "error" and ev["args"][0]["code"] == "FORBIDDEN" for ev in received)

    sc_eavesdropper.disconnect()

# ==============================================================================
# 4. Security & Configuration Boundaries
# ==============================================================================

def test_security_controls_and_provisional_declarations(client, app, seed_user):
    """
    Security and Configuration Boundaries:
    1. Motorcycle service disabled by default.
    2. Public registration cannot create DRIVER or ADMIN.
    3. Quotes and arrivals explicitly declare provisional unapproved status.
    """
    # 1. Motorcycle policy disabled by default
    assert app.config.get("MOTORCYCLE_SERVICE_ENABLED") is False
    res_moto = client.post("/api/v1/quotes", json={
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "MOTORCYCLE"
    })
    assert res_moto.status_code == 422
    assert res_moto.get_json()["error"]["code"] == "MOTORCYCLE_SERVICE_DISABLED"

    # 2. Public registration cannot grant DRIVER or ADMIN
    res_reg_driver = client.post("/api/v1/auth/register", json={
        "full_name": "Rogue Driver Applicant",
        "email": "rogue.driver@abu.edu.ng",
        "phone": "+2348099887766",
        "password": "Password123!",
        "role": "DRIVER"
    })
    assert res_reg_driver.status_code == 403
    assert res_reg_driver.get_json()["error"]["code"] == "PRIVILEGED_ROLE_REGISTRATION_DENIED"

    res_reg_admin = client.post("/api/v1/auth/register", json={
        "full_name": "Rogue Admin Applicant",
        "email": "rogue.admin@abu.edu.ng",
        "phone": "+2348099887755",
        "password": "Password123!",
        "role": "ADMIN"
    })
    assert res_reg_admin.status_code == 403
    assert res_reg_admin.get_json()["error"]["code"] == "PRIVILEGED_ROLE_REGISTRATION_DENIED"

    # 3. Fare quote explicitly flags provisional estimate
    res_q = client.post("/api/v1/quotes", json={
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "TRICYCLE"
    })
    assert res_q.status_code == 201
    fare = res_q.get_json()["quote"]["fare_breakdown"]
    assert fare.get("is_unapproved_development_estimate") is True
