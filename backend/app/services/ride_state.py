"""
ABU Ride - Ride State Model & Transition Service
Defines the authoritative lifecycle states and permitted transitions for ABU campus rides.
"""
from datetime import datetime, timezone
from typing import Dict, Any, Optional

from app.errors import InvalidStateTransitionError

class RideStatus:
    REQUESTING = "REQUESTING"
    DRIVER_ASSIGNED = "DRIVER_ASSIGNED"
    DRIVER_ARRIVED = "DRIVER_ARRIVED"
    TRIP_IN_PROGRESS = "TRIP_IN_PROGRESS"
    COMPLETED = "COMPLETED"
    CANCELLED = "CANCELLED"

    ALL_STATUSES = {
        REQUESTING,
        DRIVER_ASSIGNED,
        DRIVER_ARRIVED,
        TRIP_IN_PROGRESS,
        COMPLETED,
        CANCELLED,
    }

    TERMINAL_STATUSES = {
        COMPLETED,
        CANCELLED,
    }

# Permitted state transition map
PERMITTED_TRANSITIONS = {
    RideStatus.REQUESTING: {
        RideStatus.DRIVER_ASSIGNED,
        RideStatus.CANCELLED,
    },
    RideStatus.DRIVER_ASSIGNED: {
        RideStatus.DRIVER_ARRIVED,
        RideStatus.CANCELLED,
    },
    RideStatus.DRIVER_ARRIVED: {
        RideStatus.TRIP_IN_PROGRESS,
        RideStatus.CANCELLED,
    },
    RideStatus.TRIP_IN_PROGRESS: {
        RideStatus.COMPLETED,
        RideStatus.CANCELLED,
    },
    RideStatus.COMPLETED: set(),  # Terminal state: no outbound transitions
    RideStatus.CANCELLED: set(),  # Terminal state: no outbound transitions
}

def validate_ride_state_transition(current_status: str, next_status: str) -> None:
    """
    Validate that transition from current_status to next_status is permitted.
    Raises InvalidStateTransitionError if the transition is illegal or unrecognized.
    """
    curr = str(current_status).upper() if current_status else ""
    nxt = str(next_status).upper() if next_status else ""

    if curr not in RideStatus.ALL_STATUSES:
        raise InvalidStateTransitionError(
            f"Current status '{current_status}' is not a recognized ride status.",
            details={"current_status": current_status, "recognized_statuses": sorted(list(RideStatus.ALL_STATUSES))}
        )

    if nxt not in RideStatus.ALL_STATUSES:
        raise InvalidStateTransitionError(
            f"Target status '{next_status}' is not a recognized ride status.",
            details={"target_status": next_status, "recognized_statuses": sorted(list(RideStatus.ALL_STATUSES))}
        )

    allowed = PERMITTED_TRANSITIONS.get(curr, set())
    if nxt not in allowed:
        raise InvalidStateTransitionError(
            f"Illegal ride state transition from '{curr}' to '{nxt}'.",
            details={
                "current_status": curr,
                "target_status": nxt,
                "permitted_transitions": sorted(list(allowed))
            }
        )

def apply_ride_state_transition(
    ride_doc: Dict[str, Any],
    next_status: str,
    actor: str,
    reason: Optional[str] = None
) -> Dict[str, Any]:
    """
    Validate and apply state transition to a ride document in-memory.
    Updates status, timestamps, and status_history audit log.
    """
    current_status = ride_doc.get("status", RideStatus.REQUESTING)
    validate_ride_state_transition(current_status, next_status)

    now = datetime.now(timezone.utc).replace(microsecond=0)
    nxt = next_status.upper()

    ride_doc["status"] = nxt
    ride_doc["updated_at"] = now

    # Append to status history audit trail
    history = ride_doc.setdefault("status_history", [])
    history.append({
        "status": nxt,
        "timestamp": now,
        "actor": actor,
        "reason": reason or f"Transition to {nxt}"
    })

    # Set lifecycle timestamps
    if nxt == RideStatus.DRIVER_ASSIGNED:
        ride_doc["driver_assigned_at"] = now
    elif nxt == RideStatus.DRIVER_ARRIVED:
        ride_doc["driver_arrived_at"] = now
    elif nxt == RideStatus.TRIP_IN_PROGRESS:
        ride_doc["trip_started_at"] = now
    elif nxt == RideStatus.COMPLETED:
        ride_doc["completed_at"] = now
    elif nxt == RideStatus.CANCELLED:
        ride_doc["cancelled_at"] = now
        ride_doc["cancellation_reason"] = reason
        ride_doc["cancelled_by"] = actor

    return ride_doc

