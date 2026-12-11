"""
ABU Ride - Development Simulation & Testing Blueprint
SAFEGUARD: Strictly enabled ONLY in development and testing environments.
Forbidden and rejected with 403 Forbidden in production.
"""
from datetime import datetime, timezone
import functools
import secrets
from bson import ObjectId
from bson.errors import InvalidId
from flask import Blueprint, current_app, jsonify, request

from app.db import get_db
from app.errors import APIError, ForbiddenError, NotFoundError, ValidationError
from app.services.ride_state import RideStatus, transition_ride_state_in_db
from app.routes.rides import sanitize_ride

dev_simulation_bp = Blueprint("dev_simulation", __name__, url_prefix="/api/v1/dev/simulation")


def require_dev_simulation(f):
    """Decorator guaranteeing that dev simulation endpoints are strictly forbidden in production."""
    @functools.wraps(f)
    def decorated_function(*args, **kwargs):
        is_dev_enabled = current_app.config.get("DEV_SIMULATION_ENABLED", False)
        env = current_app.config.get("ENV", "").lower()
        flask_env = current_app.config.get("FLASK_ENV", "").lower()
        is_prod = env == "production" or flask_env == "production" or not is_dev_enabled

        if is_prod:
            raise ForbiddenError(
                "Development simulation endpoints are strictly disabled in production.",
                code="DEV_SIMULATION_DISABLED"
            )
        return f(*args, **kwargs)
    return decorated_function


def _assert_test_ride(db, ride: dict) -> None:
    """
    Enforces security boundary: simulation endpoints strictly operate ONLY on
    explicitly synthetic rides created by the dev simulation subsystem (is_synthetic=True).
    Treating test-account email addresses alone as authorization is explicitly forbidden.
    Genuine rides—even those booked by test accounts—cannot be manipulated via simulation.
    """
    if ride.get("is_synthetic") is not True:
        raise ForbiddenError(
            "Development simulation endpoints can only operate on explicitly synthetic rides (is_synthetic=True).",
            code="SIMULATION_NON_SYNTHETIC_RIDE_FORBIDDEN"
        )


@dev_simulation_bp.route("/status", methods=["GET"])
@require_dev_simulation
def dev_simulation_status():
    """Returns simulation status and available test accounts."""
    db = get_db(current_app)
    student = db["users"].find_one({"email": "aliyu@abu.edu.ng"}, {"password_hash": 0})
    driver = db["users"].find_one({"email": "garba.driver@abu.edu.ng"}, {"password_hash": 0})
    driver_profile = db["driver_profiles"].find_one({"driver_id": str(driver["_id"])}) if driver else None

    return jsonify({
        "status": "ok",
        "dev_simulation_enabled": True,
        "environment": "testing" if current_app.config.get("TESTING") else "development",
        "test_student": {
            "email": "aliyu@abu.edu.ng",
            "exists": student is not None,
            "id": str(student["_id"]) if student else None,
        },
        "test_driver": {
            "email": "garba.driver@abu.edu.ng",
            "exists": driver is not None,
            "id": str(driver["_id"]) if driver else None,
            "is_available": driver_profile.get("is_available") if driver_profile else False,
            "active_ride_id": driver_profile.get("active_ride_id") if driver_profile else None,
        }
    }), 200


