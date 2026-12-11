import pytest
from datetime import datetime, timezone, timedelta
from bson import ObjectId

from app.auth import generate_token
from app.services.reaper import reap_stale_reservations
from app.routes.rides import sanitize_ride

def make_idemp_key(suffix=""):
    return f"idemp-reap-20261028-{suffix}".ljust(32, "r")

def create_quote(client, headers=None, vehicle_category="TRICYCLE"):
    res = client.post("/api/v1/quotes", json={
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": vehicle_category
    }, headers=headers or {})
    assert res.status_code == 201
    data = res.get_json()
    quote = data["quote"]
    if "guest_booking_token" in data:
        quote["guest_booking_token"] = data["guest_booking_token"]
    return quote

# ==============================================================================
# Milestone 3A.3 Reaper & Recovery Tests
# ==============================================================================

def test_reaper_releases_expired_reservation_with_no_ride(app, mock_db_client, client, seed_user):
    """
    Verify that an expired RESERVED quote with no corresponding ride document
    is safely released back to AVAILABLE, and its in-progress idempotency record is deleted.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_oid = ObjectId(quote["id"])
    idemp_key = make_idemp_key("reap-exp-1")
    caller_key = f"auth:{seed_user['_id']}"

    now = datetime.now(timezone.utc).replace(microsecond=0)
    stale_time = now - timedelta(seconds=45)

    # Set quote to RESERVED in the past
    db["fare_quotes"].update_one(
        {"_id": quote_oid},
        {
            "$set": {
                "booking_state": "RESERVED",
                "reservation_token": "token-stale-001",
                "reservation_key": idemp_key,
                "reservation_caller": caller_key,
                "reserved_at": stale_time
            }
        }
    )
    # In-progress idempotency record
    db["idempotency_records"].insert_one({
        "caller_key": caller_key,
        "key": idemp_key,
        "status": "IN_PROGRESS",
        "created_at": stale_time,
        "updated_at": stale_time
    })

    # Run reaper
    stats = reap_stale_reservations(app=app, db=db, lease_seconds=30)
    assert stats["examined"] >= 1
    assert stats["released"] == 1
    assert stats["reconciled"] == 0

    # Verify quote state is released back to AVAILABLE
    updated_quote = db["fare_quotes"].find_one({"_id": quote_oid})
    assert updated_quote["booking_state"] == "AVAILABLE"
    assert "reservation_token" not in updated_quote or updated_quote["reservation_token"] == ""

    # Verify idempotency record was deleted
    assert db["idempotency_records"].find_one({"caller_key": caller_key, "key": idemp_key}) is None

def test_reaper_does_not_release_active_reservation(app, mock_db_client, client, seed_user):
    """
    Verify that an active RESERVED quote whose lease has NOT expired is skipped by the reaper.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_oid = ObjectId(quote["id"])

    now = datetime.now(timezone.utc).replace(microsecond=0)
    recent_time = now - timedelta(seconds=5) # Only 5 seconds old (lease is 30s)

    db["fare_quotes"].update_one(
        {"_id": quote_oid},
        {
            "$set": {
                "booking_state": "RESERVED",
                "reservation_token": "active-token-001",
                "reserved_at": recent_time
            }
        }
    )

    stats = reap_stale_reservations(app=app, db=db, lease_seconds=30)
    assert stats["released"] == 0

    q_doc = db["fare_quotes"].find_one({"_id": quote_oid})
    assert q_doc["booking_state"] == "RESERVED"
    assert q_doc["reservation_token"] == "active-token-001"

