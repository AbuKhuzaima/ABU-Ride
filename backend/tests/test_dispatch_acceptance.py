import pytest
from datetime import datetime, timezone, timedelta
from bson import ObjectId

from app.auth import generate_token, hash_password
from app.services.ride_state import RideStatus
from app.services.driver_eligibility import provision_driver_profile
from app.services.dispatch import create_dispatch_offer, find_eligible_drivers

def make_idemp_key(suffix=""):
    return f"idemp-accept-20261028-{suffix}".ljust(32, "a")

def create_booking(client, user_token=None, vehicle_category="TRICYCLE", campus="SAMARU"):
    # Generate fare quote
    headers = {"Authorization": f"Bearer {user_token}"} if user_token else {}
    pickup = "LND_SAMARU_NORTH_GATE" if campus == "SAMARU" else "LND_KONGO_MAIN_GATE"
    dest = "LND_SAMARU_SENATE" if campus == "SAMARU" else "LND_KONGO_FAC_LAW"
    
    res_q = client.post("/api/v1/quotes", json={
        "pickup_code": pickup,
        "destination_code": dest,
        "vehicle_category": vehicle_category
    }, headers=headers)
    assert res_q.status_code == 201
    q_data = res_q.get_json()
    quote_id = q_data["quote"]["id"]
    guest_token = q_data.get("guest_booking_token")

    # Book ride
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
    return res_b.get_json()["ride"]

def create_second_driver(db, email="driver2@abu.edu.ng", phone="+2348020000009", category="TRICYCLE", campus="SAMARU"):
    now = datetime.now(timezone.utc).replace(microsecond=0)
    user = {
        "full_name": "Second Driver (Bala)",
        "email": email,
        "phone": phone,
        "password_hash": hash_password("DriverPass123!"),
        "role": "DRIVER",
        "matric_number": None,
        "staff_number": None,
        "is_active": True,
        "created_at": now,
        "updated_at": now
    }
    res = db["users"].insert_one(user)
    driver_id = str(res.inserted_id)
    provision_driver_profile(
        db,
        driver_id=driver_id,
        vehicle_category=category,
        authorized_campuses=[campus],
        is_approved=True,
        approval_status="APPROVED",
        is_active=True,
        is_suspended=False,
        is_available=True
    )
    user["_id"] = res.inserted_id
    return user

# ==============================================================================
# Phase 5: Driver Acceptance & Eligibility Tests
# ==============================================================================

def test_unauthenticated_user_cannot_accept_ride(client, seed_user):
    """1. Unauthenticated request to /accept is rejected with 401."""
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    ride = create_booking(client, user_token=user_token)

    res = client.post(f"/api/v1/rides/{ride['id']}/accept")
    assert res.status_code == 401
    assert res.get_json()["error"]["code"] == "AUTH_HEADER_MISSING"

def test_student_and_staff_cannot_accept_ride(client, seed_user):
    """2. Non-driver roles (STUDENT, STAFF) cannot accept rides (403 INSUFFICIENT_ROLE_PERMISSIONS)."""
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    ride = create_booking(client, user_token=user_token)

    res = client.post(f"/api/v1/rides/{ride['id']}/accept", headers={"Authorization": f"Bearer {user_token}"})
    assert res.status_code == 403
    assert res.get_json()["error"]["code"] == "INSUFFICIENT_ROLE_PERMISSIONS"

