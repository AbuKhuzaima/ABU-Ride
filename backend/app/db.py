import logging
from pymongo import MongoClient, ASCENDING
from pymongo.errors import ConnectionFailure, PyMongoError

logger = logging.getLogger(__name__)

# Global mongo references attached to current application instance
_mongo_client = None
_db = None

def init_db(app, custom_client=None):
    """
    Initialize MongoDB connection and ensure required indexes exist.
    Supports injecting custom_client (e.g. mongomock.MongoClient) for unit testing.
    """
    global _mongo_client, _db
    
    if custom_client is not None:
        _mongo_client = custom_client
        # PyMongo / mongomock clients return Database objects on arbitrary getattr,
        # so explicitly check __dict__ for string attribute to avoid getting Database instance
        custom_name = custom_client.__dict__.get("test_db_name") if hasattr(custom_client, "__dict__") else None
        if not isinstance(custom_name, str):
            custom_name = None
        db_name = app.config.get("MONGO_DB_NAME") or custom_name or "abu_ride_test"
        app.config["MONGO_DB_NAME"] = db_name
        _db = _mongo_client[db_name]
        logger.info(f"Initialized database with custom/mock client: {db_name}")
    else:
        uri = app.config.get("MONGO_URI", "mongodb://localhost:27017/abu_ride")
        db_name = app.config.get("MONGO_DB_NAME", "abu_ride")
        
        # Server selection timeout: 3 seconds to avoid blocking indefinitely if offline
        _mongo_client = MongoClient(uri, serverSelectionTimeoutMS=3000)
        _db = _mongo_client[db_name]
        logger.info(f"Initialized PyMongo client for database '{db_name}' at '{uri.split('@')[-1]}'")
    
    app.extensions = getattr(app, "extensions", {})
    app.extensions["mongo_client"] = _mongo_client
    app.extensions["db"] = _db
    
    # Ensure indexes
    ensure_indexes(_db)
    return _db

def get_db(app=None):
    """Retrieve active database reference."""
    global _db
    if _db is not None:
        return _db
    if app and "db" in getattr(app, "extensions", {}):
        return app.extensions["db"]
    raise RuntimeError("Database has not been initialized. Call init_db(app) first.")

def get_mongo_client(app=None):
    """Retrieve active MongoClient reference."""
    global _mongo_client
    if _mongo_client is not None:
        return _mongo_client
    if app and "mongo_client" in getattr(app, "extensions", {}):
        return app.extensions["mongo_client"]
    raise RuntimeError("MongoClient has not been initialized. Call init_db(app) first.")

