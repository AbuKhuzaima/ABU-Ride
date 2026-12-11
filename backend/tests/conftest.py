import os
from datetime import datetime, timezone
import pytest
import mongomock
import mongomock.helpers
import mongomock.store

# Modernize mongomock's internal datetime helper to avoid Python 3.12+ datetime.utcnow() DeprecationWarning
# without suppressing warnings wholesale across the test runner.
_modern_utcnow = lambda: datetime.now(timezone.utc).replace(tzinfo=None)
mongomock.helpers.utcnow = _modern_utcnow
if hasattr(mongomock, "utcnow"):
    mongomock.utcnow = _modern_utcnow
if hasattr(mongomock.store, "utcnow"):
    mongomock.store.utcnow = _modern_utcnow

import uuid
from app import create_app
from app.auth import hash_password, generate_token

@pytest.fixture
def mock_db_client():
    """
    Provides a MongoDB client for automated testing.
    
    FAIL-CLOSED REPLICA SET VERIFICATION GATE:
    If TEST_MONGO_URI is set, attempts connection to a real MongoDB replica set.
    If the connection fails or the target is not a configured replica set, the test
    suite FAILS IMMEDIATELY (fails closed). It will NEVER silently fall back to mongomock.
    
    If TEST_MONGO_URI is unset, tests run in isolated MOCK mode using mongomock,
    with an explicit warning printed in test output.
    """
    real_uri = os.getenv("TEST_MONGO_URI")
    if real_uri:
        from pymongo import MongoClient
        isolated_db_name = f"abu_ride_test_{uuid.uuid4().hex[:8]}"
        try:
            client = MongoClient(real_uri, serverSelectionTimeoutMS=3000)
            client.admin.command("ping")
            
            # Verify replica set status (required for transactions and change streams)
            try:
                hello_res = client.admin.command("hello")
            except Exception:
                hello_res = client.admin.command("isMaster")
                
            build_info = client.admin.command("buildInfo")
            mongo_version = build_info.get("version", "unknown")
            repl_set_name = hello_res.get("setName")
            
            if not repl_set_name:
                client.close()
                pytest.fail(
                    f"FAIL-CLOSED: Connected to real MongoDB at '{real_uri}' (v{mongo_version}), "
                    f"but it is NOT running as a replica set ('setName' missing). "
                    f"Transactions and fencing tests require a replica set."
                )

            print(
                f"\n======================================================================\n"
                f"[TEST DATABASE: REAL MONGODB REPLICA SET]\n"
                f"  Status: CONNECTED & VERIFIED\n"
                f"  URI: {real_uri}\n"
                f"  Version: {mongo_version}\n"
                f"  Replica Set: {repl_set_name}\n"
                f"  Isolated Test Database: {isolated_db_name}\n"
                f"======================================================================"
            )
            client.test_db_name = isolated_db_name
        except Exception as ex:
            # Strictly fail closed during setup: never disguise connection failure as passing mock run
            pytest.fail(
                f"FAIL-CLOSED: TEST_MONGO_URI was explicitly provided ({real_uri}) but failed connection "
                f"or replica set verification: {ex}.\n"
                f"Silent fallback to mongomock is disabled."
            )

        try:
            yield client
        finally:
            # Teardown: Safely drop isolated database and close connection
            # Guard against dropping production or administrative databases
            try:
                if (
                    isinstance(isolated_db_name, str)
                    and isolated_db_name.startswith("abu_ride_test_")
                    and len(isolated_db_name) > len("abu_ride_test_")
                    and isolated_db_name not in ("abu_ride", "admin", "config", "local", "abu_ride_test")
                ):
                    client.drop_database(isolated_db_name)
            except Exception as drop_err:
                print(f"[TEARDOWN WARNING] Failed to drop isolated test database {isolated_db_name}: {drop_err}")
            finally:
                client.close()
    else:
        # Default mock mode
        isolated_db_name = f"abu_ride_test_mock_{uuid.uuid4().hex[:8]}"
        print(
            f"\n======================================================================\n"
            f"[TEST DATABASE: IN-MEMORY MOCK (mongomock)]\n"
            f"  TEST_MONGO_URI is not set. Running with mongomock in-memory driver.\n"
            f"  Isolated Mock DB: {isolated_db_name}\n"
            f"  Notice: Real multi-document transactions and oplog operations are simulated.\n"
            f"======================================================================"
        )
        client = mongomock.MongoClient()
        client.test_db_name = isolated_db_name
        try:
            yield client
        finally:
            if isinstance(isolated_db_name, str) and isolated_db_name.startswith("abu_ride_test_mock_"):
                client.drop_database(isolated_db_name)

@pytest.fixture
def app(mock_db_client):
    """Create Flask test application configured with the isolated test database."""
    isolated_db = getattr(mock_db_client, "test_db_name", None)
    app = create_app("testing", custom_client=mock_db_client, custom_db_name=isolated_db)
    with app.app_context():
        yield app

@pytest.fixture
def client(app):
    """Flask test client."""
    return app.test_client()

@pytest.fixture
def runner(app):
    """Flask test CLI runner."""
    return app.test_cli_runner()

@pytest.fixture
def seed_user(app, mock_db_client):
    """Creates a seeded student user in the isolated test database."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    user = {
        "full_name": "Aliyu Mohammed",
        "email": "aliyu@abu.edu.ng",
        "phone": "+2348030000001",
        "password_hash": hash_password("SecurePass123!"),
        "role": "STUDENT",
        "matric_number": "U20CS1001",
        "staff_number": None,
        "campus_residence": "Suleiman Hall",
        "is_active": True,
    }
    res = db["users"].insert_one(user)
    user["_id"] = res.inserted_id
    return user

@pytest.fixture
def seed_driver(app, mock_db_client):
    """Creates a seeded vetted driver user in the test database."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    driver = {
        "full_name": "Garba Usman (Driver)",
        "email": "garba.driver@abu.edu.ng",
        "phone": "+2348020000002",
        "password_hash": hash_password("DriverPass123!"),
        "role": "DRIVER",
        "matric_number": None,
        "staff_number": None,
        "is_active": True,
    }
    res = db["users"].insert_one(driver)
    driver["_id"] = res.inserted_id

    # Provision administrative approved driver profile
    now = datetime.now(timezone.utc).replace(microsecond=0)
    db["driver_profiles"].insert_one({
        "driver_id": str(res.inserted_id),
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
    return driver

@pytest.fixture
def seed_admin(app, mock_db_client):
    """Creates a seeded administrator user in the test database."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    admin = {
        "full_name": "Security Admin",
        "email": "admin@abu.edu.ng",
        "phone": "+2348010000003",
        "password_hash": hash_password("AdminPass123!"),
        "role": "ADMIN",
        "matric_number": None,
        "staff_number": "STF-9901",
        "is_active": True,
    }
    res = db["users"].insert_one(admin)
    admin["_id"] = res.inserted_id
    return admin

@pytest.fixture(autouse=True)
def mock_default_routing_provider(monkeypatch):
    """Ensure all automated tests use deterministic in-memory routing without network calls."""
    from app.services.routing import MockRouteProvider
    mock_provider = MockRouteProvider(fixed_distance=1800, fixed_duration=360)
    monkeypatch.setattr("app.routes.quotes.get_routing_provider", lambda app=None: mock_provider)
    return mock_provider