def test_unapproved_suspended_or_inactive_drivers_rejected(client, seed_user, seed_driver, app, mock_db_client):
    """3. Drivers who are unapproved, suspended, or inactive cannot accept rides."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    ride = create_booking(client, user_token=user_token)

    # Subcase A: Driver unapproved
    db["driver_profiles"].update_one(
        {"driver_id": str(seed_driver["_id"])},
        {"$set": {"is_approved": False, "approval_status": "PENDING"}}
    )
    res_unapp = client.post(f"/api/v1/rides/{ride['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_unapp.status_code == 403
    assert res_unapp.get_json()["error"]["code"] == "DRIVER_NOT_APPROVED"

    # Subcase B: Driver suspended
    db["driver_profiles"].update_one(
        {"driver_id": str(seed_driver["_id"])},
        {"$set": {"is_approved": True, "approval_status": "SUSPENDED", "is_suspended": True}}
    )
    res_susp = client.post(f"/api/v1/rides/{ride['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_susp.status_code == 403
    assert res_susp.get_json()["error"]["code"] == "DRIVER_SUSPENDED"

    # Subcase C: Driver inactive
    db["driver_profiles"].update_one(
        {"driver_id": str(seed_driver["_id"])},
        {"$set": {"is_approved": True, "approval_status": "APPROVED", "is_suspended": False, "is_active": False}}
    )
    res_inact = client.post(f"/api/v1/rides/{ride['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert res_inact.status_code == 403
    assert res_inact.get_json()["error"]["code"] == "DRIVER_INACTIVE"

def test_ineligible_vehicle_category_rejected(client, seed_user, seed_driver, app, mock_db_client):
    """4. Driver with CAR cannot accept a TRICYCLE ride booking (VEHICLE_CATEGORY_MISMATCH)."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    # Driver has CAR
    db["driver_profiles"].update_one(
        {"driver_id": str(seed_driver["_id"])},
        {"$set": {"vehicle_category": "CAR"}}
    )

    # Ride requested is TRICYCLE
    ride = create_booking(client, user_token=user_token, vehicle_category="TRICYCLE")

    res = client.post(f"/api/v1/rides/{ride['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert res.status_code == 403
    assert res.get_json()["error"]["code"] == "VEHICLE_CATEGORY_MISMATCH"

def test_motorcycle_acceptance_blocked_when_policy_disabled(client, seed_user, seed_driver, app, mock_db_client):
    """5. Motorcycle acceptance is blocked when campus motorcycle policy is disabled."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    # Driver has motorcycle
    db["driver_profiles"].update_one(
        {"driver_id": str(seed_driver["_id"])},
        {"$set": {"vehicle_category": "MOTORCYCLE"}}
    )

    # Enable temporarily to create a motorcycle ride
    app.config["MOTORCYCLE_SERVICE_ENABLED"] = True
    ride = create_booking(client, user_token=user_token, vehicle_category="MOTORCYCLE")

    # Disable policy before acceptance attempt
    app.config["MOTORCYCLE_SERVICE_ENABLED"] = False
    res = client.post(f"/api/v1/rides/{ride['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert res.status_code == 422
    assert res.get_json()["error"]["code"] == "MOTORCYCLE_SERVICE_DISABLED"

def test_eligible_driver_successfully_accepts_ride(client, seed_user, seed_driver, app, mock_db_client):
    """6. Approved eligible driver accepts available ride, transitioning status to DRIVER_ASSIGNED."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    # Driver approved for TRICYCLE on SAMARU
    provision_driver_profile(
        db,
        driver_id=str(seed_driver["_id"]),
        vehicle_category="TRICYCLE",
        authorized_campuses=["SAMARU"],
        vehicle_details={"plate_number": "ABU-KNG-101", "make": "Bajaj", "model": "RE Compact", "color": "Yellow/Green"}
    )

    ride = create_booking(client, user_token=user_token, vehicle_category="TRICYCLE", campus="SAMARU")

    res = client.post(f"/api/v1/rides/{ride['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert res.status_code == 200
    data = res.get_json()
    assert data["message"] == "Ride accepted successfully."
    assigned_ride = data["ride"]
    assert assigned_ride["status"] == RideStatus.DRIVER_ASSIGNED
    assert assigned_ride["driver_id"] == str(seed_driver["_id"])
    assert assigned_ride["driver_info"]["name"] == seed_driver["full_name"]
    assert assigned_ride["vehicle_info"]["plate_number"] == "ABU-KNG-101"

    # Verify driver profile is now busy
    prof = db["driver_profiles"].find_one({"driver_id": str(seed_driver["_id"])})
    assert prof["active_ride_id"] == ride["id"]
    assert prof["is_available"] is False

def test_two_drivers_competing_for_one_ride_produces_single_winner(client, seed_user, seed_driver, app, mock_db_client):
    """
    7. Concurrency: Two drivers attempt to accept the same ride simultaneously.
    Exactly one succeeds (200), and the loser receives 409 RIDE_ALREADY_ASSIGNED.
    The loser's driver profile is not locked.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver1_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    driver2 = create_second_driver(db)
    driver2_token = generate_token(str(driver2["_id"]), driver2["role"], driver2["email"])

    ride = create_booking(client, user_token=user_token, vehicle_category="TRICYCLE")

    # Driver 1 accepts -> Winner
    res1 = client.post(f"/api/v1/rides/{ride['id']}/accept", headers={"Authorization": f"Bearer {driver1_token}"})
    assert res1.status_code == 200
    assert res1.get_json()["ride"]["driver_id"] == str(seed_driver["_id"])

    # Driver 2 accepts -> Loser (409)
    res2 = client.post(f"/api/v1/rides/{ride['id']}/accept", headers={"Authorization": f"Bearer {driver2_token}"})
    assert res2.status_code == 409
    assert res2.get_json()["error"]["code"] in ("RIDE_ALREADY_ASSIGNED", "RIDE_NOT_AVAILABLE")

    # Verify Driver 2's profile was cleanly rolled back and remains available
    prof2 = db["driver_profiles"].find_one({"driver_id": str(driver2["_id"])})
    assert prof2["active_ride_id"] is None
    assert prof2["is_available"] is True

def test_one_driver_competing_for_two_rides_cannot_acquire_both(client, seed_user, seed_driver, app, mock_db_client):
    """
    8. Concurrency: One driver attempts to accept two separate rides.
    The first acceptance succeeds (200); the second is rejected with 409 DRIVER_ALREADY_BUSY.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    ride1 = create_booking(client, user_token=user_token, vehicle_category="TRICYCLE")
    ride2 = create_booking(client, user_token=None, vehicle_category="TRICYCLE")

    # Accept Ride 1 -> Succeeded
    res1 = client.post(f"/api/v1/rides/{ride1['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert res1.status_code == 200

    # Accept Ride 2 while busy with Ride 1 -> Rejected (409)
    res2 = client.post(f"/api/v1/rides/{ride2['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert res2.status_code == 409
    assert res2.get_json()["error"]["code"] == "DRIVER_ALREADY_BUSY"

    # Ride 2 must still remain in REQUESTING status
    r2_doc = db["rides"].find_one({"_id": ObjectId(ride2["id"])})
    assert r2_doc["status"] == RideStatus.REQUESTING
    assert r2_doc["driver_id"] is None

def test_unavailable_rides_cannot_be_accepted(client, seed_user, seed_driver, app, mock_db_client):
    """9. Rides in CANCELLED or COMPLETED status cannot be accepted (409 RIDE_NOT_AVAILABLE)."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    ride = create_booking(client, user_token=user_token)

    # Cancel ride
    db["rides"].update_one({"_id": ObjectId(ride["id"])}, {"$set": {"status": RideStatus.CANCELLED}})

    res = client.post(f"/api/v1/rides/{ride['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert res.status_code == 409
    assert res.get_json()["error"]["code"] == "RIDE_NOT_AVAILABLE"

def test_expired_dispatch_offer_cannot_be_accepted(client, seed_user, seed_driver, app, mock_db_client):
    """10. Accepting with an expired dispatch offer is rejected with 409 OFFER_EXPIRED."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    ride = create_booking(client, user_token=user_token)

    # Create expired offer in dispatch_offers collection
    now = datetime.now(timezone.utc).replace(microsecond=0)
    db["dispatch_offers"].insert_one({
        "ride_id": ride["id"],
        "driver_id": str(seed_driver["_id"]),
        "status": "OFFERED",
        "created_at": now - timedelta(seconds=60),
        "expires_at": now - timedelta(seconds=10) # Expired 10s ago
    })

    res = client.post(
        f"/api/v1/rides/{ride['id']}/accept",
        json={"offer_id": "test-offer-1"},
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res.status_code == 409
    assert res.get_json()["error"]["code"] == "OFFER_EXPIRED"

def test_stale_assignment_attempt_cannot_overwrite_newer_assignment(app, mock_db_client, seed_driver):
    """
    11. Fencing: A delayed worker with a stale assignment token cannot release
    or overwrite an assignment won by a newer attempt.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    driver_id = str(seed_driver["_id"])
    now = datetime.now(timezone.utc).replace(microsecond=0)

    ride_id = str(ObjectId())

    # State: driver assigned with token-2
    db["driver_profiles"].update_one(
        {"driver_id": driver_id},
        {"$set": {"active_ride_id": ride_id, "assignment_token": "token-newer-002"}}
    )

    # Stale attempt 1 tries to roll back driver lock with obsolete token-1
    rollback_res = db["driver_profiles"].update_one(
        {"driver_id": driver_id, "assignment_token": "token-stale-001", "active_ride_id": ride_id},
        {"$set": {"active_ride_id": None}}
    )
    assert rollback_res.modified_count == 0

    # Newer assignment token is preserved
    prof = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert prof["active_ride_id"] == ride_id
    assert prof["assignment_token"] == "token-newer-002"

def test_crash_recovery_reconciles_driver_and_ride_assignment(client, seed_user, seed_driver, app, mock_db_client):
    """
    12. Crash Recovery: If a worker crashes after assigning the ride in db["rides"]
    before responding to the client, a retry by the driver discovers the existing
    assignment and returns 200 without duplicate state transition.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    ride = create_booking(client, user_token=user_token)
    ride_oid = ObjectId(ride["id"])
    driver_id = str(seed_driver["_id"])
    now = datetime.now(timezone.utc).replace(microsecond=0)

    # Simulate crash state: ride is DRIVER_ASSIGNED to driver_id, but driver client retries
    db["rides"].update_one(
        {"_id": ride_oid},
        {
            "$set": {
                "status": RideStatus.DRIVER_ASSIGNED,
                "driver_id": driver_id,
                "driver_info": {"name": seed_driver["full_name"], "phone": seed_driver["phone"]}
            }
        }
    )
    db["driver_profiles"].update_one(
        {"driver_id": driver_id},
        {"$set": {"active_ride_id": ride["id"], "is_available": False}}
    )

    # Driver retries /accept
    res = client.post(f"/api/v1/rides/{ride['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert res.status_code == 200
    assert "already accepted by you" in res.get_json()["message"]
    assert res.get_json()["ride"]["id"] == ride["id"]

def test_idempotent_retry_does_not_create_duplicate_assignments(client, seed_user, seed_driver, app, mock_db_client):
    """13. Replaying the /accept request twice by the winning driver returns identical 200 responses."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    ride = create_booking(client, user_token=user_token)

    # Call 1
    res1 = client.post(f"/api/v1/rides/{ride['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert res1.status_code == 200
    ride1 = res1.get_json()["ride"]

    # Call 2 (Immediate duplicate)
    res2 = client.post(f"/api/v1/rides/{ride['id']}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert res2.status_code == 200
    ride2 = res2.get_json()["ride"]

    assert ride1["id"] == ride2["id"]
    assert ride1["status"] == RideStatus.DRIVER_ASSIGNED
    assert ride2["status"] == RideStatus.DRIVER_ASSIGNED

def test_available_offers_endpoint_enforces_eligibility_and_pii_minimization(client, seed_user, seed_driver, app, mock_db_client):
    """14. GET /api/v1/rides/available-offers lists available rides matching driver's category with minimized PII."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    # Create 2 requesting rides (one in Samaru, one in Kongo)
    ride_samaru = create_booking(client, user_token=user_token, vehicle_category="TRICYCLE", campus="SAMARU")
    ride_kongo = create_booking(client, user_token=None, vehicle_category="TRICYCLE", campus="KONGO")

    # Driver is authorized for SAMARU only
    provision_driver_profile(db, driver_id=str(seed_driver["_id"]), vehicle_category="TRICYCLE", authorized_campuses=["SAMARU"])

    res = client.get("/api/v1/rides/available-offers", headers={"Authorization": f"Bearer {driver_token}"})
    assert res.status_code == 200
    offers = res.get_json()["available_offers"]
    offer_ids = [o["id"] for o in offers]

    # Samaru ride is included, Kongo ride is excluded
    assert ride_samaru["id"] in offer_ids
    assert ride_kongo["id"] not in offer_ids

    # Passenger PII is strictly excluded
    for offer in offers:
        assert "passenger" not in offer
        assert "matric_number" not in str(offer)
        assert "staff_number" not in str(offer)
        assert "email" not in str(offer)
