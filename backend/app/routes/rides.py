import hashlib
import json
import secrets
import logging
import math
from datetime import datetime, timezone, timedelta
from flask import Blueprint, request, jsonify, current_app, g
from bson import ObjectId
from bson.errors import InvalidId
from pymongo import ReturnDocument
from pymongo.errors import DuplicateKeyError

logger = logging.getLogger(__name__)

from app.db import get_db
from app.auth import decode_token, token_required, roles_required
from app.routes.auth import normalize_phone
from app.services.fare import verify_quote_integrity, is_quote_expired
from app.services.ride_state import RideStatus, transition_ride_state_in_db
from app.services.driver_eligibility import check_driver_eligibility, reconcile_driver_assignment
from app.services.dispatch import get_available_rides_for_driver, notify_eligible_drivers
from app.services.telemetry import verify_driver_arrival, ingest_driver_location
from app.services.routing import get_routing_provider
from app.events import emit_ride_status_change, emit_driver_location_update
from app.errors import (
    ValidationError,
    NotFoundError,
    ForbiddenError,
    AuthenticationError,
    ConflictError,
    APIError
)

rides_bp = Blueprint("rides", __name__, url_prefix="/api/v1/rides")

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

def sanitize_ride(ride_doc: dict, viewer_id: str | None = None, is_admin: bool | None = None, is_guest_viewer: bool = False) -> dict:
    """
    Sanitize ride document for external API representation, enforcing strict privacy
    and PII minimization across lifecycle states.
    Contact numbers are only visible between assigned passenger and driver during active trips.
    """
    if viewer_id is None:
        try:
            if hasattr(g, "current_user") and g.current_user:
                viewer_id = str(g.current_user.get("_id", ""))
                if is_admin is None:
                    is_admin = (g.current_user.get("role") == "ADMIN")
            else:
                viewer_id = get_optional_authenticated_user_id()
        except Exception:
            viewer_id = None

    if is_admin is None:
        is_admin = False

    status = ride_doc.get("status")
    is_active_assigned = status in [
        RideStatus.DRIVER_ASSIGNED,
        RideStatus.DRIVER_ARRIVED,
        RideStatus.TRIP_IN_PROGRESS,
    ]

    driver_id = str(ride_doc.get("driver_id")) if ride_doc.get("driver_id") else None
    passenger_id = str(ride_doc.get("passenger_id")) if ride_doc.get("passenger_id") else None

    is_passenger_viewer = bool((viewer_id and passenger_id and viewer_id == passenger_id) or is_guest_viewer)
    is_driver_viewer = bool(viewer_id and driver_id and viewer_id == driver_id)

    # Assigned driver can see passenger contact during active trip; passenger can always see their own
    can_see_passenger_phone = bool(is_admin or (is_active_assigned and is_driver_viewer) or is_passenger_viewer)

    # Assigned passenger can see driver contact during active trip; driver can always see their own
    can_see_driver_phone = bool(is_admin or (is_active_assigned and is_passenger_viewer) or is_driver_viewer)

    raw_passenger = ride_doc.get("passenger") or {}
    passenger_data = {
        "name": raw_passenger.get("name"),
        "phone": raw_passenger.get("phone") if can_see_passenger_phone else None,
    }

    raw_driver = ride_doc.get("driver_info")
    driver_info_data = None
    if raw_driver and isinstance(raw_driver, dict):
        driver_info_data = {
            "driver_id": raw_driver.get("driver_id"),
            "name": raw_driver.get("name"),
            "phone": raw_driver.get("phone") if can_see_driver_phone else None,
        }

    pickup_data = dict(ride_doc.get("pickup", {}))
    if "pickup_instructions" not in pickup_data and ride_doc.get("pickup_instructions"):
        pickup_data["pickup_instructions"] = ride_doc.get("pickup_instructions")

    return {
        "id": str(ride_doc["_id"]),
        "ride_code": ride_doc.get("ride_code"),
        "quote_id": str(ride_doc.get("quote_id")),
        "passenger_id": ride_doc.get("passenger_id"),
        "passenger_type": ride_doc.get("passenger_type"),
        "passenger": passenger_data,
        "pickup": pickup_data,
        "destination": ride_doc.get("destination"),
        "vehicle_category": ride_doc.get("vehicle_category"),
        "distance_meters": ride_doc.get("distance_meters"),
        "duration_seconds": ride_doc.get("duration_seconds"),
        "fare": ride_doc.get("fare"),
        "price_lock_hash": ride_doc.get("price_lock_hash"),
        "status": ride_doc.get("status"),
        "status_history": [
            {
                "status": h.get("status"),
                "timestamp": h.get("timestamp").isoformat() if isinstance(h.get("timestamp"), datetime) else str(h.get("timestamp")),
                "actor": h.get("actor"),
                "reason": h.get("reason"),
            }
            for h in ride_doc.get("status_history", [])
        ],
        "driver_id": ride_doc.get("driver_id"),
        "driver_info": driver_info_data,
        "vehicle_info": ride_doc.get("vehicle_info"),
        "driver_assigned_at": ride_doc.get("driver_assigned_at").isoformat() if isinstance(ride_doc.get("driver_assigned_at"), datetime) else ride_doc.get("driver_assigned_at"),
        "driver_arrived_at": ride_doc.get("driver_arrived_at").isoformat() if isinstance(ride_doc.get("driver_arrived_at"), datetime) else ride_doc.get("driver_arrived_at"),
        "trip_started_at": ride_doc.get("trip_started_at").isoformat() if isinstance(ride_doc.get("trip_started_at"), datetime) else ride_doc.get("trip_started_at"),
        "completed_at": ride_doc.get("completed_at").isoformat() if isinstance(ride_doc.get("completed_at"), datetime) else ride_doc.get("completed_at"),
        "cancelled_at": ride_doc.get("cancelled_at").isoformat() if isinstance(ride_doc.get("cancelled_at"), datetime) else ride_doc.get("cancelled_at"),
        "rating": ride_doc.get("rating"),
        "notes": ride_doc.get("notes"),
        "created_at": ride_doc.get("created_at").isoformat() if isinstance(ride_doc.get("created_at"), datetime) else str(ride_doc.get("created_at")),
        "updated_at": ride_doc.get("updated_at").isoformat() if isinstance(ride_doc.get("updated_at"), datetime) else str(ride_doc.get("updated_at")),
    }

