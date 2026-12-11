"""
ABU Ride - Telemetry & Spatial Verification Service
Handles geographic distance calculations, coordinate sanity checks,
driver location ingestion, and arrival radius/geofence validation.
"""
import math
import logging
from datetime import datetime, timezone, timedelta
from typing import Tuple, Dict, Any, Optional
from bson import ObjectId

from app.errors import ValidationError, APIError

logger = logging.getLogger(__name__)

# Default arrival radius in meters (provisional, unapproved development setting)
DEFAULT_ARRIVAL_RADIUS_METERS = 100.0

# Maximum allowed telemetry age before location data is considered stale
DEFAULT_MAX_TELEMETRY_AGE_SECONDS = 120.0

# Minimum time between driver location updates to prevent spamming
MIN_UPDATE_INTERVAL_SECONDS = 0.5

def haversine_distance_meters(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """
    Calculate the great-circle distance between two geographic points
    on Earth using the Haversine formula. Returns distance in meters.
    """
    R = 6371000.0  # Earth's mean radius in meters
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    delta_phi = math.radians(lat2 - lat1)
    delta_lambda = math.radians(lon2 - lon1)

    a = (math.sin(delta_phi / 2.0) ** 2 +
         math.cos(phi1) * math.cos(phi2) * (math.sin(delta_lambda / 2.0) ** 2))
    c = 2.0 * math.atan2(math.sqrt(a), math.sqrt(1.0 - a))
    return R * c

def validate_coordinates(latitude: Any, longitude: Any) -> Tuple[float, float]:
    """
    Validate that latitude and longitude are valid finite numbers within legal ranges.
    Raises ValidationError if invalid.
    """
    try:
        lat = float(latitude)
        lon = float(longitude)
    except (ValueError, TypeError):
        raise ValidationError("Coordinates must be valid numeric floating-point values.")

    if not math.isfinite(lat) or not math.isfinite(lon):
        raise ValidationError("Coordinates cannot be NaN or infinite.")

    if not (-90.0 <= lat <= 90.0):
        raise ValidationError("Latitude must be between -90.0 and 90.0 degrees.")

    if not (-180.0 <= lon <= 180.0):
        raise ValidationError("Longitude must be between -180.0 and 180.0 degrees.")

    return lat, lon

def validate_telemetry_timestamp(timestamp_val: Any, max_age_seconds: float = DEFAULT_MAX_TELEMETRY_AGE_SECONDS) -> datetime:
    """
    Validate telemetry timestamp freshness and format.
    Ensures timestamp is not from the distant future or excessively stale.
    """
    now = datetime.now(timezone.utc).replace(microsecond=0)
    
    if timestamp_val is None:
        return now

    if isinstance(timestamp_val, (int, float)):
        try:
            # Handle epoch in seconds or milliseconds
            epoch_sec = timestamp_val / 1000.0 if timestamp_val > 1e11 else float(timestamp_val)
            ts = datetime.fromtimestamp(epoch_sec, tz=timezone.utc).replace(microsecond=0)
        except Exception:
            raise ValidationError("Invalid numeric timestamp format.")
    elif isinstance(timestamp_val, str):
        try:
            ts = datetime.fromisoformat(timestamp_val.replace("Z", "+00:00"))
            if ts.tzinfo is None:
                ts = ts.replace(tzinfo=timezone.utc)
        except Exception:
            raise ValidationError("Invalid ISO timestamp format.")
    elif isinstance(timestamp_val, datetime):
        ts = timestamp_val if timestamp_val.tzinfo else timestamp_val.replace(tzinfo=timezone.utc)
    else:
        raise ValidationError("Unsupported timestamp format.")

    # Future check (allow small clock skew of 60 seconds)
    if ts > now + timedelta(seconds=60):
        raise ValidationError("Telemetry timestamp cannot be in the future.")

    # Staleness check
    age = (now - ts).total_seconds()
    if age > max_age_seconds:
        raise APIError(
            f"Telemetry timestamp is too stale ({age:.1f}s old, max permitted: {max_age_seconds}s).",
            code="STALE_LOCATION_DATA",
            status_code=422,
            details={"timestamp_age_seconds": round(age, 1), "max_age_seconds": max_age_seconds}
        )

    return ts

def ingest_driver_location(
    db,
    driver_id: str,
    latitude: float,
    longitude: float,
    heading: Optional[float] = None,
    speed: Optional[float] = None,
    timestamp: Optional[Any] = None,
    config: Optional[Dict[str, Any]] = None
) -> Dict[str, Any]:
    """
    Record an authenticated driver location update.
    Updates driver_profiles.last_location and appends to driver_locations collection.
    Enforces minimum update frequency and rate limiting.
    """
    lat, lon = validate_coordinates(latitude, longitude)
    max_age = config.get("MAX_TELEMETRY_AGE_SECONDS", DEFAULT_MAX_TELEMETRY_AGE_SECONDS) if config else DEFAULT_MAX_TELEMETRY_AGE_SECONDS
    ts = validate_telemetry_timestamp(timestamp, max_age_seconds=max_age)

    # Rate limiting: Check driver profile's last location timestamp
    profile = db["driver_profiles"].find_one({"driver_id": str(driver_id)})
    if not profile:
        raise APIError("Driver profile not found.", code="DRIVER_NOT_PROVISIONED", status_code=403)

    last_loc = profile.get("last_location")
    if last_loc and last_loc.get("timestamp"):
        last_ts = last_loc["timestamp"]
        if last_ts.tzinfo is None:
            last_ts = last_ts.replace(tzinfo=timezone.utc)
        
        # Out-of-order check
        if ts < last_ts:
            raise APIError("Out-of-order location update rejected.", code="OUT_OF_ORDER_LOCATION", status_code=422)

        # High frequency check
        delta_sec = (ts - last_ts).total_seconds()
        min_interval = config.get("MIN_UPDATE_INTERVAL_SECONDS", MIN_UPDATE_INTERVAL_SECONDS) if config else MIN_UPDATE_INTERVAL_SECONDS
        if delta_sec < min_interval:
            raise APIError(
                f"Location update rate limit exceeded ({delta_sec:.2f}s < {min_interval}s).",
                code="RATE_LIMIT_EXCEEDED",
                status_code=429
            )

    location_data = {
        "latitude": lat,
        "longitude": lon,
        "heading": float(heading) if heading is not None else None,
        "speed": float(speed) if speed is not None else None,
        "timestamp": ts
    }

    # Atomically update latest location on driver profile conditioned on both
    # timestamp monotonicity and rate-limit interval across concurrent workers
    min_interval = config.get("MIN_UPDATE_INTERVAL_SECONDS", MIN_UPDATE_INTERVAL_SECONDS) if config else MIN_UPDATE_INTERVAL_SECONDS
    min_prev_cutoff = ts - timedelta(seconds=min_interval)
    now = datetime.now(timezone.utc).replace(microsecond=0)

    update_res = db["driver_profiles"].update_one(
        {
            "driver_id": str(driver_id),
            "$or": [
                {"last_location": None},
                {"last_location": {"$exists": False}},
                {"last_location.timestamp": {"$lte": min_prev_cutoff}}
            ]
        },
        {"$set": {"last_location": location_data, "updated_at": now}}
    )
    if update_res.matched_count == 0:
        # Determine whether failure was due to out-of-order or high-frequency race
        current_prof = db["driver_profiles"].find_one({"driver_id": str(driver_id)})
        current_last_ts = (current_prof.get("last_location") or {}).get("timestamp") if current_prof else None
        if current_last_ts:
            if current_last_ts.tzinfo is None:
                current_last_ts = current_last_ts.replace(tzinfo=timezone.utc)
            if ts < current_last_ts:
                raise APIError(
                    "Out-of-order location update rejected.",
                    code="OUT_OF_ORDER_LOCATION",
                    status_code=422
                )
            else:
                delta = (ts - current_last_ts).total_seconds()
                raise APIError(
                    f"Location update rate limit exceeded ({delta:.2f}s < {min_interval}s).",
                    code="RATE_LIMIT_EXCEEDED",
                    status_code=429
                )
        raise APIError(
            "Out-of-order or superseded location update rejected.",
            code="OUT_OF_ORDER_LOCATION",
            status_code=422
        )

    # Insert historical telemetry entry (TTL pruned after 24 hours)
    db["driver_locations"].insert_one({
        "driver_id": str(driver_id),
        "location": {"type": "Point", "coordinates": [lon, lat]},
        "heading": location_data["heading"],
        "speed": location_data["speed"],
        "timestamp": ts,
        "created_at": now
    })

    return {
        "driver_id": str(driver_id),
        "latitude": lat,
        "longitude": lon,
        "timestamp": ts.isoformat()
    }

def verify_driver_arrival(
    driver_location: Dict[str, Any],
    pickup_location: Dict[str, Any],
    arrival_radius_meters: float = DEFAULT_ARRIVAL_RADIUS_METERS,
    max_age_seconds: float = DEFAULT_MAX_TELEMETRY_AGE_SECONDS
) -> Tuple[bool, float, Dict[str, Any]]:
    """
    Verify whether the driver is physically within the arrival geofence of the pickup landmark.
    Returns: (is_within_radius: bool, distance_meters: float, details: dict)
    """
    now = datetime.now(timezone.utc).replace(microsecond=0)

    # 1. Validate pickup coordinates
    if not pickup_location or not isinstance(pickup_location, dict):
        raise APIError("Invalid or missing pickup location details in ride record.", code="INVALID_PICKUP_LOCATION", status_code=500)

    coords = pickup_location.get("coordinates")
    if not coords and isinstance(pickup_location.get("location"), dict):
        coords = pickup_location["location"].get("coordinates")

    if not coords or not isinstance(coords, (list, tuple)) or len(coords) < 2:
        raise APIError("Pickup coordinates are missing or malformed.", code="MALFORMED_PICKUP_COORDINATES", status_code=500)

    pickup_lon, pickup_lat = coords[0], coords[1]
    validate_coordinates(pickup_lat, pickup_lon)

    # 2. Validate driver coordinates
    driver_lat = driver_location.get("latitude")
    driver_lon = driver_location.get("longitude")
    if driver_lat is None or driver_lon is None:
        raise APIError("Driver location is missing latitude or longitude.", code="MISSING_DRIVER_LOCATION", status_code=422)

    validate_coordinates(driver_lat, driver_lon)

    # 3. Check driver location timestamp freshness
    driver_ts = driver_location.get("timestamp")
    if driver_ts:
        if isinstance(driver_ts, str):
            driver_ts = datetime.fromisoformat(driver_ts.replace("Z", "+00:00"))
        if driver_ts.tzinfo is None:
            driver_ts = driver_ts.replace(tzinfo=timezone.utc)
        age = (now - driver_ts).total_seconds()
        if age > max_age_seconds:
            raise APIError(
                f"Driver location is too stale for arrival verification ({age:.1f}s old, max: {max_age_seconds}s).",
                code="STALE_LOCATION_DATA",
                status_code=422,
                details={"age_seconds": round(age, 1), "max_age_seconds": max_age_seconds}
            )

    # 4. Calculate Haversine distance
    dist = haversine_distance_meters(driver_lat, driver_lon, pickup_lat, pickup_lon)
    is_within = dist <= arrival_radius_meters

    details = {
        "calculated_distance_meters": round(dist, 2),
        "arrival_radius_meters": arrival_radius_meters,
        "is_within_radius": is_within,
        "provisional_policy_note": "Arrival radius is a provisional development threshold (unapproved institutional policy)."
    }

    return is_within, dist, details
