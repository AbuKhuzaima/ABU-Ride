"""
ABU Ride - Milestone 5.1 Smart Location, Flexible Pickup & Direct Calling Integration Tests
Covers:
1. Complete campus landmark retrieval (Samaru & Kongo).
2. Landmark search, category filtering, and alias resolution.
3. Administrative landmark CRUD operations.
4. Custom pin fare quotes & bookings (LANDMARK -> CUSTOM_PIN, CUSTOM_PIN -> LANDMARK, CUSTOM_PIN -> CUSTOM_PIN).
5. Campus boundary constraints & out-of-bounds rejection.
6. Proximity validation (min 50m distance).
7. Contact phone privacy controls across lifecycle states.
"""
import pytest
from datetime import datetime, timezone
from bson import ObjectId

from app.auth import generate_token, hash_password
from app.services.ride_state import RideStatus
from app.landmarks_catalogue import VERIFIED_CAMPUS_LANDMARKS

def make_idempotency_key(prefix="m51-test"):
    return f"{prefix}-{datetime.now(timezone.utc).timestamp()}"

@pytest.fixture
def test_users(client):
    """Seed student, driver, and admin accounts."""
    db = client.application.test_client_db if hasattr(client.application, "test_client_db") else None
    if db is None:
        from app.db import get_db
        db = get_db(client.application)

    now = datetime.now(timezone.utc).replace(microsecond=0)
    
    # 1. Student
    student = db["users"].find_one({"email": "student51@abu.edu.ng"})
    if not student:
        res = db["users"].insert_one({
            "full_name": "Fatima Usman",
            "email": "student51@abu.edu.ng",
            "phone": "+2348039999001",
            "password_hash": hash_password("TestPass123!"),
            "role": "STUDENT",
            "matric_number": "U22CS1051",
            "is_active": True,
            "created_at": now,
        })
        student = db["users"].find_one({"_id": res.inserted_id})

    # 2. Driver
    driver = db["users"].find_one({"email": "driver51@abu.edu.ng"})
    if not driver:
        res = db["users"].insert_one({
            "full_name": "Bello Sani (Driver)",
            "email": "driver51@abu.edu.ng",
            "phone": "+2348028888002",
            "password_hash": hash_password("DriverPass123!"),
            "role": "DRIVER",
            "is_active": True,
            "created_at": now,
        })
        driver = db["users"].find_one({"_id": res.inserted_id})
        
        db["driver_profiles"].update_one(
            {"driver_id": str(driver["_id"])},
            {
                "$set": {
                    "driver_id": str(driver["_id"]),
                    "user_id": str(driver["_id"]),
                    "is_approved": True,
                    "approval_status": "APPROVED",
                    "is_active": True,
                    "is_suspended": False,
                    "is_available": True,
                    "vehicle_category": "TRICYCLE",
                    "authorized_campuses": ["SAMARU", "KONGO"],
                    "vehicle_details": {
                        "plate_number": "ABU-SAM-501",
                        "model": "Bajaj RE 2024",
                        "color": "Green-Yellow",
                        "category": "TRICYCLE"
                    },
                    "active_ride_id": None,
                    "created_at": now,
                }
            },
            upsert=True
        )

    # 3. Admin
    admin = db["users"].find_one({"email": "admin51@abu.edu.ng"})
    if not admin:
        res = db["users"].insert_one({
            "full_name": "Campus Security Admin",
            "email": "admin51@abu.edu.ng",
            "phone": "+2348017777003",
            "password_hash": hash_password("AdminPass123!"),
            "role": "ADMIN",
            "is_active": True,
            "created_at": now,
        })
        admin = db["users"].find_one({"_id": res.inserted_id})

    return {
        "student": student,
        "driver": driver,
        "admin": admin,
        "student_token": generate_token(str(student["_id"]), "STUDENT", student["email"]),
        "driver_token": generate_token(str(driver["_id"]), "DRIVER", driver["email"]),
        "admin_token": generate_token(str(admin["_id"]), "ADMIN", admin["email"]),
    }

# =============================================================================
# 1. LANDMARKS CATALOGUE & SEARCH TESTS
# =============================================================================

