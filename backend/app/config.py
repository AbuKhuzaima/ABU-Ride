import os
from datetime import timedelta
from dotenv import load_dotenv

# Load environment variables from .env if present
load_dotenv()

class Config:
    """Base application configuration."""
    SECRET_KEY = os.getenv("SECRET_KEY", "abu-ride-default-dev-secret-key-minimum-32-chars-long!")
    MONGO_URI = os.getenv("MONGO_URI", "mongodb://localhost:27017/abu_ride")
    MONGO_DB_NAME = os.getenv("MONGO_DB_NAME", "abu_ride")
    
    # JWT Settings (Secret key must be >= 32 bytes for HMAC-SHA256 compliant RFC 7518)
    JWT_SECRET_KEY = os.getenv(
        "JWT_SECRET_KEY",
        "abu-ride-jwt-default-secret-key-minimum-32-characters-for-sha256!"
    )
    JWT_ALGORITHM = os.getenv("JWT_ALGORITHM", "HS256")
    JWT_ACCESS_TOKEN_EXPIRES_MINUTES = int(os.getenv("JWT_ACCESS_TOKEN_EXPIRES_MINUTES", "1440"))
    
    # Fare Quoting & Integrity Settings
    PRICE_LOCK_SECRET = os.getenv(
        "PRICE_LOCK_SECRET",
        "abu-ride-default-price-lock-secret-key-at-least-32-bytes!"
    )
    QUOTE_EXPIRY_MINUTES = int(os.getenv("QUOTE_EXPIRY_MINUTES", "5"))

    # Booking Concurrency & Lease Durations
    BOOKING_RESERVATION_LEASE_SECONDS = int(os.getenv("BOOKING_RESERVATION_LEASE_SECONDS", "30"))
    IDEMPOTENCY_LEASE_SECONDS = int(os.getenv("IDEMPOTENCY_LEASE_SECONDS", "30"))

    # Vehicle Category Policies
    ALLOWED_VEHICLE_CATEGORIES = ["CAR", "TRICYCLE", "MOTORCYCLE"]
    # Motorcycle transport is disabled by default until verified with ABU transport committee
    MOTORCYCLE_SERVICE_ENABLED = os.getenv("MOTORCYCLE_SERVICE_ENABLED", "false").lower() in ("true", "1", "yes")

    # Route Distance Provider Settings
    ROUTING_PROVIDER = os.getenv("ROUTING_PROVIDER", "osrm").lower()
    OSRM_BASE_URL = os.getenv("OSRM_BASE_URL", "http://router.project-osrm.org").rstrip("/")
    ROUTING_TIMEOUT_SECONDS = float(os.getenv("ROUTING_TIMEOUT_SECONDS", "5.0"))

    # Engineering Safeguards (Distance & Duration Defensive Ceilings for Campus Routing)
    # Note: 50 km and 4 hours are engineering defensive safeguards to prevent numeric overflow or
    # routing anomalies; they are not officially approved ABU administrative boundaries.
    MAX_ROUTE_DISTANCE_METERS = int(os.getenv("MAX_ROUTE_DISTANCE_METERS", "50000"))
    MAX_ROUTE_DURATION_SECONDS = int(os.getenv("MAX_ROUTE_DURATION_SECONDS", "14400"))

    # Configurable Development Fare Parameters (Placeholders - Currency: NGN)
    FARE_PARAMETERS = {
        "CAR": {
            "base_fare": float(os.getenv("FARE_CAR_BASE", "200.0")),
            "per_km_rate": float(os.getenv("FARE_CAR_PER_KM", "100.0")),
            "per_min_rate": float(os.getenv("FARE_CAR_PER_MIN", "20.0")),
            "minimum_fare": float(os.getenv("FARE_CAR_MIN", "250.0")),
        },
        "TRICYCLE": {
            "base_fare": float(os.getenv("FARE_TRICYCLE_BASE", "100.0")),
            "per_km_rate": float(os.getenv("FARE_TRICYCLE_PER_KM", "50.0")),
            "per_min_rate": float(os.getenv("FARE_TRICYCLE_PER_MIN", "10.0")),
            "minimum_fare": float(os.getenv("FARE_TRICYCLE_MIN", "100.0")),
        },
        "MOTORCYCLE": {
            "base_fare": float(os.getenv("FARE_MOTORCYCLE_BASE", "80.0")),
            "per_km_rate": float(os.getenv("FARE_MOTORCYCLE_PER_KM", "40.0")),
            "per_min_rate": float(os.getenv("FARE_MOTORCYCLE_PER_MIN", "10.0")),
            "minimum_fare": float(os.getenv("FARE_MOTORCYCLE_MIN", "80.0")),
        },
    }

    # CORS
    CORS_ALLOWED_ORIGINS = os.getenv("CORS_ALLOWED_ORIGINS", "*").split(",")
    
    # Development Simulation & Hardware Testing Sandbox
    DEV_SIMULATION_ENABLED = os.getenv("DEV_SIMULATION_ENABLED", "false").lower() in ("true", "1", "yes")

    # Application Info
    APP_NAME = "ABU Ride API"
    APP_VERSION = "0.2.0-milestone2"
    TESTING = False
    DEBUG = False

