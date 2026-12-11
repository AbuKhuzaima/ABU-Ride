import pytest
from datetime import datetime, timezone, timedelta
import jwt
from app.auth import generate_token

def test_auth_me_with_valid_token(client, seed_user):
    """Test 8a: Access /api/v1/auth/me with valid Bearer token succeeds."""
    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    headers = {"Authorization": f"Bearer {token}"}
    
    response = client.get("/api/v1/auth/me", headers=headers)
    assert response.status_code == 200
    data = response.get_json()
    assert data["user"]["email"] == seed_user["email"]
    assert data["user"]["id"] == str(seed_user["_id"])
    assert "password_hash" not in data["user"]

def test_missing_auth_header_rejected(client):
    """Test 6a: Accessing protected endpoint without header returns 401."""
    response = client.get("/api/v1/auth/me")
    assert response.status_code == 401
    assert response.get_json()["error"]["code"] == "AUTH_HEADER_MISSING"

def test_malformed_auth_header_rejected(client):
    """Test 6b: Malformed Authorization header returns 401."""
    # Missing 'Bearer' prefix
    response = client.get("/api/v1/auth/me", headers={"Authorization": "InvalidTokenString"})
    assert response.status_code == 401
    assert response.get_json()["error"]["code"] == "AUTH_FORMAT_INVALID"

def test_tampered_or_invalid_jwt_rejected(client):
    """Test 6c: Corrupted or forged token returns 401."""
    response = client.get("/api/v1/auth/me", headers={"Authorization": "Bearer invalid.jwt.token"})
    assert response.status_code == 401
    assert response.get_json()["error"]["code"] == "TOKEN_INVALID"

def test_expired_jwt_rejected(app, client, seed_user):
    """Test 6d: Expired token returns 401 with TOKEN_EXPIRED."""
    # Forge expired token manually
    secret = app.config["JWT_SECRET_KEY"]
    expired_payload = {
        "sub": str(seed_user["_id"]),
        "role": seed_user["role"],
        "email": seed_user["email"],
        "iat": datetime.now(timezone.utc) - timedelta(hours=2),
        "exp": datetime.now(timezone.utc) - timedelta(hours=1),
    }
    expired_token = jwt.encode(expired_payload, secret, algorithm="HS256")
    
    response = client.get("/api/v1/auth/me", headers={"Authorization": f"Bearer {expired_token}"})
    assert response.status_code == 401
    assert response.get_json()["error"]["code"] == "TOKEN_EXPIRED"

def test_role_protected_driver_endpoint(client, seed_user, seed_driver, seed_admin):
    """Test 8b: Role authorization allows DRIVER or ADMIN, rejects STUDENT."""
    student_token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    admin_token = generate_token(str(seed_admin["_id"]), seed_admin["role"], seed_admin["email"])

    # 1. Student should be denied (403 Forbidden)
    res_student = client.get(
        "/api/v1/auth/protected-driver-test",
        headers={"Authorization": f"Bearer {student_token}"}
    )
    assert res_student.status_code == 403
    assert res_student.get_json()["error"]["code"] == "INSUFFICIENT_ROLE_PERMISSIONS"

    # 2. Driver should be allowed (200 OK)
    res_driver = client.get(
        "/api/v1/auth/protected-driver-test",
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_driver.status_code == 200
    assert "Welcome, authorized operator" in res_driver.get_json()["message"]

    # 3. Admin should also be allowed (200 OK)
    res_admin = client.get(
        "/api/v1/auth/protected-driver-test",
        headers={"Authorization": f"Bearer {admin_token}"}
    )
    assert res_admin.status_code == 200

def test_role_protected_admin_endpoint(client, seed_driver, seed_admin):
    """Test 8c: Admin-only endpoint allows ADMIN, rejects DRIVER."""
    driver_token = generate_token(str(seed_driver["_id"]), seed_driver["role"], seed_driver["email"])
    admin_token = generate_token(str(seed_admin["_id"]), seed_admin["role"], seed_admin["email"])

    # Driver is forbidden
    res_driver = client.get(
        "/api/v1/auth/protected-admin-test",
        headers={"Authorization": f"Bearer {driver_token}"}
    )
    assert res_driver.status_code == 403

    # Admin is granted
    res_admin = client.get(
        "/api/v1/auth/protected-admin-test",
        headers={"Authorization": f"Bearer {admin_token}"}
    )
    assert res_admin.status_code == 200
    assert "Welcome, system administrator" in res_admin.get_json()["message"]

def test_deactivated_account_rejected(client, seed_user, mock_db_client, app):
    """Test 8d: Deactivated user account cannot access protected endpoints."""
    db = mock_db_client[app.config["MONGO_DB_NAME"]]
    # Deactivate user
    db["users"].update_one({"_id": seed_user["_id"]}, {"$set": {"is_active": False}})

    token = generate_token(str(seed_user["_id"]), seed_user["role"], seed_user["email"])
    response = client.get("/api/v1/auth/me", headers={"Authorization": f"Bearer {token}"})
    assert response.status_code == 403
    assert response.get_json()["error"]["code"] == "ACCOUNT_DEACTIVATED"

