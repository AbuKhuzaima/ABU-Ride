import pytest
from datetime import datetime, timezone, timedelta
from unittest.mock import patch
from app.auth import generate_token
from app.services.fare import verify_quote_integrity, is_quote_expired
from app.services.routing import MockRouteProvider

def test_successful_tricycle_quote_generation(client):
    """Verify generating a tricycle fare quote returns 201 Created with valid price lock hash."""
    payload = {
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "TRICYCLE"
    }
    response = client.post("/api/v1/quotes", json=payload)
    assert response.status_code == 201
    data = response.get_json()
    assert "quote" in data
    quote = data["quote"]
    
    assert quote["vehicle_category"] == "TRICYCLE"
    assert quote["distance_meters"] == 1800  # From mock provider
    assert quote["duration_seconds"] == 360
    assert "fare_breakdown" in quote
    
    # Check fare calculation:
    # 1.8 km * 50 = 90; 6 min * 10 = 60; base = 100 -> raw = 250 -> rounded to nearest 10 = 250
    breakdown = quote["fare_breakdown"]
    assert breakdown["base_fare"] == 100.0
    assert breakdown["distance_fare"] == 90.0
    assert breakdown["duration_fare"] == 60.0
    assert breakdown["total_fare"] == 250.0
    assert breakdown["currency"] == "NGN"
    assert breakdown["is_unapproved_development_estimate"] is True

    # Price lock hash must be present and 64-char hex string
    assert "price_lock_hash" in quote
    assert len(quote["price_lock_hash"]) == 64
    assert quote["is_expired"] is False

def test_successful_car_quote_generation(client):
    """Verify generating a car fare quote applies car rates properly."""
    payload = {
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "CAR"
    }
    response = client.post("/api/v1/quotes", json=payload)
    assert response.status_code == 201
    quote = response.get_json()["quote"]
    
    # 1.8 km * 100 = 180; 6 min * 20 = 120; base = 200 -> raw = 500
    breakdown = quote["fare_breakdown"]
    assert breakdown["base_fare"] == 200.0
    assert breakdown["total_fare"] == 500.0

def test_motorcycle_policy_restriction_disabled_by_default(client):
    """Verify motorcycle quote is rejected with 422 when motorcycle service is disabled."""
    payload = {
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "MOTORCYCLE"
    }
    response = client.post("/api/v1/quotes", json=payload)
    assert response.status_code == 422
    data = response.get_json()
    assert data["error"]["code"] == "MOTORCYCLE_SERVICE_DISABLED"
    assert "campus safety policies" in data["error"]["message"]

def test_motorcycle_policy_enabled_by_config(client, app):
    """Verify motorcycle quote succeeds when MOTORCYCLE_SERVICE_ENABLED is explicitly enabled."""
    app.config["MOTORCYCLE_SERVICE_ENABLED"] = True

    payload = {
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "MOTORCYCLE"
    }
    response = client.post("/api/v1/quotes", json=payload)
    assert response.status_code == 201
    quote = response.get_json()["quote"]
    assert quote["vehicle_category"] == "MOTORCYCLE"

def test_identical_pickup_and_destination_rejected(client):
    """Verify selecting same landmark for pickup and destination returns 400 Bad Request."""
    payload = {
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_NORTH_GATE",
        "vehicle_category": "TRICYCLE"
    }
    response = client.post("/api/v1/quotes", json=payload)
    assert response.status_code == 400
    data = response.get_json()
    assert data["error"]["code"] == "VALIDATION_ERROR"
    assert "cannot be the same" in data["error"]["message"]

def test_nonexistent_landmark_quote_rejected(client):
    """Verify non-existent landmark returns 404."""
    payload = {
        "pickup_code": "LND_NONEXISTENT_ZONE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "TRICYCLE"
    }
    response = client.post("/api/v1/quotes", json=payload)
    assert response.status_code == 404
    assert response.get_json()["error"]["code"] == "RESOURCE_NOT_FOUND"

