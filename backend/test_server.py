"""
ABU Ride - Standalone Controlled Local Test Backend
Provides live HTTP and Socket.IO API endpoints on 0.0.0.0:5000 backed by mongomock
for integration testing, emulator verification, and quality audit.
"""
import os
import sys
from datetime import datetime, timezone
import mongomock

from app import create_app, socketio
from app.db import seed_development_landmarks
from app.auth import hash_password

# Initialize in-memory mock MongoDB client
client = mongomock.MongoClient()
db_name = "abu_ride_e2e_test"
client.test_db_name = db_name

# Create application in testing configuration with mock database
app = create_app("testing", custom_client=client, custom_db_name=db_name)
app.config["ROUTING_PROVIDER"] = "mock"

with app.app_context():
    db = client[db_name]

    # 1. Seed developmental campus landmarks
    seed_development_landmarks(db)

    # 2. Seed student account for authenticated passenger testing
    if db["users"].count_documents({"matric_number": "U20CS1001"}) == 0:
        db["users"].insert_one({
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
        })

    # 3. Seed vetted driver account for driver/admin role testing
    if db["users"].count_documents({"email": "garba.driver@abu.edu.ng"}) == 0:
        now = datetime.now(timezone.utc).replace(microsecond=0)
        driver_res = db["users"].insert_one({
            "full_name": "Garba Usman (Driver)",
            "email": "garba.driver@abu.edu.ng",
            "phone": "+2348020000002",
            "password_hash": hash_password("DriverPass123!"),
            "role": "DRIVER",
            "matric_number": None,
            "staff_number": None,
            "is_active": True,
            "created_at": now,
        })
        db["driver_profiles"].insert_one({
            "driver_id": str(driver_res.inserted_id),
            "is_approved": True,
            "approval_status": "APPROVED",
            "approved_by": "system_admin",
            "approved_at": now,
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
            "created_at": now,
            "updated_at": now,
        })

    landmarks_count = db["landmarks"].count_documents({})
    print("=" * 65)
    print(">>> ABU RIDE LOCAL CONTROLLED TEST BACKEND READY")
    print(f"  Database: mongomock (isolated: '{db_name}')")
    print(f"  Landmarks: {landmarks_count} seeded")
    print("  Test Student: aliyu@abu.edu.ng / SecurePass123! (U20CS1001)")
    print("  Test Driver:  garba.driver@abu.edu.ng / DriverPass123!")
    print("=" * 65)

if __name__ == "__main__":
    host = os.getenv("HOST", "0.0.0.0")
    port = int(os.getenv("PORT", 5000))
    print(f"Starting ABU Ride Server on {host}:{port}...")
    socketio.run(app, host=host, port=port, debug=False, allow_unsafe_werkzeug=True)