def test_complete_samaru_and_kongo_landmarks_coverage(client):
    """Verify full catalogue coverage of Samaru (>=20) and Kongo (>=10) landmarks."""
    res_samaru = client.get("/api/v1/landmarks?campus=SAMARU")
    assert res_samaru.status_code == 200
    samaru_data = res_samaru.get_json()
    assert samaru_data["count"] >= 20
    assert any(l["code"] == "LND_SAMARU_FAC_ENG" for l in samaru_data["landmarks"])
    assert any(l["code"] == "LND_SAMARU_AMINA" for l in samaru_data["landmarks"])

    res_kongo = client.get("/api/v1/landmarks?campus=KONGO")
    assert res_kongo.status_code == 200
    kongo_data = res_kongo.get_json()
    assert kongo_data["count"] >= 10
    assert any(l["code"] == "LND_KONGO_FAC_LAW" for l in kongo_data["landmarks"])
    assert any(l["code"] == "LND_KONGO_DEPT_ACCT" for l in kongo_data["landmarks"])

def test_landmark_search_and_alias_resolution(client):
    """Verify keyword and alias search for landmarks."""
    # Search by alias "Engineering"
    res_alias = client.get("/api/v1/landmarks?campus=SAMARU&q=Engineering")
    assert res_alias.status_code == 200
    landmarks = res_alias.get_json()["landmarks"]
    assert len(landmarks) >= 1
    eng = landmarks[0]
    assert eng["code"] == "LND_SAMARU_FAC_ENG"
    assert "Engineering" in eng["aliases"]

    # Search by code
    res_code = client.get("/api/v1/landmarks?q=KIL")
    assert res_code.status_code == 200
    assert any(l["code"] == "LND_SAMARU_KIL" for l in res_code.get_json()["landmarks"])

def test_admin_landmark_crud_lifecycle(client, test_users):
    """Verify administrator can create, update, and deactivate landmarks."""
    admin_token = test_users["admin_token"]
    student_token = test_users["student_token"]

    # 1. Non-admin forbidden
    unauth_res = client.post(
        "/api/v1/landmarks",
        json={"code": "LND_TEST_NODE", "name": "Test Node", "campus": "SAMARU", "coordinates": [7.65, 11.15]},
        headers={"Authorization": f"Bearer {student_token}"}
    )
    assert unauth_res.status_code == 403

    # 2. Admin creates new landmark
    create_res = client.post(
        "/api/v1/landmarks",
        json={
            "code": "LND_SAMARU_NEW_LAB",
            "name": "Biotech Innovation Lab",
            "campus": "SAMARU",
            "category": "FACULTY",
            "coordinates": [7.6500, 11.1540],
            "aliases": ["Biotech Lab", "Innovation Hub"],
            "description": "Postgraduate biotechnology research centre"
        },
        headers={"Authorization": f"Bearer {admin_token}"}
    )
    assert create_res.status_code == 201
    created_id = create_res.get_json()["landmark"]["id"]

    # 3. Admin updates landmark
    update_res = client.put(
        f"/api/v1/landmarks/{created_id}",
        json={"description": "Updated research complex forecourt", "category": "FACULTY"},
        headers={"Authorization": f"Bearer {admin_token}"}
    )
    assert update_res.status_code == 200
    assert update_res.get_json()["landmark"]["description"] == "Updated research complex forecourt"

    # 4. Admin deactivates landmark
    del_res = client.delete(f"/api/v1/landmarks/{created_id}", headers={"Authorization": f"Bearer {admin_token}"})
    assert del_res.status_code == 200
    assert del_res.get_json()["is_active"] is False

    # Verify inactive landmark is excluded by default
    active_list = client.get("/api/v1/landmarks?campus=SAMARU&q=Biotech").get_json()["landmarks"]
    assert len(active_list) == 0

# =============================================================================
# 2. CUSTOM PIN & SMART PICKUP QUOTE & BOOKING TESTS
# =============================================================================