def test_inactive_landmark_quote_rejected(client, app, mock_db_client):
    """Verify inactive landmark returns 400 with explanation."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    db["landmarks"].update_one(
        {"code": "LND_SAMARU_FAC_AGRIC"},
        {"$set": {"is_active": False}}
    )

    payload = {
        "pickup_code": "LND_SAMARU_FAC_AGRIC",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "TRICYCLE"
    }
    response = client.post("/api/v1/quotes", json=payload)
    assert response.status_code == 400
    assert "is currently inactive" in response.get_json()["error"]["message"]

def test_unsupported_vehicle_category_rejected(client):
    """Verify unsupported vehicle category returns 400."""
    payload = {
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "HELICOPTER"
    }
    response = client.post("/api/v1/quotes", json=payload)
    assert response.status_code == 400
    assert "Unsupported vehicle category" in response.get_json()["error"]["message"]

def test_authenticated_user_quote_attribution(client, seed_user):
    """Verify authenticated user ID is attached to quote when Bearer token is provided."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    headers = {"Authorization": f"Bearer {token}"}

    payload = {
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "TRICYCLE"
    }
    response = client.post("/api/v1/quotes", json=payload, headers=headers)
    assert response.status_code == 201
    quote = response.get_json()["quote"]
    assert quote["user_id"] == str(seed_user["_id"])

def test_guest_quote_generation(client):
    """Verify unauthenticated guest rider can request quotes without token (user_id is None)."""
    payload = {
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "TRICYCLE"
    }
    response = client.post("/api/v1/quotes", json=payload)
    assert response.status_code == 201
    quote = response.get_json()["quote"]
    assert quote["user_id"] is None

def test_quote_retrieval_and_integrity_check(client, app, mock_db_client):
    """Verify quote retrieval by ID and detection of tampered parameters."""
    # 1. Create valid quote
    res = client.post("/api/v1/quotes", json={
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "TRICYCLE"
    })
    quote_id = res.get_json()["quote"]["id"]

    # 2. Retrieve valid quote
    res_get = client.get(f"/api/v1/quotes/{quote_id}")
    assert res_get.status_code == 200
    assert res_get.get_json()["quote"]["id"] == quote_id

    # 3. Simulate database tampering (alter fare)
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    from bson import ObjectId
    db["fare_quotes"].update_one(
        {"_id": ObjectId(quote_id)},
        {"$set": {"fare_breakdown.total_fare": 10.0}}  # Tampered price
    )

    # 4. Retrieval of tampered quote must fail with 422
    res_tampered = client.get(f"/api/v1/quotes/{quote_id}")
    assert res_tampered.status_code == 422
    assert res_tampered.get_json()["error"]["code"] == "PRICE_LOCK_TAMPERED"

def test_quote_expiry_with_controllable_clock(client, app, mock_db_client):
    """Verify quote expiration logic detects expired quotes deterministically."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    from bson import ObjectId

    # Create quote
    res = client.post("/api/v1/quotes", json={
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_SAMARU_SENATE",
        "vehicle_category": "TRICYCLE"
    })
    quote_id = res.get_json()["quote"]["id"]

    # Read from DB
    quote_doc = db["fare_quotes"].find_one({"_id": ObjectId(quote_id)})
    assert not is_quote_expired(quote_doc, reference_time=datetime.now(timezone.utc))

    # Fast-forward 10 minutes (beyond 5-min quote expiry)
    future_time = datetime.now(timezone.utc) + timedelta(minutes=10)
    assert is_quote_expired(quote_doc, reference_time=future_time)

def test_quote_ownership_enforcement(client, seed_user, seed_driver, seed_admin):
    """Verify private quote belonging to User A cannot be accessed by User B, but can be by ADMIN."""
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    admin_token = generate_token(str(seed_admin["_id"]), seed_admin["role"], seed_admin["email"])

    # User creates quote
    res = client.post(
        "/api/v1/quotes",
        json={
            "pickup_code": "LND_SAMARU_NORTH_GATE",
            "destination_code": "LND_SAMARU_SENATE",
            "vehicle_category": "TRICYCLE"
        },
        headers={"Authorization": f"Bearer {user_token}"}
    )
    quote_id = res.get_json()["quote"]["id"]

    # Driver attempts to read student's quote (403 Forbidden)
    res_driver = client.get(
        f"/api/v1/quotes/{quote_id}",
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_driver.status_code == 403

    # Admin reads student's quote (200 OK)
    res_admin = client.get(
        f"/api/v1/quotes/{quote_id}",
        headers={"Authorization": f"Bearer {admin_token}"}
    )
    assert res_admin.status_code == 200

def test_private_quote_unauthenticated_access_rejected(client, seed_user):
    """Verify an unauthenticated caller cannot access a registered user's private quote (Defect 1 fix)."""
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    
    # Authenticated user generates quote
    res = client.post(
        "/api/v1/quotes",
        json={
            "pickup_code": "LND_SAMARU_NORTH_GATE",
            "destination_code": "LND_SAMARU_SENATE",
            "vehicle_category": "TRICYCLE"
        },
        headers={"Authorization": f"Bearer {user_token}"}
    )
    assert res.status_code == 201
    quote_id = res.get_json()["quote"]["id"]

    # Unauthenticated caller tries to read private quote without token -> 401 Unauthorized
    res_anon = client.get(f"/api/v1/quotes/{quote_id}")
    assert res_anon.status_code == 401
    assert res_anon.get_json()["error"]["code"] == "AUTH_REQUIRED"
    assert "Authentication required" in res_anon.get_json()["error"]["message"]

