"""
Independent Runtime Verification Script for ABU Ride Milestone 1 & 2
Directly exercises application factory, database connection logic,
authentication, landmark discovery, route providers, and fare quoting.
"""
import os
import sys
import json
import uuid
from datetime import datetime, timezone, timedelta
import jwt
import mongomock
from bson import ObjectId

from app import create_app
from app.db import check_db_health, init_db, get_db
from app.services.routing import MockRouteProvider

def run_verification():
    print("=" * 70)
    print(">>> ABU RIDE MILESTONE 1 & 2: INDEPENDENT RUNTIME VERIFICATION")
    print("=" * 70)

    # 1. Verification of Factory Initialization & Landmark Seeding
    print("\n[Check 1] Verifying Flask Application Factory & Landmark Seeding...")
    real_uri = os.getenv("TEST_MONGO_URI")
    db_mode = "MOCK (mongomock)"
    custom_client = None
    custom_db_name = None

    if real_uri:
        from pymongo import MongoClient
        isolated_db_name = f"abu_ride_verify_{uuid.uuid4().hex[:8]}"
        client_instance = MongoClient(real_uri, serverSelectionTimeoutMS=3000)
        client_instance.admin.command("ping")
        custom_client = client_instance
        custom_db_name = isolated_db_name
        db_mode = f"REAL MONGODB ({real_uri}) -> DB: {isolated_db_name}"
        print(f"  -> Database Mode: {db_mode}")
    else:
        custom_client = mongomock.MongoClient()
        print(f"  -> Database Mode: {db_mode}")

    try:
        _execute_checks(custom_client, custom_db_name)
    finally:
        if real_uri and custom_client and custom_db_name:
            if custom_db_name.startswith("abu_ride_verify_") and custom_db_name not in ("abu_ride", "admin", "config", "local"):
                print(f"\n[Teardown] Dropping isolated runtime verification database: {custom_db_name}...")
                custom_client.drop_database(custom_db_name)
            custom_client.close()

    print("\n" + "=" * 70)
    print("[SUCCESS] ALL MILESTONE 1, 2, 3A, 3B.1, AND 3B.2 RUNTIME CHECKS PASSED SUCCESSFULLY!")
    print("=" * 70)