@rides_bp.route("/book", methods=["POST"])
def book_ride():
    """
    Convert a verified, unexpired fare quote into a ride booking.
    Enforces idempotency, quote ownership, atomic consumption, and product safety policies.
    """
    # 1. Validate Idempotency-Key header
    idempotency_key = request.headers.get("Idempotency-Key", "").strip()
    if not idempotency_key:
        raise ValidationError(
            "Header 'Idempotency-Key' is required for booking creation.",
            code="MISSING_IDEMPOTENCY_KEY",
            details={"header": "Idempotency-Key"}
        )
    
    if len(idempotency_key) < 16 or len(idempotency_key) > 128:
        raise ValidationError(
            "Idempotency-Key must be between 16 and 128 characters in length.",
            code="INVALID_IDEMPOTENCY_KEY",
            details={"length": len(idempotency_key), "min": 16, "max": 128}
        )

    # Printable non-whitespace ASCII characters check
    if not all(32 < ord(c) < 127 for c in idempotency_key):
        raise ValidationError(
            "Idempotency-Key must contain only printable, non-whitespace ASCII characters.",
            code="INVALID_IDEMPOTENCY_KEY"
        )

    # 2. Validate request JSON payload
    if not request.is_json:
        raise ValidationError("Request Content-Type must be application/json.")
    
    data = request.get_json(silent=True)
    if not data or not isinstance(data, dict):
        raise ValidationError("Empty or invalid JSON body provided.")

    quote_id = data.get("quote_id")
    if not quote_id or not isinstance(quote_id, str):
        raise ValidationError("Field 'quote_id' is required as a string.", details={"field": "quote_id"})

    try:
        quote_oid = ObjectId(quote_id.strip())
    except InvalidId:
        raise ValidationError("Field 'quote_id' must be a valid 24-character hexadecimal ObjectId.", details={"quote_id": quote_id})

    # 3. Lookup stored quote and determine caller identity
    db = get_db(current_app)
    quote = db["fare_quotes"].find_one({"_id": quote_oid})
    if not quote:
        raise NotFoundError(
            f"Fare quote '{quote_id}' was not found.",
            details={"quote_id": quote_id}
        )

    caller_id = get_optional_authenticated_user_id()
    quote_user = quote.get("user_id")

    if quote_user:
        # Private quote: requires authentication and ownership
        if not caller_id:
            raise AuthenticationError(
                "Authentication required to book this private fare quote.",
                code="AUTH_REQUIRED"
            )
        if quote_user != caller_id:
            raise ForbiddenError(
                "You do not have permission to book a ride using another user's fare quote.",
                code="QUOTE_OWNERSHIP_MISMATCH",
                details={"quote_id": quote_id}
            )
        caller_key = f"auth:{caller_id}"
    else:
        # Guest quote: can be claimed by authenticated user or unauthenticated guest with token
        if caller_id:
            caller_key = f"auth:{caller_id}"
        else:
            guest_token = request.headers.get("X-Guest-Token") or data.get("guest_booking_token")
            if not guest_token:
                raise AuthenticationError(
                    "Guest ride booking requires a valid 'guest_booking_token' issued with the guest fare quote.",
                    code="GUEST_TOKEN_REQUIRED"
                )
            try:
                token_payload = decode_token(guest_token)
                if token_payload.get("sub") != "guest" or token_payload.get("quote_id") != str(quote_oid):
                    raise AuthenticationError("Guest booking token does not match the requested fare quote.", code="INVALID_GUEST_TOKEN")
                session_id = token_payload.get("session_id")
                if not session_id:
                    raise AuthenticationError("Malformed guest booking token.", code="INVALID_GUEST_TOKEN")
                caller_key = f"guest:{session_id}"
            except APIError as api_err:
                if api_err.code in ("TOKEN_INVALID", "TOKEN_EXPIRED", "TOKEN_PAYLOAD_INVALID"):
                    raise AuthenticationError("Invalid or expired guest booking token.", code="INVALID_GUEST_TOKEN")
                raise
            except Exception as ex:
                raise AuthenticationError(f"Invalid or expired guest booking token: {str(ex)}", code="INVALID_GUEST_TOKEN")
    
    # Compute deterministic hash of request body
    request_data_canonical = json.dumps(data, sort_keys=True, separators=(",", ":")).encode("utf-8")
    request_hash = hashlib.sha256(request_data_canonical).hexdigest()

    now = datetime.now(timezone.utc).replace(microsecond=0)
    attempt_id = secrets.token_hex(16)
    idemp_lease_sec = current_app.config.get("IDEMPOTENCY_LEASE_SECONDS", 30)
    quote_lease_sec = current_app.config.get("BOOKING_RESERVATION_LEASE_SECONDS", 30)

    # 4. Idempotency Check & Atomic Key Acquisition
    existing_idemp = db["idempotency_records"].find_one({"caller_key": caller_key, "key": idempotency_key})
    if existing_idemp:
        if existing_idemp.get("request_hash") != request_hash:
            raise ConflictError(
                "Idempotency key has already been used with different request parameters.",
                code="IDEMPOTENCY_CONFLICT",
                details={"key": idempotency_key}
            )
        
        status = existing_idemp.get("status")
        if status == "COMPLETED":
            return jsonify(existing_idemp["response_body"]), existing_idemp["response_status"]
        
        # Check if ride was already created (recovery from crash before idempotency update)
        existing_ride = db["rides"].find_one({"quote_id": str(quote_oid), "idempotency_key": idempotency_key})
        if existing_ride:
            # Verify caller ownership before replaying response
            is_valid_caller = False
            if caller_id and existing_ride.get("passenger_id") == caller_id:
                is_valid_caller = True
            elif not caller_id and existing_ride.get("passenger_type") == "GUEST":
                if existing_idemp.get("caller_key") == caller_key:
                    is_valid_caller = True
            
            if not is_valid_caller:
                raise ConflictError(
                    "This fare quote has already been consumed by another ride booking.",
                    code="QUOTE_ALREADY_CONSUMED",
                    details={"quote_id": quote_id}
                )

            replay_body = {
                "message": "Ride booking created successfully. Awaiting driver assignment.",
                "ride": sanitize_ride(existing_ride)
            }
            db["idempotency_records"].update_one(
                {"_id": existing_idemp["_id"]},
                {"$set": {"status": "COMPLETED", "response_status": 201, "response_body": replay_body, "ride_id": existing_ride["_id"], "completed_at": now}}
            )
            # Ensure quote is committed to BOOKED
            db["fare_quotes"].update_one(
                {"_id": quote_oid},
                {"$set": {"is_consumed": True, "booking_state": "BOOKED", "consumed_at": existing_ride.get("created_at", now), "booked_ride_id": str(existing_ride["_id"])}}
            )
            return jsonify(replay_body), 201

        # Check if in-progress lease is still active
        rec_time = existing_idemp.get("updated_at") or existing_idemp.get("created_at")
        if rec_time:
            if rec_time.tzinfo is None:
                rec_time = rec_time.replace(tzinfo=timezone.utc)
            age_sec = (now - rec_time).total_seconds()
            if age_sec < idemp_lease_sec:
                raise ConflictError(
                    "A booking request with this Idempotency-Key is currently in progress.",
                    code="CONCURRENT_REQUEST_IN_PROGRESS"
                )

        # Stale in-progress attempt: atomically reclaim lease with find_one_and_update
        lease_cutoff = now - timedelta(seconds=idemp_lease_sec)
        reclaimed = db["idempotency_records"].find_one_and_update(
            {
                "_id": existing_idemp["_id"],
                "status": "IN_PROGRESS",
                "$or": [
                    {"updated_at": {"$lt": lease_cutoff}},
                    {"updated_at": {"$exists": False}, "created_at": {"$lt": lease_cutoff}},
                ]
            },
            {
                "$set": {
                    "attempt_id": attempt_id,
                    "request_hash": request_hash,
                    "updated_at": now
                }
            },
            return_document=ReturnDocument.AFTER
        )
        if not reclaimed:
            raise ConflictError(
                "A booking request with this Idempotency-Key is currently in progress.",
                code="CONCURRENT_REQUEST_IN_PROGRESS"
            )
    else:
        # 5. Atomic Reservation of New Idempotency Key
        try:
            db["idempotency_records"].insert_one({
                "caller_key": caller_key,
                "key": idempotency_key,
                "attempt_id": attempt_id,
                "request_hash": request_hash,
                "status": "IN_PROGRESS",
                "created_at": now,
                "updated_at": now
            })
        except DuplicateKeyError:
            # Race condition on concurrent key insertion: fetch and evaluate
            existing = db["idempotency_records"].find_one({"caller_key": caller_key, "key": idempotency_key})
            if existing:
                if existing.get("request_hash") != request_hash:
                    raise ConflictError("Idempotency key has already been used with different request parameters.", code="IDEMPOTENCY_CONFLICT")
                if existing.get("status") == "COMPLETED":
                    return jsonify(existing["response_body"]), existing["response_status"]
            raise ConflictError("A booking request with this Idempotency-Key is currently in progress.", code="CONCURRENT_REQUEST_IN_PROGRESS")

    # 7. Check quote expiration
    if is_quote_expired(quote):
        db["idempotency_records"].delete_one({"caller_key": caller_key, "key": idempotency_key, "status": "IN_PROGRESS"})
        raise APIError(
            message="Fare quote has expired. Please generate a fresh fare quote.",
            code="QUOTE_EXPIRED",
            status_code=422,
            details={"quote_id": quote_id, "expires_at": str(quote.get("expires_at"))}
        )

    # 8. Check cryptographic price-lock integrity
    secret = current_app.config["PRICE_LOCK_SECRET"]
    if not verify_quote_integrity(quote, secret):
        db["idempotency_records"].delete_one({"caller_key": caller_key, "key": idempotency_key, "status": "IN_PROGRESS"})
        raise APIError(
            message="Fare quote has been tampered with or corrupted.",
            code="PRICE_LOCK_TAMPERED",
            status_code=422,
            details={"quote_id": quote_id}
        )

    # 9. Check vehicle category policy
    vehicle_category = quote.get("vehicle_category", "").upper()
    if vehicle_category == "MOTORCYCLE":
        motorcycle_enabled = current_app.config.get("MOTORCYCLE_SERVICE_ENABLED", False)
        if not motorcycle_enabled:
            db["idempotency_records"].delete_one({"caller_key": caller_key, "key": idempotency_key, "status": "IN_PROGRESS"})
            raise APIError(
                message="Motorcycle passenger transport is currently restricted under campus safety policies.",
                code="MOTORCYCLE_SERVICE_DISABLED",
                status_code=422,
                details={
                    "category": "MOTORCYCLE",
                    "policy_reason": "Motorcycle operations require formal verification with ABU Directorate of Security."
                }
            )

    # 10. Verify campus operational boundary
    pickup_campus = (quote.get("pickup", {}).get("campus") or "").strip().upper()
    dest_campus = (quote.get("destination", {}).get("campus") or "").strip().upper()
    if pickup_campus != dest_campus:
        db["idempotency_records"].delete_one({"caller_key": caller_key, "key": idempotency_key, "status": "IN_PROGRESS"})
        raise ValidationError(
            f"Cross-campus trips between {pickup_campus} and {dest_campus} are not supported for intra-campus rides.",
            details={"pickup_campus": pickup_campus, "destination_campus": dest_campus}
        )

    # 10. Passenger profile resolution (PII minimized)
    passenger_info = {}

    if quote_user:
        user_record = db["users"].find_one({"_id": ObjectId(caller_id)})
        if not user_record or not user_record.get("is_active", True):
            db["idempotency_records"].delete_one({"caller_key": caller_key, "key": idempotency_key, "status": "IN_PROGRESS"})
            raise ForbiddenError("Account is inactive or disabled.", code="ACCOUNT_INACTIVE")
        
        # Privacy-conscious passenger information: exclude matric_number, staff_number, and role
        passenger_info = {
            "user_id": caller_id,
            "name": user_record.get("full_name"),
            "email": user_record.get("email"),
            "phone": user_record.get("phone"),
        }
    else:
        # Guest quote
        if caller_id:
            # Authenticated user claiming guest quote
            user_record = db["users"].find_one({"_id": ObjectId(caller_id)})
            if not user_record or not user_record.get("is_active", True):
                db["idempotency_records"].delete_one({"caller_key": caller_key, "key": idempotency_key, "status": "IN_PROGRESS"})
                raise ForbiddenError("Account is inactive or disabled.", code="ACCOUNT_INACTIVE")
            
            passenger_info = {
                "user_id": caller_id,
                "name": user_record.get("full_name"),
                "email": user_record.get("email"),
                "phone": user_record.get("phone"),
            }
        else:
            # Unauthenticated guest rider booking: require safety contact details
            p_name = str(data.get("passenger_name", "")).strip()
            p_phone = str(data.get("passenger_phone", "")).strip()
            if not p_name or len(p_name) < 2 or len(p_name) > 60:
                db["idempotency_records"].delete_one({"caller_key": caller_key, "key": idempotency_key, "status": "IN_PROGRESS"})
                raise ValidationError(
                    "Guest ride booking requires a valid passenger_name (2-60 characters).",
                    details={"field": "passenger_name"}
                )
            if not p_phone:
                db["idempotency_records"].delete_one({"caller_key": caller_key, "key": idempotency_key, "status": "IN_PROGRESS"})
                raise ValidationError(
                    "Guest ride booking requires a valid passenger_phone for campus safety and contact.",
                    details={"field": "passenger_phone"}
                )
            try:
                norm_phone = normalize_phone(p_phone)
            except ValidationError as ve:
                db["idempotency_records"].delete_one({"caller_key": caller_key, "key": idempotency_key, "status": "IN_PROGRESS"})
                raise ValidationError(f"Invalid guest passenger_phone: {str(ve)}", details={"field": "passenger_phone"})

            passenger_info = {
                "user_id": None,
                "name": p_name,
                "phone": norm_phone,
                "email": None,
            }

    # 12. Check if a ride already exists for this quote (hard-crash recovery or completed booking)
    existing_ride = db["rides"].find_one({"quote_id": str(quote_oid)})
    if existing_ride:
        is_owner = False
        if caller_id and existing_ride.get("passenger_id") == caller_id:
            is_owner = True
        elif not caller_id and existing_ride.get("passenger_type") == "GUEST":
            # Guest booking: verify idempotency key and matching guest quote session
            if existing_ride.get("idempotency_key") == idempotency_key:
                is_owner = True

        if is_owner and existing_ride.get("idempotency_key") == idempotency_key:
            # Reconcile completed state from prior interrupted attempt
            replay_body = {
                "message": "Ride booking created successfully. Awaiting driver assignment.",
                "ride": sanitize_ride(existing_ride, viewer_id=caller_id, is_guest_viewer=(caller_id is None))
            }
            db["fare_quotes"].update_one(
                {"_id": quote_oid},
                {"$set": {"is_consumed": True, "booking_state": "BOOKED", "consumed_at": existing_ride.get("created_at", now), "booked_ride_id": str(existing_ride["_id"])}}
            )
            db["idempotency_records"].update_one(
                {"caller_key": caller_key, "key": idempotency_key, "attempt_id": attempt_id},
                {"$set": {"status": "COMPLETED", "response_status": 201, "response_body": replay_body, "ride_id": existing_ride["_id"], "completed_at": now}}
            )
            return jsonify(replay_body), 201
        else:
            db["idempotency_records"].delete_one({"caller_key": caller_key, "key": idempotency_key, "attempt_id": attempt_id, "status": "IN_PROGRESS"})
            raise ConflictError(
                "This fare quote has already been consumed by another ride booking.",
                code="QUOTE_ALREADY_CONSUMED",
                details={"quote_id": quote_id}
            )

    # Check if quote is already permanently BOOKED
    if quote.get("is_consumed") is True or quote.get("booking_state") == "BOOKED":
        db["idempotency_records"].delete_one({"caller_key": caller_key, "key": idempotency_key, "attempt_id": attempt_id, "status": "IN_PROGRESS"})
        raise ConflictError(
            "This fare quote has already been used to create a ride booking.",
            code="QUOTE_ALREADY_CONSUMED",
            details={"quote_id": quote_id}
        )

    # 12b. Prevent multiple active rides per authenticated passenger (SEC-04)
    if caller_id:
        existing_active = db["rides"].find_one({
            "passenger_id": caller_id,
            "is_active_trip": True
        })
        if existing_active:
            if existing_active.get("idempotency_key") == idempotency_key:
                replay_body = {
                    "message": "Ride booking created successfully. Awaiting driver assignment.",
                    "ride": sanitize_ride(existing_active)
                }
                return jsonify(replay_body), 201
            db["idempotency_records"].delete_one({"caller_key": caller_key, "key": idempotency_key, "attempt_id": attempt_id, "status": "IN_PROGRESS"})
            raise ConflictError(
                "Passenger already has an active ride in progress.",
                code="ACTIVE_RIDE_ALREADY_EXISTS",
                details={"active_ride_id": str(existing_active["_id"]), "status": existing_active.get("status")}
            )

    # 13. Atomic Quote Reservation with Fencing Token and Lease Timeout
    ride_oid = ObjectId()
    quote_lease_cutoff = now - timedelta(seconds=quote_lease_sec)

    reserved_quote = db["fare_quotes"].find_one_and_update(
        {
            "_id": quote_oid,
            "is_consumed": {"$ne": True},
            "booking_state": {"$ne": "BOOKED"},
            "$or": [
                {"booking_state": "AVAILABLE"},
                {"booking_state": {"$exists": False}},
                {"booking_state": "RESERVED", "reserved_at": {"$lt": quote_lease_cutoff}},
                {"reservation_key": idempotency_key, "reservation_caller": caller_key}
            ]
        },
        {
            "$set": {
                "booking_state": "RESERVED",
                "reserved_at": now,
                "reservation_token": attempt_id,
                "reservation_key": idempotency_key,
                "reservation_caller": caller_key,
                "pending_ride_id": str(ride_oid)
            }
        },
        return_document=ReturnDocument.AFTER
    )

    if not reserved_quote:
        db["idempotency_records"].delete_one({"caller_key": caller_key, "key": idempotency_key, "attempt_id": attempt_id, "status": "IN_PROGRESS"})
        raise ConflictError(
            "This fare quote has already been used or reserved for another ride booking.",
            code="QUOTE_ALREADY_CONSUMED",
            details={"quote_id": quote_id}
        )

    # 14. Create ride document
    ride_code = f"ABU-RIDE-{now.strftime('%Y%m%d')}-{str(ride_oid)[-6:].upper()}"
    pickup_doc = dict(quote["pickup"])
    if data.get("pickup_instructions"):
        pickup_doc["pickup_instructions"] = str(data["pickup_instructions"]).strip()[:200]

    ride_doc = {
        "_id": ride_oid,
        "ride_code": ride_code,
        "quote_id": str(quote_oid),
        "passenger_id": caller_id,
        "passenger_type": "AUTHENTICATED" if caller_id else "GUEST",
        "passenger": passenger_info,
        "pickup": pickup_doc,
        "destination": quote["destination"],
        "vehicle_category": vehicle_category,
        "distance_meters": quote["distance_meters"],
        "duration_seconds": quote["duration_seconds"],
        "fare": quote["fare_breakdown"],
        "price_lock_hash": quote["price_lock_hash"],
        "status": RideStatus.REQUESTING,
        "status_history": [
            {
                "status": RideStatus.REQUESTING,
                "timestamp": now,
                "actor": caller_id or "GUEST",
                "reason": "Ride booked by passenger"
            }
        ],
        "driver_id": None,
        "driver_info": None,
        "vehicle_info": None,
        "idempotency_key": idempotency_key,
        "is_active_trip": True,
        "notes": str(data.get("notes", "")).strip()[:200],
        "created_at": now,
        "updated_at": now,
    }

    # Pre-insert fence check: verify this attempt still holds the active reservation
    active_reservation = db["fare_quotes"].find_one({
        "_id": quote_oid,
        "reservation_token": attempt_id,
        "booking_state": "RESERVED"
    })
    if not active_reservation:
        db["idempotency_records"].delete_one({"caller_key": caller_key, "key": idempotency_key, "attempt_id": attempt_id, "status": "IN_PROGRESS"})
        raise ConflictError(
            "Booking reservation expired or was superseded before ride creation.",
            code="RESERVATION_SUPERSEDED",
            details={"quote_id": quote_id}
        )

    try:
        db["rides"].insert_one(ride_doc)
    except Exception as ex:
        # FENCED COMPENSATION ROLLBACK:
        # Strictly condition rollback on reservation_token == attempt_id!
        # If the reservation lease expired and another worker took over,
        # reservation_token will NOT match attempt_id, preventing stale workers from releasing newer reservations.
        db["fare_quotes"].update_one(
            {"_id": quote_oid, "reservation_token": attempt_id},
            {
                "$set": {"booking_state": "AVAILABLE"},
                "$unset": {
                    "reserved_at": "",
                    "reservation_token": "",
                    "reservation_key": "",
                    "reservation_caller": "",
                    "pending_ride_id": ""
                }
            }
        )
        db["idempotency_records"].delete_one({"caller_key": caller_key, "key": idempotency_key, "attempt_id": attempt_id, "status": "IN_PROGRESS"})
        
        if isinstance(ex, DuplicateKeyError):
            # Check if this error was caused by passenger active ride constraint
            if caller_id:
                active_clash = db["rides"].find_one({"passenger_id": caller_id, "is_active_trip": True})
                if active_clash and str(active_clash.get("quote_id")) != str(quote_oid):
                    raise ConflictError(
                        "Passenger already has an active ride in progress.",
                        code="ACTIVE_RIDE_ALREADY_EXISTS",
                        details={"active_ride_id": str(active_clash["_id"]), "status": active_clash.get("status")}
                    )

            # Check if this exact booking already succeeded in a concurrent or recovered run
            existing = db["rides"].find_one({"quote_id": str(quote_oid)})
            if existing and existing.get("idempotency_key") == idempotency_key:
                replay_body = {
                    "message": "Ride booking created successfully. Awaiting driver assignment.",
                    "ride": sanitize_ride(existing, viewer_id=caller_id, is_guest_viewer=(caller_id is None))
                }
                db["fare_quotes"].update_one(
                    {"_id": quote_oid},
                    {"$set": {"is_consumed": True, "booking_state": "BOOKED", "consumed_at": existing.get("created_at", now), "booked_ride_id": str(existing["_id"])}}
                )
                db["idempotency_records"].update_one(
                    {"caller_key": caller_key, "key": idempotency_key, "attempt_id": attempt_id},
                    {"$set": {"status": "COMPLETED", "response_status": 201, "response_body": replay_body, "ride_id": existing["_id"], "completed_at": now}}
                )
                return jsonify(replay_body), 201
            raise ConflictError(
                "This fare quote has already been consumed by an existing ride booking.",
                code="QUOTE_ALREADY_CONSUMED",
                details={"quote_id": quote_id}
            )
        raise APIError(f"Database error creating ride booking: {str(ex)}", status_code=500)

    # 15. Finalize Quote & Complete Idempotency Record (Fenced on reservation_token)
    db["fare_quotes"].update_one(
        {"_id": quote_oid, "reservation_token": attempt_id},
        {
            "$set": {
                "is_consumed": True,
                "booking_state": "BOOKED",
                "consumed_at": now,
                "booked_ride_id": str(ride_oid)
            }
        }
    )

    response_body = {
        "message": "Ride booking created successfully. Awaiting driver assignment.",
        "ride": sanitize_ride(ride_doc, viewer_id=caller_id, is_guest_viewer=(caller_id is None))
    }
    response_status = 201

    try:
        db["idempotency_records"].update_one(
            {"caller_key": caller_key, "key": idempotency_key, "attempt_id": attempt_id},
            {
                "$set": {
                    "status": "COMPLETED",
                    "response_status": response_status,
                    "response_body": response_body,
                    "ride_id": ride_oid,
                    "completed_at": now
                }
            }
        )
    except Exception:
        # Non-fatal: ride was inserted and quote booked; idempotent retries will reconcile
        pass

    notify_eligible_drivers(db, ride_doc, current_app.config)
    return jsonify(response_body), 201

