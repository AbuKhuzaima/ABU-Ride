"""
ABU Ride - Development Simulation & Testing Suite
Validates all dev simulation endpoints, production safety gating,
and simulated ride lifecycle transitions.
"""
from datetime import datetime, timezone
import pytest
from bson import ObjectId
from app.auth import hash_password
from app.services.ride_state import RideStatus


@pytest.fixture
def test_setup(app, mock_db_client):
    """Seeds test student and driver into the test database."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]

    # 1. Student
    student = {
        "full_name": "Aliyu Mohammed",
        "email": "aliyu@abu.edu.ng",
        "phone": "+2348030000001",
        "password_hash": hash_password("SecurePass123!"),
        "role": "STUDENT",
        "matric_number": "U20CS1001",
        "staff_number": None,
        "campus_residence": "Suleiman Hall",
        "is_active": True,
        "created_at": datetime.now(timezone.utc),
    }
    s_res = db["users"].insert_one(student)
    student["_id"] = s_res.inserted_id

    # 2. Driver
    driver = {
        "full_name": "Garba Usman (Driver)",
        "email": "garba.driver@abu.edu.ng",
        "phone": "+2348020000002",
        "password_hash": hash_password("DriverPass123!"),
        "role": "DRIVER",
        "matric_number": None,
        "staff_number": None,
        "is_active": True,
        "created_at": datetime.now(timezone.utc),
    }
    d_res = db["users"].insert_one(driver)
    driver["_id"] = d_res.inserted_id

    # 3. Driver Profile
    profile = {
        "driver_id": str(d_res.inserted_id),
        "is_approved": True,
        "approval_status": "APPROVED",
        "approved_by": "admin",
        "is_active": True,
        "is_suspended": False,
        "is_available": True,
        "intended_available": True,
        "vehicle_category": "TRICYCLE",
        "vehicle_details": {
            "plate_number": "ABU-KNG-101",
            "make": "Bajaj",
            "model": "RE Compact",
            "color": "Yellow/Green"
        },
        "authorized_campuses": ["SAMARU", "KONGO"],
        "active_ride_id": None,
        "created_at": datetime.now(timezone.utc),
    }
    db["driver_profiles"].insert_one(profile)

    return {
        "student": student,
        "driver": driver,
        "profile": profile,
    }


def test_dev_simulation_status(client, test_setup):
    """Verify status endpoint returns ok and identifies test accounts."""
    resp = client.get("/api/v1/dev/simulation/status")
    assert resp.status_code == 200
    data = resp.get_json()
    assert data["status"] == "ok"
    assert data["dev_simulation_enabled"] is True
    assert data["test_student"]["email"] == "aliyu@abu.edu.ng"
    assert data["test_student"]["exists"] is True
    assert data["test_driver"]["email"] == "garba.driver@abu.edu.ng"
    assert data["test_driver"]["exists"] is True


def test_dev_simulation_create_ride_offer(client, test_setup):
    """Verify create-ride-offer creates synthetic ride in REQUESTING state."""
    resp = client.post("/api/v1/dev/simulation/create-ride-offer", json={
        "campus": "SAMARU",
        "vehicle_category": "TRICYCLE",
    })
    assert resp.status_code == 201
    data = resp.get_json()
    assert data["message"] == "Ride offer created and dispatched successfully."
    ride = data["ride"]
    assert ride["id"] is not None
    assert ride["status"] == RideStatus.REQUESTING
    assert ride["vehicle_category"] == "TRICYCLE"
    assert ride["pickup"]["campus"] == "SAMARU"
    assert ride["pickup"]["name"] is not None
    assert ride["destination"]["name"] is not None


def test_full_simulated_ride_lifecycle(client, test_setup):
    """
    Verify complete simulated lifecycle:
    create offer -> driver accept -> driver arrival -> start trip -> complete trip.
    """
    # 1. Create offer
    c_resp = client.post("/api/v1/dev/simulation/create-ride-offer", json={
        "campus": "SAMARU",
        "vehicle_category": "TRICYCLE",
    })
    assert c_resp.status_code == 201
    ride_id = c_resp.get_json()["ride"]["id"]

    # 2. Driver accept
    acc_resp = client.post("/api/v1/dev/simulation/simulate-driver-accept", json={"ride_id": ride_id})
    assert acc_resp.status_code == 200
    acc_ride = acc_resp.get_json()["ride"]
    assert acc_ride["status"] == RideStatus.DRIVER_ASSIGNED
    assert acc_ride["driver_id"] == str(test_setup["driver"]["_id"])
    assert acc_ride["vehicle_info"]["plate_number"] == "ABU-KNG-101"

    # 3. Driver arrival
    arr_resp = client.post("/api/v1/dev/simulation/simulate-driver-arrival", json={"ride_id": ride_id})
    assert arr_resp.status_code == 200
    arr_ride = arr_resp.get_json()["ride"]
    assert arr_ride["status"] == RideStatus.DRIVER_ARRIVED

    # 4. Start trip
    start_resp = client.post("/api/v1/dev/simulation/simulate-start-trip", json={"ride_id": ride_id})
    assert start_resp.status_code == 200
    start_ride = start_resp.get_json()["ride"]
    assert start_ride["status"] == RideStatus.TRIP_IN_PROGRESS

    # 5. Complete trip
    comp_resp = client.post("/api/v1/dev/simulation/simulate-complete-trip", json={"ride_id": ride_id})
    assert comp_resp.status_code == 200
    comp_ride = comp_resp.get_json()["ride"]
    assert comp_ride["status"] == RideStatus.COMPLETED

    # 6. Verify driver profile is unlocked and available
    status_resp = client.get("/api/v1/dev/simulation/status")
    status_data = status_resp.get_json()
    assert status_data["test_driver"]["is_available"] is True
    assert status_data["test_driver"]["active_ride_id"] is None


def test_dev_simulation_reset_test_state(client, test_setup):
    """Verify reset-test-state cancels active rides and unlocks driver."""
    # Create an offer and accept it
    c_resp = client.post("/api/v1/dev/simulation/create-ride-offer", json={})
    ride_id = c_resp.get_json()["ride"]["id"]
    client.post("/api/v1/dev/simulation/simulate-driver-accept", json={"ride_id": ride_id})

    # Reset
    reset_resp = client.post("/api/v1/dev/simulation/reset-test-state")
    assert reset_resp.status_code == 200
    data = reset_resp.get_json()
    assert data["cancelled_rides_count"] >= 1
    assert data["driver_unlocked"] is True

    # Check status
    status_resp = client.get("/api/v1/dev/simulation/status")
    assert status_resp.get_json()["test_driver"]["is_available"] is True


def test_dev_simulation_reset_preserves_real_rides_and_driver_restrictions(
    client, test_setup, mock_db_client, app
):
    """Reset touches only synthetic rides and never grants driver approval."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    student_id = str(test_setup["student"]["_id"])
    driver_id = str(test_setup["driver"]["_id"])

    # Create one synthetic active ride through the supported dev fixture route.
    synthetic_response = client.post(
        "/api/v1/dev/simulation/create-ride-offer", json={}
    )
    assert synthetic_response.status_code == 201
    synthetic_id = synthetic_response.get_json()["ride"]["id"]

    now = datetime.now(timezone.utc).replace(microsecond=0)
    real_ride = {
        "ride_code": "ABU-REAL-RESET",
        "passenger_id": student_id,
        "driver_id": driver_id,
        "status": RideStatus.DRIVER_ASSIGNED,
        "is_active_trip": True,
        "is_synthetic": False,
        "created_at": now,
        "updated_at": now,
    }
    real_ride_id = str(db["rides"].insert_one(real_ride).inserted_id)
    db["driver_profiles"].update_one(
        {"driver_id": driver_id},
        {"$set": {
            "active_ride_id": real_ride_id,
            "is_available": False,
            "intended_available": True,
            "is_approved": False,
            "is_suspended": True,
            "approval_status": "SUSPENDED",
        }},
    )
    db["idempotency_records"].insert_one({
        "caller_key": f"auth:{student_id}", "key": "preserve-real-user-record"
    })

    response = client.post("/api/v1/dev/simulation/reset-test-state")
    assert response.status_code == 200
    assert response.get_json()["cancelled_rides_count"] == 1
    assert response.get_json()["driver_unlocked"] is False

    synthetic_after = db["rides"].find_one({"_id": ObjectId(synthetic_id)})
    real_after = db["rides"].find_one({"_id": ObjectId(real_ride_id)})
    profile_after = db["driver_profiles"].find_one({"driver_id": driver_id})
    idempotency_after = db["idempotency_records"].find_one({
        "caller_key": f"auth:{student_id}", "key": "preserve-real-user-record"
    })

    assert synthetic_after["status"] == RideStatus.CANCELLED
    assert real_after["status"] == RideStatus.DRIVER_ASSIGNED
    assert real_after["is_active_trip"] is True
    assert profile_after["active_ride_id"] == real_ride_id
    assert profile_after["is_available"] is False
    assert profile_after["is_approved"] is False
    assert profile_after["is_suspended"] is True
    assert profile_after["approval_status"] == "SUSPENDED"
    assert idempotency_after is not None