def _execute_checks(custom_client, custom_db_name):
    app = create_app("testing", custom_client=custom_client, custom_db_name=custom_db_name)
    client = app.test_client()
    print("  -> Application successfully initialized.")
    print(f"  -> App Name: {app.config.get('APP_NAME')}")
    print(f"  -> Testing Mode: {app.config.get('TESTING')}")
    print(f"  -> Database Name: {app.config.get('MONGO_DB_NAME')}")

    # 2. Health Endpoint Verification
    print("\n[Check 2] Verifying GET /api/v1/health...")
    res = client.get("/api/v1/health")
    assert res.status_code == 200, f"Expected 200, got {res.status_code}"
    health_data = res.get_json()
    print(f"  -> HTTP Status: {res.status_code}")
    print(f"  -> Health Payload: {json.dumps(health_data, indent=2)}")

    # 3. Landmarks Discovery
    print("\n[Check 3] Verifying GET /api/v1/landmarks...")
    res_lm = client.get("/api/v1/landmarks")
    assert res_lm.status_code == 200
    lm_data = res_lm.get_json()
    print(f"  -> Total Seeded Landmarks: {lm_data['count']}")
    assert lm_data["count"] >= 8

    # Filter Samaru
    res_samaru = client.get("/api/v1/landmarks?campus=samaru")
    assert res_samaru.status_code == 200
    print(f"  -> Samaru Landmarks Count: {res_samaru.get_json()['count']}")

    # Filter Kongo
    res_kongo = client.get("/api/v1/landmarks?campus=kongo")
    assert res_kongo.status_code == 200
    print(f"  -> Kongo Landmarks Count: {res_kongo.get_json()['count']}")

    # 4. Student Registration & Authentication
    print("\n[Check 4] Verifying Authentication Flow...")
    student_payload = {
        "full_name": "Test Student Verification",
        "email": "test.verify.student@abu.edu.ng",
        "phone": "08012345678",
        "password": "DisposablePass123!",
        "role": "STUDENT",
        "matric_number": "U23CS7777",
        "campus_residence": "Danfodio Hall"
    }
    res_reg = client.post("/api/v1/auth/register", json=student_payload)
    assert res_reg.status_code == 201
    
    res_login = client.post("/api/v1/auth/login", json={
        "identifier": "test.verify.student@abu.edu.ng",
        "password": "DisposablePass123!"
    })
    assert res_login.status_code == 200
    token = res_login.get_json()["access_token"]
    print("  -> Student account registered and authenticated with JWT access token.")

    # 5. Fare Quoting with Mock Route Provider
    print("\n[Check 5] Verifying POST /api/v1/quotes (Tricycle Category)...")
    with app.app_context():
        # Inject deterministic mock provider: 1800m (1.8km), 360s (6 min)
        from unittest.mock import patch
        mock_provider = MockRouteProvider(fixed_distance=1800, fixed_duration=360)
        
        with patch("app.routes.quotes.get_routing_provider", return_value=mock_provider):
            quote_payload = {
                "pickup_code": "LND_SAMARU_NORTH_GATE",
                "destination_code": "LND_SAMARU_SENATE",
                "vehicle_category": "TRICYCLE"
            }
            res_quote = client.post(
                "/api/v1/quotes",
                json=quote_payload,
                headers={"Authorization": f"Bearer {token}"}
            )
            assert res_quote.status_code == 201, f"Expected 201, got {res_quote.status_code}: {res_quote.get_data(as_text=True)}"
            q = res_quote.get_json()["quote"]
            print(f"  -> Quote ID: {q['id']}")
            print(f"  -> Category: {q['vehicle_category']}")
            print(f"  -> Road Distance: {q['distance_meters']}m | Duration: {q['duration_seconds']}s")
            print(f"  -> Fare Breakdown: {json.dumps(q['fare_breakdown'], indent=2)}")
            print(f"  -> Price Lock Hash: {q['price_lock_hash']}")
            assert q["fare_breakdown"]["total_fare"] == 250.0

            # 6. Motorcycle Policy Restriction Verification
            print("\n[Check 6] Verifying Motorcycle Policy Restriction...")
            res_moto = client.post("/api/v1/quotes", json={
                "pickup_code": "LND_SAMARU_NORTH_GATE",
                "destination_code": "LND_SAMARU_SENATE",
                "vehicle_category": "MOTORCYCLE"
            })
            assert res_moto.status_code == 422
            print(f"  -> Motorcycle Quote: Rebuffed with 422 ({res_moto.get_json()['error']['code']})")

            # 7. Quote Retrieval & Integrity Verification
            print("\n[Check 7] Verifying GET /api/v1/quotes/<id> (Integrity Check)...")
            res_get_quote = client.get(f"/api/v1/quotes/{q['id']}", headers={"Authorization": f"Bearer {token}"})
            assert res_get_quote.status_code == 200
            print("  -> Retrieved quote verified against cryptographic price lock hash.")

            # 8. Ride Booking Creation Verification (Milestone 3A)
            print("\n[Check 8] Verifying POST /api/v1/rides/book (Ride Creation from Quote)...")
            idemp_key = "idemp-runtime-check-20261028-1"
            book_payload = {
                "quote_id": q["id"],
                "notes": "Pickup at Samaru North Gate entrance"
            }
            res_book = client.post(
                "/api/v1/rides/book",
                json=book_payload,
                headers={
                    "Authorization": f"Bearer {token}",
                    "Idempotency-Key": idemp_key
                }
            )
            assert res_book.status_code == 201, f"Expected 201, got {res_book.status_code}: {res_book.get_data(as_text=True)}"
            ride = res_book.get_json()["ride"]
            print(f"  -> Ride Created ID: {ride['id']}")
            print(f"  -> Ride Code: {ride['ride_code']}")
            print(f"  -> Status: {ride['status']}")
            print(f"  -> Passenger: {ride['passenger']['name']} ({ride['passenger_type']})")
            print(f"  -> Vehicle Category: {ride['vehicle_category']}")
            print(f"  -> Fare: {ride['fare']['total_fare']} NGN")

            # 9. Idempotent Retry & Quote Reuse Verification
            print("\n[Check 9] Verifying Idempotent Retry & Quote Reuse Prevention...")
            # Replay with same key -> identical ride
            res_retry = client.post(
                "/api/v1/rides/book",
                json=book_payload,
                headers={
                    "Authorization": f"Bearer {token}",
                    "Idempotency-Key": idemp_key
                }
            )
            assert res_retry.status_code == 201
            assert res_retry.get_json()["ride"]["id"] == ride["id"]
            print("  -> Idempotent replay: Returned original ride booking seamlessly.")

            # Reuse consumed quote with different key -> 409 Quote Already Consumed
            res_reuse = client.post(
                "/api/v1/rides/book",
                json=book_payload,
                headers={
                    "Authorization": f"Bearer {token}",
                    "Idempotency-Key": "idemp-runtime-check-20261028-2"
                }
            )
            assert res_reuse.status_code == 409
            assert res_reuse.get_json()["error"]["code"] == "QUOTE_ALREADY_CONSUMED"
            print("  -> Quote reuse prevention: Second booking rejected with 409 (QUOTE_ALREADY_CONSUMED).")

            # 10. Driver Provisioning & Administrative Vetting
            print("\n[Check 10] Verifying Driver Provisioning & Administrative Vetting...")
            from app.services.driver_eligibility import provision_driver_profile, check_driver_eligibility
            from app.auth import hash_password, generate_token

            db = get_db(app)

            # Create driver user
            driver_user = {
                "full_name": "Garba Danladi (Driver)",
                "email": "garba.danladi@abu.edu.ng",
                "phone": "+2348029990001",
                "password_hash": hash_password("DriverPass123!"),
                "role": "DRIVER",
                "matric_number": None,
                "staff_number": None,
                "is_active": True,
            }
            res_d = db["users"].insert_one(driver_user)
            driver_user_id = str(res_d.inserted_id)

            # Provision driver profile (Vetted, TRICYCLE, SAMARU)
            provision_driver_profile(
                db,
                driver_id=driver_user_id,
                vehicle_category="TRICYCLE",
                authorized_campuses=["SAMARU"],
                vehicle_details={
                    "plate_number": "ABU-SMR-204",
                    "make": "TVS",
                    "model": "King Deluxe",
                    "color": "Green"
                }
            )
            driver_token = generate_token(driver_user_id, "DRIVER", driver_user["email"])
            is_eligible, reason, profile = check_driver_eligibility(db, driver_user_id, campus="SAMARU", vehicle_category="TRICYCLE", config=app.config)
            assert is_eligible is True, f"Driver eligibility check failed: {reason}"
            print(f"  -> Driver {driver_user['full_name']} administratively approved: status={profile['approval_status']}, category={profile['vehicle_category']}")

            # 11. Discovery via Available Offers Endpoint with PII Minimization
            print("\n[Check 11] Verifying GET /api/v1/rides/available-offers...")
            res_offers = client.get(
                "/api/v1/rides/available-offers",
                headers={"Authorization": f"Bearer {driver_token}"}
            )
            assert res_offers.status_code == 200, f"Expected 200, got {res_offers.status_code}: {res_offers.get_data(as_text=True)}"
            offers_data = res_offers.get_json()
            assert offers_data["count"] >= 1
            offered_ride = offers_data["available_offers"][0]
            assert "matric_number" not in str(offered_ride)
            assert "staff_number" not in str(offered_ride)
            print(f"  -> Found {offers_data['count']} available offer(s). Verified passenger PII minimization.")

            # 12. Atomic Ride Acceptance & Concurrency Lock
            print("\n[Check 12] Verifying POST /api/v1/rides/<ride_id>/accept...")
            res_accept = client.post(
                f"/api/v1/rides/{ride['id']}/accept",
                headers={"Authorization": f"Bearer {driver_token}"}
            )
            assert res_accept.status_code == 200, f"Expected 200, got {res_accept.status_code}: {res_accept.get_data(as_text=True)}"
            accepted_data = res_accept.get_json()
            assert accepted_data["ride"]["status"] == "DRIVER_ASSIGNED"
            assert accepted_data["ride"]["driver_id"] == driver_user_id
            print(f"  -> Ride successfully transitioned to DRIVER_ASSIGNED.")
            print(f"  -> Assigned Driver: {accepted_data['ride']['driver_info']['name']}")
            print(f"  -> Vehicle Plate: {accepted_data['ride']['vehicle_info']['plate_number']}")

            # Verify driver profile busy lock
            driver_prof = db["driver_profiles"].find_one({"driver_id": driver_user_id})
            assert driver_prof["active_ride_id"] == ride["id"]
            assert driver_prof["is_available"] is False
            print("  -> Driver concurrency lock verified in driver_profiles (active_ride_id locked).")

            # Verify duplicate acceptance attempt by already busy driver
            res_busy = client.post(
                f"/api/v1/rides/{ride['id']}/accept",
                headers={"Authorization": f"Bearer {driver_token}"}
            )
            assert res_busy.status_code == 200 # Idempotent replay
            print("  -> Idempotent replay by same assigned driver returns 200 successfully.")

            # 13. GPS Telemetry Ingestion
            print("\n[Check 13] Verifying POST /api/v1/drivers/location...")
            now_ts = datetime.now(timezone.utc).isoformat()
            res_loc = client.post(
                "/api/v1/drivers/location",
                json={
                    "latitude": 11.15785,
                    "longitude": 7.64812,
                    "heading": 180.0,
                    "speed": 22.0,
                    "timestamp": now_ts
                },
                headers={"Authorization": f"Bearer {driver_token}"}
            )
            assert res_loc.status_code == 200, f"Expected 200, got {res_loc.status_code}: {res_loc.get_data(as_text=True)}"
            print("  -> Driver telemetry ingested: latitude=11.15785, longitude=7.64812")

            # 14. Arrival Verification (Haversine Proximity)
            print("\n[Check 14] Verifying POST /api/v1/rides/<ride_id>/arrive...")
            res_arr = client.post(
                f"/api/v1/rides/{ride['id']}/arrive",
                json={"latitude": 11.15782, "longitude": 7.64811, "timestamp": now_ts},
                headers={"Authorization": f"Bearer {driver_token}"}
            )
            assert res_arr.status_code == 200, f"Expected 200, got {res_arr.status_code}: {res_arr.get_data(as_text=True)}"
            arr_data = res_arr.get_json()
            assert arr_data["ride"]["status"] == "DRIVER_ARRIVED"
            print(f"  -> Arrival verified. Distance to pickup: {arr_data['arrival_verification']['calculated_distance_meters']}m (<= 100m radius)")

            # 15. Trip Lifecycle: Start & Complete
            print("\n[Check 15] Verifying Trip Start & Completion...")
            res_start = client.post(f"/api/v1/rides/{ride['id']}/start", headers={"Authorization": f"Bearer {driver_token}"})
            assert res_start.status_code == 200
            assert res_start.get_json()["ride"]["status"] == "TRIP_IN_PROGRESS"
            print("  -> Trip started successfully: status=TRIP_IN_PROGRESS")

            res_comp = client.post(f"/api/v1/rides/{ride['id']}/complete", headers={"Authorization": f"Bearer {driver_token}"})
            assert res_comp.status_code == 200
            assert res_comp.get_json()["ride"]["status"] == "COMPLETED"
            print("  -> Trip completed successfully: status=COMPLETED")

            # Verify driver profile unlocked after trip completion
            prof_freed = db["driver_profiles"].find_one({"driver_id": driver_user_id})
            assert prof_freed["active_ride_id"] is None
            assert prof_freed["is_available"] is True
            print("  -> Driver concurrency lock atomically freed on completion.")

            # 16. Fenced Crash-Recovery Reconciliation
            print("\n[Check 16] Verifying Fenced Crash-Recovery Reconciliation...")
            from app.services.driver_eligibility import reconcile_driver_assignment
            # Simulate a stale lock from a crashed worker
            fake_ride = str(ObjectId())
            db["driver_profiles"].update_one(
                {"driver_id": driver_user_id},
                {"$set": {"active_ride_id": fake_ride, "assignment_token": "stale-worker-tok-1", "assigned_at": datetime.now(timezone.utc) - timedelta(seconds=60)}}
            )
            reaped = reconcile_driver_assignment(db, driver_user_id, max_lease_seconds=30)
            assert reaped is True
            prof_reaped = db["driver_profiles"].find_one({"driver_id": driver_user_id})
            assert prof_reaped["active_ride_id"] is None
            print("  -> Abandoned driver assignment safely reaped and unlocked.")

            # 17. Flask-SocketIO Real-Time Connection & Room Authorization
            print("\n[Check 17] Verifying Socket.IO Connection & Room Authorization...")
            from app import socketio
            sc_passenger = socketio.test_client(app, auth={"token": token})
            assert sc_passenger.is_connected() is True
            sc_passenger.emit("join_ride_room", {"ride_id": ride["id"]})
            events = sc_passenger.get_received()
            assert any(ev["name"] == "room_joined" for ev in events)
            print("  -> Socket.IO connection authenticated and authorized for ride room.")
            sc_passenger.disconnect()

if __name__ == "__main__":
    run_verification()