@rides_bp.route("/active", methods=["GET"])
@token_required
def get_active_ride():
    """
    Active ride recovery endpoint for client session rehydration and crash recovery.
    Returns the caller's currently active (non-terminal) ride as passenger or assigned driver.
    Deterministic precedence: TRIP_IN_PROGRESS > DRIVER_ARRIVED > DRIVER_ASSIGNED > REQUESTING.
    Returns {"active_ride": null} if no active ride exists for this user.
    """
    caller_id = str(g.current_user["_id"])
    db = get_db(current_app)

    # Reconcile driver assignment if caller is a driver
    reconcile_driver_assignment(db, caller_id)

    query = {
        "status": {
            "$in": [
                RideStatus.TRIP_IN_PROGRESS,
                RideStatus.DRIVER_ARRIVED,
                RideStatus.DRIVER_ASSIGNED,
                RideStatus.REQUESTING
            ]
        },
        "$or": [
            {"passenger_id": caller_id},
            {"driver_id": caller_id}
        ]
    }

    candidates = list(db["rides"].find(query))
    if not candidates:
        return jsonify({"active_ride": None}), 200

    # Deterministic status priority sort
    status_priority = {
        RideStatus.TRIP_IN_PROGRESS: 1,
        RideStatus.DRIVER_ARRIVED: 2,
        RideStatus.DRIVER_ASSIGNED: 3,
        RideStatus.REQUESTING: 4,
    }

    def sort_key(r):
        prio = status_priority.get(r.get("status"), 99)
        c_at = r.get("created_at")
        if isinstance(c_at, datetime):
            ts = c_at.timestamp()
        else:
            ts = 0.0
        return (prio, -ts)

    candidates.sort(key=sort_key)
    active_ride = candidates[0]

    return jsonify({"active_ride": sanitize_ride(active_ride)}), 200

