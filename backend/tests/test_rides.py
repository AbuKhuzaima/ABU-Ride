import pytest
from datetime import datetime, timezone, timedelta
from bson import ObjectId
from unittest.mock import patch

from app.auth import generate_token
from app.services.ride_state import (
    RideStatus,
    validate_ride_state_transition,
    apply_ride_state_transition,
)
from app.errors import InvalidStateTransitionError

# Helper for generating standard valid idempotency key
def make_idempotency_key(suffix=""):
    return f"idemp-key-test-20261028-{suffix}".ljust(32, "x")

def create_test_quote(client, headers=None, vehicle_category="TRICYCLE", pickup="LND_SAMARU_NORTH_GATE", dest="LND_SAMARU_SENATE"):
    """Helper to generate a valid quote for booking tests."""
    payload = {
        "pickup_code": pickup,
        "destination_code": dest,
        "vehicle_category": vehicle_category
    }
    res = client.post("/api/v1/quotes", json=payload, headers=headers or {})
    assert res.status_code == 201
    data = res.get_json()
    quote = data["quote"]
    if "guest_booking_token" in data:
        quote["guest_booking_token"] = data["guest_booking_token"]
    return quote

# ==============================================================================
# 1. State Machine Service Tests
# ==============================================================================

def test_valid_state_transitions():
    """Verify all defined valid state transitions in the ride lifecycle succeed."""
    valid_pairs = [
        (RideStatus.REQUESTING, RideStatus.DRIVER_ASSIGNED),
        (RideStatus.REQUESTING, RideStatus.CANCELLED),
        (RideStatus.DRIVER_ASSIGNED, RideStatus.DRIVER_ARRIVED),
        (RideStatus.DRIVER_ASSIGNED, RideStatus.CANCELLED),
        (RideStatus.DRIVER_ARRIVED, RideStatus.TRIP_IN_PROGRESS),
        (RideStatus.DRIVER_ARRIVED, RideStatus.CANCELLED),
        (RideStatus.TRIP_IN_PROGRESS, RideStatus.COMPLETED),
        (RideStatus.TRIP_IN_PROGRESS, RideStatus.CANCELLED),
    ]

    for curr, nxt in valid_pairs:
        # Must not raise
        validate_ride_state_transition(curr, nxt)

def test_illegal_state_transitions_rejected():
    """Verify illegal or skipping state transitions raise InvalidStateTransitionError."""
    illegal_pairs = [
        (RideStatus.REQUESTING, RideStatus.COMPLETED),
        (RideStatus.REQUESTING, RideStatus.TRIP_IN_PROGRESS),
        (RideStatus.REQUESTING, RideStatus.DRIVER_ARRIVED),
        (RideStatus.DRIVER_ASSIGNED, RideStatus.COMPLETED),
        (RideStatus.DRIVER_ASSIGNED, RideStatus.REQUESTING),
        (RideStatus.DRIVER_ARRIVED, RideStatus.REQUESTING),
        (RideStatus.DRIVER_ARRIVED, RideStatus.COMPLETED),
        (RideStatus.COMPLETED, RideStatus.REQUESTING),
        (RideStatus.COMPLETED, RideStatus.CANCELLED),
        (RideStatus.COMPLETED, RideStatus.COMPLETED),
        (RideStatus.CANCELLED, RideStatus.REQUESTING),
        (RideStatus.CANCELLED, RideStatus.COMPLETED),
        ("UNKNOWN_STATUS", RideStatus.REQUESTING),
        (RideStatus.REQUESTING, "INVALID_TARGET"),
    ]

    for curr, nxt in illegal_pairs:
        with pytest.raises(InvalidStateTransitionError) as exc:
            validate_ride_state_transition(curr, nxt)
        assert exc.value.status_code == 409
        assert exc.value.code == "INVALID_STATE_TRANSITION"