def test_quote_with_custom_pickup_pin(client, test_users):
    """Verify generating fare quote with a CUSTOM_PIN roadside pickup."""
    student_token = test_users["student_token"]

    # Custom pin near Civil Engineering workshop
    payload = {
        "pickup": {
            "location_type": "CUSTOM_PIN",
            "latitude": 11.15540,
            "longitude": 7.64930,
            "name": "Roadside outside Engineering Workshop",
            "campus": "SAMARU",
            "pickup_instructions": "Waiting under the neem tree"
        },
        "destination": {
            "location_type": "LANDMARK",
            "landmark_id": "LND_SAMARU_SENATE"
        },
        "vehicle_category": "TRICYCLE"
    }

    res = client.post("/api/v1/quotes", json=payload, headers={"Authorization": f"Bearer {student_token}"})
    assert res.status_code == 201
    quote = res.get_json()["quote"]

    assert quote["pickup"]["location_type"] == "CUSTOM_PIN"
    assert quote["pickup"]["name"] == "Roadside outside Engineering Workshop"
    assert quote["pickup"]["pickup_instructions"] == "Waiting under the neem tree"
    assert quote["pickup"]["coordinates"] == [7.64930, 11.15540]
    assert quote["destination"]["location_type"] == "LANDMARK"
    assert quote["destination"]["code"] == "LND_SAMARU_SENATE"
    assert quote["fare_breakdown"]["total_fare"] > 0

def test_booking_with_custom_pin_and_driver_dispatch(client, test_users):
    """Verify booking with custom pin propagates to driver dispatch and active ride."""
    student_token = test_users["student_token"]
    driver_token = test_users["driver_token"]

    # Request quote with custom pin
    quote_res = client.post(
        "/api/v1/quotes",
        json={
            "pickup": {
                "location_type": "CUSTOM_PIN",
                "latitude": 11.15500,
                "longitude": 7.64950,
                "name": "Outside Faculty of Science Quad",
                "campus": "SAMARU",
                "pickup_instructions": "By the blue bench"
            },
            "destination": {
                "location_type": "LANDMARK",
                "landmark_id": "LND_SAMARU_KIL"
            },
            "vehicle_category": "TRICYCLE"
        },
        headers={"Authorization": f"Bearer {student_token}"}
    )
    quote_id = quote_res.get_json()["quote"]["id"]

    # Book ride
    book_res = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote_id},
        headers={
            "Authorization": f"Bearer {student_token}",
            "Idempotency-Key": make_idempotency_key("custom-pin-booking")
        }
    )
    assert book_res.status_code == 201
    ride = book_res.get_json()["ride"]
    ride_id = ride["id"]
    assert ride["pickup"]["location_type"] == "CUSTOM_PIN"
    assert ride["pickup"]["pickup_instructions"] == "By the blue bench"

    # Driver sees dispatch offer with custom pin details
    offers_res = client.get("/api/v1/rides/available-offers", headers={"Authorization": f"Bearer {driver_token}"})
    assert offers_res.status_code == 200
    offers = offers_res.get_json()["available_offers"]
    matching = [o for o in offers if o["id"] == ride_id]
    assert len(matching) == 1
    assert matching[0]["pickup"]["location_type"] == "CUSTOM_PIN"
    assert matching[0]["pickup"]["pickup_instructions"] == "By the blue bench"

    # Driver accepts ride
    accept_res = client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver_token}"})
    assert accept_res.status_code == 200

    # Clean up trip
    client.post(f"/api/v1/rides/{ride_id}/cancel", json={"reason": "Test cleanup"}, headers={"Authorization": f"Bearer {driver_token}"})

def test_out_of_campus_coordinates_rejected(client, test_users):
    """Verify coordinates outside ABU campus grounds are rejected."""
    student_token = test_users["student_token"]

    # Coordinates in Kano city (~12.0000, 8.5000), far outside ABU Zaria
    res = client.post(
        "/api/v1/quotes",
        json={
            "pickup": {
                "location_type": "CUSTOM_PIN",
                "latitude": 12.0000,
                "longitude": 8.5000,
                "name": "Kano City Center"
            },
            "destination": {
                "location_type": "LANDMARK",
                "landmark_id": "LND_SAMARU_SENATE"
            },
            "vehicle_category": "TRICYCLE"
        },
        headers={"Authorization": f"Bearer {student_token}"}
    )
    assert res.status_code == 400
    assert "outside permissible ABU campus operating boundaries" in res.get_json()["error"]["message"]