@dev_simulation_bp.route("/create-ride-offer", methods=["POST"])
@require_dev_simulation
def create_ride_offer():
    """
    Creates a synthetic ride offer from student aliyu@abu.edu.ng in REQUESTING state
    and broadcasts it to eligible drivers so a physical driver phone receives the offer.
    """
    db = get_db(current_app)
    data = request.get_json(silent=True) or {}

    campus = data.get("campus", "SAMARU").upper()
    vehicle_category = data.get("vehicle_category", "TRICYCLE").upper()

    # Find test student
    student = db["users"].find_one({"email": "aliyu@abu.edu.ng"})
    if not student:
        raise NotFoundError("Test student account aliyu@abu.edu.ng not found.")

    student_id = str(student["_id"])

    # Clean up any existing active ride for student to prevent unique constraint conflict
    db["rides"].update_many(
        {"passenger_id": student_id, "is_active_trip": True},
        {"$set": {"status": RideStatus.CANCELLED, "is_active_trip": False, "cancelled_at": datetime.now(timezone.utc)}}
    )

    # Pick pickup landmark
    pickup_landmark = None
    pickup_id = data.get("pickup_landmark_id")
    if pickup_id:
        pickup_landmark = db["landmarks"].find_one({"_id": pickup_id})

    if not pickup_landmark:
        pickup_landmark = db["landmarks"].find_one({"campus": campus, "is_active": True})

    if not pickup_landmark:
        pickup_landmark = {
            "_id": "samaru_senate_building",
            "name": "Senate Building",
            "campus": campus,
            "coordinates": {"latitude": 11.1528, "longitude": 7.6472},
        }

    # Pick destination landmark
    dest_landmark = None
    dest_id = data.get("destination_landmark_id")
    if dest_id:
        dest_landmark = db["landmarks"].find_one({"_id": dest_id})

    if not dest_landmark:
        dest_landmark = db["landmarks"].find_one({
            "campus": campus,
            "is_active": True,
            "_id": {"$ne": pickup_landmark.get("_id")}
        })

    if not dest_landmark:
        dest_landmark = {
            "_id": "samaru_kashim_ibrahim_library",
            "name": "Kashim Ibrahim Library",
            "campus": campus,
            "coordinates": {"latitude": 11.1550, "longitude": 7.6490},
        }

    now = datetime.now(timezone.utc).replace(microsecond=0)
    ride_code = f"ABU-{secrets.token_hex(3).upper()}"
    quote_id = str(ObjectId())

    pickup_coords = pickup_landmark.get("location", {}).get("coordinates")
    if not pickup_coords or not isinstance(pickup_coords, (list, tuple)) or len(pickup_coords) < 2:
        pickup_coords = [7.6472, 11.1528]

    dest_coords = dest_landmark.get("location", {}).get("coordinates")
    if not dest_coords or not isinstance(dest_coords, (list, tuple)) or len(dest_coords) < 2:
        dest_coords = [7.6490, 11.1550]

    ride_doc = {
        "ride_code": ride_code,
        "quote_id": quote_id,
        "passenger_id": student_id,
        "passenger_type": "AUTHENTICATED",
        "passenger": {
            "name": student.get("full_name", "Aliyu Mohammed"),
            "phone": student.get("phone", "+2348030000001"),
        },
        "is_guest": False,
        "campus": campus,
        "vehicle_category": vehicle_category,
        "pickup": {
            "landmark_id": str(pickup_landmark.get("_id")),
            "name": pickup_landmark.get("name"),
            "campus": campus,
            "coordinates": pickup_coords,
            "latitude": pickup_coords[1],
            "longitude": pickup_coords[0],
            "location_type": "LANDMARK",
            "pickup_instructions": "Waiting near the main entrance",
        },
        "destination": {
            "landmark_id": str(dest_landmark.get("_id")),
            "name": dest_landmark.get("name"),
            "campus": campus,
            "coordinates": dest_coords,
            "latitude": dest_coords[1],
            "longitude": dest_coords[0],
            "location_type": "LANDMARK",
        },
        "distance_meters": 1200,
        "duration_seconds": 240,
        "fare": 200.0,
        "status": RideStatus.REQUESTING,
        "is_active_trip": True,
        "is_synthetic": True,
        "driver_id": None,
        "created_at": now,
        "updated_at": now,
        "status_history": [
            {
                "status": RideStatus.REQUESTING,
                "timestamp": now,
                "actor": "dev_simulation",
                "reason": "Synthetic ride offer created for development testing",
            }
        ],
    }

    res = db["rides"].insert_one(ride_doc)
    ride_doc["_id"] = res.inserted_id
    ride_id = str(res.inserted_id)

    # Broadcast offer via Socket.IO
    from app import socketio
    offer_payload = {
        "id": ride_id,
        "ride_code": ride_code,
        "status": RideStatus.REQUESTING,
        "vehicle_category": vehicle_category,
        "pickup": ride_doc["pickup"],
        "destination": ride_doc["destination"],
        "distance_meters": ride_doc["distance_meters"],
        "duration_seconds": ride_doc["duration_seconds"],
        "fare": ride_doc["fare"],
        "created_at": now.isoformat(),
    }

    try:
        socketio.emit("ride_offer", offer_payload, room=f"drivers_{campus}")
        socketio.emit("ride_offer", offer_payload, room="drivers_ALL")
    except Exception as e:
        current_app.logger.warning(f"Failed to emit ride_offer event: {e}")

    return jsonify({
        "message": "Ride offer created and dispatched successfully.",
        "ride": sanitize_ride(ride_doc)
    }), 201


