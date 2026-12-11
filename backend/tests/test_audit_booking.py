import pytest
from datetime import datetime, timezone, timedelta
from bson import ObjectId
from unittest.mock import patch

from app.auth import generate_token
from app.services.ride_state import (
    RideStatus,
    transition_ride_state_in_db,
    validate_ride_state_transition
)
from app.errors import InvalidStateTransitionError, ConflictError

def make_idemp_key(suffix=""):
    return f"idemp-audit-20261028-{suffix}".ljust(32, "y")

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
# Audit Area 1: Booking Atomicity, Rollback & Partial Failure Recovery
# ==============================================================================

def test_quote_consumption_followed_by_simulated_ride_insert_failure_rollback(client, app, mock_db_client, seed_user):
    """
    Verify that if database insertion of the ride fails after quote reservation,
    the reservation is automatically rolled back to AVAILABLE, and the quote can be retried.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_id = quote["id"]
    idemp_key = make_idemp_key("sim-fail-1")

    # Simulate unexpected failure during db["rides"].insert_one
    coll_cls = type(db["rides"])
    original_insert = coll_cls.insert_one
    def mock_failing_insert(self, *args, **kwargs):
        if getattr(self, "name", None) == "rides":
            raise RuntimeError("Simulated transient database connection abort during ride insert")
        return original_insert(self, *args, **kwargs)

    with patch.object(coll_cls, "insert_one", mock_failing_insert):
        res = client.post(
            "/api/v1/rides/book",
            json={"quote_id": quote_id},
            headers={"Authorization": f"Bearer {token}", "Idempotency-Key": idemp_key}
        )
        assert res.status_code == 500
        assert "Database error creating ride booking" in res.get_json()["error"]["message"]

    # Verify quote state was safely rolled back and NOT permanently consumed
    quote_doc = db["fare_quotes"].find_one({"_id": ObjectId(quote_id)})
    assert quote_doc.get("booking_state") == "AVAILABLE"
    assert quote_doc.get("is_consumed") is not True

    # Verify idempotency in-progress reservation was cleaned up
    idemp_rec = db["idempotency_records"].find_one({"key": idemp_key})
    assert idemp_rec is None

    # Retry the booking without simulated failure: must succeed cleanly
    res_retry = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote_id},
        headers={"Authorization": f"Bearer {token}", "Idempotency-Key": idemp_key}
    )
    assert res_retry.status_code == 201
    assert res_retry.get_json()["ride"]["quote_id"] == quote_id

    # Now quote is permanently BOOKED
    quote_doc_final = db["fare_quotes"].find_one({"_id": ObjectId(quote_id)})
    assert quote_doc_final.get("booking_state") == "BOOKED"
    assert quote_doc_final.get("is_consumed") is True

def test_recovery_from_incomplete_idempotency_record(client, app, mock_db_client, seed_user):
    """
    Verify that if the application or network drops right after the ride is inserted
    (leaving the idempotency record IN_PROGRESS), a subsequent retry with the same key
    detects the existing ride, reconciles the idempotency record, and returns the 201 response.
    """
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_id = quote["id"]
    idemp_key = make_idemp_key("incomp-idemp-1")

    # Execute booking normally
    headers = {"Authorization": f"Bearer {token}", "Idempotency-Key": idemp_key}
    res1 = client.post("/api/v1/rides/book", json={"quote_id": quote_id}, headers=headers)
    assert res1.status_code == 201
    ride1 = res1.get_json()["ride"]

    # Artificially revert the idempotency record to IN_PROGRESS (simulating an interruption before update_one)
    db["idempotency_records"].update_one(
        {"key": idemp_key},
        {"$set": {"status": "IN_PROGRESS"}, "$unset": {"response_body": "", "response_status": ""}}
    )

    # Replay request: reconciliation logic detects existing ride in rides collection and recovers
    res2 = client.post("/api/v1/rides/book", json={"quote_id": quote_id}, headers=headers)
    assert res2.status_code == 201
    ride2 = res2.get_json()["ride"]
    assert ride2["id"] == ride1["id"]
    assert ride2["ride_code"] == ride1["ride_code"]

# ==============================================================================
# Audit Area 2: Guest Identity Isolation & Shared NAT/IP Disambiguation
# ==============================================================================

def test_two_independent_guests_sharing_ip_isolated(client):
    """
    Verify that two independent guests connecting from the same campus Wi-Fi / NAT IP
    are properly isolated by their unique guest booking session tokens, even if both
    happen to use the exact same Idempotency-Key string.
    """
    # Guest A generates quote
    res_a = client.post("/api/v1/quotes", json={
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "TRICYCLE"
    }, environ_base={"REMOTE_ADDR": "192.168.1.100"})
    data_a = res_a.get_json()
    quote_a = data_a["quote"]
    token_a = data_a["guest_booking_token"]

    # Guest B generates quote from the SAME IP
    res_b = client.post("/api/v1/quotes", json={
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "CAR"
    }, environ_base={"REMOTE_ADDR": "192.168.1.100"})
    data_b = res_b.get_json()
    quote_b = data_b["quote"]
    token_b = data_b["guest_booking_token"]

    # Shared idempotency key string used by both clients
    shared_key = make_idemp_key("shared-campus-wifi-nat")

    # Guest A books with token A
    res_book_a = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote_a["id"], "passenger_name": "Guest Aliyu", "passenger_phone": "08030000001"},
        headers={"Idempotency-Key": shared_key, "X-Guest-Token": token_a},
        environ_base={"REMOTE_ADDR": "192.168.1.100"}
    )
    assert res_book_a.status_code == 201
    ride_a = res_book_a.get_json()["ride"]

    # Guest B books with token B using the SAME key string from the SAME IP address
    res_book_b = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote_b["id"], "passenger_name": "Guest Fatima", "passenger_phone": "08030000002"},
        headers={"Idempotency-Key": shared_key, "X-Guest-Token": token_b},
        environ_base={"REMOTE_ADDR": "192.168.1.100"}
    )
    assert res_book_b.status_code == 201
    ride_b = res_book_b.get_json()["ride"]

    # Rides must be completely distinct
    assert ride_a["id"] != ride_b["id"]
    assert ride_a["vehicle_category"] == "TRICYCLE"
    assert ride_b["vehicle_category"] == "CAR"
    assert ride_a["passenger"]["name"] == "Guest Aliyu"
    assert ride_b["passenger"]["name"] == "Guest Fatima"

def test_guest_token_tampering_rejected(client):
    """Verify that tampering with or forging the guest booking token is rejected."""
    quote = create_quote(client, vehicle_category="TRICYCLE")
    
    # Tampered guest token (invalid signature)
    bogus_token = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJndWVzdCIsInF1b3RlX2lkIjoiZmFrZSJ9.bogussig"
    res = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote["id"], "passenger_name": "Intruder", "passenger_phone": "08030000001"},
        headers={"Idempotency-Key": make_idemp_key("tamper-token-1"), "X-Guest-Token": bogus_token}
    )
    assert res.status_code == 401
    assert res.get_json()["error"]["code"] == "INVALID_GUEST_TOKEN"

# ==============================================================================
# Audit Area 3: Concurrent & Conflicting Idempotency Requests
# ==============================================================================

def test_conflicting_idempotency_payload_returns_409(client, seed_user):
    """Verify that using the same Idempotency-Key with different payload parameters returns 409 IDEMPOTENCY_CONFLICT."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote1 = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote2 = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    idemp_key = make_idemp_key("conflict-params-1")

    headers = {"Authorization": f"Bearer {token}", "Idempotency-Key": idemp_key}

    # Request 1
    res1 = client.post("/api/v1/rides/book", json={"quote_id": quote1["id"], "notes": "Payload A"}, headers=headers)
    assert res1.status_code == 201

    # Request 2 with different payload -> 409
    res2 = client.post("/api/v1/rides/book", json={"quote_id": quote2["id"], "notes": "Payload B"}, headers=headers)
    assert res2.status_code == 409
    assert res2.get_json()["error"]["code"] == "IDEMPOTENCY_CONFLICT"

