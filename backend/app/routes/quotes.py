from datetime import datetime, timezone, timedelta
from typing import Optional, Any
from flask import Blueprint, request, jsonify, current_app, g
from bson import ObjectId
from bson.errors import InvalidId

from app.db import get_db
from app.auth import decode_token
from app.services.routing import get_routing_provider
from app.services.telemetry import validate_coordinates, haversine_distance_meters
from app.landmarks_catalogue import is_point_within_campus, determine_campus_for_coordinates
from app.services.fare import (
    calculate_fare,
    generate_price_lock_hash,
    verify_quote_integrity,
    is_quote_expired,
    format_datetime_for_hash
)
from app.errors import (
    ValidationError,
    NotFoundError,
    ForbiddenError,
    AuthenticationError,
    APIError
)

quotes_bp = Blueprint("quotes", __name__, url_prefix="/api/v1/quotes")

def get_optional_authenticated_user_id() -> str | None:
    """Extract authenticated user ID from Authorization header if present and valid; else None."""
    auth_header = request.headers.get("Authorization", "")
    if not auth_header:
        return None
    parts = auth_header.split()
    if len(parts) == 2 and parts[0].lower() == "bearer":
        try:
            payload = decode_token(parts[1])
            return str(payload.get("sub"))
        except Exception:
            return None
    return None

def resolve_landmark(db, identifier: str, field_label: str) -> dict:
    """Resolve landmark by ObjectId or landmark code."""
    if not identifier or not isinstance(identifier, str):
        raise ValidationError(f"{field_label} identifier must be provided as a non-empty string.")
    
    clean_id = identifier.strip()
    query = {"$or": [{"code": clean_id.upper()}]}
    try:
        oid = ObjectId(clean_id)
        query["$or"].append({"_id": oid})
    except InvalidId:
        pass

    landmark = db["landmarks"].find_one(query)
    if not landmark:
        raise NotFoundError(
            f"Landmark specified for {field_label} ('{identifier}') does not exist.",
            details={"field": field_label, "value": identifier}
        )
    
    if not landmark.get("is_active", True):
        raise ValidationError(
            f"Landmark specified for {field_label} ('{landmark.get('name')}') is currently inactive.",
            details={"field": field_label, "code": landmark.get("code")}
        )
    
    return landmark