def test_private_quote_owner_access_allowed(client, seed_user):
    """Verify the quote owner can access their own private quote."""
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    
    res = client.post(
        "/api/v1/quotes",
        json={
            "pickup_code": "LND_SAMARU_NORTH_GATE",
            "destination_code": "LND_SAMARU_SENATE",
            "vehicle_category": "TRICYCLE"
        },
        headers={"Authorization": f"Bearer {user_token}"}
    )
    quote_id = res.get_json()["quote"]["id"]

    res_owner = client.get(
        f"/api/v1/quotes/{quote_id}",
        headers={"Authorization": f"Bearer {user_token}"}
    )
    assert res_owner.status_code == 200
    assert res_owner.get_json()["quote"]["id"] == quote_id
    assert res_owner.get_json()["quote"]["user_id"] == str(seed_user["_id"])

def test_guest_quote_public_access(client, seed_user):
    """Verify a guest quote can be accessed by both anonymous callers and authenticated users."""
    res = client.post(
        "/api/v1/quotes",
        json={
            "pickup_code": "LND_SAMARU_NORTH_GATE",
            "destination_code": "LND_SAMARU_SENATE",
            "vehicle_category": "TRICYCLE"
        }
    )
    assert res.status_code == 201
    quote_id = res.get_json()["quote"]["id"]

    # Anonymous caller reads guest quote
    res_anon = client.get(f"/api/v1/quotes/{quote_id}")
    assert res_anon.status_code == 200
    assert res_anon.get_json()["quote"]["user_id"] is None

    # Authenticated user reads guest quote
    user_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    res_auth = client.get(
        f"/api/v1/quotes/{quote_id}",
        headers={"Authorization": f"Bearer {user_token}"}
    )
    assert res_auth.status_code == 200
    assert res_auth.get_json()["quote"]["id"] == quote_id

def test_cross_campus_quote_rejected(client):
    """Verify cross-campus trip between Samaru and Kongo is rejected with 400 (Defect 3 fix)."""
    payload = {
        "pickup_code": "LND_SAMARU_NORTH_GATE",
        "destination_code": "LND_KONGO_MAIN_GATE",
        "vehicle_category": "TRICYCLE"
    }
    response = client.post("/api/v1/quotes", json=payload)
    assert response.status_code == 400
    data = response.get_json()
    assert data["error"]["code"] == "VALIDATION_ERROR"
    assert "Cross-campus trips" in data["error"]["message"]
    assert data["error"]["details"]["pickup_campus"] == "SAMARU"
    assert data["error"]["details"]["destination_campus"] == "KONGO"

def test_intra_kongo_campus_quote_allowed(client):
    """Verify intra-campus trip within Kongo campus succeeds."""
    payload = {
        "pickup_code": "LND_KONGO_MAIN_GATE",
        "destination_code": "LND_KONGO_FAC_LAW",
        "vehicle_category": "TRICYCLE"
    }
    response = client.post("/api/v1/quotes", json=payload)
    assert response.status_code == 201
    quote = response.get_json()["quote"]
    assert quote["pickup"]["campus"] == "KONGO"
    assert quote["destination"]["campus"] == "KONGO"