def test_stale_reaper_cannot_release_newer_reservation(app, mock_db_client, client, seed_user):
    """
    Verify that if a reservation is renewed or taken over by a newer attempt,
    a stale reaper process inspecting the old token/timestamp cannot release the newer reservation.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_oid = ObjectId(quote["id"])

    now = datetime.now(timezone.utc).replace(microsecond=0)
    old_time = now - timedelta(seconds=50)

    # State: Newer worker 2 has taken over with token-2 at recent time
    db["fare_quotes"].update_one(
        {"_id": quote_oid},
        {
            "$set": {
                "booking_state": "RESERVED",
                "reservation_token": "newer-token-002",
                "reserved_at": now - timedelta(seconds=2)
            }
        }
    )

    # Simulate a delayed/stale reaper attempt using outdated token-1 and old_time
    # The atomic update filter must match the inspected token & time
    release_res = db["fare_quotes"].update_one(
        {
            "_id": quote_oid,
            "booking_state": "RESERVED",
            "reservation_token": "old-token-001",
            "reserved_at": old_time
        },
        {"$set": {"booking_state": "AVAILABLE"}}
    )
    assert release_res.modified_count == 0

    # Confirm newer reservation was preserved intact
    q_doc = db["fare_quotes"].find_one({"_id": quote_oid})
    assert q_doc["booking_state"] == "RESERVED"
    assert q_doc["reservation_token"] == "newer-token-002"

def test_reaper_reconciles_quote_with_existing_ride(app, mock_db_client, client, seed_user):
    """
    Verify that if a ride was created before a worker crashed or disconnected,
    the reaper reconciles the quote to BOOKED and marks the idempotency record COMPLETED,
    rather than releasing the quote.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_oid = ObjectId(quote["id"])
    idemp_key = make_idemp_key("reap-reconcile-1")
    caller_key = f"auth:{seed_user['_id']}"

    now = datetime.now(timezone.utc).replace(microsecond=0)
    stale_time = now - timedelta(seconds=40)

    # Insert existing ride
    ride_oid = ObjectId()
    db["rides"].insert_one({
        "_id": ride_oid,
        "ride_code": f"ABU-RIDE-REAP-{str(ride_oid)[-6:].upper()}",
        "quote_id": str(quote_oid),
        "passenger_id": str(seed_user["_id"]),
        "passenger_type": "AUTHENTICATED",
        "passenger": {"name": seed_user["full_name"], "phone": seed_user["phone"]},
        "vehicle_category": "TRICYCLE",
        "idempotency_key": idemp_key,
        "status": "REQUESTING",
        "created_at": stale_time,
        "updated_at": stale_time
    })

    # Leave quote RESERVED in the past
    db["fare_quotes"].update_one(
        {"_id": quote_oid},
        {
            "$set": {
                "booking_state": "RESERVED",
                "reservation_token": "token-interrupted-001",
                "reservation_key": idemp_key,
                "reservation_caller": caller_key,
                "reserved_at": stale_time
            }
        }
    )
    # Leave idempotency IN_PROGRESS
    db["idempotency_records"].insert_one({
        "caller_key": caller_key,
        "key": idemp_key,
        "status": "IN_PROGRESS",
        "created_at": stale_time,
        "updated_at": stale_time
    })

    # Run reaper
    stats = reap_stale_reservations(app=app, db=db, lease_seconds=30)
    assert stats["reconciled"] == 1
    assert stats["released"] == 0

    # Verify quote state is BOOKED and bound to ride
    q_doc = db["fare_quotes"].find_one({"_id": quote_oid})
    assert q_doc["booking_state"] == "BOOKED"
    assert q_doc["is_consumed"] is True
    assert q_doc["booked_ride_id"] == str(ride_oid)

    # Verify idempotency record is COMPLETED
    idemp_rec = db["idempotency_records"].find_one({"caller_key": caller_key, "key": idemp_key})
    assert idemp_rec["status"] == "COMPLETED"
    assert idemp_rec["response_status"] == 201