class DevelopmentConfig(Config):
    """Development environment configuration."""
    DEBUG = True
    DEV_SIMULATION_ENABLED = True

class TestingConfig(Config):
    """Testing environment configuration using mock or test database."""
    TESTING = True
    DEBUG = True
    DEV_SIMULATION_ENABLED = True
    MONGO_URI = os.getenv("MONGO_URI_TEST", "mongomock://localhost/abu_ride_test")
    MONGO_DB_NAME = "abu_ride_test"
    JWT_SECRET_KEY = "abu-ride-test-jwt-secret-key-at-least-32-bytes-for-sha256!"
    SECRET_KEY = "abu-ride-test-secret-key-at-least-32-bytes-long!"
    PRICE_LOCK_SECRET = "abu-ride-test-price-lock-secret-at-least-32-bytes!"
    JWT_ACCESS_TOKEN_EXPIRES_MINUTES = 60
    QUOTE_EXPIRY_MINUTES = 5
    # Motorcycle disabled by default in test config
    MOTORCYCLE_SERVICE_ENABLED = False
    ROUTING_TIMEOUT_SECONDS = 2.0

class ProductionConfig(Config):
    """Production environment configuration with strict defaults."""
    DEBUG = False
    TESTING = False
    DEV_SIMULATION_ENABLED = False
    # In production, require explicit origins or default strictly to official campus domains
    CORS_ALLOWED_ORIGINS = [
        o.strip() for o in os.getenv("CORS_ALLOWED_ORIGINS", "https://ride.abu.edu.ng").split(",") if o.strip()
    ]

    @classmethod
    def validate_production_secrets(cls):
        """Ensure critical cryptographic secrets are securely defined in production."""
        price_secret = cls.PRICE_LOCK_SECRET or ""
        jwt_secret = cls.JWT_SECRET_KEY or ""
        flask_secret = cls.SECRET_KEY or ""

        if not price_secret or price_secret.startswith("abu-ride-default") or len(price_secret) < 32:
            raise ValueError("Production configuration requires a custom, secure PRICE_LOCK_SECRET (min 32 characters).")
        if not jwt_secret or jwt_secret.startswith("abu-ride-default") or len(jwt_secret) < 32:
            raise ValueError("Production configuration requires a custom, secure JWT_SECRET_KEY (min 32 characters).")
        if not flask_secret or flask_secret.startswith("abu-ride-default") or len(flask_secret) < 32:
            raise ValueError("Production configuration requires a custom, secure SECRET_KEY (min 32 characters).")
        if getattr(cls, "DEV_SIMULATION_ENABLED", False):
            raise ValueError("Production configuration strictly forbids DEV_SIMULATION_ENABLED.")

config_by_name = {
    "development": DevelopmentConfig,
    "testing": TestingConfig,
    "production": ProductionConfig,
    "default": DevelopmentConfig,
}
