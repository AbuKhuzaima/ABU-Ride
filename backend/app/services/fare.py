import math
import hmac
import hashlib
import json
from datetime import datetime, timezone
from typing import Dict, Any, Optional

from app.errors import ValidationError

# Defensive campus operational bounds
DEFAULT_MAX_DISTANCE_METERS = 50000  # 50 km defensive limit
DEFAULT_MAX_DURATION_SECONDS = 14400  # 4 hours defensive limit

def calculate_fare(
    distance_meters: int,
    duration_seconds: int,
    vehicle_category: str,
    fare_params: Dict[str, Any]
) -> Dict[str, Any]:
    """
    Calculate deterministic fare estimate using unapproved development parameters.
    
    Formula:
      Distance Fare = (distance_meters / 1000.0) * per_km_rate
      Duration Fare = (duration_seconds / 60.0) * per_min_rate
      Raw Total = Base Fare + Distance Fare + Duration Fare
      Total Fare = max(Minimum Fare, Raw Total), rounded to nearest NGN 10
    """
    category = vehicle_category.upper()
    if category not in fare_params:
        raise ValidationError(f"No fare configuration available for vehicle category '{vehicle_category}'.")

    # Metric validation: type, finiteness, non-negativity, and campus operational ceiling
    if not isinstance(distance_meters, (int, float)) or not isinstance(duration_seconds, (int, float)):
        raise ValidationError("Distance and duration must be numeric values.")

    if not math.isfinite(distance_meters) or not math.isfinite(duration_seconds):
        raise ValidationError("Distance and duration must be finite numeric values.")

    if distance_meters < 0 or duration_seconds < 0:
        raise ValidationError("Distance and duration must be non-negative values.")

    if distance_meters > DEFAULT_MAX_DISTANCE_METERS:
        raise ValidationError(
            f"Computed route distance ({distance_meters}m) exceeds defensive campus distance ceiling ({DEFAULT_MAX_DISTANCE_METERS}m)."
        )

    if duration_seconds > DEFAULT_MAX_DURATION_SECONDS:
        raise ValidationError(
            f"Computed route duration ({duration_seconds}s) exceeds defensive campus duration ceiling ({DEFAULT_MAX_DURATION_SECONDS}s)."
        )

    rates = fare_params[category]
    base_fare = float(rates["base_fare"])
    per_km_rate = float(rates["per_km_rate"])
    per_min_rate = float(rates["per_min_rate"])
    minimum_fare = float(rates["minimum_fare"])

    dist_km = distance_meters / 1000.0
    dur_min = duration_seconds / 60.0

    distance_fare = round(dist_km * per_km_rate, 2)
    duration_fare = round(dur_min * per_min_rate, 2)

    raw_total = base_fare + distance_fare + duration_fare
    
    # Practical campus cash consideration: round up to nearest 10 NGN
    calculated_total = max(minimum_fare, raw_total)
    rounded_cash_total = float(int(math.ceil(calculated_total / 10.0) * 10))

    return {
        "currency": "NGN",
        "base_fare": base_fare,
        "distance_fare": distance_fare,
        "duration_fare": duration_fare,
        "raw_total": round(raw_total, 2),
        "total_fare": rounded_cash_total,
        "minimum_fare": minimum_fare,
        "distance_meters": int(distance_meters),
        "duration_seconds": int(duration_seconds),
        "is_unapproved_development_estimate": True,
    }

def format_datetime_for_hash(dt) -> str:
    """Format datetime deterministically to second-level UTC ISO-8601 string."""
    if isinstance(dt, datetime):
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    return str(dt)

def format_coordinates_for_hash(coords) -> str:
    """Format [lng, lat] coordinate pair deterministically to 6 decimal places."""
    if isinstance(coords, (list, tuple)) and len(coords) >= 2:
        try:
            return f"{float(coords[0]):.6f},{float(coords[1]):.6f}"
        except (ValueError, TypeError):
            return ""
    return ""

def build_canonical_payload(
    quote_id: str,
    user_id: Optional[str] = None,
    pickup_id: str = "",
    pickup_code: str = "",
    pickup_campus: str = "",
    pickup_coords: list = None,
    dest_id: str = "",
    dest_code: str = "",
    dest_campus: str = "",
    dest_coords: list = None,
    vehicle_category: str = "",
    distance_meters: int = 0,
    duration_seconds: int = 0,
    total_fare: float = 0.0,
    currency: str = "NGN",
    created_at_iso: str = "",
    expires_at_iso: str = "",
    base_fare: float = 0.0,
    distance_fare: float = 0.0,
    duration_fare: float = 0.0,
    minimum_fare: float = 0.0,
    raw_total: float = 0.0,
) -> dict:
    """Build canonical dictionary for quote integrity signing covering all booking-relevant fields."""
    user_repr = str(user_id) if user_id else "GUEST"
    return {
        "base_fare": f"{float(base_fare):.2f}",
        "created_at": str(created_at_iso),
        "currency": str(currency).upper(),
        "dest_campus": str(dest_campus).upper(),
        "dest_code": str(dest_code).upper(),
        "dest_coords": format_coordinates_for_hash(dest_coords),
        "dest_id": str(dest_id),
        "distance_fare": f"{float(distance_fare):.2f}",
        "distance_meters": int(distance_meters),
        "duration_fare": f"{float(duration_fare):.2f}",
        "duration_seconds": int(duration_seconds),
        "expires_at": str(expires_at_iso),
        "minimum_fare": f"{float(minimum_fare):.2f}",
        "pickup_campus": str(pickup_campus).upper(),
        "pickup_code": str(pickup_code).upper(),
        "pickup_coords": format_coordinates_for_hash(pickup_coords),
        "pickup_id": str(pickup_id),
        "quote_id": str(quote_id),
        "raw_total": f"{float(raw_total):.2f}",
        "total_fare": f"{float(total_fare):.2f}",
        "user_id": user_repr,
        "vehicle_category": str(vehicle_category).upper(),
    }