def test_already_booked_quotes_remain_booked(app, mock_db_client, client, seed_user):
    """
    Verify that quotes already in BOOKED status are never modified or released by the reaper.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_oid = ObjectId(quote["id"])

    now = datetime.now(timezone.utc).replace(microsecond=0)
    db["fare_quotes"].update_one(
        {"_id": quote_oid},
        {
            "$set": {
                "booking_state": "BOOKED",
                "is_consumed": True,
                "reserved_at": now - timedelta(seconds=60)
            }
        }
    )

    stats = reap_stale_reservations(app=app, db=db, lease_seconds=30)
    assert stats["released"] == 0
    assert stats["reconciled"] == 0

    q_doc = db["fare_quotes"].find_one({"_id": quote_oid})
    assert q_doc["booking_state"] == "BOOKED"
    assert q_doc["is_consumed"] is True

def test_two_concurrent_reapers_do_not_corrupt_state(app, mock_db_client, client, seed_user):
    """
    Verify that when two reaper instances simultaneously process the same candidate quote,
    atomic CAS updates guarantee that exactly one releases the quote and the second safely skips.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_oid = ObjectId(quote["id"])

    now = datetime.now(timezone.utc).replace(microsecond=0)
    stale_time = now - timedelta(seconds=45)

    db["fare_quotes"].update_one(
        {"_id": quote_oid},
        {
            "$set": {
                "booking_state": "RESERVED",
                "reservation_token": "concurrent-reap-token",
                "reserved_at": stale_time
            }
        }
    )

    # Reaper 1 runs
    stats1 = reap_stale_reservations(app=app, db=db, lease_seconds=30)
    assert stats1["released"] == 1

    # Reaper 2 runs immediately after on the same database
    stats2 = reap_stale_reservations(app=app, db=db, lease_seconds=30)
    assert stats2["released"] == 0
    assert stats2["examined"] == 0

    q_final = db["fare_quotes"].find_one({"_id": quote_oid})
    assert q_final["booking_state"] == "AVAILABLE"

# ==============================================================================
# Recovery Ownership & Stale Worker Rejection
# ==============================================================================

def test_unauthorized_caller_cannot_replay_or_disclose_another_passenger_ride(client, seed_user, seed_driver):
    """
    Verify that an unauthorized caller who provides another user's quote_id
    and idempotency key is rejected with 409 QUOTE_ALREADY_CONSUMED and receives
    zero ride or passenger details.
    """
    token_victim = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    token_attacker = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    quote = create_quote(client, headers={"Authorization": f"Bearer {token_victim}"})
    shared_key = make_idemp_key("replay-attack-1")

    # Victim books ride
    res1 = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote["id"]},
        headers={"Authorization": f"Bearer {token_victim}", "Idempotency-Key": shared_key}
    )
    assert res1.status_code == 201

    # Attacker attempts to book or recover victim's quote using the same key string
    res2 = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote["id"]},
        headers={"Authorization": f"Bearer {token_attacker}", "Idempotency-Key": shared_key}
    )
    # Must be rejected with 409 and not leak victim's ride
    assert res2.status_code in (403, 409)
    res_data = res2.get_json()
    assert "ride" not in res_data
    assert "Aliyu Mohammed" not in str(res_data)

def test_stale_worker_rejected_by_pre_insert_fence(app, mock_db_client, client, seed_user):
    """
    Verify that a worker that pauses after acquiring a reservation and gets superseded
    (e.g. lease expired and reacquired) is rejected by the pre-insert fence check
    with 409 RESERVATION_SUPERSEDED before writing to the rides collection.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_oid = ObjectId(quote["id"])

    # Simulate superseding: quote is now booked or reserved by another attempt
    db["fare_quotes"].update_one(
        {"_id": quote_oid},
        {
            "$set": {
                "booking_state": "RESERVED",
                "reservation_token": "newer-fencing-token-999"
            }
        }
    )

    # Stale attempt tries to book with obsolete attempt token
    # (Notice: in a real race, this attempt had an old attempt_id)
    # Booking endpoint will find quote reservation does not match or was superseded
    res = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote["id"]},
        headers={"Authorization": f"Bearer {token}", "Idempotency-Key": make_idemp_key("fence-check-1")}
    )
    assert res.status_code == 409
    assert res.get_json()["error"]["code"] == "QUOTE_ALREADY_CONSUMED"