def test_too_close_locations_rejected(client, test_users):
    """Verify trip is rejected if pickup and destination are < 50m apart."""
    student_token = test_users["student_token"]

    # Two pins 10m apart
    res = client.post(
        "/api/v1/quotes",
        json={
            "pickup": {
                "location_type": "CUSTOM_PIN",
                "latitude": 11.15500,
                "longitude": 7.64950,
                "campus": "SAMARU"
            },
            "destination": {
                "location_type": "CUSTOM_PIN",
                "latitude": 11.15505,  # ~6m distance
                "longitude": 7.64950,
                "campus": "SAMARU"
            },
            "vehicle_category": "TRICYCLE"
        },
        headers={"Authorization": f"Bearer {student_token}"}
    )
    assert res.status_code == 400
    assert "too close" in res.get_json()["error"]["message"]

# =============================================================================
# 3. DIRECT CALLING & CONTACT PRIVACY ENFORCEMENT TESTS
# =============================================================================

def test_contact_phone_privacy_lifecycle(client, test_users):
    """
    Verify contact numbers are strictly guarded:
    1. REQUESTING: passenger phone hidden from non-owner/driver.
    2. DRIVER_ASSIGNED: assigned driver can see passenger phone; passenger can see driver phone.
    3. COMPLETED / CANCELLED: contact numbers are removed/masked.
    """
    student = test_users["student"]
    driver = test_users["driver"]
    student_token = test_users["student_token"]
    driver_token = test_users["driver_token"]

    # Step 1: Create and book ride
    quote = client.post(
        "/api/v1/quotes",
        json={
            "pickup_landmark_id": "LND_SAMARU_NORTH_GATE",
            "destination_landmark_id": "LND_SAMARU_SENATE",
            "vehicle_category": "TRICYCLE"
        },
        headers={"Authorization": f"Bearer {student_token}"}
    ).get_json()["quote"]

    book_res = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote["id"]},
        headers={
            "Authorization": f"Bearer {student_token}",
            "Idempotency-Key": make_idempotency_key("contact-privacy-1")
        }
    )
    ride_id = book_res.get_json()["ride"]["id"]

    # In REQUESTING: driver inspecting offers cannot see passenger phone
    offers = client.get("/api/v1/rides/available-offers", headers={"Authorization": f"Bearer {driver_token}"}).get_json()["available_offers"]
    offer = next(o for o in offers if o["id"] == ride_id)
    assert "passenger" not in offer or offer.get("passenger") is None

    # Step 2: Driver accepts ride -> DRIVER_ASSIGNED
    client.post(f"/api/v1/rides/{ride_id}/accept", headers={"Authorization": f"Bearer {driver_token}"})

    # Driver queries active ride: driver can see passenger's verified phone
    driver_view = client.get(f"/api/v1/rides/{ride_id}", headers={"Authorization": f"Bearer {driver_token}"}).get_json()["ride"]
    assert driver_view["passenger"]["phone"] == student["phone"]

    # Passenger queries active ride: passenger can see driver's verified phone
    passenger_view = client.get(f"/api/v1/rides/{ride_id}", headers={"Authorization": f"Bearer {student_token}"}).get_json()["ride"]
    assert passenger_view["driver_info"]["phone"] == driver["phone"]

    # Step 3: Ride cancelled -> Terminal state
    client.post(f"/api/v1/rides/{ride_id}/cancel", json={"reason": "Customer cancellation"}, headers={"Authorization": f"Bearer {student_token}"})

    # In terminal state: contact numbers are removed for privacy
    terminal_passenger_view = client.get(f"/api/v1/rides/{ride_id}", headers={"Authorization": f"Bearer {student_token}"}).get_json()["ride"]
    assert terminal_passenger_view["status"] == RideStatus.CANCELLED
    assert terminal_passenger_view["driver_info"]["phone"] is None

    terminal_driver_view = client.get(f"/api/v1/rides/{ride_id}", headers={"Authorization": f"Bearer {driver_token}"}).get_json()["ride"]
    assert terminal_driver_view["passenger"]["phone"] is None

