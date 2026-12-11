"""
ABU Ride - Driver Eligibility & Administrative Verification Service
Authoritatively evaluates driver vetting, administrative approval, campus authorization,
vehicle category suitability, motorcycle policy, and current assignment availability on the server.
"""
from datetime import datetime, timezone
from bson import ObjectId
from bson.errors import InvalidId

def check_driver_eligibility(
    db,
    driver_id: str,
    ride: dict | None = None,
    campus: str | None = None,
    vehicle_category: str | None = None,
    config: dict | None = None,
    require_available: bool = True
) -> tuple[bool, str, dict | None]:
    """
    Server-side verification of driver eligibility to receive dispatch offers or accept rides.
    Returns: (is_eligible: bool, reason_code: str, driver_profile: dict | None)
    """
    try:
        user_oid = ObjectId(str(driver_id).strip())
    except (InvalidId, ValueError):
        return False, "INVALID_DRIVER_ID", None

    # 1. User Account Verification
    user = db["users"].find_one({"_id": user_oid})
    if not user:
        return False, "DRIVER_NOT_FOUND", None

    if user.get("role") != "DRIVER":
        return False, "NOT_A_DRIVER", None

    if not user.get("is_active", True):
        return False, "DRIVER_INACTIVE", None

    # 2. Administrative Driver Profile Verification
    profile = db["driver_profiles"].find_one({"driver_id": str(user_oid)})
    if not profile:
        return False, "DRIVER_NOT_PROVISIONED", None

    if profile.get("is_suspended") or profile.get("approval_status") == "SUSPENDED" or profile.get("status") == "SUSPENDED":
        return False, "DRIVER_SUSPENDED", profile

    if not profile.get("is_active", True) or profile.get("status") == "INACTIVE":
        return False, "DRIVER_INACTIVE", profile

    if not profile.get("is_approved") or profile.get("approval_status") != "APPROVED":
        return False, "DRIVER_NOT_APPROVED", profile

    # 3. Vehicle Category Matching
    req_cat = vehicle_category or (ride.get("vehicle_category") if ride else None)
    if req_cat:
        driver_cat = (profile.get("vehicle_category") or "").upper()
        if driver_cat != req_cat.upper():
            return False, "VEHICLE_CATEGORY_MISMATCH", profile

    # 4. Approved Vehicle Details
    v_details = profile.get("vehicle_details", {})
    if not v_details or not v_details.get("plate_number"):
        return False, "VEHICLE_NOT_APPROVED", profile

    # 5. Campus Operational Authorization
    req_campus = campus or (ride.get("pickup", {}).get("campus") if ride else None)
    if req_campus:
        auth_campuses = [c.upper() for c in profile.get("authorized_campuses", [])]
        if req_campus.upper() not in auth_campuses and "ALL" not in auth_campuses:
            return False, "CAMPUS_UNAUTHORIZED", profile

    # 6. Motorcycle Campus Safety Policy
    if req_cat and req_cat.upper() == "MOTORCYCLE":
        moto_enabled = config.get("MOTORCYCLE_SERVICE_ENABLED", False) if config else False
        if not moto_enabled:
            return False, "MOTORCYCLE_SERVICE_DISABLED", profile

    # 7. Active Assignment & Concurrency Availability
    current_ride_id = str(ride["_id"]) if ride and "_id" in ride else None

    # Fenced crash-recovery check: Reconcile any stale/abandoned assignment lock
    reconcile_driver_assignment(db, str(user_oid))
    profile = db["driver_profiles"].find_one({"driver_id": str(user_oid)}) or profile

    # Check driver profile lock
    active_in_profile = profile.get("active_ride_id")
    if active_in_profile is not None:
        if str(active_in_profile) != current_ride_id:
            return False, "DRIVER_ALREADY_BUSY", profile

    # Check active status in rides collection
    active_ride = db["rides"].find_one({
        "driver_id": str(user_oid),
        "status": {"$in": ["DRIVER_ASSIGNED", "DRIVER_ARRIVED", "TRIP_IN_PROGRESS"]}
    })
    if active_ride and str(active_ride["_id"]) != current_ride_id:
        return False, "DRIVER_ALREADY_BUSY", profile

    # 8. Shift Availability Check (SEC-01)
    if require_available and not profile.get("is_available"):
        return False, "DRIVER_UNAVAILABLE", profile

    return True, "ELIGIBLE", profile

