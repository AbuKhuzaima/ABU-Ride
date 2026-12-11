"""
ABU Ride - Milestone 5.3: Passenger & Driver Experience Completion Test Suite
Tests:
- Passenger and driver ride history with pagination and authorization.
- Driver earnings summary with completed trip fare aggregation.
- Post-trip rating submission, validation, duplicate prevention, and driver profile aggregation.
- Profile management with permitted safe editing and strict role escalation prevention.
"""
from datetime import datetime, timezone, timedelta
import pytest
from bson import ObjectId
from app.auth import hash_password, generate_token
from app.services.ride_state import RideStatus


@pytest.fixture
def m53_fixture(app, mock_db_client):
    """Seed test passenger, second passenger, and approved driver with rides."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    now = datetime.now(timezone.utc).replace(microsecond=0)

    # 1. Primary Student Passenger
    student_res = db["users"].insert_one({
        "full_name": "Aliyu Mohammed",
        "email": "aliyu@abu.edu.ng",
        "phone": "+2348030000001",
        "password_hash": hash_password("SecurePass123!"),
        "role": "STUDENT",
        "matric_number": "U20CS1001",
        "campus_residence": "Suleiman Hall",
        "department": "Computer Science",
        "is_active": True,
        "created_at": now,
    })
    student_id = str(student_res.inserted_id)

    # 2. Second Student Passenger (for isolation test)
    other_student_res = db["users"].insert_one({
        "full_name": "Fatima Bello",
        "email": "fatima@abu.edu.ng",
        "phone": "+2348030000002",
        "password_hash": hash_password("SecurePass123!"),
        "role": "STUDENT",
        "matric_number": "U20CS1002",
        "campus_residence": "Queen Amina Hall",
        "department": "Biochemistry",
        "is_active": True,
        "created_at": now,
    })
    other_student_id = str(other_student_res.inserted_id)

    # 3. Approved Driver
    driver_res = db["users"].insert_one({
        "full_name": "Garba Usman (Driver)",
        "email": "garba.driver@abu.edu.ng",
        "phone": "+2348020000003",
        "password_hash": hash_password("DriverPass123!"),
        "role": "DRIVER",
        "is_active": True,
        "created_at": now,
    })
    driver_id = str(driver_res.inserted_id)

    db["driver_profiles"].insert_one({
        "driver_id": driver_id,
        "is_approved": True,
        "approval_status": "APPROVED",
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
        "rating_average": None,
        "rating_count": 0,
        "created_at": now,
    })

    # 4. Completed Ride for Student & Driver (earlier today)
    ride_completed = {
        "ride_code": "ABU-CMP01",
        "quote_id": "quote_cmp_001",
        "passenger_id": student_id,
        "passenger_type": "AUTHENTICATED",
        "passenger": {"name": "Aliyu Mohammed", "phone": "+2348030000001"},
        "driver_id": driver_id,
        "driver_info": {"name": "Garba Usman", "phone": "+2348020000003"},
        "vehicle_info": {"plate_number": "ABU-KNG-101", "vehicle_category": "TRICYCLE"},
        "pickup": {"name": "Senate Building", "campus": "SAMARU", "coordinates": [7.6524, 11.1523]},
        "destination": {"name": "Kashim Ibrahim Library", "campus": "SAMARU", "coordinates": [7.6508, 11.1539]},
        "vehicle_category": "TRICYCLE",
        "fare": 300.0,
        "status": RideStatus.COMPLETED,
        "is_active_trip": False,
        "created_at": now - timedelta(hours=2),
        "completed_at": now - timedelta(hours=1, minutes=45),
        "updated_at": now - timedelta(hours=1, minutes=45),
    }
    r_res = db["rides"].insert_one(ride_completed)
    completed_ride_id = str(r_res.inserted_id)

    # 5. Cancelled Ride for Student
    ride_cancelled = {
        "ride_code": "ABU-CAN01",
        "quote_id": "quote_can_001",
        "passenger_id": student_id,
        "passenger_type": "AUTHENTICATED",
        "passenger": {"name": "Aliyu Mohammed", "phone": "+2348030000001"},
        "pickup": {"name": "Main Gate", "campus": "SAMARU"},
        "destination": {"name": "Faculty of Arts", "campus": "SAMARU"},
        "vehicle_category": "TRICYCLE",
        "fare": 250.0,
        "status": RideStatus.CANCELLED,
        "is_active_trip": False,
        "cancelled_at": now - timedelta(hours=3),
        "created_at": now - timedelta(hours=3, minutes=10),
        "updated_at": now - timedelta(hours=3),
    }
    db["rides"].insert_one(ride_cancelled)

    # 6. Ride for Other Student (Fatima)
    other_ride = {
        "ride_code": "ABU-FAT01",
        "quote_id": "quote_fat_001",
        "passenger_id": other_student_id,
        "passenger_type": "AUTHENTICATED",
        "passenger": {"name": "Fatima Bello", "phone": "+2348030000002"},
        "pickup": {"name": "Queen Amina Hall", "campus": "SAMARU"},
        "destination": {"name": "Faculty of Science", "campus": "SAMARU"},
        "vehicle_category": "TRICYCLE",
        "fare": 350.0,
        "status": RideStatus.COMPLETED,
        "is_active_trip": False,
        "created_at": now - timedelta(hours=1),
        "completed_at": now - timedelta(minutes=30),
        "updated_at": now - timedelta(minutes=30),
    }
    db["rides"].insert_one(other_ride)

    student_token = generate_token(user_id=student_id, role="STUDENT", email="aliyu@abu.edu.ng")
    other_student_token = generate_token(user_id=other_student_id, role="STUDENT", email="fatima@abu.edu.ng")
    driver_token = generate_token(user_id=driver_id, role="DRIVER", email="garba.driver@abu.edu.ng")

    return {
        "student_id": student_id,
        "student_token": student_token,
        "other_student_id": other_student_id,
        "other_student_token": other_student_token,
        "driver_id": driver_id,
        "driver_token": driver_token,
        "completed_ride_id": completed_ride_id,
    }


def test_passenger_ride_history_isolation(client, m53_fixture):
    """Verify passenger sees only their own rides (completed & cancelled) and not others."""
    headers = {"Authorization": f"Bearer {m53_fixture['student_token']}"}
    resp = client.get("/api/v1/rides/history", headers=headers)
    assert resp.status_code == 200

    data = resp.get_json()
    rides = data["rides"]
    assert len(rides) == 2  # Completed + Cancelled
    assert data["total_count"] == 2

    ride_codes = [r["ride_code"] for r in rides]
    assert "ABU-CMP01" in ride_codes
    assert "ABU-CAN01" in ride_codes
    assert "ABU-FAT01" not in ride_codes  # Other student's ride excluded!

    # Verify fields on completed entry
    completed = next(r for r in rides if r["ride_code"] == "ABU-CMP01")
    assert completed["pickup"]["name"] == "Senate Building"
    assert completed["destination"]["name"] == "Kashim Ibrahim Library"
    assert completed["vehicle_category"] == "TRICYCLE"
    assert completed["fare"] == 300.0
    assert completed["status"] == "COMPLETED"


def test_driver_trip_history(client, m53_fixture):
    """Verify driver sees their assigned completed trips when role=DRIVER."""
    headers = {"Authorization": f"Bearer {m53_fixture['driver_token']}"}
    resp = client.get("/api/v1/rides/history?role=DRIVER", headers=headers)
    assert resp.status_code == 200

    data = resp.get_json()
    assert len(data["rides"]) == 1
    assert data["rides"][0]["ride_code"] == "ABU-CMP01"


def test_student_cannot_access_driver_history(client, m53_fixture):
    """Verify student role cannot request driver history."""
    headers = {"Authorization": f"Bearer {m53_fixture['student_token']}"}
    resp = client.get("/api/v1/rides/history?role=DRIVER", headers=headers)
    assert resp.status_code == 403
    assert resp.get_json()["error"]["code"] == "DRIVER_ROLE_REQUIRED"


def test_driver_earnings_summary(client, m53_fixture):
    """Verify driver earnings summary reflects persisted completed trips."""
    headers = {"Authorization": f"Bearer {m53_fixture['driver_token']}"}
    resp = client.get("/api/v1/drivers/earnings", headers=headers)
    assert resp.status_code == 200

    data = resp.get_json()
    assert data["total_completed_trips"] == 1
    assert data["total_gross_fares"] == 300.0
    assert data["today_completed_trips"] == 1
    assert data["today_gross_fares"] == 300.0
    assert data["currency"] == "NGN"
    assert data["label"] == "Gross Recorded Fares"


def test_driver_earnings_reads_fare_breakdown(client, m53_fixture, mock_db_client, app):
    db = mock_db_client[app.config['MONGO_DB_NAME']]
    db.rides.update_one({'_id': ObjectId(m53_fixture['completed_ride_id'])},
                        {'$set': {'fare': {'total_fare': 240.0, 'currency': 'NGN'}}})
    response = client.get('/api/v1/drivers/earnings',
                          headers={'Authorization': 'Bearer ' + m53_fixture['driver_token']})
    assert response.status_code == 200
    assert response.get_json()['total_gross_fares'] == 240.0
    assert response.get_json()['today_gross_fares'] == 240.0


def test_post_trip_rating_success_and_driver_aggregation(client, m53_fixture, mock_db_client, app):
    """Verify passenger can rate a completed ride, driver average updates, and duplicate is rejected."""
    headers = {"Authorization": f"Bearer {m53_fixture['student_token']}"}
    ride_id = m53_fixture["completed_ride_id"]

    # 1. Submit 5-star rating
    resp = client.post(
        f"/api/v1/rides/{ride_id}/rating",
        headers=headers,
        json={"stars": 5, "feedback": "Excellent, on-time campus ride!"}
    )
    assert resp.status_code == 201
    assert resp.get_json()["rating"]["stars"] == 5

    # 2. Duplicate submission must fail with 409 Conflict
    dup_resp = client.post(
        f"/api/v1/rides/{ride_id}/rating",
        headers=headers,
        json={"stars": 4, "feedback": "Duplicate"}
    )
    assert dup_resp.status_code == 409
    assert dup_resp.get_json()["error"]["code"] == "RIDE_ALREADY_RATED"

    # 3. Verify driver profile aggregated average
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    profile = db["driver_profiles"].find_one({"driver_id": m53_fixture["driver_id"]})
    assert profile["rating_average"] == 5.0
    assert profile["rating_count"] == 1

    # 4. Verify rating is reflected in ride history
    hist_resp = client.get("/api/v1/rides/history", headers=headers)
    completed_ride = next(r for r in hist_resp.get_json()["rides"] if r["id"] == ride_id)
    assert completed_ride["rating"] is not None
    assert completed_ride["rating"]["stars"] == 5


def test_post_trip_rating_validation(client, m53_fixture):
    """Verify invalid star ratings (<1 or >5 or non-integer) are rejected."""
    headers = {"Authorization": f"Bearer {m53_fixture['student_token']}"}
    ride_id = m53_fixture["completed_ride_id"]

    for bad_stars in [0, 6, -1, 3.5, "five"]:
        resp = client.post(
            f"/api/v1/rides/{ride_id}/rating",
            headers=headers,
            json={"stars": bad_stars}
        )
        assert resp.status_code == 400


def test_cannot_rate_cancelled_ride(client, m53_fixture, mock_db_client, app):
    """Verify passenger cannot rate a cancelled or incomplete ride."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    can_ride = db["rides"].find_one({"ride_code": "ABU-CAN01"})
    headers = {"Authorization": f"Bearer {m53_fixture['student_token']}"}

    resp = client.post(
        f"/api/v1/rides/{str(can_ride['_id'])}/rating",
        headers=headers,
        json={"stars": 4}
    )
    assert resp.status_code == 409
    assert resp.get_json()["error"]["code"] == "CANNOT_RATE_INCOMPLETE_RIDE"


