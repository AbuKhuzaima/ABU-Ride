"""
ABU Ride - Driver Location & Telemetry Routes
Handles authenticated GPS telemetry ingestion for active drivers,
rate-limiting, timestamp ordering, and real-time Socket.IO broadcasts.
"""
from datetime import datetime, timezone
from flask import Blueprint, request, jsonify, current_app, g
from app.auth import token_required, roles_required
from app.db import get_db
from app.errors import ValidationError, ForbiddenError, NotFoundError, ConflictError
from app.services.telemetry import ingest_driver_location
from app.events import emit_driver_location_update
from app.services.driver_eligibility import reconcile_driver_assignment

drivers_bp = Blueprint("drivers", __name__, url_prefix="/api/v1/drivers")

@drivers_bp.route("/profile", methods=["GET"])
@token_required
@roles_required("DRIVER", "ADMIN")
def get_driver_profile():
    """
    Driver operational profile retrieval endpoint.
    Returns the authenticated driver's operational profile (approval status, availability,
    vehicle category, vehicle details, authorized campuses) with strict data minimization.
    Excludes sensitive KYC / administrative verification records.
    """
    driver_id = str(g.current_user["_id"])
    db = get_db(current_app)

    # Reconcile any stale assignment locks
    reconcile_driver_assignment(db, driver_id)

    profile = db["driver_profiles"].find_one({"driver_id": driver_id})
    if not profile:
        raise NotFoundError(
            "Driver profile not found for this account.",
            code="DRIVER_PROFILE_NOT_FOUND",
            details={"driver_id": driver_id}
        )

    # Data minimization: Operational profile only (no license_number, permit numbers, or approval metadata)
    v_details = profile.get("vehicle_details", {})
    sanitized_vehicle = {
        "plate_number": v_details.get("plate_number"),
        "make": v_details.get("make"),
        "model": v_details.get("model"),
        "color": v_details.get("color")
    }

    sanitized_profile = {
        "driver_id": str(profile.get("driver_id")),
        "approval_status": profile.get("approval_status", "PENDING"),
        "is_approved": bool(profile.get("is_approved", False)),
        "is_active": bool(profile.get("is_active", True)),
        "is_suspended": bool(profile.get("is_suspended", False)),
        "is_available": bool(profile.get("is_available", False)),
        "active_ride_id": str(profile["active_ride_id"]) if profile.get("active_ride_id") else None,
        "vehicle_category": profile.get("vehicle_category"),
        "vehicle_details": sanitized_vehicle,
        "authorized_campuses": profile.get("authorized_campuses", []),
    }
    if "status" in profile:
        sanitized_profile["status"] = profile["status"]
    if "rating_average" in profile:
        sanitized_profile["rating_average"] = profile["rating_average"]
    if "rating_count" in profile:
        sanitized_profile["rating_count"] = profile["rating_count"]
    if profile.get("updated_at"):
        sanitized_profile["updated_at"] = (
            profile["updated_at"].isoformat()
            if hasattr(profile["updated_at"], "isoformat")
            else str(profile["updated_at"])
        )

    return jsonify({"driver_profile": sanitized_profile}), 200

@drivers_bp.route("/availability", methods=["POST"])
@token_required
@roles_required("DRIVER", "ADMIN")
def update_driver_availability():
    """
    Driver availability management endpoint.
    Explicitly transitions the driver's online/offline availability state.
    Re-verifies administrative vetting and prevents going offline while assigned to an active trip.
    Safely cancels outstanding dispatch offers when transitioning offline.
    """
    driver_id = str(g.current_user["_id"])
    db = get_db(current_app)

    if not request.is_json:
        raise ValidationError("Request payload must be JSON containing boolean 'is_available'.")

    data = request.get_json(silent=True) or {}
    if "is_available" not in data or not isinstance(data["is_available"], bool):
        raise ValidationError(
            "The 'is_available' boolean field is required.",
            code="INVALID_AVAILABILITY",
            details={"field": "is_available"}
        )

    desired_availability = data["is_available"]

    # Reconcile any stale assignment locks
    reconcile_driver_assignment(db, driver_id)

    profile = db["driver_profiles"].find_one({"driver_id": driver_id})
    if not profile:
        raise NotFoundError(
            "Driver profile not found for this account.",
            code="DRIVER_PROFILE_NOT_FOUND",
            details={"driver_id": driver_id}
        )

    # Check administrative status
    if profile.get("is_suspended") or profile.get("approval_status") == "SUSPENDED" or profile.get("status") == "SUSPENDED":
        raise ForbiddenError("Driver account is currently suspended.", code="DRIVER_SUSPENDED")

    if not profile.get("is_active", True) or profile.get("status") == "INACTIVE":
        raise ForbiddenError("Driver account is currently inactive.", code="DRIVER_INACTIVE")

    if not profile.get("is_approved") or profile.get("approval_status") != "APPROVED":
        raise ForbiddenError("Driver account is not approved by administration.", code="DRIVER_NOT_APPROVED")

    now = datetime.now(timezone.utc).replace(microsecond=0)

    # If desiring to go offline (False), ensure driver is not assigned to an active trip
    if not desired_availability:
        active_ride = db["rides"].find_one({
            "driver_id": driver_id,
            "status": {"$in": ["DRIVER_ASSIGNED", "DRIVER_ARRIVED", "TRIP_IN_PROGRESS"]}
        })
        if active_ride or profile.get("active_ride_id"):
            ride_ref = str(active_ride["_id"]) if active_ride else str(profile.get("active_ride_id"))
            status_ref = active_ride.get("status") if active_ride else "ASSIGNED"
            raise ConflictError(
                "Cannot change availability to offline while assigned to an active trip.",
                code="CANNOT_GO_OFFLINE_WITH_ACTIVE_RIDE",
                details={"active_ride_id": ride_ref, "status": status_ref}
            )

        # 1. Atomically set is_available = False with conditional lock guard
        from pymongo import ReturnDocument
        updated = db["driver_profiles"].find_one_and_update(
            {
                "driver_id": driver_id,
                "$or": [
                    {"active_ride_id": None},
                    {"active_ride_id": {"$exists": False}}
                ]
            },
            {"$set": {"is_available": False, "intended_available": False, "updated_at": now}},
            return_document=ReturnDocument.AFTER
        )
        if not updated:
            raise ConflictError(
                "Cannot change availability to offline while assigned to an active trip.",
                code="CANNOT_GO_OFFLINE_WITH_ACTIVE_RIDE",
                details={"active_ride_id": profile.get("active_ride_id")}
            )

        # 2. Cancel all outstanding dispatch offers for this driver
        db["dispatch_offers"].update_many(
            {"driver_id": driver_id, "status": "OFFERED"},
            {"$set": {"status": "CANCELLED", "cancelled_at": now, "reason": "DRIVER_WENT_OFFLINE"}}
        )
    else:
        db["driver_profiles"].update_one(
            {"driver_id": driver_id},
            {"$set": {"is_available": True, "intended_available": True, "updated_at": now}}
        )

    return jsonify({
        "message": f"Driver availability set to {'available' if desired_availability else 'offline'}.",
        "driver_id": driver_id,
        "is_available": desired_availability,
        "updated_at": now.isoformat()
    }), 200