def test_tampering_detection_across_covered_fields(client, app, mock_db_client, seed_admin):
    """Verify HMAC rejects database tampering for all covered fields (Defect 2 fix)."""
    from bson import ObjectId
    admin_token = generate_token(str(seed_admin["_id"]), seed_admin["role"], seed_admin["email"])
    admin_headers = {"Authorization": f"Bearer {admin_token}"}
    db = mock_db_client[app.config["MONGO_DB_NAME"]]

    fields_to_test = [
        {"distance_meters": 9999},
        {"duration_seconds": 9999},
        {"vehicle_category": "CAR"},
        {"user_id": "malicious_user_id"},
        {"pickup.id": "671fb26d47db4036582da999"},
        {"pickup.code": "LND_SAMARU_FAC_AGRIC"},
        {"pickup.campus": "KONGO"},
        {"pickup.coordinates": [7.999999, 11.999999]},
        {"destination.id": "671fb26d47db4036582da888"},
        {"destination.code": "LND_SAMARU_SULEIMAN"},
        {"destination.coordinates": [7.888888, 11.888888]},
        {"fare_breakdown.base_fare": 999.0},
        {"fare_breakdown.distance_fare": 999.0},
        {"fare_breakdown.duration_fare": 999.0},
        {"fare_breakdown.minimum_fare": 999.0},
        {"fare_breakdown.raw_total": 999.0},
        {"fare_breakdown.total_fare": 999.0},
        {"created_at": datetime(2025, 1, 1, 0, 0, 0, tzinfo=timezone.utc)},
        {"expires_at": datetime(2027, 1, 1, 0, 0, 0, tzinfo=timezone.utc)},
    ]

    for field_mutation in fields_to_test:
        res_fresh = client.post("/api/v1/quotes", json={
            "pickup_code": "LND_SAMARU_NORTH_GATE",
            "destination_code": "LND_SAMARU_SENATE",
            "vehicle_category": "TRICYCLE"
        })
        qid = res_fresh.get_json()["quote"]["id"]

        db["fare_quotes"].update_one(
            {"_id": ObjectId(qid)},
            {"$set": field_mutation}
        )

        # Retrieval by Admin (authorized to inspect all quotes) must detect tamper and fail with 422
        res_tampered = client.get(f"/api/v1/quotes/{qid}", headers=admin_headers)
        assert res_tampered.status_code == 422, f"Failed to detect tampering for {field_mutation}"
        assert res_tampered.get_json()["error"]["code"] == "PRICE_LOCK_TAMPERED"

def test_fare_calculation_bounds_and_numeric_validation():
    """Verify calculate_fare strictly rejects non-finite, negative, and over-ceiling values (Defect 4 fix)."""
    import math
    from app.services.fare import calculate_fare
    from app.errors import ValidationError

    fare_params = {
        "TRICYCLE": {
            "base_fare": 100,
            "per_km_rate": 50,
            "per_min_rate": 10,
            "minimum_fare": 150
        }
    }

    # Non-finite values
    with pytest.raises(ValidationError) as exc:
        calculate_fare(float("nan"), 300, "TRICYCLE", fare_params)
    assert "finite numeric values" in str(exc.value)

    with pytest.raises(ValidationError) as exc:
        calculate_fare(1000, float("inf"), "TRICYCLE", fare_params)
    assert "finite numeric values" in str(exc.value)

    # Non-numeric types
    with pytest.raises(ValidationError) as exc:
        calculate_fare("invalid", 300, "TRICYCLE", fare_params)
    assert "numeric values" in str(exc.value)

    # Negative values
    with pytest.raises(ValidationError) as exc:
        calculate_fare(-500, 300, "TRICYCLE", fare_params)
    assert "non-negative values" in str(exc.value)

    with pytest.raises(ValidationError) as exc:
        calculate_fare(500, -60, "TRICYCLE", fare_params)
    assert "non-negative values" in str(exc.value)

    # Exceeding defensive operational ceilings (50km / 4h)
    with pytest.raises(ValidationError) as exc:
        calculate_fare(50001, 300, "TRICYCLE", fare_params)
    assert "exceeds defensive campus distance ceiling" in str(exc.value)

    with pytest.raises(ValidationError) as exc:
        calculate_fare(1000, 14401, "TRICYCLE", fare_params)
    assert "exceeds defensive campus duration ceiling" in str(exc.value)