def test_profile_update_safe_fields_persist(client, m53_fixture):
    """Verify safe profile editing (full_name, campus_residence, department) persists."""
    headers = {"Authorization": f"Bearer {m53_fixture['student_token']}"}

    update_payload = {
        "full_name": "Aliyu M. Garba",
        "campus_residence": "Danfodio Hall Block B",
        "department": "Software Engineering",
    }
    resp = client.patch("/api/v1/auth/me", headers=headers, json=update_payload)
    assert resp.status_code == 200

    user = resp.get_json()["user"]
    assert user["full_name"] == "Aliyu M. Garba"
    assert user["campus_residence"] == "Danfodio Hall Block B"
    assert user["department"] == "Software Engineering"

    # Verify with subsequent GET /me
    get_resp = client.get("/api/v1/auth/me", headers=headers)
    assert get_resp.status_code == 200
    assert get_resp.get_json()["user"]["full_name"] == "Aliyu M. Garba"


def test_profile_update_forbids_role_escalation_and_immutable_fields(client, m53_fixture):
    """Security verification: Users cannot self-escalate role or alter phone/matric numbers."""
    headers = {"Authorization": f"Bearer {m53_fixture['student_token']}"}

    for forbidden_payload in [
        {"role": "DRIVER"},
        {"role": "ADMIN"},
        {"phone": "+2348099999999"},
        {"matric_number": "U99ADMIN001"},
        {"email": "hacker@abu.edu.ng"},
    ]:
        resp = client.patch("/api/v1/auth/me", headers=headers, json=forbidden_payload)
        assert resp.status_code == 403
        assert resp.get_json()["error"]["code"] == "IMMUTABLE_PROFILE_FIELD"