def test_dev_simulation_reset_releases_only_synthetic_ride_lock(
    client, test_setup, mock_db_client, app
):
    """A synthetic lock is cleared while administrative restrictions persist."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    driver_id = str(test_setup["driver"]["_id"])
    created = client.post("/api/v1/dev/simulation/create-ride-offer", json={})
    assert created.status_code == 201
    ride_id = created.get_json()["ride"]["id"]
    accepted = client.post(
        "/api/v1/dev/simulation/simulate-driver-accept", json={"ride_id": ride_id}
    )
    assert accepted.status_code == 200

    db["driver_profiles"].update_one(
        {"driver_id": driver_id},
        {"$set": {
            "intended_available": True,
            "is_approved": False,
            "is_suspended": True,
            "approval_status": "SUSPENDED",
        }},
    )
    response = client.post("/api/v1/dev/simulation/reset-test-state")

    profile = db["driver_profiles"].find_one({"driver_id": driver_id})
    assert response.status_code == 200
    assert response.get_json()["driver_unlocked"] is True
    assert profile["active_ride_id"] is None
    assert profile["is_available"] is False
    assert profile["intended_available"] is True
    assert profile["is_approved"] is False
    assert profile["is_suspended"] is True
    assert profile["approval_status"] == "SUSPENDED"


def test_dev_simulation_safeguard_fails_closed_in_production(mock_db_client):
    """Verify simulation routes return 404 or 403 when in production."""
    from app import create_app
    isolated_db = getattr(mock_db_client, "test_db_name", "prod_test")
    prod_app = create_app("production", custom_client=mock_db_client, custom_db_name=isolated_db)
    prod_client = prod_app.test_client()

    resp = prod_client.get("/api/v1/dev/simulation/status")
    assert resp.status_code in (403, 404)

    post_resp = prod_client.post("/api/v1/dev/simulation/create-ride-offer", json={})
    assert post_resp.status_code in (403, 404)


def test_dev_simulation_rejects_non_synthetic_ride(client, test_setup, mock_db_client, app):
    """
    Security verification (Milestone 5.3):
    Simulation endpoints operate strictly on explicitly synthetic rides (is_synthetic=True).
    Never treats a test-account email address alone as authorization.
    Even a ride booked by the test student aliyu@abu.edu.ng cannot be manipulated via simulation
    unless it carries is_synthetic=True.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    now = datetime.now(timezone.utc).replace(microsecond=0)

    # 1. Genuine ride from unrelated student
    real_ride = {
        "ride_code": "ABU-REAL01",
        "quote_id": "quote_real_001",
        "passenger_id": "genuine_student_999",
        "passenger_type": "AUTHENTICATED",
        "passenger": {"name": "Real Student", "phone": "+2348000000999"},
        "status": RideStatus.REQUESTING,
        "is_active_trip": True,
        "is_synthetic": False,
        "created_at": now,
        "updated_at": now,
    }
    res = db["rides"].insert_one(real_ride)
    real_ride_id = str(res.inserted_id)

    resp = client.post("/api/v1/dev/simulation/simulate-driver-accept", json={"ride_id": real_ride_id})
    assert resp.status_code == 403
    assert resp.get_json()["error"]["code"] == "SIMULATION_NON_SYNTHETIC_RIDE_FORBIDDEN"

    # 2. Genuine ride booked by test student (not marked synthetic)
    student_id = str(test_setup["student"]["_id"])
    test_student_real_ride = {
        "ride_code": "ABU-STU01",
        "quote_id": "quote_real_002",
        "passenger_id": student_id,
        "passenger_type": "AUTHENTICATED",
        "passenger": {"name": "Aliyu Mohammed", "phone": "+2348030000001"},
        "status": RideStatus.REQUESTING,
        "is_active_trip": True,
        # is_synthetic omitted/False
        "created_at": now,
        "updated_at": now,
    }
    res2 = db["rides"].insert_one(test_student_real_ride)
    stu_ride_id = str(res2.inserted_id)

    resp2 = client.post("/api/v1/dev/simulation/simulate-driver-accept", json={"ride_id": stu_ride_id})
    assert resp2.status_code == 403
    assert resp2.get_json()["error"]["code"] == "SIMULATION_NON_SYNTHETIC_RIDE_FORBIDDEN"