def ensure_indexes(db):
    """Create unique and compound indexes on collections."""
    try:
        users = db["users"]
        
        # Unique index on normalized email
        users.create_index([("email", ASCENDING)], unique=True, name="idx_users_email_unique")
        
        # Unique index on normalized phone number
        users.create_index([("phone", ASCENDING)], unique=True, name="idx_users_phone_unique")
        
        # Partial unique index on student matriculation number:
        # Ensures uniqueness for strings, while completely ignoring null/missing fields for non-students
        try:
            users.create_index(
                [("matric_number", ASCENDING)],
                unique=True,
                partialFilterExpression={"matric_number": {"$type": "string"}},
                name="idx_users_matric_unique"
            )
        except Exception:
            # Fallback for mock engines (e.g., mongomock) that do not parse partialFilterExpression
            users.create_index(
                [("matric_number", ASCENDING)],
                unique=True,
                sparse=True,
                name="idx_users_matric_unique"
            )
        
        # Partial unique index on staff identification number:
        try:
            users.create_index(
                [("staff_number", ASCENDING)],
                unique=True,
                partialFilterExpression={"staff_number": {"$type": "string"}},
                name="idx_users_staff_unique"
            )
        except Exception:
            users.create_index(
                [("staff_number", ASCENDING)],
                unique=True,
                sparse=True,
                name="idx_users_staff_unique"
            )
        
        # Landmarks collection indexes
        landmarks = db["landmarks"]
        landmarks.create_index([("code", ASCENDING)], unique=True, name="idx_landmarks_code_unique")
        landmarks.create_index([("campus", ASCENDING), ("is_active", ASCENDING)], name="idx_landmarks_campus_active")
        try:
            landmarks.create_index([("aliases", ASCENDING)], name="idx_landmarks_aliases")
        except Exception:
            pass
        try:
            landmarks.create_index([("location", "2dsphere")], name="idx_landmarks_location_2dsphere")
        except Exception:
            # In-memory mock drivers might not implement 2dsphere
            pass

        # Fare quotes collection indexes
        fare_quotes = db["fare_quotes"]
        fare_quotes.create_index([("price_lock_hash", ASCENDING)], name="idx_fare_quotes_hash")
        fare_quotes.create_index([("user_id", ASCENDING)], name="idx_fare_quotes_user")
        fare_quotes.create_index([("booking_state", ASCENDING)], name="idx_fare_quotes_booking_state")
        fare_quotes.create_index([("expires_at", ASCENDING)], expireAfterSeconds=0, name="idx_fare_quotes_ttl")

        # Rides collection indexes
        rides = db["rides"]
        rides.create_index([("quote_id", ASCENDING)], unique=True, name="idx_rides_quote_id_unique")
        rides.create_index([("ride_code", ASCENDING)], unique=True, name="idx_rides_code_unique")
        rides.create_index([("passenger_id", ASCENDING), ("status", ASCENDING)], name="idx_rides_passenger_status")
        rides.create_index([("status", ASCENDING)], name="idx_rides_status")
        rides.create_index([("created_at", ASCENDING)], name="idx_rides_created_at")
        rides.create_index(
            [("passenger_id", ASCENDING)],
            unique=True,
            partialFilterExpression={"is_active_trip": True, "passenger_type": "AUTHENTICATED"},
            name="idx_rides_active_passenger_unique"
        )

        # Idempotency records collection indexes
        idempotency_records = db["idempotency_records"]
        idempotency_records.create_index(
            [("caller_key", ASCENDING), ("key", ASCENDING)],
            unique=True,
            name="idx_idempotency_caller_key_unique"
        )
        try:
            idempotency_records.create_index(
                [("created_at", ASCENDING)],
                expireAfterSeconds=86400,  # 24-hour retention
                name="idx_idempotency_ttl"
            )
        except Exception:
            pass

        # Driver profiles collection indexes
        driver_profiles = db["driver_profiles"]
        driver_profiles.create_index([("driver_id", ASCENDING)], unique=True, name="idx_driver_profiles_id_unique")
        driver_profiles.create_index(
            [("is_approved", ASCENDING), ("is_active", ASCENDING), ("is_available", ASCENDING)],
            name="idx_driver_profiles_eligibility"
        )
        driver_profiles.create_index([("vehicle_category", ASCENDING)], name="idx_driver_profiles_vehicle_cat")
        driver_profiles.create_index([("authorized_campuses", ASCENDING)], name="idx_driver_profiles_campuses")
        driver_profiles.create_index([("active_ride_id", ASCENDING)], name="idx_driver_profiles_active_ride")

        # Dispatch offers collection indexes
        dispatch_offers = db["dispatch_offers"]
        dispatch_offers.create_index(
            [("ride_id", ASCENDING), ("driver_id", ASCENDING)],
            unique=True,
            name="idx_dispatch_offers_ride_driver_unique"
        )
        dispatch_offers.create_index([("driver_id", ASCENDING), ("status", ASCENDING)], name="idx_dispatch_offers_driver_status")
        dispatch_offers.create_index([("ride_id", ASCENDING), ("status", ASCENDING)], name="idx_dispatch_offers_ride_status")
        try:
            dispatch_offers.create_index([("created_at", ASCENDING)], expireAfterSeconds=86400, name="idx_dispatch_offers_ttl")
        except Exception:
            pass

        # Driver locations collection indexes (telemetry)
        driver_locations = db["driver_locations"]
        driver_locations.create_index(
            [("driver_id", ASCENDING), ("timestamp", -1)],
            name="idx_driver_locations_driver_ts"
        )
        try:
            driver_locations.create_index(
                [("created_at", ASCENDING)],
                expireAfterSeconds=86400,
                name="idx_driver_locations_ttl"
            )
        except Exception:
            pass

        logger.info("Successfully verified and ensured indexes for 'users', 'landmarks', 'fare_quotes', 'rides', 'idempotency_records', 'driver_profiles', 'dispatch_offers', and 'driver_locations' collections.")
    except PyMongoError as ex:
        logger.warning(f"Warning while ensuring MongoDB indexes: {ex}")