@rides_bp.route("/<ride_id>", methods=["GET"])
def get_ride_details(ride_id: str):
    """
    Retrieve ride details by ID.
    Enforces passenger, guest token, or admin authorization.
    """
    try:
        oid = ObjectId(ride_id.strip())
    except InvalidId:
        raise ValidationError("Ride ID must be a valid 24-character hexadecimal ObjectId.")

    db = get_db(current_app)
    ride = db["rides"].find_one({"_id": oid})

    if not ride:
        raise NotFoundError(f"Ride '{ride_id}' was not found.", details={"ride_id": ride_id})

    caller_id = get_optional_authenticated_user_id()
    passenger_id = ride.get("passenger_id")
    is_guest_viewer = False

    # Authorization enforcement
    if passenger_id:
        if not caller_id:
            raise AuthenticationError("Authentication required to access this ride.", code="AUTH_REQUIRED")
        if passenger_id != caller_id:
            # Allow assigned driver or system admin
            is_assigned_driver = (ride.get("driver_id") == caller_id)
            if not is_assigned_driver:
                user_record = db["users"].find_one({"_id": ObjectId(caller_id)}) if ObjectId.is_valid(caller_id) else None
                if not user_record or user_record.get("role") != "ADMIN":
                    raise ForbiddenError("You do not have permission to view another passenger's ride.")
    else:
        # Guest ride authorization: ADMIN, assigned driver, or matching guest token
        if caller_id:
            is_assigned_driver = (ride.get("driver_id") == caller_id)
            if not is_assigned_driver:
                user_record = db["users"].find_one({"_id": ObjectId(caller_id)}) if ObjectId.is_valid(caller_id) else None
                if not user_record or user_record.get("role") != "ADMIN":
                    raise ForbiddenError("You do not have permission to view this guest ride booking.")
        else:
            guest_token = request.headers.get("X-Guest-Token")
            if not guest_token:
                raise AuthenticationError("Authentication or valid guest booking token required to view this ride.", code="AUTH_REQUIRED")
            try:
                payload = decode_token(guest_token)
                if payload.get("sub") != "guest" or payload.get("quote_id") != ride.get("quote_id"):
                    raise ForbiddenError("Guest booking token does not match this ride.", code="TOKEN_FORBIDDEN")
            except APIError:
                raise
            except Exception:
                raise AuthenticationError("Invalid or expired guest booking token.", code="AUTH_REQUIRED")
            is_guest_viewer = True

    return jsonify({
        "ride": sanitize_ride(ride, viewer_id=caller_id, is_guest_viewer=is_guest_viewer)
    }), 200