@drivers_bp.route("/location", methods=["POST"])
@token_required
@roles_required("DRIVER", "ADMIN")
def update_driver_location():
    """
    Driver GPS location ingestion endpoint.
    Validates driver authentication, coordinate sanity, timestamp freshness, and update frequency.
    If the driver is currently assigned to an active ride, broadcasts location to the ride room.
    """
    driver_id = str(g.current_user["_id"])
    db = get_db(current_app)

    # Check driver profile is approved and active
    profile = db["driver_profiles"].find_one({"driver_id": driver_id})
    if not profile or not profile.get("is_approved") or profile.get("is_suspended"):
        raise ForbiddenError("Driver account is not approved or currently suspended.")

    if not request.is_json:
        raise ValidationError("Request payload must be JSON containing 'latitude' and 'longitude'.")

    data = request.get_json(silent=True) or {}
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

    # If driver has an active ride, emit real-time location update to ride room
    active_ride_id = profile.get("active_ride_id")
    if active_ride_id:
        from app import socketio
        emit_driver_location_update(
            socketio,
            ride_id=active_ride_id,
            latitude=result["latitude"],
            longitude=result["longitude"],
            heading=heading
        )

    return jsonify({
        "message": "Driver location updated successfully.",
        "location": result
    }), 200


@drivers_bp.route("/earnings", methods=["GET"])
@token_required
@roles_required("DRIVER", "ADMIN")
def get_driver_earnings():
    """
    Driver Gross Recorded Fares Summary endpoint.
    Aggregates completed trip fares from persisted ride records.
    Explicitly labeled as 'Gross Recorded Fares' without fictitious financial ledger/payouts.
    """
    driver_id = str(g.current_user["_id"])
    db = get_db(current_app)

    # 1. Total all-time completed rides
    completed_rides = list(db["rides"].find({
        "driver_id": driver_id,
        "status": "COMPLETED",
    }))

    def recorded_fare(ride):
        fare = ride.get("fare")
        if isinstance(fare, dict):
            fare = fare.get("total_fare", fare.get("amount", fare.get("raw_total", 0)))
        return float(fare or 0.0)

    total_completed_trips = len(completed_rides)
    total_gross_fares = round(sum(recorded_fare(r) for r in completed_rides), 2)

    # 2. Today's completed rides (UTC day boundary)
    today_start = datetime.now(timezone.utc).replace(hour=0, minute=0, second=0, microsecond=0)
    today_rides = []
    for r in completed_rides:
        comp_time = r.get("completed_at") or r.get("updated_at")
        if comp_time:
            if not hasattr(comp_time, "tzinfo") or comp_time.tzinfo is None:
                comp_time = comp_time.replace(tzinfo=timezone.utc)
            if comp_time >= today_start:
                today_rides.append(r)

    today_completed_trips = len(today_rides)
    today_gross_fares = round(sum(recorded_fare(r) for r in today_rides), 2)

    # 3. Aggregated rating information
    profile = db["driver_profiles"].find_one({"driver_id": driver_id}) or {}
    rating_avg = profile.get("rating_average")
    rating_cnt = profile.get("rating_count", 0)

    return jsonify({
        "driver_id": driver_id,
        "total_completed_trips": total_completed_trips,
        "total_gross_fares": total_gross_fares,
        "today_completed_trips": today_completed_trips,
        "today_gross_fares": today_gross_fares,
        "currency": "NGN",
        "label": "Gross Recorded Fares",
        "rating_average": rating_avg,
        "rating_count": rating_cnt,
        "notice": "Gross campus transit fares recorded. ABU Ride operates without commission deductions or automated payment processing."
    }), 200