# Developmental landmark placeholders (Clearly marked unapproved development coordinates)
# Reference: Approximate campus center zones for development testing only; subject to official institutional survey
DEVELOPMENT_LANDMARKS = [
    {
        "code": "LND_SAMARU_NORTH_GATE",
        "name": "Samaru North Gate (Dev Placeholder)",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.64810, 11.15780]},
        "category": "GATE",
        "description": "Main northern entrance and commercial vehicle depot (Development placeholder)",
        "is_active": True,
        "is_development_placeholder": True,
    },
    {
        "code": "LND_SAMARU_SENATE",
        "name": "Senate Building Roundabout (Dev Placeholder)",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65240, 11.15230]},
        "category": "ADMIN",
        "description": "Senate complex roundabout and central administrative plaza (Development placeholder)",
        "is_active": True,
        "is_development_placeholder": True,
    },
    {
        "code": "LND_SAMARU_KIL",
        "name": "Kashim Ibrahim Library (Dev Placeholder)",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65080, 11.15390]},
        "category": "LIBRARY",
        "description": "Main university library forecourt (Development placeholder)",
        "is_active": True,
        "is_development_placeholder": True,
    },
    {
        "code": "LND_SAMARU_FAC_AGRIC",
        "name": "Faculty of Agriculture (Dev Placeholder)",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.64650, 11.15510]},
        "category": "FACULTY",
        "description": "Faculty of Agriculture lecture complex and research park (Development placeholder)",
        "is_active": True,
        "is_development_placeholder": True,
    },
    {
        "code": "LND_SAMARU_SULEIMAN",
        "name": "Suleiman Hall Drop-off (Dev Placeholder)",
        "campus": "SAMARU",
        "location": {"type": "Point", "coordinates": [7.65430, 11.15050]},
        "category": "HOSTEL",
        "description": "Undergraduate student hostel perimeter drop-off zone (Development placeholder)",
        "is_active": True,
        "is_development_placeholder": True,
    },
    {
        "code": "LND_KONGO_MAIN_GATE",
        "name": "Kongo Main Gate (Dev Placeholder)",
        "campus": "KONGO",
        "location": {"type": "Point", "coordinates": [7.71210, 11.08540]},
        "category": "GATE",
        "description": "Kongo campus entrance on Zaria-Kaduna Road (Development placeholder)",
        "is_active": True,
        "is_development_placeholder": True,
    },
    {
        "code": "LND_KONGO_FAC_LAW",
        "name": "Faculty of Law Complex (Dev Placeholder)",
        "campus": "KONGO",
        "location": {"type": "Point", "coordinates": [7.71450, 11.08620]},
        "category": "FACULTY",
        "description": "Moot court and law lecture theatres (Development placeholder)",
        "is_active": True,
        "is_development_placeholder": True,
    },
    {
        "code": "LND_KONGO_HOTEL",
        "name": "Kongo Conference Hotel (Dev Placeholder)",
        "campus": "KONGO",
        "location": {"type": "Point", "coordinates": [7.71600, 11.08410]},
        "category": "HOTEL",
        "description": "University conference hotel and guest suites (Development placeholder)",
        "is_active": True,
        "is_development_placeholder": True,
    },
]

def seed_development_landmarks(db):
    """
    Seed or update authoritative campus landmarks into the landmarks collection.
    Uses idempotent upsert by landmark 'code' to ensure complete, verified campus
    catalogue is available for SAMARU and KONGO.
    """
    try:
        from app.landmarks_catalogue import seed_authoritative_landmarks
        total, upserted = seed_authoritative_landmarks(db)
        logger.info(f"Seeded/updated {upserted} of {total} campus landmarks into MongoDB.")
    except Exception as ex:
        logger.warning(f"Unable to seed campus landmarks: {ex}")

def check_db_health(app=None):
    """
    Check if MongoDB server is responsive.
    Returns tuple (is_healthy: bool, details: dict).
    """
    try:
        client = get_mongo_client(app)
        # Execute quick administrative ping
        client.admin.command("ping")
        return True, {"status": "connected", "database": get_db(app).name}
    except Exception as ex:
        logger.error(f"MongoDB health check failed: {ex}")
        return False, {"status": "disconnected", "error": str(ex)}