@rides_bp.route("/<ride_id>/accept", methods=["POST"])
@token_required
@roles_required("DRIVER", "ADMIN")
def accept_ride(ride_id: str):
    """
    Driver ride acceptance endpoint.
    Atomically transitions ride from REQUESTING -> DRIVER_ASSIGNED.
    Enforces server-side driver eligibility, vehicle category suitability, campus boundary,
    fencing tokens, and prevents concurrent multi-driver race conditions or double assignment.
    """
    driver_user = g.current_user
    driver_id = str(driver_user["_id"])

    try:
        ride_oid = ObjectId(ride_id.strip())
    except (InvalidId, ValueError):
        raise ValidationError("Ride ID must be a valid 24-character hexadecimal ObjectId.")

    db = get_db(current_app)
    ride = db["rides"].find_one({"_id": ride_oid})
    if not ride:
        raise NotFoundError(f"Ride '{ride_id}' was not found.", details={"ride_id": ride_id})

    # Check ride status
    current_status = ride.get("status")
    if current_status != RideStatus.REQUESTING:
        if current_status == RideStatus.DRIVER_ASSIGNED and ride.get("driver_id") == driver_id:
            # Idempotent replay: this driver already accepted this ride
            return jsonify({
                "message": "Ride already accepted by you.",
                "ride": sanitize_ride(ride)
            }), 200
        raise ConflictError(
            f"Ride '{ride_id}' is not available for acceptance (current status: '{current_status}').",
            code="RIDE_NOT_AVAILABLE",
            details={"ride_id": ride_id, "status": current_status}
        )

    # Offer validity check if request specifies offer_id
    if request.is_json:
        data = request.get_json(silent=True) or {}
        offer_id = data.get("offer_id")
        if offer_id:
            try:
                offer_oid = ObjectId(str(offer_id).strip())
                offer = db["dispatch_offers"].find_one({"_id": offer_oid})
            except Exception:
                offer = db["dispatch_offers"].find_one({"offer_id": str(offer_id)})

            if not offer:
                offer = db["dispatch_offers"].find_one({"ride_id": str(ride_oid), "driver_id": driver_id})

            if not offer:
                raise NotFoundError(f"Dispatch offer '{offer_id}' was not found.", code="OFFER_NOT_FOUND")

            if offer.get("driver_id") != driver_id:
                raise ForbiddenError("Dispatch offer does not belong to the requesting driver.", code="OFFER_UNAUTHORIZED")

            now_utc = datetime.now(timezone.utc).replace(microsecond=0)
            exp = offer.get("expires_at")
            if exp:
                if exp.tzinfo is None:
                    exp = exp.replace(tzinfo=timezone.utc)
                if exp < now_utc or offer.get("status") in ["EXPIRED", "CANCELLED"]:
                    err_code = "OFFER_CANCELLED" if offer.get("status") == "CANCELLED" else "OFFER_EXPIRED"
                    raise ConflictError(f"Dispatch offer is no longer valid (status: {offer.get('status')}).", code=err_code)

    # Prevent Driver Self-Acceptance
    passenger_id = ride.get("passenger_id")
    passenger_phone = ride.get("passenger", {}).get("phone") if isinstance(ride.get("passenger"), dict) else None
    driver_phone = driver_user.get("phone")

    is_self_accept = False
    if passenger_id and str(passenger_id) == driver_id:
        is_self_accept = True
    elif passenger_phone and driver_phone:
        try:
            if normalize_phone(str(passenger_phone)) == normalize_phone(str(driver_phone)):
                is_self_accept = True
        except Exception:
            pass

    if is_self_accept:
        raise ForbiddenError("Drivers cannot accept their own ride requests.", code="SELF_ACCEPTANCE_FORBIDDEN")

    # Server-side driver eligibility check (must be available)
    is_eligible, reason, profile = check_driver_eligibility(
        db,
        driver_id,
        ride=ride,
        campus=ride.get("pickup", {}).get("campus"),
        vehicle_category=ride.get("vehicle_category"),
        config=current_app.config,
        require_available=True
    )
    if not is_eligible:
        if reason == "DRIVER_ALREADY_BUSY":
            raise ConflictError("Driver is currently assigned to another active ride.", code="DRIVER_ALREADY_BUSY")
        elif reason == "DRIVER_UNAVAILABLE":
            raise ConflictError("Driver is currently marked as offline and cannot accept rides.", code="DRIVER_UNAVAILABLE")
        elif reason == "MOTORCYCLE_SERVICE_DISABLED":
            raise APIError(
                "Motorcycle passenger transport is currently restricted under campus safety policies.",
                code="MOTORCYCLE_SERVICE_DISABLED",
                status_code=422
            )
        else:
            raise ForbiddenError(f"Driver is not eligible to accept this ride: {reason}.", code=reason)

    # Atomic Two-Phase Lock & Fencing
    attempt_token = secrets.token_hex(16)
    now = datetime.now(timezone.utc).replace(microsecond=0)

    # Phase A: Atomically Lock Driver (active_ride_id, requiring is_available: True)
    claimed_driver = db["driver_profiles"].find_one_and_update(
        {
            "driver_id": driver_id,
            "is_approved": True,
            "is_active": True,
            "is_suspended": {"$ne": True},
            "is_available": True,
            "$or": [
                {"active_ride_id": None},
                {"active_ride_id": {"$exists": False}},
                {"active_ride_id": str(ride_oid)}  # Idempotent retry
            ]
        },
        {
            "$set": {
                "active_ride_id": str(ride_oid),
                "is_available": False,
                "assignment_token": attempt_token,
                "assigned_at": now,
                "updated_at": now
            }
        },
        return_document=ReturnDocument.AFTER
    )
    if not claimed_driver:
        prof = db["driver_profiles"].find_one({"driver_id": driver_id})
        if prof and not prof.get("is_available") and str(prof.get("active_ride_id")) != str(ride_oid):
            raise ConflictError("Driver is currently marked as offline and cannot accept rides.", code="DRIVER_UNAVAILABLE")
        raise ConflictError(
            "Driver is currently assigned to another active ride.",
            code="DRIVER_ALREADY_BUSY"
        )

    # Phase B: Atomically Assign Ride
    vehicle_info = claimed_driver.get("vehicle_details", {})
    driver_info = {
        "driver_id": driver_id,
        "name": driver_user.get("full_name"),
        "phone": driver_user.get("phone")
    }

    assigned_ride = db["rides"].find_one_and_update(
        {
            "_id": ride_oid,
            "status": RideStatus.REQUESTING
        },
        {
            "$set": {
                "status": RideStatus.DRIVER_ASSIGNED,
                "driver_id": driver_id,
                "driver_info": driver_info,
                "vehicle_info": vehicle_info,
                "assignment_token": attempt_token,
                "driver_assigned_at": now,
                "updated_at": now
            },
            "$push": {
                "status_history": {
                    "status": RideStatus.DRIVER_ASSIGNED,
                    "timestamp": now,
                    "actor": driver_id,
                    "reason": "Ride accepted by driver"
                }
            }
        },
        return_document=ReturnDocument.AFTER
    )

    # Phase C: Verify Winner vs Loser & Rollback
    if not assigned_ride:
        # Another driver won or ride was cancelled
        # Fenced compensation rollback on driver
        prof_before = db["driver_profiles"].find_one({"driver_id": driver_id})
        intended = prof_before.get("intended_available", False) if prof_before else False
        db["driver_profiles"].update_one(
            {
                "driver_id": driver_id,
                "assignment_token": attempt_token,
                "active_ride_id": str(ride_oid)
            },
            {
                "$set": {"active_ride_id": None, "is_available": intended, "updated_at": now},
                "$unset": {"assignment_token": "", "assigned_at": ""}
            }
        )
        # Check current state for idempotent retry
        current_ride = db["rides"].find_one({"_id": ride_oid})
        if current_ride and current_ride.get("driver_id") == driver_id:
            return jsonify({
                "message": "Ride already accepted by you.",
                "ride": sanitize_ride(current_ride)
            }), 200

        raise ConflictError(
            "Another driver has already accepted this ride booking.",
            code="RIDE_ALREADY_ASSIGNED",
            details={"ride_id": str(ride_oid)}
        )

    # Phase D: Finalize (close any offers)
    db["dispatch_offers"].update_many(
        {"ride_id": str(ride_oid)},
        {"$set": {"status": "CLOSED", "closed_at": now}}
    )

    from app import socketio
    emit_ride_status_change(socketio, str(ride_oid), RideStatus.DRIVER_ASSIGNED, actor=driver_id, ride_doc=assigned_ride)
    # Other eligible drivers must remove the now-claimed ride from their queues.
    notify_eligible_drivers(db, ride, current_app.config)

    return jsonify({
        "message": "Ride accepted successfully.",
        "ride": sanitize_ride(assigned_ride)
    }), 200

@rides_bp.route("/available-offers", methods=["GET"])
@token_required
@roles_required("DRIVER", "ADMIN")
def list_available_offers():
    """
    List requesting rides available for the authenticated driver to accept.
    Filters by driver's authorized campuses and approved vehicle category with PII minimized.
    """
    db = get_db(current_app)
    driver_id = str(g.current_user["_id"])
    offers = get_available_rides_for_driver(db, driver_id, config=current_app.config)
    return jsonify({"available_offers": offers, "count": len(offers)}), 200