def transition_ride_state_in_db(
    db,
    ride_id: str,
    target_status: str,
    actor: str,
    reason: Optional[str] = None
) -> Dict[str, Any]:
    """
    Atomically transition a ride's state in MongoDB.
    Validates transition rules and uses $in query filter to guarantee atomic concurrency safety.
    """
    from bson import ObjectId
    from bson.errors import InvalidId
    from pymongo import ReturnDocument
    from app.errors import NotFoundError

    try:
        oid = ObjectId(str(ride_id).strip())
    except InvalidId:
        raise InvalidStateTransitionError(f"Invalid ride ID format: '{ride_id}'.")

    tgt = str(target_status).upper()
    if tgt not in RideStatus.ALL_STATUSES:
        raise InvalidStateTransitionError(
            f"Target status '{target_status}' is not a recognized ride status.",
            details={"target_status": target_status, "recognized_statuses": sorted(list(RideStatus.ALL_STATUSES))}
        )

    # Calculate valid source states that are permitted to transition into tgt
    valid_source_states = [s for s, allowed in PERMITTED_TRANSITIONS.items() if tgt in allowed]
    if not valid_source_states:
        raise InvalidStateTransitionError(
            f"No state transitions to target status '{tgt}' are permitted.",
            details={"target_status": tgt}
        )

    now = datetime.now(timezone.utc).replace(microsecond=0)
    update_set = {
        "status": tgt,
        "updated_at": now,
    }
    if tgt == RideStatus.DRIVER_ASSIGNED:
        update_set["driver_assigned_at"] = now
    elif tgt == RideStatus.DRIVER_ARRIVED:
        update_set["driver_arrived_at"] = now
    elif tgt == RideStatus.TRIP_IN_PROGRESS:
        update_set["trip_started_at"] = now
    elif tgt == RideStatus.COMPLETED:
        update_set["completed_at"] = now
        update_set["is_active_trip"] = False
    elif tgt == RideStatus.CANCELLED:
        update_set["cancelled_at"] = now
        update_set["cancellation_reason"] = reason
        update_set["cancelled_by"] = actor
        update_set["is_active_trip"] = False

    history_entry = {
        "status": tgt,
        "timestamp": now,
        "actor": actor,
        "reason": reason or f"Transition to {tgt}"
    }

    updated_ride = db["rides"].find_one_and_update(
        {
            "_id": oid,
            "status": {"$in": valid_source_states}
        },
        {
            "$set": update_set,
            "$push": {"status_history": history_entry}
        },
        return_document=ReturnDocument.AFTER
    )

    if not updated_ride:
        # Check if ride exists at all
        existing_ride = db["rides"].find_one({"_id": oid})
        if not existing_ride:
            raise NotFoundError(f"Ride '{ride_id}' was not found.", details={"ride_id": str(ride_id)})
        
        current_status = existing_ride.get("status")
        raise InvalidStateTransitionError(
            f"Cannot transition ride '{ride_id}' from current status '{current_status}' to '{tgt}'.",
            details={
                "ride_id": str(ride_id),
                "current_status": current_status,
                "target_status": tgt,
                "permitted_transitions": sorted(list(PERMITTED_TRANSITIONS.get(current_status, set())))
            }
        )

    return updated_ride