def test_apply_ride_state_transition_updates_history_and_timestamps():
    """Verify apply_ride_state_transition sets status history and lifecycle timestamps."""
    ride = {
        "_id": ObjectId(),
        "status": RideStatus.REQUESTING,
        "status_history": []
    }

    # Step 1: DRIVER_ASSIGNED
    ride = apply_ride_state_transition(ride, RideStatus.DRIVER_ASSIGNED, actor="driver_123")
    assert ride["status"] == RideStatus.DRIVER_ASSIGNED
    assert "driver_assigned_at" in ride
    assert len(ride["status_history"]) == 1
    assert ride["status_history"][0]["status"] == RideStatus.DRIVER_ASSIGNED
    assert ride["status_history"][0]["actor"] == "driver_123"

    # Step 2: DRIVER_ARRIVED
    ride = apply_ride_state_transition(ride, RideStatus.DRIVER_ARRIVED, actor="driver_123")
    assert ride["status"] == RideStatus.DRIVER_ARRIVED
    assert "driver_arrived_at" in ride
    assert len(ride["status_history"]) == 2

    # Step 3: TRIP_IN_PROGRESS
    ride = apply_ride_state_transition(ride, RideStatus.TRIP_IN_PROGRESS, actor="driver_123")
    assert ride["status"] == RideStatus.TRIP_IN_PROGRESS
    assert "trip_started_at" in ride
    assert len(ride["status_history"]) == 3

    # Step 4: COMPLETED
    ride = apply_ride_state_transition(ride, RideStatus.COMPLETED, actor="driver_123")
    assert ride["status"] == RideStatus.COMPLETED
    assert "completed_at" in ride
    assert len(ride["status_history"]) == 4

# ==============================================================================
# 2. Successful Booking Flow (CAR & TRICYCLE)
# ==============================================================================

def test_successful_tricycle_booking_authenticated_user(client, seed_user):
    """Verify authenticated passenger can book a valid TRICYCLE quote."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    headers = {
        "Authorization": f"Bearer {token}",
        "Idempotency-Key": make_idempotency_key("tri-auth-1")
    }

    # 1. Create quote
    quote = create_test_quote(client, headers={"Authorization": f"Bearer {token}"}, vehicle_category="TRICYCLE")
    quote_id = quote["id"]

    # 2. Book ride
    book_payload = {
        "quote_id": quote_id,
        "notes": "Waiting near the library gate"
    }
    response = client.post("/api/v1/rides/book", json=book_payload, headers=headers)
    assert response.status_code == 201
    data = response.get_json()
    assert "ride" in data
    ride = data["ride"]

    assert ride["status"] == "REQUESTING"
    assert ride["vehicle_category"] == "TRICYCLE"
    assert ride["quote_id"] == quote_id
    assert ride["passenger_id"] == str(seed_user["_id"])
    assert ride["passenger_type"] == "AUTHENTICATED"
    assert ride["passenger"]["name"] == seed_user["full_name"]
    assert ride["passenger"]["phone"] == seed_user["phone"]
    assert ride["notes"] == "Waiting near the library gate"
    assert ride["fare"]["total_fare"] == quote["fare_breakdown"]["total_fare"]
    assert ride["pickup"]["code"] == "LND_SAMARU_NORTH_GATE"
    assert ride["destination"]["code"] == "LND_SAMARU_SENATE"
    assert len(ride["status_history"]) == 1
    assert ride["status_history"][0]["status"] == "REQUESTING"

def test_successful_car_booking_authenticated_user(client, seed_user):
    """Verify authenticated passenger can book a valid CAR quote."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    headers = {
        "Authorization": f"Bearer {token}",
        "Idempotency-Key": make_idempotency_key("car-auth-1")
    }

    quote = create_test_quote(client, headers={"Authorization": f"Bearer {token}"}, vehicle_category="CAR")
    quote_id = quote["id"]

    response = client.post("/api/v1/rides/book", json={"quote_id": quote_id}, headers=headers)
    assert response.status_code == 201
    ride = response.get_json()["ride"]
    assert ride["vehicle_category"] == "CAR"
    assert ride["status"] == "REQUESTING"
    assert ride["passenger_id"] == str(seed_user["_id"])

# ==============================================================================
# 3. Policy & Boundary Enforcement Tests
# ==============================================================================