@dev_simulation_bp.route("/simulate-driver-accept", methods=["POST"])
@require_dev_simulation
def simulate_driver_accept():
    """
    Simulates driver Garba accepting a ride. Useful when testing on phone as passenger.
    """
    db = get_db(current_app)
    data = request.get_json(silent=True) or {}
    ride_id = data.get("ride_id")

    query = {"status": RideStatus.REQUESTING}
    if ride_id:
        try:
            query["_id"] = ObjectId(ride_id.strip())
        except (InvalidId, ValueError):
            raise ValidationError("Invalid ride_id format.")

    ride = db["rides"].find_one(query, sort=[("created_at", -1)])
    if not ride:
        raise NotFoundError("No requesting ride found to accept.")

    _assert_test_ride(db, ride)

    # Find driver Garba
    driver = db["users"].find_one({"email": "garba.driver@abu.edu.ng"})
    if not driver:
        raise NotFoundError("Driver garba.driver@abu.edu.ng not found.")

    driver_id = str(driver["_id"])
    driver_profile = db["driver_profiles"].find_one({"driver_id": driver_id})
    if not driver_profile:
        raise NotFoundError("Driver profile for Garba not found.")

    now = datetime.now(timezone.utc).replace(microsecond=0)
    ride_oid = ride["_id"]

    vehicle_details = driver_profile.get("vehicle_details", {})
    vehicle_info = {
        "plate_number": vehicle_details.get("plate_number", "ABU-KNG-101"),
        "make": vehicle_details.get("make", "Bajaj"),
        "model": vehicle_details.get("model", "RE Compact"),
        "color": vehicle_details.get("color", "Yellow/Green"),
        "vehicle_category": driver_profile.get("vehicle_category", "TRICYCLE"),
    }
    driver_info = {
        "driver_id": driver_id,
        "name": driver.get("full_name", "Garba Usman"),
        "phone": driver.get("phone", "+2348020000002"),
    }

    # Transition ride to DRIVER_ASSIGNED
    updated_ride = db["rides"].find_one_and_update(
        {"_id": ride_oid, "status": RideStatus.REQUESTING},
        {
            "$set": {
                "status": RideStatus.DRIVER_ASSIGNED,
                "driver_id": driver_id,
                "driver_info": driver_info,
                "vehicle_info": vehicle_info,
                "driver_assigned_at": now,
                "updated_at": now,
            },
            "$push": {
                "status_history": {
                    "status": RideStatus.DRIVER_ASSIGNED,
                    "timestamp": now,
                    "actor": "dev_simulation",
                    "reason": "Driver acceptance simulated via dev controls"
                }
            }
        },
        return_document=True
    )

    if not updated_ride:
        raise ConflictError("Ride was not in REQUESTING status or was already accepted.")

    # Lock driver profile
    db["driver_profiles"].update_one(
        {"driver_id": driver_id},
        {"$set": {"active_ride_id": str(ride_oid), "is_available": False, "updated_at": now}}
    )

    # Emit Socket.IO event to ride room
    from app import socketio
    try:
        socketio.emit(
            "ride_status_updated",
            {
                "ride_id": str(ride_oid),
                "status": RideStatus.DRIVER_ASSIGNED,
                "driver_id": driver_id,
                "driver_info": driver_info,
                "vehicle_info": vehicle_info,
                "timestamp": now.isoformat(),
            },
            room=f"ride_{str(ride_oid)}"
        )
    except Exception as e:
        current_app.logger.warning(f"Failed to emit ride_status_updated event: {e}")

    return jsonify({
        "message": "Ride successfully accepted by driver Garba.",
        "ride": sanitize_ride(updated_ride)
    }), 200


