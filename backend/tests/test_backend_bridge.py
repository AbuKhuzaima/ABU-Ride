"""
ABU Ride - Milestone 4.0.2 Backend Bridge & Contract Integrity Tests
Verifies:
1. Driver profile retrieval with strict data minimization (operational fields only).
2. Role enforcement on driver endpoints (passengers/students forbidden, unauthenticated rejected).
3. Driver availability management (online/offline toggle, eligibility checks).
4. Safety conflict when attempting to go offline while assigned to an active trip.
5. Offer cancellation upon driver going offline.
6. Active ride recovery endpoint (deterministic priority, multi-role recovery, leak prevention).
7. Driver self-acceptance prevention (passenger_id match and normalized phone match).
"""
import pytest
from datetime import datetime, timezone, timedelta
from bson import ObjectId

from app.auth import generate_token, hash_password
from app.services.ride_state import RideStatus

def test_driver_can_retrieve_own_profile(client, seed_driver):
    """Test 1: Authenticated driver can retrieve own operational profile."""
    token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    headers = {"Authorization": f"Bearer {token}"}

    res = client.get("/api/v1/drivers/profile", headers=headers)
    assert res.status_code == 200
    data = res.get_json()
    assert "driver_profile" in data
    prof = data["driver_profile"]
    assert prof["driver_id"] == str(seed_driver["_id"])
    assert prof["approval_status"] == "APPROVED"
    assert prof["is_approved"] is True
    assert prof["is_available"] is True
    assert prof["vehicle_category"] == "TRICYCLE"
    assert prof["vehicle_details"]["plate_number"] == "ABU-KNG-101"
    assert "SAMARU" in prof["authorized_campuses"]

def test_passenger_cannot_access_driver_profile(client, seed_user):
    """Test 2: Passengers/Students cannot access driver profile (403 Forbidden)."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    headers = {"Authorization": f"Bearer {token}"}

    res = client.get("/api/v1/drivers/profile", headers=headers)
    assert res.status_code == 403
    assert res.get_json()["error"]["code"] == "INSUFFICIENT_ROLE_PERMISSIONS"

def test_unauthenticated_request_to_driver_profile_rejected(client):
    """Test 3: Unauthenticated request returns 401 Unauthorized."""
    res = client.get("/api/v1/drivers/profile")
    assert res.status_code == 401
    assert res.get_json()["error"]["code"] == "AUTH_HEADER_MISSING"

def test_driver_profile_excludes_sensitive_kyc_fields(app, client, seed_driver, mock_db_client):
    """Test 4: Strict data minimization - excludes sensitive KYC/admin records."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    # Insert sensitive KYC fields in profile
    db["driver_profiles"].update_one(
        {"driver_id": str(seed_driver["_id"])},
        {"$set": {
            "license_number": "KD-98765432-XYZ",
            "abu_park_permit_no": "PRK-2026-999",
            "approved_by": "admin_security_chief",
            "private_admin_notes": "CONFIDENTIAL: Checked on 2026-10-28",
            "residential_address": "Behind Samaru Police Station"
        }}
    )

    token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    res = client.get("/api/v1/drivers/profile", headers={"Authorization": f"Bearer {token}"})
    assert res.status_code == 200
    prof = res.get_json()["driver_profile"]

    # Verify sensitive KYC fields are omitted
    assert "license_number" not in prof
    assert "abu_park_permit_no" not in prof
    assert "approved_by" not in prof
    assert "private_admin_notes" not in prof
    assert "residential_address" not in prof

def test_missing_driver_profile_returns_404(client, app, mock_db_client):
    """Test 5: Authenticated driver with missing driver_profiles doc returns 404."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    # Insert a user with DRIVER role but without profile
    orphan_driver = {
        "full_name": "Orphan Driver",
        "email": "orphan.driver@abu.edu.ng",
        "phone": "+2348099990001",
        "password_hash": hash_password("Password123!"),
        "role": "DRIVER",
        "is_active": True
    }
    r = db["users"].insert_one(orphan_driver)
    token = generate_token(str(r.inserted_id), "DRIVER", orphan_driver["email"])

    res = client.get("/api/v1/drivers/profile", headers={"Authorization": f"Bearer {token}"})
    assert res.status_code == 404
    assert res.get_json()["error"]["code"] == "DRIVER_PROFILE_NOT_FOUND"

def test_driver_can_toggle_availability_online(client, seed_driver, app, mock_db_client):
    """Test 6: Driver can set is_available: true."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    # Start offline
    db["driver_profiles"].update_one(
        {"driver_id": str(seed_driver["_id"])},
        {"$set": {"is_available": False}}
    )

    token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    res = client.post(
        "/api/v1/drivers/availability",
        headers={"Authorization": f"Bearer {token}"},
        json={"is_available": True}
    )
    assert res.status_code == 200
    data = res.get_json()
    assert data["is_available"] is True

    # DB state verified
    updated = db["driver_profiles"].find_one({"driver_id": str(seed_driver["_id"])})
    assert updated["is_available"] is True