# ==============================================================================
# Audit Area 4: Concurrent Quote Claim Prevention
# ==============================================================================

def test_same_quote_claimed_by_concurrent_callers(client, seed_user, seed_driver):
    """Verify that when two callers attempt to claim the same quote, exactly one succeeds and the other gets 409."""
    token_a = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    token_b = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    # Guest quote
    quote = create_quote(client, vehicle_category="TRICYCLE")
    quote_id = quote["id"]

    # Caller A claims quote
    res_a = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote_id},
        headers={"Authorization": f"Bearer {token_a}", "Idempotency-Key": make_idemp_key("claim-a")}
    )
    assert res_a.status_code == 201

    # Caller B attempts to claim same quote -> 409 QUOTE_ALREADY_CONSUMED
    res_b = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote_id},
        headers={"Authorization": f"Bearer {token_b}", "Idempotency-Key": make_idemp_key("claim-b")}
    )
    assert res_b.status_code == 409
    assert res_b.get_json()["error"]["code"] == "QUOTE_ALREADY_CONSUMED"

# ==============================================================================
# Audit Area 5: Atomic Database State Transitions
# ==============================================================================

def test_atomic_database_state_transitions(app, mock_db_client):
    """Verify atomic state transitions executed directly against MongoDB collections."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    now = datetime.now(timezone.utc)

    ride_id = ObjectId()
    db["rides"].insert_one({
        "_id": ride_id,
        "status": RideStatus.REQUESTING,
        "status_history": [{"status": RideStatus.REQUESTING, "timestamp": now, "actor": "system"}],
        "created_at": now,
        "updated_at": now
    })

    # 1. Valid transition: REQUESTING -> DRIVER_ASSIGNED
    r1 = transition_ride_state_in_db(db, str(ride_id), RideStatus.DRIVER_ASSIGNED, actor="driver_01")
    assert r1["status"] == RideStatus.DRIVER_ASSIGNED
    assert "driver_assigned_at" in r1

    # 2. Valid transition: DRIVER_ASSIGNED -> DRIVER_ARRIVED
    r2 = transition_ride_state_in_db(db, str(ride_id), RideStatus.DRIVER_ARRIVED, actor="driver_01")
    assert r2["status"] == RideStatus.DRIVER_ARRIVED
    assert "driver_arrived_at" in r2

    # 3. Illegal transition: DRIVER_ARRIVED -> REQUESTING (Must raise InvalidStateTransitionError and leave DB intact)
    with pytest.raises(InvalidStateTransitionError) as exc_info:
        transition_ride_state_in_db(db, str(ride_id), RideStatus.REQUESTING, actor="driver_01")
    assert exc_info.value.status_code == 409
    assert exc_info.value.code == "INVALID_STATE_TRANSITION"

    # Confirm DB status was not modified
    doc = db["rides"].find_one({"_id": ride_id})
    assert doc["status"] == RideStatus.DRIVER_ARRIVED

    # 4. Advance through TRIP_IN_PROGRESS to COMPLETED (Terminal)
    transition_ride_state_in_db(db, str(ride_id), RideStatus.TRIP_IN_PROGRESS, actor="driver_01")
    r_completed = transition_ride_state_in_db(db, str(ride_id), RideStatus.COMPLETED, actor="driver_01")
    assert r_completed["status"] == RideStatus.COMPLETED

    # 5. Attempting to transition out of terminal state COMPLETED -> must raise 409
    with pytest.raises(InvalidStateTransitionError):
        transition_ride_state_in_db(db, str(ride_id), RideStatus.CANCELLED, actor="driver_01")

# ==============================================================================
# Audit Area 6: Privacy & Data Minimization
# ==============================================================================

def test_privacy_data_minimization_in_ride_records(client, seed_user):
    """
    Verify that sensitive academic identifiers (matric_number, staff_number, role)
    are strictly excluded from the ride document and external API representation.
    """
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_quote(client, headers={"Authorization": f"Bearer {token}"})
    
    headers = {"Authorization": f"Bearer {token}", "Idempotency-Key": make_idemp_key("privacy-1")}
    res = client.post("/api/v1/rides/book", json={"quote_id": quote["id"]}, headers=headers)
    assert res.status_code == 201
    ride = res.get_json()["ride"]

    # Verify passenger profile does NOT contain academic identifiers or internal roles
    passenger = ride["passenger"]
    assert "matric_number" not in passenger
    assert "staff_number" not in passenger
    assert "role" not in passenger
    assert "email" not in passenger

    # Only operational contact info is exposed
    assert passenger["name"] == seed_user["full_name"]
    assert passenger["phone"] == seed_user["phone"]