@dev_simulation_bp.route("/simulate-driver-arrival", methods=["POST"])
@require_dev_simulation
def simulate_driver_arrival():
    """Simulates driver arrival at pickup for an assigned ride."""
    db = get_db(current_app)
    data = request.get_json(silent=True) or {}
    ride_id = data.get("ride_id")

    query = {"status": RideStatus.DRIVER_ASSIGNED}
    if ride_id:
        try:
            query["_id"] = ObjectId(ride_id.strip())
        except (InvalidId, ValueError):
            raise ValidationError("Invalid ride_id format.")

    ride = db["rides"].find_one(query, sort=[("updated_at", -1)])
    if not ride:
        raise NotFoundError("No active ride found in DRIVER_ASSIGNED status.")

    _assert_test_ride(db, ride)

    r_id = str(ride["_id"])
    updated_ride = transition_ride_state_in_db(
        db, r_id, RideStatus.DRIVER_ARRIVED, actor="dev_simulation", reason="Simulated driver arrival"
    )

    now = datetime.now(timezone.utc).replace(microsecond=0)
    from app import socketio
    try:
        socketio.emit(
            "ride_status_updated",
            {
                "ride_id": r_id,
                "status": RideStatus.DRIVER_ARRIVED,
                "timestamp": now.isoformat(),
            },
            room=f"ride_{r_id}"
        )
    except Exception as e:
        current_app.logger.warning(f"Failed to emit ride_status_updated: {e}")

    return jsonify({
        "message": "Driver arrival recorded successfully.",
        "ride": sanitize_ride(updated_ride)
    }), 200


@dev_simulation_bp.route("/simulate-start-trip", methods=["POST"])
@require_dev_simulation
def simulate_start_trip():
    """Simulates starting the trip."""
    db = get_db(current_app)
    data = request.get_json(silent=True) or {}
    ride_id = data.get("ride_id")

    query = {"status": RideStatus.DRIVER_ARRIVED}
    if ride_id:
        try:
            query["_id"] = ObjectId(ride_id.strip())
        except (InvalidId, ValueError):
            raise ValidationError("Invalid ride_id format.")

    ride = db["rides"].find_one(query, sort=[("updated_at", -1)])
    if not ride:
        raise NotFoundError("No active ride found in DRIVER_ARRIVED status.")

    _assert_test_ride(db, ride)

    r_id = str(ride["_id"])
    updated_ride = transition_ride_state_in_db(
        db, r_id, RideStatus.TRIP_IN_PROGRESS, actor="dev_simulation", reason="Simulated start trip"
    )

    now = datetime.now(timezone.utc).replace(microsecond=0)
    from app import socketio
    try:
        socketio.emit(
            "ride_status_updated",
            {
                "ride_id": r_id,
                "status": RideStatus.TRIP_IN_PROGRESS,
                "timestamp": now.isoformat(),
            },
            room=f"ride_{r_id}"
        )
    except Exception as e:
        current_app.logger.warning(f"Failed to emit ride_status_updated: {e}")

    return jsonify({
        "message": "Trip started successfully.",
        "ride": sanitize_ride(updated_ride)
    }), 200


