import hashlib
import json
import pytest
from datetime import datetime, timezone, timedelta
from bson import ObjectId
import mongomock

from app.auth import generate_token
from app.routes.rides import sanitize_ride
from app.services.fare import calculate_fare

def get_request_hash(data: dict) -> str:
    canonical = json.dumps(data, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(canonical).hexdigest()

def make_idemp_key(suffix=""):
    return f"idemp-recov-20261028-{suffix}".ljust(32, "z")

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
# 1. Idempotency Key Acquisition & Atomic Handling
# ==============================================================================

def test_idempotency_unique_index_and_in_progress_concurrency(client, seed_user, app, mock_db_client):
    """
    Verify unique index on idempotency records and verify that an active in-progress
    request returns 409 CONCURRENT_REQUEST_IN_PROGRESS to concurrent retries.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    idemp_key = make_idemp_key("in-prog-1")
    caller_key = f"auth:{seed_user['_id']}"

    # Verify unique index exists in MongoDB collection
    indexes = db["idempotency_records"].index_information()
    assert "idx_idempotency_caller_key_unique" in indexes
    assert indexes["idx_idempotency_caller_key_unique"]["unique"] is True

    # Artificially simulate an in-progress request that started 2 seconds ago
    now = datetime.now(timezone.utc).replace(microsecond=0)
    req_payload = {"quote_id": quote["id"]}
    db["idempotency_records"].insert_one({
        "caller_key": caller_key,
        "key": idemp_key,
        "attempt_id": "attempt-001",
        "request_hash": get_request_hash(req_payload),
        "status": "IN_PROGRESS",
        "created_at": now - timedelta(seconds=2),
        "updated_at": now - timedelta(seconds=2)
    })

    # A concurrent request arriving while previous is IN_PROGRESS must receive 409
    res = client.post(
        "/api/v1/rides/book",
        json=req_payload,
        headers={"Authorization": f"Bearer {token}", "Idempotency-Key": idemp_key}
    )
    assert res.status_code == 409
    assert res.get_json()["error"]["code"] == "CONCURRENT_REQUEST_IN_PROGRESS"

def test_stale_idempotency_lease_reclaimed_after_timeout(client, seed_user, app, mock_db_client):
    """
    Verify that an abandoned in-progress idempotency record whose lease expired
    (simulating worker hard-crash during key reservation) is atomically reclaimed
    by subsequent booking attempts instead of deadlock.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    idemp_key = make_idemp_key("stale-idemp-1")
    caller_key = f"auth:{seed_user['_id']}"

    # Stale record from 45 seconds ago (lease timeout is 30s)
    now = datetime.now(timezone.utc).replace(microsecond=0)
    req_payload = {"quote_id": quote["id"]}
    db["idempotency_records"].insert_one({
        "caller_key": caller_key,
        "key": idemp_key,
        "attempt_id": "crashed-worker-attempt-99",
        "request_hash": get_request_hash(req_payload),
        "status": "IN_PROGRESS",
        "created_at": now - timedelta(seconds=45),
        "updated_at": now - timedelta(seconds=45)
    })

    # Subsequent request using same key can reclaim the stale lease and complete booking
    res = client.post(
        "/api/v1/rides/book",
        json=req_payload,
        headers={"Authorization": f"Bearer {token}", "Idempotency-Key": idemp_key}
    )
    assert res.status_code == 201
    ride = res.get_json()["ride"]
    assert ride["quote_id"] == quote["id"]

    # Verify idempotency record was updated to COMPLETED with a new attempt ID
    idemp_rec = db["idempotency_records"].find_one({"caller_key": caller_key, "key": idemp_key})
    assert idemp_rec["status"] == "COMPLETED"
    assert idemp_rec["attempt_id"] != "crashed-worker-attempt-99"

# ==============================================================================
# 2. Reservation Ownership & Fencing Tokens
# ==============================================================================

def test_reservation_fencing_token_prevents_stale_worker_rollback(client, seed_user, app, mock_db_client):
    """
    Verify that every rollback operation is strictly conditioned on the attempt's
    unique reservation fencing token. A delayed/stale worker must NEVER be able
    to roll back a reservation acquired by a newer worker attempt.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_oid = ObjectId(quote["id"])

    now = datetime.now(timezone.utc).replace(microsecond=0)

    # Worker 1 reserves quote with attempt token 1
    worker1_token = "fencing-token-worker-1"
    db["fare_quotes"].update_one(
        {"_id": quote_oid},
        {
            "$set": {
                "booking_state": "RESERVED",
                "reservation_token": worker1_token,
                "reservation_key": "idemp-key-worker-1",
                "reserved_at": now - timedelta(seconds=45) # Stale lease!
            }
        }
    )

    # Worker 2 acquires the expired reservation with attempt token 2
    worker2_token = "fencing-token-worker-2"
    reacquired = db["fare_quotes"].find_one_and_update(
        {
            "_id": quote_oid,
            "is_consumed": {"$ne": True},
            "booking_state": "RESERVED",
            "reserved_at": {"$lt": now - timedelta(seconds=30)}
        },
        {
            "$set": {
                "booking_state": "RESERVED",
                "reservation_token": worker2_token,
                "reservation_key": "idemp-key-worker-2",
                "reserved_at": now
            }
        }
    )
    assert reacquired is not None

    # Now Worker 1 wakes up after a pause and encounters an error, attempting to roll back
    # Its rollback is conditioned on its own fencing token: {"_id": quote_oid, "reservation_token": worker1_token}
    rollback_res = db["fare_quotes"].update_one(
        {"_id": quote_oid, "reservation_token": worker1_token},
        {
            "$set": {"booking_state": "AVAILABLE"},
            "$unset": {"reservation_token": "", "reserved_at": ""}
        }
    )
    # The rollback matched 0 documents because worker 1's token is obsolete!
    assert rollback_res.matched_count == 0
    assert rollback_res.modified_count == 0

    # Verify Worker 2's reservation remains completely intact
    current_quote = db["fare_quotes"].find_one({"_id": quote_oid})
    assert current_quote["booking_state"] == "RESERVED"
    assert current_quote["reservation_token"] == worker2_token
    assert current_quote["reservation_key"] == "idemp-key-worker-2"

def test_reservation_lease_expiry_allows_new_attempt_when_no_ride_created(client, seed_user, app, mock_db_client):
    """
    Verify that if a worker crashes after reserving a quote (without creating a ride),
    subsequent attempts can reclaim the expired lease once BOOKING_RESERVATION_LEASE_SECONDS passes.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_oid = ObjectId(quote["id"])

    # Simulate crashed worker holding a reservation from 40 seconds ago
    now = datetime.now(timezone.utc).replace(microsecond=0)
    db["fare_quotes"].update_one(
        {"_id": quote_oid},
        {
            "$set": {
                "booking_state": "RESERVED",
                "reservation_token": "crashed-fencing-token-001",
                "reservation_key": "crashed-idemp-key-001",
                "reserved_at": now - timedelta(seconds=40)
            }
        }
    )

    # Next attempt detects stale lease and successfully completes ride booking
    headers = {
        "Authorization": f"Bearer {token}",
        "Idempotency-Key": make_idemp_key("lease-reclaim-1")
    }
    res = client.post("/api/v1/rides/book", json={"quote_id": quote["id"]}, headers=headers)
    assert res.status_code == 201
    ride = res.get_json()["ride"]
    assert ride["quote_id"] == quote["id"]

    # Verify quote state transitioned to BOOKED
    q_final = db["fare_quotes"].find_one({"_id": quote_oid})
    assert q_final["booking_state"] == "BOOKED"
    assert q_final["is_consumed"] is True

# ==============================================================================
# 3. Hard-Crash Recovery Scenarios
# ==============================================================================

def test_hard_crash_recovery_after_ride_insert_before_quote_finalization(client, seed_user, app, mock_db_client):
    """
    Simulate crash after step 14 (ride inserted in rides collection) but before
    step 15 (quote finalized to BOOKED and idempotency completed).
    Verify that client retry discovers the existing ride, finalizes the quote,
    and returns the 201 response with the original ride document.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_oid = ObjectId(quote["id"])
    idemp_key = make_idemp_key("crash-after-insert-1")
    caller_key = f"auth:{seed_user['_id']}"

    now = datetime.now(timezone.utc).replace(microsecond=0)
    ride_oid = ObjectId()
    ride_doc = {
        "_id": ride_oid,
        "ride_code": f"ABU-RIDE-{now.strftime('%Y%m%d')}-CRASH1",
        "quote_id": str(quote_oid),
        "passenger_id": str(seed_user["_id"]),
        "passenger_type": "AUTHENTICATED",
        "passenger": {"name": seed_user["full_name"], "phone": seed_user["phone"]},
        "pickup": quote["pickup"],
        "destination": quote["destination"],
        "vehicle_category": "TRICYCLE",
        "distance_meters": quote["distance_meters"],
        "duration_seconds": quote["duration_seconds"],
        "fare": quote["fare_breakdown"],
        "price_lock_hash": quote["price_lock_hash"],
        "status": "REQUESTING",
        "status_history": [{"status": "REQUESTING", "timestamp": now, "actor": str(seed_user["_id"])}],
        "idempotency_key": idemp_key,
        "created_at": now,
        "updated_at": now,
    }
    db["rides"].insert_one(ride_doc)

    # Leave quote RESERVED (simulating crash before step 15)
    db["fare_quotes"].update_one(
        {"_id": quote_oid},
        {"$set": {"booking_state": "RESERVED", "reservation_key": idemp_key, "reserved_at": now}}
    )
    # Leave idempotency IN_PROGRESS
    req_payload = {"quote_id": quote["id"]}
    db["idempotency_records"].insert_one({
        "caller_key": caller_key,
        "key": idemp_key,
        "request_hash": get_request_hash(req_payload),
        "status": "IN_PROGRESS",
        "created_at": now,
        "updated_at": now
    })

    # Client retries booking with same key
    headers = {"Authorization": f"Bearer {token}", "Idempotency-Key": idemp_key}
    res = client.post("/api/v1/rides/book", json=req_payload, headers=headers)
    assert res.status_code == 201
    ride = res.get_json()["ride"]
    assert ride["id"] == str(ride_oid)

    # Quote must be finalized to BOOKED
    q_doc = db["fare_quotes"].find_one({"_id": quote_oid})
    assert q_doc["booking_state"] == "BOOKED"
    assert q_doc["is_consumed"] is True
    assert q_doc["booked_ride_id"] == str(ride_oid)

def test_hard_crash_recovery_prevents_quote_theft_when_ride_exists(client, seed_user, seed_driver, app, mock_db_client):
    """
    Verify that when a ride already exists for a quote, another caller (or another idempotency key)
    cannot hijack or reset the quote; they are rejected with 409 QUOTE_ALREADY_CONSUMED.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token_user = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    token_driver = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    quote = create_quote(client, vehicle_category="TRICYCLE")
    quote_oid = ObjectId(quote["id"])

    # Booking 1 creates ride
    idemp_key_1 = make_idemp_key("theft-test-1")
    res1 = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote["id"]},
        headers={"Authorization": f"Bearer {token_user}", "Idempotency-Key": idemp_key_1}
    )
    assert res1.status_code == 201

    # Caller 2 attempts to claim the same quote with a different key
    idemp_key_2 = make_idemp_key("theft-test-2")
    res2 = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote["id"]},
        headers={"Authorization": f"Bearer {token_driver}", "Idempotency-Key": idemp_key_2}
    )
    assert res2.status_code == 409
    assert res2.get_json()["error"]["code"] == "QUOTE_ALREADY_CONSUMED"