def test_motorcycle_booking_rejected_when_policy_disabled(client, app, mock_db_client, seed_user):
    """Verify motorcycle booking is rejected with 422 if motorcycle policy is disabled at booking time."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    
    # Temporarily enable motorcycle quote generation
    app.config["MOTORCYCLE_SERVICE_ENABLED"] = True
    quote = create_test_quote(client, headers={"Authorization": f"Bearer {token}"}, vehicle_category="MOTORCYCLE")
    quote_id = quote["id"]
    
    # Disable motorcycle service policy (default production state)
    app.config["MOTORCYCLE_SERVICE_ENABLED"] = False

    headers = {
        "Authorization": f"Bearer {token}",
        "Idempotency-Key": make_idempotency_key("moto-disabled-1")
    }
    response = client.post("/api/v1/rides/book", json={"quote_id": quote_id}, headers=headers)
    assert response.status_code == 422
    data = response.get_json()
    assert data["error"]["code"] == "MOTORCYCLE_SERVICE_DISABLED"
    assert "restricted under campus safety policies" in data["error"]["message"]

# ==============================================================================
# 4. Guest Booking Policy Tests
# ==============================================================================

def test_successful_guest_booking_with_contact_details(client):
    """Verify unauthenticated rider can book a guest quote when providing safety contact details and token."""
    # 1. Create guest quote
    quote = create_test_quote(client, vehicle_category="TRICYCLE")
    quote_id = quote["id"]
    guest_token = quote["guest_booking_token"]

    headers = {
        "Idempotency-Key": make_idempotency_key("guest-valid-1"),
        "X-Guest-Token": guest_token
    }
    book_payload = {
        "quote_id": quote_id,
        "passenger_name": "Ibrahim Danladi",
        "passenger_phone": "08031234567"
    }
    response = client.post("/api/v1/rides/book", json=book_payload, headers=headers)
    assert response.status_code == 201
    ride = response.get_json()["ride"]
    assert ride["passenger_type"] == "GUEST"
    assert ride["passenger_id"] is None
    assert ride["passenger"]["name"] == "Ibrahim Danladi"
    assert ride["passenger"]["phone"] == "+2348031234567"
    assert ride["status"] == "REQUESTING"

def test_guest_booking_fails_without_guest_token(client):
    """Verify unauthenticated rider cannot book a quote without a guest booking token."""
    quote = create_test_quote(client, vehicle_category="TRICYCLE")
    quote_id = quote["id"]

    headers = {"Idempotency-Key": make_idempotency_key("guest-no-token-1")}
    book_payload = {
        "quote_id": quote_id,
        "passenger_name": "Ibrahim Danladi",
        "passenger_phone": "08031234567"
    }
    response = client.post("/api/v1/rides/book", json=book_payload, headers=headers)
    assert response.status_code == 401
    assert response.get_json()["error"]["code"] == "GUEST_TOKEN_REQUIRED"

def test_guest_booking_fails_without_contact_details(client):
    """Verify unauthenticated rider cannot book without valid passenger contact details."""
    quote = create_test_quote(client, vehicle_category="TRICYCLE")
    quote_id = quote["id"]
    guest_token = quote["guest_booking_token"]

    headers = {
        "Idempotency-Key": make_idempotency_key("guest-missing-1"),
        "X-Guest-Token": guest_token
    }
    
    # Missing phone
    response = client.post("/api/v1/rides/book", json={"quote_id": quote_id, "passenger_name": "Test User"}, headers=headers)
    assert response.status_code == 400
    assert "passenger_phone" in response.get_json()["error"]["message"]

    # Missing name
    headers2 = {
        "Idempotency-Key": make_idempotency_key("guest-missing-2"),
        "X-Guest-Token": guest_token
    }
    response2 = client.post("/api/v1/rides/book", json={"quote_id": quote_id, "passenger_phone": "08031234567"}, headers=headers2)
    assert response2.status_code == 400
    assert "passenger_name" in response2.get_json()["error"]["message"]

def test_authenticated_user_can_claim_guest_quote(client, seed_user):
    """Verify an authenticated passenger can convert a guest quote into their private ride."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_test_quote(client, vehicle_category="TRICYCLE")
    quote_id = quote["id"]

    headers = {
        "Authorization": f"Bearer {token}",
        "Idempotency-Key": make_idempotency_key("claim-guest-1")
    }
    response = client.post("/api/v1/rides/book", json={"quote_id": quote_id}, headers=headers)
    assert response.status_code == 201
    ride = response.get_json()["ride"]
    assert ride["passenger_type"] == "AUTHENTICATED"
    assert ride["passenger_id"] == str(seed_user["_id"])
    assert ride["passenger"]["name"] == seed_user["full_name"]

# ==============================================================================
# 5. Quote Ownership & Integrity Tests
# ==============================================================================