def test_driver_can_toggle_availability_offline_when_idle(client, seed_driver, app, mock_db_client):
    """Test 7: Idle driver can set is_available: false."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    res = client.post(
        "/api/v1/drivers/availability",
        headers={"Authorization": f"Bearer {token}"},
        json={"is_available": False}
    )
    assert res.status_code == 200
    assert res.get_json()["is_available"] is False

    updated = db["driver_profiles"].find_one({"driver_id": str(seed_driver["_id"])})
    assert updated["is_available"] is False

def test_going_offline_cancels_outstanding_dispatch_offers(client, seed_driver, app, mock_db_client):
    """Test 8: Transitioning to offline cancels outstanding OFFERED dispatch offers."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    driver_id = str(seed_driver["_id"])

    # Insert outstanding offer
    now = datetime.now(timezone.utc).replace(microsecond=0)
    db["dispatch_offers"].insert_one({
        "ride_id": str(ObjectId()),
        "driver_id": driver_id,
        "status": "OFFERED",
        "created_at": now,
        "expires_at": now + timedelta(seconds=45)
    })

    token = generate_token(driver_id, seed_driver["role"], seed_driver["email"])
    res = client.post(
        "/api/v1/drivers/availability",
        headers={"Authorization": f"Bearer {token}"},
        json={"is_available": False}
    )
    assert res.status_code == 200

    # Verify offer is cancelled
    offer = db["dispatch_offers"].find_one({"driver_id": driver_id})
    assert offer["status"] == "CANCELLED"
    assert offer["reason"] == "DRIVER_WENT_OFFLINE"

def test_cannot_go_offline_with_active_trip(client, seed_driver, seed_user, app, mock_db_client):
    """Test 9: Driver assigned to an active trip cannot go offline (409 Conflict)."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    driver_id = str(seed_driver["_id"])
    now = datetime.now(timezone.utc).replace(microsecond=0)

    for active_status in [RideStatus.DRIVER_ASSIGNED, RideStatus.DRIVER_ARRIVED, RideStatus.TRIP_IN_PROGRESS]:
        ride_doc = {
            "quote_id": str(ObjectId()),
            "ride_code": f"ABU-TEST-{active_status}",
            "passenger_id": str(seed_user["_id"]),
            "driver_id": driver_id,
            "status": active_status,
            "created_at": now
        }
        r = db["rides"].insert_one(ride_doc)
        db["driver_profiles"].update_one(
            {"driver_id": driver_id},
            {"$set": {"active_ride_id": str(r.inserted_id), "is_available": False}}
        )

        token = generate_token(driver_id, seed_driver["role"], seed_driver["email"])
        res = client.post(
            "/api/v1/drivers/availability",
            headers={"Authorization": f"Bearer {token}"},
            json={"is_available": False}
        )
        assert res.status_code == 409
        assert res.get_json()["error"]["code"] == "CANNOT_GO_OFFLINE_WITH_ACTIVE_RIDE"

        # Cleanup for next status iteration
        db["rides"].delete_one({"_id": r.inserted_id})
        db["driver_profiles"].update_one(
            {"driver_id": driver_id},
            {"$set": {"active_ride_id": None}}
        )

def test_unapproved_or_suspended_driver_cannot_toggle_availability(client, seed_driver, app, mock_db_client):
    """Test 10: Suspended or unapproved driver cannot toggle availability (403 Forbidden)."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    driver_id = str(seed_driver["_id"])
    token = generate_token(driver_id, seed_driver["role"], seed_driver["email"])

    # Suspended driver
    db["driver_profiles"].update_one(
        {"driver_id": driver_id},
        {"$set": {"is_suspended": True}}
    )
    res = client.post(
        "/api/v1/drivers/availability",
        headers={"Authorization": f"Bearer {token}"},
        json={"is_available": True}
    )
    assert res.status_code == 403
    assert res.get_json()["error"]["code"] == "DRIVER_SUSPENDED"

    # Reset and test unapproved driver
    db["driver_profiles"].update_one(
        {"driver_id": driver_id},
        {"$set": {"is_suspended": False, "is_approved": False, "approval_status": "PENDING"}}
    )
    res = client.post(
        "/api/v1/drivers/availability",
        headers={"Authorization": f"Bearer {token}"},
        json={"is_available": True}
    )
    assert res.status_code == 403
    assert res.get_json()["error"]["code"] == "DRIVER_NOT_APPROVED"