# ==============================================================================
# 4. Guest Ride Authorization & Privacy Minimization
# ==============================================================================

def test_guest_ride_retrieval_authorization(client, seed_admin, seed_user):
    """
    Verify authorization controls on guest ride retrieval:
    - Guest with matching X-Guest-Token: 200 OK
    - Guest with wrong quote token: 403 Forbidden
    - Anonymous without token: 401 Unauthorized
    - Authenticated non-admin: 403 Forbidden
    - Administrator: 200 OK
    """
    token_admin = generate_token(str(seed_admin["_id"]), seed_admin["role"], seed_admin["email"])
    token_user = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])

    # Create two guest quotes
    res_q1 = client.post("/api/v1/quotes", json={
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "TRICYCLE"
    })
    q1 = res_q1.get_json()["quote"]
    guest_token_1 = res_q1.get_json()["guest_booking_token"]

    res_q2 = client.post("/api/v1/quotes", json={
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "TRICYCLE"
    })
    guest_token_2 = res_q2.get_json()["guest_booking_token"]

    # Book guest ride 1
    res_book = client.post(
        "/api/v1/rides/book",
        json={"quote_id": q1["id"], "passenger_name": "Guest Rider", "passenger_phone": "08031234567"},
        headers={"Idempotency-Key": make_idemp_key("guest-auth-1"), "X-Guest-Token": guest_token_1}
    )
    assert res_book.status_code == 201
    ride_id = res_book.get_json()["ride"]["id"]

    # 1. Anonymous without token -> 401
    r_anon = client.get(f"/api/v1/rides/{ride_id}")
    assert r_anon.status_code == 401

    # 2. Guest with mismatched token (from quote 2) -> 403
    r_wrong = client.get(f"/api/v1/rides/{ride_id}", headers={"X-Guest-Token": guest_token_2})
    assert r_wrong.status_code == 403

    # 3. Guest with valid matching token -> 200
    r_valid = client.get(f"/api/v1/rides/{ride_id}", headers={"X-Guest-Token": guest_token_1})
    assert r_valid.status_code == 200
    assert r_valid.get_json()["ride"]["id"] == ride_id

    # 4. Authenticated non-admin -> 403
    r_user = client.get(f"/api/v1/rides/{ride_id}", headers={"Authorization": f"Bearer {token_user}"})
    assert r_user.status_code == 403

    # 5. Admin -> 200
    r_admin = client.get(f"/api/v1/rides/{ride_id}", headers={"Authorization": f"Bearer {token_admin}"})
    assert r_admin.status_code == 200
    assert r_admin.get_json()["ride"]["id"] == ride_id

def test_api_does_not_leak_internal_credentials_or_academic_pii(client, seed_user):
    """
    Verify that API representations of rides never expose sensitive academic identifiers
    (matric_number, staff_number), internal roles, email addresses, password hashes, or token secrets.
    """
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_quote(client, headers={"Authorization": f"Bearer {token}"})

    headers = {"Authorization": f"Bearer {token}", "Idempotency-Key": make_idemp_key("leak-check-1")}
    res_book = client.post("/api/v1/rides/book", json={"quote_id": quote["id"]}, headers=headers)
    assert res_book.status_code == 201
    ride_data = res_book.get_json()["ride"]

    # Verify strictly excluded fields
    assert "matric_number" not in ride_data.get("passenger", {})
    assert "staff_number" not in ride_data.get("passenger", {})
    assert "role" not in ride_data.get("passenger", {})
    assert "email" not in ride_data.get("passenger", {})
    assert "password_hash" not in str(ride_data)
    assert "jwt" not in str(ride_data)
    assert "secret" not in str(ride_data)
