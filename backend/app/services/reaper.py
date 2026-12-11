import logging
from datetime import datetime, timezone, timedelta
from bson import ObjectId

from app.db import get_db
from app.routes.rides import sanitize_ride

logger = logging.getLogger(__name__)

def reap_stale_reservations(
    app=None,
    db=None,
    batch_size: int = 100,
    lease_seconds: int | None = None
) -> dict:
    """
    Lightweight, atomic reservation reaper for Ahmadu Bello University Ride-Hailing platform.
    
    Identifies expired RESERVED quote records and releases or reconciles them safely:
    - If the reservation lease has expired AND no ride exists in `rides`:
      Releases the quote back to AVAILABLE via an atomic conditional compare-and-swap
      matching the exact reservation_token and reserved_at timestamp inspected.
    - If a ride exists in `rides` for that quote:
      Reconciles the quote to BOOKED and marks the associated idempotency record COMPLETED,
      preventing duplicate bookings or silent loss of completed rides.
    - If another worker/attempt took over or updated the quote in the interim,
      the reaper's conditional update modifies 0 documents and leaves the newer reservation intact.
    - Does NOT launch background threads or run automatically on application startup.
      Designed for explicit invocation by a scheduled worker, cron job, or administrative task.
    """
    if db is None:
        db = get_db(app)
    
    if lease_seconds is None:
        if app and "BOOKING_RESERVATION_LEASE_SECONDS" in app.config:
            lease_seconds = app.config["BOOKING_RESERVATION_LEASE_SECONDS"]
        else:
            lease_seconds = 30

    now = datetime.now(timezone.utc).replace(microsecond=0)
    cutoff = now - timedelta(seconds=lease_seconds)

    stats = {
        "examined": 0,
        "released": 0,
        "reconciled": 0,
        "skipped": 0,
        "errors": 0,
    }

    # Query candidate stale quote reservations
    query = {
        "booking_state": "RESERVED",
        "is_consumed": {"$ne": True},
        "reserved_at": {"$lt": cutoff}
    }

    try:
        candidates = list(db["fare_quotes"].find(query).limit(batch_size))
    except Exception as ex:
        logger.error(f"Error querying candidate stale reservations: {ex}")
        stats["errors"] += 1
        return stats

    for quote_doc in candidates:
        stats["examined"] += 1
        quote_oid = quote_doc["_id"]
        inspected_token = quote_doc.get("reservation_token")
        inspected_time = quote_doc.get("reserved_at")
        reservation_key = quote_doc.get("reservation_key")
        reservation_caller = quote_doc.get("reservation_caller")

        try:
            # 1. Proactive ride check: Did a worker create a ride for this quote before disconnecting?
            existing_ride = db["rides"].find_one({"quote_id": str(quote_oid)})

            if existing_ride:
                # Ride was inserted! Reconcile quote to BOOKED rather than releasing it
                reconcile_res = db["fare_quotes"].update_one(
                    {
                        "_id": quote_oid,
                        "booking_state": "RESERVED",
                        "reservation_token": inspected_token
                    },
                    {
                        "$set": {
                            "booking_state": "BOOKED",
                            "is_consumed": True,
                            "consumed_at": existing_ride.get("created_at", now),
                            "booked_ride_id": str(existing_ride["_id"])
                        }
                    }
                )

                if reconcile_res.modified_count > 0:
                    stats["reconciled"] += 1
                    logger.info(f"Reconciled quote {quote_oid} to BOOKED using existing ride {existing_ride['_id']}")

                    # If idempotency record is still IN_PROGRESS, reconcile it to COMPLETED
                    if reservation_caller and reservation_key:
                        replay_body = {
                            "message": "Ride booking created successfully. Awaiting driver assignment.",
                            "ride": sanitize_ride(existing_ride)
                        }
                        db["idempotency_records"].update_one(
                            {
                                "caller_key": reservation_caller,
                                "key": reservation_key,
                                "status": "IN_PROGRESS"
                            },
                            {
                                "$set": {
                                    "status": "COMPLETED",
                                    "response_status": 201,
                                    "response_body": replay_body,
                                    "ride_id": existing_ride["_id"],
                                    "completed_at": now
                                }
                            }
                        )
                else:
                    # Quote state changed in interim (e.g. booked by worker or newer attempt)
                    stats["skipped"] += 1
                continue

            # 2. No ride exists in `rides` collection: Attempt atomic release
            # Conditional CAS update: must match exact token and timestamp inspected!
            release_filter = {
                "_id": quote_oid,
                "booking_state": "RESERVED",
                "is_consumed": {"$ne": True},
                "reservation_token": inspected_token,
                "reserved_at": inspected_time
            }

            release_update = {
                "$set": {"booking_state": "AVAILABLE"},
                "$unset": {
                    "reservation_token": "",
                    "reservation_key": "",
                    "reservation_caller": "",
                    "reserved_at": "",
                    "pending_ride_id": ""
                }
            }

            release_res = db["fare_quotes"].update_one(release_filter, release_update)

            if release_res.modified_count > 0:
                stats["released"] += 1
                logger.info(f"Released expired reservation for quote {quote_oid} (token: {inspected_token})")

                # Clean up in-progress idempotency reservation if still present
                if reservation_caller and reservation_key:
                    db["idempotency_records"].delete_one({
                        "caller_key": reservation_caller,
                        "key": reservation_key,
                        "status": "IN_PROGRESS"
                    })
            else:
                # Reservation was renewed, updated, or finalized by another worker attempt
                stats["skipped"] += 1
                logger.debug(f"Skipped quote {quote_oid}: token or timestamp changed during reaper processing")

        except Exception as ex:
            logger.error(f"Error processing stale quote {quote_oid}: {ex}")
            stats["errors"] += 1

    return stats