def generate_price_lock_hash(
    secret: str,
    quote_id: str,
    user_id: Optional[str] = None,
    pickup_id: str = "",
    pickup_code: str = "",
    pickup_campus: str = "",
    pickup_coords: list = None,
    dest_id: str = "",
    dest_code: str = "",
    dest_campus: str = "",
    dest_coords: list = None,
    vehicle_category: str = "",
    distance_meters: int = 0,
    duration_seconds: int = 0,
    total_fare: float = 0.0,
    currency: str = "NGN",
    created_at_iso: str = "",
    expires_at_iso: str = "",
    base_fare: float = 0.0,
    distance_fare: float = 0.0,
    duration_fare: float = 0.0,
    minimum_fare: float = 0.0,
    raw_total: float = 0.0,
) -> str:
    """Generate cryptographic HMAC-SHA256 signature guaranteeing quote integrity."""
    if not secret or not isinstance(secret, str):
        raise ValueError("Price lock secret must be a non-empty string.")

    payload = build_canonical_payload(
        quote_id=quote_id,
        user_id=user_id,
        pickup_id=pickup_id,
        pickup_code=pickup_code,
        pickup_campus=pickup_campus,
        pickup_coords=pickup_coords,
        dest_id=dest_id,
        dest_code=dest_code,
        dest_campus=dest_campus,
        dest_coords=dest_coords,
        vehicle_category=vehicle_category,
        distance_meters=distance_meters,
        duration_seconds=duration_seconds,
        total_fare=total_fare,
        currency=currency,
        created_at_iso=created_at_iso,
        expires_at_iso=expires_at_iso,
        base_fare=base_fare,
        distance_fare=distance_fare,
        duration_fare=duration_fare,
        minimum_fare=minimum_fare,
        raw_total=raw_total,
    )
    canonical_bytes = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hmac.new(secret.encode("utf-8"), canonical_bytes, hashlib.sha256).hexdigest()

def verify_quote_integrity(quote_doc: Dict[str, Any], secret: str) -> bool:
    """Verify that quote parameters have not been tampered with since creation."""
    stored_hash = quote_doc.get("price_lock_hash")
    if not stored_hash or not isinstance(stored_hash, str):
        return False
    if not secret or not isinstance(secret, str):
        return False

    quote_id = str(quote_doc.get("_id"))
    user_id = quote_doc.get("user_id")
    pickup = quote_doc.get("pickup", {})
    dest = quote_doc.get("destination", {})
    fare_breakdown = quote_doc.get("fare_breakdown", {})

    pickup_id = str(pickup.get("id") or pickup.get("_id") or "")
    pickup_code = pickup.get("code") or ""
    pickup_campus = pickup.get("campus") or ""
    pickup_coords = pickup.get("coordinates") or []

    dest_id = str(dest.get("id") or dest.get("_id") or "")
    dest_code = dest.get("code") or ""
    dest_campus = dest.get("campus") or ""
    dest_coords = dest.get("coordinates") or []

    vehicle_category = quote_doc.get("vehicle_category", "")
    distance_meters = quote_doc.get("distance_meters", 0)
    duration_seconds = quote_doc.get("duration_seconds", 0)
    total_fare = float(fare_breakdown.get("total_fare", 0.0))
    currency = fare_breakdown.get("currency", "NGN")
    base_fare = float(fare_breakdown.get("base_fare", 0.0))
    distance_fare = float(fare_breakdown.get("distance_fare", 0.0))
    duration_fare = float(fare_breakdown.get("duration_fare", 0.0))
    minimum_fare = float(fare_breakdown.get("minimum_fare", 0.0))
    raw_total = float(fare_breakdown.get("raw_total", 0.0))

    created_at_iso = format_datetime_for_hash(quote_doc.get("created_at"))
    expires_at_iso = format_datetime_for_hash(quote_doc.get("expires_at"))

    expected_hash = generate_price_lock_hash(
        secret=secret,
        quote_id=quote_id,
        user_id=user_id,
        pickup_id=pickup_id,
        pickup_code=pickup_code,
        pickup_campus=pickup_campus,
        pickup_coords=pickup_coords,
        dest_id=dest_id,
        dest_code=dest_code,
        dest_campus=dest_campus,
        dest_coords=dest_coords,
        vehicle_category=vehicle_category,
        distance_meters=distance_meters,
        duration_seconds=duration_seconds,
        total_fare=total_fare,
        currency=currency,
        created_at_iso=created_at_iso,
        expires_at_iso=expires_at_iso,
        base_fare=base_fare,
        distance_fare=distance_fare,
        duration_fare=duration_fare,
        minimum_fare=minimum_fare,
        raw_total=raw_total,
    )

    return hmac.compare_digest(stored_hash, expected_hash)

def is_quote_expired(quote_doc: Dict[str, Any], reference_time: datetime = None) -> bool:
    """Check if a quote has passed its expiration timestamp."""
    expires_at = quote_doc.get("expires_at")
    if not expires_at:
        return True

    if not isinstance(expires_at, datetime):
        return True

    now = reference_time or datetime.now(timezone.utc)
    if expires_at.tzinfo is None:
        expires_at = expires_at.replace(tzinfo=timezone.utc)
    if now.tzinfo is None:
        now = now.replace(tzinfo=timezone.utc)

    return now >= expires_at