def provision_driver_profile(
    db,
    driver_id: str,
    vehicle_category: str = "TRICYCLE",
    vehicle_details: dict | None = None,
    authorized_campuses: list[str] | None = None,
    is_approved: bool = True,
    approval_status: str = "APPROVED",
    approved_by: str = "system_admin",
    is_active: bool = True,
    is_suspended: bool = False,
    is_available: bool = True
) -> dict:
    """
    Administrative provisioning helper to establish or update a vetted driver's profile.
    """
    now = datetime.now(timezone.utc).replace(microsecond=0)
    profile_doc = {
        "driver_id": str(driver_id),
        "is_approved": is_approved,
        "approval_status": approval_status,
        "approved_by": approved_by,
        "approved_at": now if is_approved else None,
        "is_active": is_active,
        "is_suspended": is_suspended,
        "is_available": is_available,
        "intended_available": is_available,
        "vehicle_category": vehicle_category.upper(),
        "vehicle_details": vehicle_details or {
            "plate_number": "ABU-DEV-001",
            "make": "Bajaj",
            "model": "RE Compact",
            "color": "Yellow/Green"
        },
        "authorized_campuses": [c.upper() for c in (authorized_campuses or ["SAMARU"])],
        "active_ride_id": None,
        "updated_at": now
    }
    db["driver_profiles"].update_one(
        {"driver_id": str(driver_id)},
        {"$set": profile_doc, "$setOnInsert": {"created_at": now}},
        upsert=True
    )
    return profile_doc

def reconcile_driver_assignment(db, driver_id: str, max_lease_seconds: int = 30) -> bool:
    """
    Fenced crash-recovery mechanism for abandoned driver assignments.
    If a worker crashed after acquiring the driver profile lock (Phase A)
    before claiming the ride (Phase B), or if the ride completed/cancelled without unlocking,
    this safely reconciles and unlocks the driver profile.
    
    Conditioned strictly on assignment_token and active_ride_id to prevent releasing
    newer, legitimate assignments.
    """
    profile = db["driver_profiles"].find_one({"driver_id": str(driver_id)})
    if not profile or not profile.get("active_ride_id"):
        return False

    active_ride_id = str(profile["active_ride_id"])
    token = profile.get("assignment_token")
    assigned_at = profile.get("assigned_at")
    now = datetime.now(timezone.utc).replace(microsecond=0)

    # Check the state of the referenced ride
    try:
        ride_oid = ObjectId(active_ride_id)
        ride = db["rides"].find_one({"_id": ride_oid})
    except Exception:
        ride = None

    should_release = False
    release_reason = ""

    if not ride:
        should_release = True
        release_reason = "Referenced ride does not exist."
    elif ride.get("driver_id") != str(driver_id):
        # Ride was never assigned to this driver or was won by another driver
        is_assigned_to_other = ride.get("status") in ["DRIVER_ASSIGNED", "DRIVER_ARRIVED", "TRIP_IN_PROGRESS"]
        is_terminal = ride.get("status") in ["COMPLETED", "CANCELLED"]
        
        lease_expired = False
        if assigned_at:
            if assigned_at.tzinfo is None:
                assigned_at = assigned_at.replace(tzinfo=timezone.utc)
            if (now - assigned_at).total_seconds() >= max_lease_seconds:
                lease_expired = True
        else:
            lease_expired = True

        if is_assigned_to_other or is_terminal or lease_expired:
            should_release = True
            release_reason = "Ride is not assigned to this driver (worker crash or race loss)."
    elif ride.get("status") in ["COMPLETED", "CANCELLED"]:
        # Ride is already in terminal state
        should_release = True
        release_reason = "Referenced ride has reached terminal state."

    if should_release:
        query = {
            "driver_id": str(driver_id),
            "active_ride_id": active_ride_id
        }
        if token:
            query["assignment_token"] = token
        
        intended = profile.get("intended_available", False)
        res = db["driver_profiles"].update_one(
            query,
            {
                "$set": {"active_ride_id": None, "is_available": intended, "updated_at": now},
                "$unset": {"assignment_token": "", "assigned_at": ""}
            }
        )
        return res.modified_count > 0

    return False

def reap_abandoned_driver_assignments(db, max_lease_seconds: int = 30) -> int:
    """
    Scans all busy driver profiles and reaps any abandoned assignment locks.
    """
    busy_drivers = list(db["driver_profiles"].find({"active_ride_id": {"$ne": None}}))
    reaped = 0
    for p in busy_drivers:
        driver_id = p.get("driver_id")
        if driver_id and reconcile_driver_assignment(db, driver_id, max_lease_seconds=max_lease_seconds):
            reaped += 1
    return reaped