@rides_bp.route("/<ride_id>/arrive", methods=["POST"])
@token_required
@roles_required("DRIVER", "ADMIN")
def arrive_ride(ride_id: str):
    """
    Driver arrival endpoint.
    Transitions ride from DRIVER_ASSIGNED -> DRIVER_ARRIVED.
    Enforces geographic proximity to pickup landmark (provisional <= 100m) and timestamp freshness.
    """
    driver_id = str(g.current_user["_id"])
    role = g.current_user.get("role")
    
    try:
        ride_oid = ObjectId(ride_id.strip())
    except (InvalidId, ValueError):
        raise ValidationError("Ride ID must be a valid 24-character hexadecimal ObjectId.")

    db = get_db(current_app)
    ride = db["rides"].find_one({"_id": ride_oid})
    if not ride:
        raise NotFoundError(f"Ride '{ride_id}' was not found.", details={"ride_id": ride_id})

    # Only assigned driver (or ADMIN) can report arrival
    if ride.get("driver_id") != driver_id and role != "ADMIN":
        raise ForbiddenError("Only the driver currently assigned to this ride can report arrival.")

    # Idempotency check: if already arrived, return 200
    if ride.get("status") == RideStatus.DRIVER_ARRIVED:
        return jsonify({
            "message": "Driver arrival already recorded.",
            "ride": sanitize_ride(ride)
        }), 200

    if ride.get("status") != RideStatus.DRIVER_ASSIGNED:
        raise ConflictError(
            f"Cannot report arrival for ride in status '{ride.get('status')}'.",
            code="INVALID_STATE_TRANSITION",
            details={"current_status": ride.get("status"), "required_status": RideStatus.DRIVER_ASSIGNED}
        )

    # GPS Geofence & Proximity Verification
    # Extract driver coordinates from request payload or driver profile's last recorded location
    driver_loc = None
    if request.is_json:
        data = request.get_json(silent=True) or {}
        if "latitude" in data and "longitude" in data:
            driver_loc = {
                "latitude": data["latitude"],
                "longitude": data["longitude"],
                "timestamp": data.get("timestamp")
            }

    if not driver_loc:
        driver_profile = db["driver_profiles"].find_one({"driver_id": driver_id})
        driver_loc = driver_profile.get("last_location") if driver_profile else None

    if not driver_loc:
        raise APIError(
            "Driver location data is required for arrival verification.",
            code="MISSING_LOCATION_DATA",
            status_code=422
        )

    pickup = ride.get("pickup", {})
    pickup_loc = pickup
    arrival_radius = current_app.config.get("ARRIVAL_RADIUS_METERS", 100.0)
    max_age = current_app.config.get("MAX_TELEMETRY_AGE_SECONDS", 120.0)

    is_within, dist, details = verify_driver_arrival(
        driver_loc,
        pickup_loc,
        arrival_radius_meters=arrival_radius,
        max_age_seconds=max_age
    )

    if not is_within:
        raise APIError(
            f"Driver is outside the permitted arrival radius ({details['calculated_distance_meters']}m > {arrival_radius}m).",
            code="ARRIVAL_GEOFENCE_NOT_MET",
            status_code=422,
            details=details
        )

    # Perform atomic state transition
    updated_ride = transition_ride_state_in_db(
        db,
        ride_id,
        RideStatus.DRIVER_ARRIVED,
        actor=driver_id,
        reason=f"Driver arrived at pickup ({details['calculated_distance_meters']}m from landmark)"
    )

    # Real-time event emission
    from app import socketio
    emit_ride_status_change(socketio, ride_id, RideStatus.DRIVER_ARRIVED, actor=driver_id, ride_doc=updated_ride)

    return jsonify({
        "message": "Driver arrival verified successfully.",
        "ride": sanitize_ride(updated_ride),
        "arrival_verification": details
    }), 200

@rides_bp.route("/<ride_id>/start", methods=["POST"])
@token_required
@roles_required("DRIVER", "ADMIN")
def start_trip(ride_id: str):
    """
    Start trip endpoint.
    Transitions ride from DRIVER_ARRIVED -> TRIP_IN_PROGRESS.
    """
    driver_id = str(g.current_user["_id"])
    role = g.current_user.get("role")

    try:
        ride_oid = ObjectId(ride_id.strip())
    except (InvalidId, ValueError):
        raise ValidationError("Ride ID must be a valid 24-character hexadecimal ObjectId.")

    db = get_db(current_app)
    ride = db["rides"].find_one({"_id": ride_oid})
    if not ride:
        raise NotFoundError(f"Ride '{ride_id}' was not found.", details={"ride_id": ride_id})

    if ride.get("driver_id") != driver_id and role != "ADMIN":
        raise ForbiddenError("Only the driver currently assigned to this ride can start the trip.")

    if ride.get("status") == RideStatus.TRIP_IN_PROGRESS:
        return jsonify({
            "message": "Trip is already in progress.",
            "ride": sanitize_ride(ride)
        }), 200

    if ride.get("status") != RideStatus.DRIVER_ARRIVED:
        raise ConflictError(
            f"Cannot start trip for ride in status '{ride.get('status')}'. Driver must arrive first.",
            code="INVALID_STATE_TRANSITION",
            details={"current_status": ride.get("status"), "required_status": RideStatus.DRIVER_ARRIVED}
        )

    updated_ride = transition_ride_state_in_db(
        db,
        ride_id,
        RideStatus.TRIP_IN_PROGRESS,
        actor=driver_id,
        reason="Trip started by driver"
    )

    from app import socketio
    emit_ride_status_change(socketio, ride_id, RideStatus.TRIP_IN_PROGRESS, actor=driver_id, ride_doc=updated_ride)

    return jsonify({
        "message": "Trip started successfully.",
        "ride": sanitize_ride(updated_ride)
    }), 200

@rides_bp.route("/<ride_id>/complete", methods=["POST"])
@token_required
@roles_required("DRIVER", "ADMIN")
def complete_trip(ride_id: str):
    """
    Complete trip endpoint.
    Transitions ride from TRIP_IN_PROGRESS -> COMPLETED.
    Atomically releases the driver's active-ride lock in driver_profiles.
    """
    driver_id = str(g.current_user["_id"])
    role = g.current_user.get("role")

    try:
        ride_oid = ObjectId(ride_id.strip())
    except (InvalidId, ValueError):
        raise ValidationError("Ride ID must be a valid 24-character hexadecimal ObjectId.")

    db = get_db(current_app)
    ride = db["rides"].find_one({"_id": ride_oid})
    if not ride:
        raise NotFoundError(f"Ride '{ride_id}' was not found.", details={"ride_id": ride_id})

    if ride.get("driver_id") != driver_id and role != "ADMIN":
        raise ForbiddenError("Only the driver currently assigned to this ride can complete the trip.")

    if ride.get("status") == RideStatus.COMPLETED:
        return jsonify({
            "message": "Trip is already marked completed.",
            "ride": sanitize_ride(ride)
        }), 200

    if ride.get("status") != RideStatus.TRIP_IN_PROGRESS:
        raise ConflictError(
            f"Cannot complete ride in status '{ride.get('status')}'. Trip must be in progress.",
            code="INVALID_STATE_TRANSITION",
            details={"current_status": ride.get("status"), "required_status": RideStatus.TRIP_IN_PROGRESS}
        )

    updated_ride = transition_ride_state_in_db(
        db,
        ride_id,
        RideStatus.COMPLETED,
        actor=driver_id,
        reason="Trip completed by driver"
    )

    # Atomically release driver profile lock
    now = datetime.now(timezone.utc).replace(microsecond=0)
    prof_before = db["driver_profiles"].find_one({"driver_id": driver_id})
    intended = prof_before.get("intended_available", False) if prof_before else False
    db["driver_profiles"].update_one(
        {"driver_id": driver_id, "active_ride_id": str(ride_oid)},
        {
            "$set": {"active_ride_id": None, "is_available": intended, "updated_at": now},
            "$unset": {"assignment_token": "", "assigned_at": ""}
        }
    )

    from app import socketio
    emit_ride_status_change(socketio, ride_id, RideStatus.COMPLETED, actor=driver_id, ride_doc=updated_ride)

    return jsonify({
        "message": "Trip completed successfully.",
        "ride": sanitize_ride(updated_ride)
    }), 200