def test_driver_availability_malformed_payload(client, seed_driver):
    """Test 11: Malformed payload returns 400 Bad Request."""
    token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    headers = {"Authorization": f"Bearer {token}"}

    # Missing is_available
    res = client.post("/api/v1/drivers/availability", headers=headers, json={})
    assert res.status_code == 400
    assert res.get_json()["error"]["code"] == "INVALID_AVAILABILITY"

    # Non-boolean is_available
    res = client.post("/api/v1/drivers/availability", headers=headers, json={"is_available": "true"})
    assert res.status_code == 400
    assert res.get_json()["error"]["code"] == "INVALID_AVAILABILITY"

def test_passenger_with_active_ride_recovers_active_ride(client, seed_user, app, mock_db_client):
    """Test 12: Passenger can recover active non-terminal ride via GET /api/v1/rides/active."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    passenger_id = str(seed_user["_id"])
    now = datetime.now(timezone.utc).replace(microsecond=0)

    ride_doc = {
        "quote_id": str(ObjectId()),
        "ride_code": "ABU-RIDE-PASS-ACTIVE",
        "passenger_id": passenger_id,
        "passenger_type": "AUTHENTICATED",
        "status": RideStatus.REQUESTING,
        "pickup": {"name": "North Gate", "campus": "SAMARU"},
        "destination": {"name": "Senate Building", "campus": "SAMARU"},
        "vehicle_category": "TRICYCLE",
        "fare": {"total_fare": 200.0, "currency": "NGN"},
        "created_at": now
    }
    r = db["rides"].insert_one(ride_doc)

    token = generate_token(passenger_id, seed_user["role"], seed_user["email"])
    res = client.get("/api/v1/rides/active", headers={"Authorization": f"Bearer {token}"})
    assert res.status_code == 200
    data = res.get_json()
    assert data["active_ride"] is not None
    assert data["active_ride"]["id"] == str(r.inserted_id)
    assert data["active_ride"]["status"] == RideStatus.REQUESTING

def test_driver_with_active_ride_recovers_active_ride(client, seed_driver, seed_user, app, mock_db_client):
    """Test 13: Assigned driver can recover active trip via GET /api/v1/rides/active."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    driver_id = str(seed_driver["_id"])
    now = datetime.now(timezone.utc).replace(microsecond=0)

    ride_doc = {
        "quote_id": str(ObjectId()),
        "ride_code": "ABU-RIDE-DRV-ACTIVE",
        "passenger_id": str(seed_user["_id"]),
        "driver_id": driver_id,
        "status": RideStatus.DRIVER_ASSIGNED,
        "pickup": {"name": "North Gate", "campus": "SAMARU"},
        "destination": {"name": "Senate Building", "campus": "SAMARU"},
        "vehicle_category": "TRICYCLE",
        "fare": {"total_fare": 200.0, "currency": "NGN"},
        "created_at": now
    }
    r = db["rides"].insert_one(ride_doc)

    token = generate_token(driver_id, seed_driver["role"], seed_driver["email"])
    res = client.get("/api/v1/rides/active", headers={"Authorization": f"Bearer {token}"})
    assert res.status_code == 200
    data = res.get_json()
    assert data["active_ride"] is not None
    assert data["active_ride"]["id"] == str(r.inserted_id)
    assert data["active_ride"]["status"] == RideStatus.DRIVER_ASSIGNED