@dev_simulation_bp.route("/simulate-complete-trip", methods=["POST"])
@require_dev_simulation
def simulate_complete_trip():
    """Simulates completing the trip."""
    db = get_db(current_app)
    data = request.get_json(silent=True) or {}
    ride_id = data.get("ride_id")

    query = {"status": RideStatus.TRIP_IN_PROGRESS}
    if ride_id:
        try:
            query["_id"] = ObjectId(ride_id.strip())
        except (InvalidId, ValueError):
            raise ValidationError("Invalid ride_id format.")

    ride = db["rides"].find_one(query, sort=[("updated_at", -1)])
    if not ride:
        raise NotFoundError("No active ride found in TRIP_IN_PROGRESS status.")

    _assert_test_ride(db, ride)

    r_id = str(ride["_id"])
    driver_id = ride.get("driver_id")

    updated_ride = transition_ride_state_in_db(
        db, r_id, RideStatus.COMPLETED, actor="dev_simulation", reason="Simulated complete trip"
    )

    now = datetime.now(timezone.utc).replace(microsecond=0)

    # Release driver active ride lock
    if driver_id:
        db["driver_profiles"].update_one(
            {"driver_id": driver_id},
            {"$set": {"active_ride_id": None, "is_available": True, "updated_at": now}}
        )

    from app import socketio
    try:
        socketio.emit(
            "ride_status_updated",
            {
                "ride_id": r_id,
                "status": RideStatus.COMPLETED,
                "timestamp": now.isoformat(),
            },
            room=f"ride_{r_id}"
        )
    except Exception as e:
        current_app.logger.warning(f"Failed to emit ride_status_updated: {e}")

    return jsonify({
        "message": "Trip completed successfully.",
        "ride": sanitize_ride(updated_ride)
    }), 200


@dev_simulation_bp.route("/reset-test-state", methods=["POST"])
@require_dev_simulation
def reset_test_state():
    """
    Resets all active test state for development:
    - Cancels dangling synthetic active rides for test student and driver.
    - Releases a driver lock only when it points at one of those synthetic rides.
    - Preserves driver accreditation and user idempotency records.
    """
    db = get_db(current_app)
    now = datetime.now(timezone.utc).replace(microsecond=0)

    student = db["users"].find_one({"email": "aliyu@abu.edu.ng"})
    driver = db["users"].find_one({"email": "garba.driver@abu.edu.ng"})

    cancelled_count = 0
    student_id = str(student["_id"]) if student else None
    driver_id = str(driver["_id"]) if driver else None

    # Cancel only explicitly synthetic rides for the development test accounts.
    filter_or = []
    if student_id:
        filter_or.append({"passenger_id": student_id})
    if driver_id:
        filter_or.append({"driver_id": driver_id})

    if filter_or:
        active_rides = list(db["rides"].find({
            "$or": filter_or,
            "is_active_trip": True,
            "is_synthetic": True,
        }))
        for r in active_rides:
            db["rides"].update_one(
                {"_id": r["_id"]},
                {
                    "$set": {
                        "status": RideStatus.CANCELLED,
                        "is_active_trip": False,
                        "cancelled_at": now,
                        "cancellation_reason": "Reset by dev simulation",
                        "cancelled_by": "dev_simulation",
                    }
                }
            )
            cancelled_count += 1

    # Release only the lock held by a synthetic ride cancelled above. Never
    # alter approval, suspension, or availability preference during test reset.
    driver_unlocked = False
    if driver_id:
        profile = db["driver_profiles"].find_one({"driver_id": driver_id})
        synthetic_ride_ids = {str(ride["_id"]) for ride in active_rides}
        active_ride_id = (profile or {}).get("active_ride_id")
        if active_ride_id in synthetic_ride_ids:
            can_be_available = (
                profile.get("is_approved") is True
                and profile.get("approval_status") == "APPROVED"
                and profile.get("is_suspended") is not True
                and profile.get("intended_available") is True
            )
            unlock_result = db["driver_profiles"].update_one(
                {"driver_id": driver_id, "active_ride_id": active_ride_id},
                {"$set": {
                    "active_ride_id": None,
                    "is_available": can_be_available,
                    "updated_at": now,
                }},
            )
            driver_unlocked = unlock_result.modified_count == 1

    return jsonify({
        "message": "Development test state reset successfully.",
        "cancelled_rides_count": cancelled_count,
        "driver_unlocked": driver_unlocked,
    }), 200