def test_quote_ownership_violation_rejected(client, seed_user, seed_driver):
    """Verify User B cannot book a private quote created by User A."""
    token_a = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    token_b = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])

    quote = create_test_quote(client, headers={"Authorization": f"Bearer {token_a}"})
    quote_id = quote["id"]

    headers_b = {
        "Authorization": f"Bearer {token_b}",
        "Idempotency-Key": make_idempotency_key("ownership-violation-1")
    }
    response = client.post("/api/v1/rides/book", json={"quote_id": quote_id}, headers=headers_b)
    assert response.status_code == 403
    assert response.get_json()["error"]["code"] == "QUOTE_OWNERSHIP_MISMATCH"

def test_anonymous_caller_cannot_book_private_quote(client, seed_user):
    """Verify unauthenticated caller cannot book a private quote belonging to a registered user."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_test_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_id = quote["id"]

    headers = {"Idempotency-Key": make_idempotency_key("anon-private-1")}
    response = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote_id, "passenger_name": "Intruder", "passenger_phone": "08031234567"},
        headers=headers
    )
    assert response.status_code == 401
    assert response.get_json()["error"]["code"] == "AUTH_REQUIRED"

def test_expired_quote_booking_rejected(client, seed_user):
    """Verify booking an expired quote returns 422 QUOTE_EXPIRED."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_test_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_id = quote["id"]

    headers = {
        "Authorization": f"Bearer {token}",
        "Idempotency-Key": make_idempotency_key("expired-quote-1")
    }

    # Simulate quote expiration
    with patch("app.routes.rides.is_quote_expired", return_value=True):
        response = client.post("/api/v1/rides/book", json={"quote_id": quote_id}, headers=headers)
        assert response.status_code == 422
        assert response.get_json()["error"]["code"] == "QUOTE_EXPIRED"
        assert "has expired" in response.get_json()["error"]["message"]

def test_tampered_quote_booking_rejected(client, app, mock_db_client, seed_user):
    """Verify booking a quote with tampered database values returns 422 PRICE_LOCK_TAMPERED."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_test_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_id = quote["id"]

    # Tamper with fare in database
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    db["fare_quotes"].update_one(
        {"_id": ObjectId(quote_id)},
        {"$set": {"fare_breakdown.total_fare": 1.0}}
    )

    headers = {
        "Authorization": f"Bearer {token}",
        "Idempotency-Key": make_idempotency_key("tampered-quote-1")
    }
    response = client.post("/api/v1/rides/book", json={"quote_id": quote_id}, headers=headers)
    assert response.status_code == 422
    assert response.get_json()["error"]["code"] == "PRICE_LOCK_TAMPERED"

# ==============================================================================
# 6. Quote Reuse Prevention Tests
# ==============================================================================

def test_quote_reuse_prevention(client, seed_user):
    """Verify a consumed quote cannot be used to book a second ride."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_test_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_id = quote["id"]

    # First booking: succeeds
    headers1 = {
        "Authorization": f"Bearer {token}",
        "Idempotency-Key": make_idempotency_key("reuse-first-1")
    }
    res1 = client.post("/api/v1/rides/book", json={"quote_id": quote_id}, headers=headers1)
    assert res1.status_code == 201

    # Second booking with different idempotency key: must fail with 409 QUOTE_ALREADY_CONSUMED
    headers2 = {
        "Authorization": f"Bearer {token}",
        "Idempotency-Key": make_idempotency_key("reuse-second-2")
    }
    res2 = client.post("/api/v1/rides/book", json={"quote_id": quote_id}, headers=headers2)
    assert res2.status_code == 409
    assert res2.get_json()["error"]["code"] == "QUOTE_ALREADY_CONSUMED"

# ==============================================================================
# 7. Idempotency Key Handling Tests
# ==============================================================================

def test_missing_idempotency_key_rejected(client, seed_user):
    """Verify request without Idempotency-Key header is rejected with 400."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_test_quote(client, headers={"Authorization": f"Bearer {token}"})

    response = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote["id"]},
        headers={"Authorization": f"Bearer {token}"}
    )
    assert response.status_code == 400
    assert response.get_json()["error"]["code"] == "MISSING_IDEMPOTENCY_KEY"

def test_invalid_idempotency_key_length_rejected(client, seed_user):
    """Verify Idempotency-Key header with invalid length is rejected with 400."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_test_quote(client, headers={"Authorization": f"Bearer {token}"})

    # Too short (< 16 chars)
    response = client.post(
        "/api/v1/rides/book",
        json={"quote_id": quote["id"]},
        headers={"Authorization": f"Bearer {token}", "Idempotency-Key": "short-key"}
    )
    assert response.status_code == 400
    assert response.get_json()["error"]["code"] == "INVALID_IDEMPOTENCY_KEY"

