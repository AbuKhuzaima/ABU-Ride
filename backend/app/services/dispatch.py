"""
ABU Ride - Dispatch Service
Handles discovery of eligible drivers, dispatch offer generation, lifecycle management,
and retrieval of available ride opportunities for vetted drivers with strict PII minimization.
"""
import logging
from datetime import datetime, timezone, timedelta
from bson import ObjectId
from bson.errors import InvalidId

from app.services.ride_state import RideStatus
from app.services.driver_eligibility import check_driver_eligibility

logger = logging.getLogger(__name__)

DEFAULT_OFFER_EXPIRY_SECONDS = 45

def notify_eligible_drivers(db, ride, config):
    """Send a minimal hint; the offers API remains authoritative."""
    if ride.get("status") != RideStatus.REQUESTING:
        return
    from app import socketio
    try:
        profiles = find_eligible_drivers(
            db, (ride.get("pickup") or {}).get("campus", ""),
            ride.get("vehicle_category", ""), config,
        )
        payload = {"ride_id": str(ride["_id"]),
                   "timestamp": datetime.now(timezone.utc).isoformat()}
        for profile in profiles:
            driver_id = profile.get("driver_id")
            try:
                user = db["users"].find_one({"_id": ObjectId(driver_id),
                                             "role": "DRIVER", "is_active": True})
            except (InvalidId, TypeError):
                continue
            if user:
                socketio.emit("ride_offer_available", payload, to=f"driver_{driver_id}")
                logger.info("Sent offer notification for ride %s to eligible driver %s", ride["_id"], driver_id)
    except Exception:
        logger.exception("Could not notify eligible drivers; offers remain available via API")

def find_eligible_drivers(
    db,
    campus: str,
    vehicle_category: str,
    config: dict | None = None
) -> list[dict]:
    """
    Query all available, administratively approved drivers eligible for a given campus and vehicle category.
    """
    if vehicle_category.upper() == "MOTORCYCLE":
        moto_enabled = config.get("MOTORCYCLE_SERVICE_ENABLED", False) if config else False
        if not moto_enabled:
            return []

    query = {
        "is_approved": True,
        "approval_status": "APPROVED",
        "is_active": True,
        "is_suspended": {"$ne": True},
        "is_available": True,
        "vehicle_category": vehicle_category.upper(),
        "authorized_campuses": {"$in": [campus.upper(), "ALL"]},
        "active_ride_id": None
    }

    eligible_profiles = list(db["driver_profiles"].find(query))
    return [
        {
            "driver_id": p.get("driver_id"),
            "vehicle_category": p.get("vehicle_category"),
            "vehicle_details": p.get("vehicle_details"),
            "authorized_campuses": p.get("authorized_campuses"),
        }
        for p in eligible_profiles
    ]

def create_dispatch_offer(
    db,
    ride_id: str,
    driver_id: str,
    expires_in_seconds: int = DEFAULT_OFFER_EXPIRY_SECONDS
) -> dict | None:
    """
    Create a time-bounded dispatch offer binding a requesting ride to an eligible driver.
    Enforces that driver is approved, active, not suspended, currently available, and not busy.
    Includes post-fencing to prevent TOCTOU race when driver transitions offline concurrently.
    """
    # 1. Pre-check driver eligibility and availability
    profile = db["driver_profiles"].find_one({
        "driver_id": str(driver_id),
        "is_approved": True,
        "is_active": True,
        "is_suspended": {"$ne": True},
        "is_available": True,
        "active_ride_id": None
    })
    if not profile:
        return None

    now = datetime.now(timezone.utc).replace(microsecond=0)
    expires_at = now + timedelta(seconds=expires_in_seconds)

    offer_doc = {
        "ride_id": str(ride_id),
        "driver_id": str(driver_id),
        "status": "OFFERED",
        "created_at": now,
        "expires_at": expires_at
    }

    try:
        db["dispatch_offers"].update_one(
            {"ride_id": str(ride_id), "driver_id": str(driver_id)},
            {"$set": offer_doc},
            upsert=True
        )
    except Exception as ex:
        logger.warning(f"Could not upsert dispatch offer for ride {ride_id} to driver {driver_id}: {ex}")
        return None

    # 2. Post-fencing: Verify driver didn't transition offline during offer creation
    latest_prof = db["driver_profiles"].find_one({
        "driver_id": str(driver_id),
        "is_available": True
    })
    if not latest_prof:
        # Driver went offline concurrently: revoke offer immediately
        db["dispatch_offers"].update_one(
            {"ride_id": str(ride_id), "driver_id": str(driver_id), "status": "OFFERED"},
            {"$set": {"status": "CANCELLED", "cancelled_at": now, "reason": "DRIVER_WENT_OFFLINE"}}
        )
        return None

    return {
        "ride_id": str(ride_id),
        "driver_id": str(driver_id),
        "status": "OFFERED",
        "expires_at": expires_at.isoformat()
    }