def test_user_with_no_active_ride_returns_null(client, seed_user):
    """Test 14: User without active ride receives {"active_ride": null}."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    res = client.get("/api/v1/rides/active", headers={"Authorization": f"Bearer {token}"})
    assert res.status_code == 200
    data = res.get_json()
    assert data["active_ride"] is None

def test_active_ride_priority_resolution(client, seed_user, app, mock_db_client):
    """Test 15: Deterministic priority: TRIP_IN_PROGRESS > DRIVER_ARRIVED > DRIVER_ASSIGNED > REQUESTING."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    passenger_id = str(seed_user["_id"])
    now = datetime.now(timezone.utc).replace(microsecond=0)

    # Insert REQUESTING ride created more recently
    db["rides"].insert_one({
        "quote_id": str(ObjectId()),
        "ride_code": "ABU-REQ-001",
        "passenger_id": passenger_id,
        "status": RideStatus.REQUESTING,
        "created_at": now
    })
    # Insert TRIP_IN_PROGRESS ride created earlier
    older_in_progress = db["rides"].insert_one({
        "quote_id": str(ObjectId()),
        "ride_code": "ABU-PROG-001",
        "passenger_id": passenger_id,
        "status": RideStatus.TRIP_IN_PROGRESS,
        "created_at": now - timedelta(minutes=10)
    })

    token = generate_token(passenger_id, seed_user["role"], seed_user["email"])
    res = client.get("/api/v1/rides/active", headers={"Authorization": f"Bearer {token}"})
    assert res.status_code == 200
    data = res.get_json()
    # Must pick TRIP_IN_PROGRESS even though created earlier
    assert data["active_ride"]["id"] == str(older_in_progress.inserted_id)
    assert data["active_ride"]["status"] == RideStatus.TRIP_IN_PROGRESS

def test_active_ride_does_not_leak_unrelated_rides(client, seed_user, seed_driver, app, mock_db_client):
    """Test 16: Third-party user cannot see other users' active rides."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    other_passenger_id = str(ObjectId())
    now = datetime.now(timezone.utc).replace(microsecond=0)

    # Ride between other passenger and seed_driver
    db["rides"].insert_one({
        "quote_id": str(ObjectId()),
        "ride_code": "ABU-OTHER-001",
        "passenger_id": other_passenger_id,
        "driver_id": str(seed_driver["_id"]),
        "status": RideStatus.TRIP_IN_PROGRESS,
        "created_at": now
    })

    # seed_user is completely unrelated
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    res = client.get("/api/v1/rides/active", headers={"Authorization": f"Bearer {token}"})
    assert res.status_code == 200
    assert res.get_json()["active_ride"] is None

def test_driver_cannot_accept_own_ride_request(client, seed_driver, app, mock_db_client):
    """Test 17: Driver cannot accept a ride where they are the passenger (403 SELF_ACCEPTANCE_FORBIDDEN)."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    driver_id = str(seed_driver["_id"])
    now = datetime.now(timezone.utc).replace(microsecond=0)

    # Ride requested by driver's own user ID
    ride_doc = {
        "quote_id": str(ObjectId()),
        "ride_code": "ABU-SELF-001",
        "passenger_id": driver_id,
        "passenger_type": "AUTHENTICATED",
        "passenger": {"name": seed_driver["full_name"], "phone": seed_driver["phone"]},
        "status": RideStatus.REQUESTING,
        "vehicle_category": "TRICYCLE",
        "pickup": {"name": "North Gate", "campus": "SAMARU"},
        "destination": {"name": "Senate", "campus": "SAMARU"},
        "created_at": now
    }
    r = db["rides"].insert_one(ride_doc)

    token = generate_token(driver_id, seed_driver["role"], seed_driver["email"])
    res = client.post(
        f"/api/v1/rides/{r.inserted_id}/accept",
        headers={"Authorization": f"Bearer {token}"}
    )
    assert res.status_code == 403
    assert res.get_json()["error"]["code"] == "SELF_ACCEPTANCE_FORBIDDEN"

def test_driver_cannot_accept_ride_with_matching_phone(client, seed_driver, app, mock_db_client):
    """Test 18: Driver cannot accept guest ride with phone matching driver's phone (403 SELF_ACCEPTANCE_FORBIDDEN)."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    driver_id = str(seed_driver["_id"])
    now = datetime.now(timezone.utc).replace(microsecond=0)

    # Guest ride with driver's phone (e.g. Nigerian local 08020000002 vs intl +2348020000002)
    ride_doc = {
        "quote_id": str(ObjectId()),
        "ride_code": "ABU-SELF-PHONE-001",
        "passenger_id": None,
        "passenger_type": "GUEST",
        "passenger": {"name": "Guest Me", "phone": "08020000002"},
        "status": RideStatus.REQUESTING,
        "vehicle_category": "TRICYCLE",
        "pickup": {"name": "North Gate", "campus": "SAMARU"},
        "destination": {"name": "Senate", "campus": "SAMARU"},
        "created_at": now
    }
    r = db["rides"].insert_one(ride_doc)

    token = generate_token(driver_id, seed_driver["role"], seed_driver["email"])
    res = client.post(
        f"/api/v1/rides/{r.inserted_id}/accept",
        headers={"Authorization": f"Bearer {token}"}
    )
    assert res.status_code == 403
    assert res.get_json()["error"]["code"] == "SELF_ACCEPTANCE_FORBIDDEN"