@rides_bp.route("/<ride_id>/cancel", methods=["POST"])
def cancel_ride(ride_id: str):
    """
    Cancel ride endpoint.
    Authorized for passenger, assigned driver, or admin.
    - If Passenger cancels: ride transitions to CANCELLED; releases driver lock if assigned.
    - If Driver cancels: driver lock is released; ride returns to REQUESTING for re-dispatch.
    """
    db = get_db(current_app)
    try:
        ride_oid = ObjectId(ride_id.strip())
    except (InvalidId, ValueError):
        raise ValidationError("Ride ID must be a valid 24-character hexadecimal ObjectId.")

    ride = db["rides"].find_one({"_id": ride_oid})
    if not ride:
        raise NotFoundError(f"Ride '{ride_id}' was not found.", details={"ride_id": ride_id})

    # Terminal state checks
    if ride.get("status") == RideStatus.CANCELLED:
        return jsonify({
            "message": "Ride is already cancelled.",
            "ride": sanitize_ride(ride)
        }), 200

    if ride.get("status") == RideStatus.COMPLETED:
        raise ConflictError("Cannot cancel a completed trip.", code="CANNOT_CANCEL_COMPLETED_RIDE")

    # Determine caller identity & authorization
    caller_id = get_optional_authenticated_user_id()
    passenger_id = ride.get("passenger_id")
    assigned_driver_id = ride.get("driver_id")
    guest_token = request.headers.get("X-Guest-Token")

    is_passenger = False
    is_driver = False
    is_admin = False

    if caller_id:
        user_record = db["users"].find_one({"_id": ObjectId(caller_id)}) if ObjectId.is_valid(caller_id) else None
        role = user_record.get("role") if user_record else None
        if role == "ADMIN":
            is_admin = True
        if passenger_id and passenger_id == caller_id:
            is_passenger = True
        if assigned_driver_id and assigned_driver_id == caller_id:
            is_driver = True
    elif guest_token and not passenger_id:
        try:
            payload = decode_token(guest_token)
            if payload.get("sub") == "guest" and payload.get("quote_id") == ride.get("quote_id"):
                is_passenger = True
        except Exception:
            pass

    if not (is_passenger or is_driver or is_admin):
        if not caller_id and not guest_token:
            raise AuthenticationError("Authentication required to cancel ride.", code="AUTH_REQUIRED")
        raise ForbiddenError("You are not authorized to cancel this ride.")

    data = request.get_json(silent=True) or {} if request.is_json else {}
    reason = data.get("reason", "Cancelled by user")
    now = datetime.now(timezone.utc).replace(microsecond=0)
    from app import socketio

    # Case A: Passenger or Admin cancels
    if is_passenger or is_admin:
        if ride.get("status") == RideStatus.TRIP_IN_PROGRESS and not is_admin:
            raise ConflictError("Cannot cancel a trip that is already in progress.", code="TRIP_ALREADY_IN_PROGRESS")

        updated_ride = transition_ride_state_in_db(
            db,
            ride_id,
            RideStatus.CANCELLED,
            actor=caller_id or "guest",
            reason=f"Passenger cancelled: {reason}" if is_passenger else f"Admin cancelled: {reason}"
        )

        # Release assigned driver if any
        if assigned_driver_id:
            prof_before = db["driver_profiles"].find_one({"driver_id": assigned_driver_id})
            intended = prof_before.get("intended_available", False) if prof_before else False
            db["driver_profiles"].update_one(
                {"driver_id": assigned_driver_id, "active_ride_id": str(ride_oid)},
                {
                    "$set": {"active_ride_id": None, "is_available": intended, "updated_at": now},
                    "$unset": {"assignment_token": "", "assigned_at": ""}
                }
            )

        emit_ride_status_change(socketio, ride_id, RideStatus.CANCELLED, actor=caller_id or "guest", reason=reason, ride_doc=updated_ride)
        if ride.get("status") == RideStatus.REQUESTING:
            notify_eligible_drivers(db, ride, current_app.config)
        return jsonify({
            "message": "Ride booking cancelled successfully.",
            "ride": sanitize_ride(updated_ride)
        }), 200

    # Case B: Assigned Driver cancels -> Re-dispatch to REQUESTING
    if is_driver:
        if ride.get("status") == RideStatus.TRIP_IN_PROGRESS:
            raise ConflictError("Driver cannot cancel an in-progress trip directly. Must complete or contact support.", code="CANNOT_CANCEL_TRIP_IN_PROGRESS")

        # 1. Atomically re-queue ride back to REQUESTING (First step ensures ride is never stranded)
        history_entry = {
            "status": RideStatus.REQUESTING,
            "timestamp": now,
            "actor": caller_id,
            "reason": f"Driver cancelled assignment: {reason}. Re-queued for dispatch."
        }

        updated_ride = db["rides"].find_one_and_update(
            {"_id": ride_oid, "driver_id": caller_id},
            {
                "$set": {
                    "status": RideStatus.REQUESTING,
                    "driver_id": None,
                    "driver_info": None,
                    "vehicle_info": None,
                    "updated_at": now
                },
                "$unset": {
                    "assignment_token": "",
                    "driver_assigned_at": "",
                    "driver_arrived_at": ""
                },
                "$push": {"status_history": history_entry}
            },
            return_document=ReturnDocument.AFTER
        )

        if not updated_ride:
            raise ConflictError("Could not cancel driver assignment; ride state may have changed.")

        # 2. Release driver's lock in driver_profiles (If worker dies before this, reconcile_driver_assignment frees it)
        prof_before = db["driver_profiles"].find_one({"driver_id": caller_id})
        intended = prof_before.get("intended_available", False) if prof_before else False
        db["driver_profiles"].update_one(
            {"driver_id": caller_id, "active_ride_id": str(ride_oid)},
            {
                "$set": {"active_ride_id": None, "is_available": intended, "updated_at": now},
                "$unset": {"assignment_token": "", "assigned_at": ""}
            }
        )

        # 3. Mark offer for this driver as CANCELLED
        db["dispatch_offers"].update_many(
            {"ride_id": str(ride_oid), "driver_id": caller_id},
            {"$set": {"status": "CANCELLED", "cancelled_at": now}}
        )

        notify_eligible_drivers(db, updated_ride, current_app.config)
        emit_ride_status_change(
            socketio,
            ride_id,
            RideStatus.REQUESTING,
            actor=caller_id,
            reason=f"Driver cancelled: {reason}. Re-queued for dispatch.",
            ride_doc=updated_ride
        )

        return jsonify({
            "message": "Driver assignment cancelled. Ride re-queued for dispatch.",
            "ride": sanitize_ride(updated_ride)
        }), 200

@rides_bp.route("/<ride_id>/location", methods=["POST"])
@token_required
@roles_required("DRIVER", "ADMIN")
def update_ride_location(ride_id: str):
    """
    Ingest live driver location for a specific active ride.
    Broadcasts real-time location to authorized ride-room members via Socket.IO.
    """
    driver_id = str(g.current_user["_id"])
    role = g.current_user.get("role")

    try:
        ride_oid = ObjectId(ride_id.strip())
    except (InvalidId, ValueError):
        raise ValidationError("Ride ID must be a valid 24-character hexadecimal ObjectId.")

    db = get_db(current_app)
    ride = db["rides"].find_one({"_id": ride_oid})
    if not ride:
        raise NotFoundError(f"Ride '{ride_id}' was not found.")

    if ride.get("driver_id") != driver_id and role != "ADMIN":
        raise ForbiddenError("Only the driver currently assigned to this ride can report location.")

    if ride.get("status") in RideStatus.TERMINAL_STATUSES:
        raise ConflictError(f"Cannot update location for completed or cancelled ride (status: '{ride.get('status')}').")

    if not request.is_json:
        raise ValidationError("JSON body required with 'latitude' and 'longitude'.")

    data = request.get_json() or {}
    lat = data.get("latitude")
    lon = data.get("longitude")
    heading = data.get("heading")
    speed = data.get("speed")
    timestamp = data.get("timestamp")

    result = ingest_driver_location(
        db,
        driver_id=driver_id,
        latitude=lat,
        longitude=lon,
        heading=heading,
        speed=speed,
        timestamp=timestamp,
        config=current_app.config
    )

    from app import socketio
    emit_driver_location_update(socketio, ride_id, result["latitude"], result["longitude"], heading=heading)

    return jsonify({
        "message": "Location updated successfully.",
        "location": result
    }), 200

@rides_bp.route("/<ride_id>/navigation-route", methods=["POST"])
@token_required
@roles_required("DRIVER")
def get_driver_navigation_route(ride_id: str):
    """Return real OSRM directions only to the driver currently assigned to this active ride."""
    driver_id = str(g.current_user["_id"])
    try:
        ride_oid = ObjectId(ride_id.strip())
    except (InvalidId, ValueError):
        raise ValidationError("Ride ID must be a valid 24-character hexadecimal ObjectId.")

    if not request.is_json:
        raise ValidationError("JSON body required with driver 'latitude' and 'longitude'.")
    data = request.get_json(silent=True) or {}
    latitude = data.get("latitude")
    longitude = data.get("longitude")
    if (
        isinstance(latitude, bool)
        or not isinstance(latitude, (int, float))
        or isinstance(longitude, bool)
        or not isinstance(longitude, (int, float))
        or not math.isfinite(latitude)
        or not math.isfinite(longitude)
        or not -90 <= latitude <= 90
        or not -180 <= longitude <= 180
    ):
        raise ValidationError("Valid driver latitude and longitude are required.", code="INVALID_COORDINATES")

    db = get_db(current_app)
    ride = db["rides"].find_one({"_id": ride_oid})
    if not ride:
        raise NotFoundError(f"Ride '{ride_id}' was not found.")
    if ride.get("driver_id") != driver_id:
        raise ForbiddenError("Only the currently assigned driver can request this ride route.")

    status = ride.get("status")
    if status not in (RideStatus.DRIVER_ASSIGNED, RideStatus.TRIP_IN_PROGRESS):
        raise ConflictError(
            "Road navigation is available only while approaching pickup or during an active trip.",
            code="NAVIGATION_NOT_ACTIVE",
        )

    target = "pickup" if status == RideStatus.DRIVER_ASSIGNED else "destination"
    target_point = ride.get(target) or {}
    target_latitude = target_point.get("latitude")
    target_longitude = target_point.get("longitude")
    if target_latitude is None or target_longitude is None:
        coordinates = target_point.get("coordinates")
        if isinstance(coordinates, (list, tuple)) and len(coordinates) >= 2:
            target_longitude, target_latitude = coordinates[0], coordinates[1]
    if (
        isinstance(target_latitude, bool)
        or not isinstance(target_latitude, (int, float))
        or isinstance(target_longitude, bool)
        or not isinstance(target_longitude, (int, float))
        or not math.isfinite(target_latitude)
        or not math.isfinite(target_longitude)
        or not -90 <= target_latitude <= 90
        or not -180 <= target_longitude <= 180
    ):
        return jsonify({
            "road_navigation_available": False,
            "message": f"{target.title()} coordinates are unavailable.",
            "ride_id": str(ride_oid),
            "target": target,
            "target_name": target_point.get("name") or f"{target.title()} location",
        }), 200

    route = get_routing_provider(current_app).calculate_route(
        float(latitude),
        float(longitude),
        float(target_latitude),
        float(target_longitude),
        vehicle_category=ride.get("vehicle_category"),
        campus=(ride.get("pickup") or {}).get("campus"),
    )
    geometry = route.geometry
    coordinates = geometry.get("coordinates") if isinstance(geometry, dict) else None
    is_real_road_route = (
        route.provider == "osrm"
        and not route.is_fallback
        and isinstance(geometry, dict)
        and geometry.get("type") == "LineString"
        and isinstance(coordinates, list)
        and len(coordinates) >= 2
    )
    if not is_real_road_route:
        return jsonify({
            "road_navigation_available": False,
            "message": "Road navigation is unavailable. Showing trip locations only.",
            "ride_id": str(ride_oid),
            "target": target,
            "target_name": target_point.get("name") or f"{target.title()} location",
        }), 200

    return jsonify({
        "road_navigation_available": True,
        "ride_id": str(ride_oid),
        "status": status,
        "target": target,
        "target_name": target_point.get("name") or f"{target.title()} location",
        "distance_meters": route.distance_meters,
        "duration_seconds": route.duration_seconds,
        "geometry": geometry,
    }), 200