def resolve_location_spec(db, spec: Any, field_label: str, campus_hint: Optional[str] = None) -> dict:
    """
    Resolve a flexible location specification into an authoritative, validated location dictionary.
    Supports:
      1. String landmark identifier (code or ObjectId).
      2. Dict with location_type == 'LANDMARK' (and landmark_id, id, or code).
      3. Dict with location_type == 'CUSTOM_PIN' (and latitude, longitude, optional name, instructions).
    Enforces coordinate boundaries, campus limits, and safety invariants.
    """
    if spec is None:
        raise ValidationError(f"{field_label} location must be provided.")

    if isinstance(spec, str):
        landmark = resolve_landmark(db, spec, field_label)
        coords = landmark.get("location", {}).get("coordinates", [])
        if len(coords) < 2:
            raise ValidationError(f"Landmark for {field_label} has malformed coordinates.")
        return {
            "location_type": "LANDMARK",
            "id": str(landmark["_id"]),
            "code": landmark.get("code"),
            "name": landmark.get("name"),
            "campus": (landmark.get("campus") or "SAMARU").strip().upper(),
            "coordinates": [float(coords[0]), float(coords[1])],
            "pickup_instructions": None,
        }

    if not isinstance(spec, dict):
        raise ValidationError(f"Invalid {field_label} location format: must be string identifier or object.")

    loc_type = str(spec.get("location_type", "")).strip().upper()

    # If location_type is omitted, check whether an id/code or coordinates were passed
    if not loc_type:
        if spec.get("landmark_id") or spec.get("code") or spec.get("id"):
            loc_type = "LANDMARK"
        elif "latitude" in spec or "coordinates" in spec:
            loc_type = "CUSTOM_PIN"
        else:
            loc_type = "LANDMARK"

    if loc_type == "LANDMARK":
        identifier = spec.get("landmark_id") or spec.get("id") or spec.get("code")
        if not identifier:
            raise ValidationError(f"{field_label} landmark identifier ('landmark_id') is required.")
        landmark = resolve_landmark(db, str(identifier), field_label)
        coords = landmark.get("location", {}).get("coordinates", [])
        if len(coords) < 2:
            raise ValidationError(f"Landmark for {field_label} has malformed coordinates.")
        
        instructions = str(spec.get("pickup_instructions", "")).strip()[:200] if spec.get("pickup_instructions") else None
        return {
            "location_type": "LANDMARK",
            "id": str(landmark["_id"]),
            "code": landmark.get("code"),
            "name": landmark.get("name"),
            "campus": (landmark.get("campus") or "SAMARU").strip().upper(),
            "coordinates": [float(coords[0]), float(coords[1])],
            "pickup_instructions": instructions,
        }

    elif loc_type == "CUSTOM_PIN":
        lat_val = spec.get("latitude")
        lng_val = spec.get("longitude")
        if (lat_val is None or lng_val is None) and "coordinates" in spec:
            raw_c = spec["coordinates"]
            if isinstance(raw_c, (list, tuple)) and len(raw_c) >= 2:
                lng_val = raw_c[0]
                lat_val = raw_c[1]

        if lat_val is None or lng_val is None:
            raise ValidationError(f"Latitude and longitude are required for {field_label} custom pin.")

        lat, lng = validate_coordinates(lat_val, lng_val)

        # Enforce campus boundaries
        detected_campus = determine_campus_for_coordinates(lat, lng)
        if not detected_campus:
            raise ValidationError(
                f"Supplied {field_label} coordinates ({lat:.5f}, {lng:.5f}) are outside permissible ABU campus operating boundaries (Service restricted to Samaru and Kongo grounds).",
                details={"field": field_label, "latitude": lat, "longitude": lng}
            )

        # If campus was explicitly requested or hinted, verify matching campus
        requested_campus = (spec.get("campus") or campus_hint or "").strip().upper()
        if requested_campus and requested_campus in {"SAMARU", "KONGO"}:
            if detected_campus != requested_campus:
                raise ValidationError(
                    f"{field_label} coordinates belong to {detected_campus} campus, which does not match requested campus '{requested_campus}'.",
                    details={"field": field_label, "detected_campus": detected_campus, "requested_campus": requested_campus}
                )

        final_campus = requested_campus if requested_campus else detected_campus
        name = str(spec.get("name") or spec.get("label") or "Custom Pin").strip()[:100]
        instructions = str(spec.get("pickup_instructions", "")).strip()[:200] if spec.get("pickup_instructions") else None

        return {
            "location_type": "CUSTOM_PIN",
            "id": None,
            "code": None,
            "name": name,
            "campus": final_campus,
            "coordinates": [lng, lat],
            "pickup_instructions": instructions,
        }
    else:
        raise ValidationError(f"Unsupported location_type '{loc_type}'. Must be 'LANDMARK' or 'CUSTOM_PIN'.")

def sanitize_quote(quote_doc: dict) -> dict:
    """Format quote document for API response."""
    return {
        "id": str(quote_doc["_id"]),
        "user_id": quote_doc.get("user_id"),
        "pickup": quote_doc.get("pickup"),
        "destination": quote_doc.get("destination"),
        "vehicle_category": quote_doc.get("vehicle_category"),
        "distance_meters": quote_doc.get("distance_meters"),
        "duration_seconds": quote_doc.get("duration_seconds"),
        "routing_metadata": quote_doc.get("routing_metadata"),
        "fare_breakdown": quote_doc.get("fare_breakdown"),
        "price_lock_hash": quote_doc.get("price_lock_hash"),
        "is_expired": is_quote_expired(quote_doc),
        "expires_at": quote_doc.get("expires_at").isoformat() if isinstance(quote_doc.get("expires_at"), datetime) else str(quote_doc.get("expires_at")),
        "created_at": quote_doc.get("created_at").isoformat() if isinstance(quote_doc.get("created_at"), datetime) else str(quote_doc.get("created_at")),
    }