def get_available_rides_for_driver(
    db,
    driver_id: str,
    config: dict | None = None
) -> list[dict]:
    """
    Retrieve currently requesting rides available for this driver to accept.
    Enforces driver eligibility, availability, and strictly minimizes passenger PII (no matric/staff numbers).
    """
    now = datetime.now(timezone.utc).replace(microsecond=0)

    # 1. Fetch driver profile
    profile = db["driver_profiles"].find_one({"driver_id": str(driver_id)})
    if (not profile or not profile.get("is_approved")
            or profile.get("approval_status") != "APPROVED"
            or not profile.get("is_active") or profile.get("is_suspended")
            or not profile.get("is_available") or profile.get("active_ride_id")):
        return []

    driver_category = profile.get("vehicle_category", "").upper()
    campuses = [c.upper() for c in profile.get("authorized_campuses", [])]

    if driver_category == "MOTORCYCLE":
        moto_enabled = config.get("MOTORCYCLE_SERVICE_ENABLED", False) if config else False
        if not moto_enabled:
            return []

    # 2. Query available rides in REQUESTING status
    campus_filter = {} if "ALL" in campuses else {"pickup.campus": {"$in": campuses}}
    query = {
        "status": RideStatus.REQUESTING,
        "vehicle_category": driver_category,
        **campus_filter
    }

    available_rides = list(db["rides"].find(query).sort("created_at", -1).limit(20))
    results = []

    for ride in available_rides:
        results.append({
            "id": str(ride["_id"]),
            "ride_code": ride.get("ride_code"),
            "status": ride.get("status"),
            "vehicle_category": ride.get("vehicle_category"),
            "pickup": {
                "name": ride.get("pickup", {}).get("name"),
                "campus": ride.get("pickup", {}).get("campus"),
                "coordinates": ride.get("pickup", {}).get("coordinates"),
                "location_type": ride.get("pickup", {}).get("location_type", "LANDMARK"),
                "pickup_instructions": ride.get("pickup", {}).get("pickup_instructions"),
            },
            "destination": {
                "name": ride.get("destination", {}).get("name"),
                "campus": ride.get("destination", {}).get("campus"),
                "coordinates": ride.get("destination", {}).get("coordinates"),
                "location_type": ride.get("destination", {}).get("location_type", "LANDMARK"),
            },
            "distance_meters": ride.get("distance_meters"),
            "duration_seconds": ride.get("duration_seconds"),
            "fare": ride.get("fare"),
            "created_at": ride.get("created_at").isoformat() if isinstance(ride.get("created_at"), datetime) else str(ride.get("created_at")),
        })

    return results

def expire_stale_dispatch_offers(db) -> int:
    """
    Expire dispatch offers whose lease has lapsed.
    """
    now = datetime.now(timezone.utc).replace(microsecond=0)
    res = db["dispatch_offers"].update_many(
        {"status": "OFFERED", "expires_at": {"$lte": now}},
        {"$set": {"status": "EXPIRED", "expired_at": now}}
    )
    return res.modified_count