@rides_bp.route("/history", methods=["GET"])
def get_ride_history():
    """
    Retrieve paginated ride history for the caller.
    - If authenticated student/passenger: returns rides where passenger_id == caller_id.
    - If authenticated driver and role=DRIVER: returns rides where driver_id == caller_id.
    - If guest token provided: returns rides matching quote_id.
    - By default returns terminal rides (COMPLETED, CANCELLED) in descending chronological order.
    """
    db = get_db(current_app)
    caller_id = get_optional_authenticated_user_id()
    guest_token = request.headers.get("X-Guest-Token")

    if not caller_id and not guest_token:
        raise AuthenticationError("Authentication required to access ride history.", code="AUTH_REQUIRED")

    role_filter = (request.args.get("role") or "").strip().upper()
    query = {}

    if caller_id:
        user_record = db["users"].find_one({"_id": ObjectId(caller_id)}) if ObjectId.is_valid(caller_id) else None
        user_role = user_record.get("role", "STUDENT") if user_record else "STUDENT"

        if role_filter == "DRIVER":
            if user_role not in ["DRIVER", "ADMIN"]:
                raise ForbiddenError("Only registered drivers can access driver trip history.", code="DRIVER_ROLE_REQUIRED")
            query["driver_id"] = caller_id
        else:
            query["passenger_id"] = caller_id
    else:
        # Guest token authentication
        try:
            payload = decode_token(guest_token)
            if payload.get("sub") == "guest" and payload.get("quote_id"):
                query["quote_id"] = payload.get("quote_id")
            else:
                raise AuthenticationError("Invalid guest token for history access.", code="INVALID_GUEST_TOKEN")
        except Exception:
            raise AuthenticationError("Invalid or expired guest token.", code="INVALID_GUEST_TOKEN")

    # Optional status filter (defaults to terminal rides: COMPLETED and CANCELLED)
    status_param = request.args.get("status")
    if status_param:
        query["status"] = status_param.strip().upper()
    else:
        query["status"] = {"$in": [RideStatus.COMPLETED, RideStatus.CANCELLED]}

    # Pagination
    try:
        limit = min(max(int(request.args.get("limit", 20)), 1), 50)
    except (ValueError, TypeError):
        limit = 20

    try:
        skip = max(int(request.args.get("skip", 0)), 0)
    except (ValueError, TypeError):
        skip = 0

    total_count = db["rides"].count_documents(query)
    cursor = db["rides"].find(query).sort("created_at", -1).skip(skip).limit(limit)
    rides_list = [sanitize_ride(r) for r in cursor]

    return jsonify({
        "rides": rides_list,
        "total_count": total_count,
        "limit": limit,
        "skip": skip,
    }), 200


@rides_bp.route("/<ride_id>/rating", methods=["POST"])
@token_required
def submit_ride_rating(ride_id: str):
    """
    Submit post-trip rating for a completed ride.
    Requirements:
    - Caller must be the authenticated passenger of the ride.
    - Ride must be in COMPLETED status.
    - Stars must be an integer 1-5.
    - Prevents duplicate rating submissions (409 Conflict).
    - Updates aggregated rating on driver_profiles.
    """
    caller_id = str(g.current_user["_id"])
    db = get_db(current_app)

    try:
        ride_oid = ObjectId(ride_id.strip())
    except (InvalidId, ValueError):
        raise ValidationError("Ride ID must be a valid 24-character hexadecimal ObjectId.")

    ride = db["rides"].find_one({"_id": ride_oid})
    if not ride:
        raise NotFoundError(f"Ride '{ride_id}' was not found.", details={"ride_id": ride_id})

    # Authorization: Only the passenger who took the trip can rate
    if ride.get("passenger_id") != caller_id:
        raise ForbiddenError("Only the passenger who booked this ride can submit a driver rating.")

    # Status check: Only COMPLETED rides can be rated
    if ride.get("status") != RideStatus.COMPLETED:
        raise ConflictError(
            f"Cannot rate an incomplete or cancelled ride (status: '{ride.get('status')}').",
            code="CANNOT_RATE_INCOMPLETE_RIDE"
        )

    driver_id = ride.get("driver_id")
    if not driver_id:
        raise ValidationError("Ride has no assigned driver to rate.")

    # Duplicate check
    if ride.get("rating"):
        raise ConflictError("This ride has already been rated.", code="RIDE_ALREADY_RATED")

    existing_rating = db["ratings"].find_one({"ride_id": str(ride_oid)})
    if existing_rating:
        raise ConflictError("This ride has already been rated.", code="RIDE_ALREADY_RATED")

    # Validate payload
    if not request.is_json:
        raise ValidationError("JSON body required with 'stars' and optional 'feedback'.")

    data = request.get_json(silent=True) or {}
    stars = data.get("stars")
    if stars is None or not isinstance(stars, int) or stars < 1 or stars > 5:
        raise ValidationError(
            "Rating 'stars' must be an integer between 1 and 5.",
            code="INVALID_RATING_STARS",
            details={"stars": stars}
        )

    raw_feedback = data.get("feedback")
    feedback = str(raw_feedback).strip()[:300] if raw_feedback else None

    now = datetime.now(timezone.utc).replace(microsecond=0)

    # 1. Insert into ratings collection
    rating_doc = {
        "ride_id": str(ride_oid),
        "passenger_id": caller_id,
        "driver_id": driver_id,
        "stars": stars,
        "feedback": feedback,
        "created_at": now,
    }
    db["ratings"].insert_one(rating_doc)

    # 2. Update ride document with rating
    db["rides"].update_one(
        {"_id": ride_oid},
        {
            "$set": {
                "rating": {
                    "stars": stars,
                    "feedback": feedback,
                    "rated_at": now.isoformat(),
                },
                "updated_at": now,
            }
        }
    )

    # 3. Update driver's aggregated rating on driver_profiles
    all_driver_ratings = list(db["ratings"].find({"driver_id": driver_id}))
    if all_driver_ratings:
        total_stars = sum(r.get("stars", 0) for r in all_driver_ratings)
        count = len(all_driver_ratings)
        avg_stars = round(total_stars / count, 2)
        db["driver_profiles"].update_one(
            {"driver_id": driver_id},
            {
                "$set": {
                    "rating_average": avg_stars,
                    "rating_count": count,
                    "updated_at": now,
                }
            }
        )

    return jsonify({
        "message": "Driver rating submitted successfully.",
        "rating": {
            "ride_id": str(ride_oid),
            "stars": stars,
            "feedback": feedback,
            "created_at": now.isoformat(),
        }
    }), 201


@rides_bp.route("/<ride_id>/rating", methods=["GET"])
@token_required
def get_ride_rating(ride_id: str):
    """Retrieve submitted rating for a ride."""
    caller_id = str(g.current_user["_id"])
    role = g.current_user.get("role", "STUDENT")
    db = get_db(current_app)

    try:
        ride_oid = ObjectId(ride_id.strip())
    except (InvalidId, ValueError):
        raise ValidationError("Ride ID must be a valid 24-character hexadecimal ObjectId.")

    ride = db["rides"].find_one({"_id": ride_oid})
    if not ride:
        raise NotFoundError(f"Ride '{ride_id}' was not found.")

    # Authorization: passenger, assigned driver, or admin
    is_passenger = (ride.get("passenger_id") == caller_id)
    is_driver = (ride.get("driver_id") == caller_id)
    if not (is_passenger or is_driver or role == "ADMIN"):
        raise ForbiddenError("You are not authorized to view the rating for this ride.")

    rating = db["ratings"].find_one({"ride_id": str(ride_oid)})
    if not rating and ride.get("rating"):
        rating = ride.get("rating")

    if not rating:
        return jsonify({"rating": None}), 200

    return jsonify({
        "rating": {
            "ride_id": str(ride_oid),
            "stars": rating.get("stars"),
            "feedback": rating.get("feedback"),
            "created_at": rating.get("created_at").isoformat() if isinstance(rating.get("created_at"), datetime) else str(rating.get("created_at")),
        }
    }), 200