@quotes_bp.route("", methods=["POST"])
def request_fare_quote():
    """
    Generate deterministic fare quote for a proposed campus route.
    Accessible publicly to allow guest/prospective riders to check pricing estimates.
    Associates with user_id if valid Bearer token is provided.
    """
    if not request.is_json:
        raise ValidationError("Request Content-Type must be application/json.")
    
    data = request.get_json(silent=True)
    if not data:
        raise ValidationError("Empty or invalid JSON body provided.")

    pickup_spec = data.get("pickup") or data.get("pickup_landmark_id") or data.get("pickup_code")
    dest_spec = data.get("destination") or data.get("destination_landmark_id") or data.get("destination_code")
    raw_category = data.get("vehicle_category")

    if not pickup_spec:
        raise ValidationError("Pickup landmark identifier ('pickup_landmark_id') or pickup location is required.")
    if not dest_spec:
        raise ValidationError("Destination landmark identifier ('destination_landmark_id') or destination location is required.")
    if not raw_category or not isinstance(raw_category, str):
        raise ValidationError("Vehicle category ('vehicle_category') is required.")

    vehicle_category = raw_category.strip().upper()
    allowed_categories = current_app.config.get("ALLOWED_VEHICLE_CATEGORIES", ["CAR", "TRICYCLE", "MOTORCYCLE"])

    if vehicle_category not in allowed_categories:
        raise ValidationError(
            f"Unsupported vehicle category '{raw_category}'. Allowed categories are: {', '.join(allowed_categories)}.",
            details={"allowed_categories": allowed_categories}
        )

    # Policy Enforcement: Motorcycle Service Restriction
    if vehicle_category == "MOTORCYCLE":
        motorcycle_enabled = current_app.config.get("MOTORCYCLE_SERVICE_ENABLED", False)
        if not motorcycle_enabled:
            raise APIError(
                message="Motorcycle passenger transport is currently restricted under campus safety policies.",
                code="MOTORCYCLE_SERVICE_DISABLED",
                status_code=422,
                details={
                    "category": "MOTORCYCLE",
                    "policy_reason": "Motorcycle operations require formal verification with ABU Directorate of Security."
                }
            )

    db = get_db(current_app)

    # Resolve locations (handles both LANDMARK and CUSTOM_PIN)
    campus_hint = str(data.get("campus", "")).strip().upper() or None
    pickup = resolve_location_spec(db, pickup_spec, "pickup", campus_hint=campus_hint)
    dest = resolve_location_spec(db, dest_spec, "destination", campus_hint=campus_hint or pickup.get("campus"))

    # Disallow identical origin and destination
    if pickup.get("location_type") == "LANDMARK" and dest.get("location_type") == "LANDMARK":
        if (pickup.get("id") and pickup.get("id") == dest.get("id")) or (pickup.get("code") and pickup.get("code") == dest.get("code")):
            raise ValidationError(
                "Pickup and destination cannot be the same campus landmark.",
                details={"landmark_code": pickup.get("code")}
            )

    # Disallow cross-campus intra-campus trips (e.g. Samaru <-> Kongo)
    pickup_campus = (pickup.get("campus") or "").strip().upper()
    dest_campus = (dest.get("campus") or "").strip().upper()
    if pickup_campus != dest_campus:
        raise ValidationError(
            f"Cross-campus trips between {pickup_campus} and {dest_campus} are not supported for intra-campus rides.",
            details={
                "pickup_campus": pickup_campus,
                "destination_campus": dest_campus,
                "policy_reason": "Intra-campus ride service operates strictly within individual campus boundaries."
            }
        )

    # Extract coordinates [longitude, latitude]
    pickup_coords = pickup.get("coordinates", [])
    dest_coords = dest.get("coordinates", [])

    if len(pickup_coords) != 2 or len(dest_coords) != 2:
        raise ValidationError("Resolved locations have malformed coordinate data.")

    origin_lng, origin_lat = pickup_coords[0], pickup_coords[1]
    dest_lng, dest_lat = dest_coords[0], dest_coords[1]

    # Proximity check (minimum 50 meters)
    straight_dist = haversine_distance_meters(origin_lat, origin_lng, dest_lat, dest_lng)
    if straight_dist < 50.0:
        raise ValidationError(
            "Pickup and destination locations are too close to form a valid campus journey (minimum distance is 50 meters).",
            details={"distance_meters": round(straight_dist, 1)}
        )

    # Calculate road-network distance via configured routing provider
    provider = get_routing_provider(current_app)
    route_result = provider.calculate_route(
        origin_lat=origin_lat,
        origin_lng=origin_lng,
        dest_lat=dest_lat,
        dest_lng=dest_lng,
        vehicle_category=vehicle_category,
        campus=pickup.get("campus", "SAMARU")
    )

    # Compute fare using server-side configuration parameters
    fare_params = current_app.config.get("FARE_PARAMETERS", {})
    fare_breakdown = calculate_fare(
        distance_meters=route_result.distance_meters,
        duration_seconds=route_result.duration_seconds,
        vehicle_category=vehicle_category,
        fare_params=fare_params
    )

    # Generate quote identity, timestamps, and cryptographic integrity lock
    now = datetime.now(timezone.utc).replace(microsecond=0)
    expiry_minutes = current_app.config.get("QUOTE_EXPIRY_MINUTES", 5)
    expires_at = now + timedelta(minutes=expiry_minutes)

    quote_oid = ObjectId()
    secret = current_app.config["PRICE_LOCK_SECRET"]

    # Optional attribution to authenticated user
    user_id = get_optional_authenticated_user_id()

    price_lock_hash = generate_price_lock_hash(
        secret=secret,
        quote_id=str(quote_oid),
        user_id=user_id,
        pickup_id=str(pickup.get("id") or ""),
        pickup_code=pickup.get("code") or "",
        pickup_campus=pickup.get("campus", "SAMARU"),
        pickup_coords=pickup_coords,
        dest_id=str(dest.get("id") or ""),
        dest_code=dest.get("code") or "",
        dest_campus=dest.get("campus", "SAMARU"),
        dest_coords=dest_coords,
        vehicle_category=vehicle_category,
        distance_meters=route_result.distance_meters,
        duration_seconds=route_result.duration_seconds,
        total_fare=fare_breakdown["total_fare"],
        currency=fare_breakdown.get("currency", "NGN"),
        created_at_iso=format_datetime_for_hash(now),
        expires_at_iso=format_datetime_for_hash(expires_at),
        base_fare=fare_breakdown.get("base_fare", 0.0),
        distance_fare=fare_breakdown.get("distance_fare", 0.0),
        duration_fare=fare_breakdown.get("duration_fare", 0.0),
        minimum_fare=fare_breakdown.get("minimum_fare", 0.0),
        raw_total=fare_breakdown.get("raw_total", 0.0),
    )

    quote_doc = {
        "_id": quote_oid,
        "user_id": user_id,
        "pickup": {
            "location_type": pickup.get("location_type", "LANDMARK"),
            "id": pickup.get("id"),
            "code": pickup.get("code"),
            "name": pickup.get("name"),
            "campus": pickup.get("campus"),
            "coordinates": pickup_coords,
            "pickup_instructions": pickup.get("pickup_instructions"),
        },
        "destination": {
            "location_type": dest.get("location_type", "LANDMARK"),
            "id": dest.get("id"),
            "code": dest.get("code"),
            "name": dest.get("name"),
            "campus": dest.get("campus"),
            "coordinates": dest_coords,
        },
        "vehicle_category": vehicle_category,
        "distance_meters": route_result.distance_meters,
        "duration_seconds": route_result.duration_seconds,
        "routing_metadata": {
            "provider": getattr(route_result, "provider", "osrm"),
            "is_fallback": getattr(route_result, "is_fallback", False),
            "tortuosity_factor": getattr(route_result, "tortuosity_factor", 1.0),
        },
        "fare_breakdown": fare_breakdown,
        "price_lock_hash": price_lock_hash,
        "expires_at": expires_at,
        "created_at": now,
    }

    db["fare_quotes"].insert_one(quote_doc)

    # Issue cryptographically signed guest booking token for unauthenticated riders
    guest_booking_token = None
    if user_id is None:
        import secrets
        import jwt
        from app.auth import get_jwt_secret, get_jwt_algorithm
        guest_payload = {
            "sub": "guest",
            "quote_id": str(quote_oid),
            "session_id": secrets.token_hex(16),
            "iat": datetime.now(timezone.utc),
            "exp": expires_at,
        }
        guest_booking_token = jwt.encode(guest_payload, get_jwt_secret(), algorithm=get_jwt_algorithm())

    res_body = {
        "message": "Fare quote generated successfully.",
        "quote": sanitize_quote(quote_doc)
    }
    if guest_booking_token:
        res_body["guest_booking_token"] = guest_booking_token

    return jsonify(res_body), 201