def test_idempotent_retry_returns_identical_response(client, seed_user):
    """Verify replaying the exact same booking request returns the original ride without duplicate."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote = create_test_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote_id = quote["id"]

    idemp_key = make_idempotency_key("retry-test-1")
    headers = {
        "Authorization": f"Bearer {token}",
        "Idempotency-Key": idemp_key
    }
    payload = {"quote_id": quote_id, "notes": "Testing idempotency"}

    # Request 1
    res1 = client.post("/api/v1/rides/book", json=payload, headers=headers)
    assert res1.status_code == 201
    ride1 = res1.get_json()["ride"]

    # Request 2 (Exact duplicate retry)
    res2 = client.post("/api/v1/rides/book", json=payload, headers=headers)
    assert res2.status_code == 201
    ride2 = res2.get_json()["ride"]

    # Responses must be completely identical
    assert ride1["id"] == ride2["id"]
    assert ride1["ride_code"] == ride2["ride_code"]
    assert ride1["created_at"] == ride2["created_at"]

def test_idempotency_key_reuse_with_different_request_conflicts(client, seed_user):
    """Verify reusing the same Idempotency-Key with different payload raises 409 IDEMPOTENCY_CONFLICT."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    quote1 = create_test_quote(client, headers={"Authorization": f"Bearer {token}"})
    quote2 = create_test_quote(client, headers={"Authorization": f"Bearer {token}"})

    idemp_key = make_idempotency_key("conflict-key-1")
    headers = {
        "Authorization": f"Bearer {token}",
        "Idempotency-Key": idemp_key
    }

    # Request 1: with quote1
    res1 = client.post("/api/v1/rides/book", json={"quote_id": quote1["id"], "notes": "First"}, headers=headers)
    assert res1.status_code == 201

    # Request 2: with quote2 using the SAME key -> 409 Conflict
    res2 = client.post("/api/v1/rides/book", json={"quote_id": quote2["id"], "notes": "Different"}, headers=headers)
    assert res2.status_code == 409
    assert res2.get_json()["error"]["code"] == "IDEMPOTENCY_CONFLICT"

# ==============================================================================
# 8. Ride Retrieval & Authorization Tests
# ==============================================================================

def test_get_ride_details_authorization(client, seed_user, seed_driver, seed_admin):
    """Verify ride retrieval permissions for owner, non-owner, and administrator."""
    token_user = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    token_other = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    token_admin = generate_token(str(seed_admin["_id"]), seed_admin["role"], seed_admin["email"])

    quote = create_test_quote(client, headers={"Authorization": f"Bearer {token_user}"})
    headers = {
        "Authorization": f"Bearer {token_user}",
        "Idempotency-Key": make_idempotency_key("retrieve-auth-1")
    }
    res_book = client.post("/api/v1/rides/book", json={"quote_id": quote["id"]}, headers=headers)
    ride_id = res_book.get_json()["ride"]["id"]

    # 1. Owner retrieves ride -> 200 OK
    res_owner = client.get(f"/api/v1/rides/{ride_id}", headers={"Authorization": f"Bearer {token_user}"})
    assert res_owner.status_code == 200
    assert res_owner.get_json()["ride"]["id"] == ride_id

    # 2. Other user attempts retrieval -> 403 Forbidden
    res_other = client.get(f"/api/v1/rides/{ride_id}", headers={"Authorization": f"Bearer {token_other}"})
    assert res_other.status_code == 403

    # 3. Admin retrieves ride -> 200 OK
    res_admin = client.get(f"/api/v1/rides/{ride_id}", headers={"Authorization": f"Bearer {token_admin}"})
    assert res_admin.status_code == 200
    assert res_admin.get_json()["ride"]["id"] == ride_id

    # 4. Anonymous caller retrieves private ride -> 401 Unauthorized
    res_anon = client.get(f"/api/v1/rides/{ride_id}")
    assert res_anon.status_code == 401
