import pytest

def test_list_all_landmarks(client):
    """Verify listing seeded campus landmarks returns 200 OK and valid collection structure."""
    response = client.get("/api/v1/landmarks")
    assert response.status_code == 200
    data = response.get_json()
    assert "landmarks" in data
    assert "count" in data
    assert data["count"] >= 5
    
    first = data["landmarks"][0]
    assert "id" in first
    assert "code" in first
    assert "name" in first
    assert "campus" in first
    assert "location" in first
    assert first["location"]["type"] == "Point"
    assert len(first["location"]["coordinates"]) == 2

def test_filter_landmarks_by_campus(client):
    """Verify filtering by campus returns only landmarks for the specified campus."""
    # Filter by SAMARU
    res_samaru = client.get("/api/v1/landmarks?campus=samaru")
    assert res_samaru.status_code == 200
    samaru_data = res_samaru.get_json()
    assert samaru_data["count"] > 0
    for lm in samaru_data["landmarks"]:
        assert lm["campus"] == "SAMARU"

    # Filter by KONGO
    res_kongo = client.get("/api/v1/landmarks?campus=kongo")
    assert res_kongo.status_code == 200
    kongo_data = res_kongo.get_json()
    assert kongo_data["count"] > 0
    for lm in kongo_data["landmarks"]:
        assert lm["campus"] == "KONGO"

def test_invalid_campus_filter_rejected(client):
    """Verify invalid campus parameter returns 400 Bad Request."""
    response = client.get("/api/v1/landmarks?campus=INVALID_CAMPUS")
    assert response.status_code == 400
    data = response.get_json()
    assert data["error"]["code"] == "VALIDATION_ERROR"
    assert "Permissible campus values" in data["error"]["message"]

def test_get_landmark_by_id_and_code(client):
    """Verify retrieving a single landmark by ObjectId or landmark code."""
    # Retrieve by code
    res_code = client.get("/api/v1/landmarks/LND_SAMARU_NORTH_GATE")
    assert res_code.status_code == 200
    lm = res_code.get_json()["landmark"]
    assert lm["code"] == "LND_SAMARU_NORTH_GATE"

    # Retrieve by ObjectId
    res_id = client.get(f"/api/v1/landmarks/{lm['id']}")
    assert res_id.status_code == 200
    assert res_id.get_json()["landmark"]["id"] == lm["id"]

def test_get_nonexistent_landmark(client):
    """Verify 404 is returned when requesting non-existent landmark."""
    response = client.get("/api/v1/landmarks/NON_EXISTENT_LANDMARK")
    assert response.status_code == 404
    assert response.get_json()["error"]["code"] == "RESOURCE_NOT_FOUND"

def test_filter_by_is_active(client, app, mock_db_client):
    """Verify filtering by active status handles active and inactive landmarks properly."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    # Deactivate one landmark
    db["landmarks"].update_one(
        {"code": "LND_SAMARU_SULEIMAN"},
        {"$set": {"is_active": False}}
    )

    # Default request should only return active landmarks
    res_active = client.get("/api/v1/landmarks")
    assert res_active.status_code == 200
    codes = [l["code"] for l in res_active.get_json()["landmarks"]]
    assert "LND_SAMARU_SULEIMAN" not in codes

    # Request with is_active=false should include the deactivated landmark
    res_inactive = client.get("/api/v1/landmarks?is_active=false")
    assert res_inactive.status_code == 200
    inactive_codes = [l["code"] for l in res_inactive.get_json()["landmarks"]]
    assert "LND_SAMARU_SULEIMAN" in inactive_codes