@quotes_bp.route("/<quote_id>", methods=["GET"])
def get_quote_details(quote_id: str):
    """
    Retrieve quote details by ID and verify cryptographic integrity and expiration.
    Enforces ownership check if quote was created by an authenticated user.
    """
    try:
        oid = ObjectId(quote_id)
    except InvalidId:
        raise ValidationError("Quote ID must be a valid 24-character hexadecimal ObjectId.")

    db = get_db(current_app)
    quote = db["fare_quotes"].find_one({"_id": oid})

    if not quote:
        raise NotFoundError("Fare quote was not found or has expired.")

    # Ownership enforcement: private quotes require authentication and owner or admin role
    caller_id = get_optional_authenticated_user_id()
    quote_user = quote.get("user_id")
    if quote_user:
        if not caller_id:
            raise AuthenticationError(
                "Authentication required to access this private fare quote.",
                code="AUTH_REQUIRED"
            )
        if quote_user != caller_id:
            user_record = db["users"].find_one({"_id": ObjectId(caller_id)}) if ObjectId.is_valid(caller_id) else None
            if not user_record or user_record.get("role") != "ADMIN":
                raise ForbiddenError("You do not have permission to access another user's fare quote.")

    # Cryptographic integrity check
    secret = current_app.config["PRICE_LOCK_SECRET"]
    if not verify_quote_integrity(quote, secret):
        raise APIError(
            message="Fare quote has been tampered with or corrupted.",
            code="PRICE_LOCK_TAMPERED",
            status_code=422
        )

    return jsonify({
        "quote": sanitize_quote(quote)
    }), 200
