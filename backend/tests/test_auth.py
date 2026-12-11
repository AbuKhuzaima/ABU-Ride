import pytest

def test_successful_student_registration(client):
    """Test 1: Successful student registration returning 201 and sanitized profile."""
    payload = {
        "full_name": "Fatima Abubakar",
        "email": "fatima@abu.edu.ng",
        "phone": "08031234567",
        "password": "Password123!",
        "role": "STUDENT",
        "matric_number": "U21CS2045",
        "campus_residence": "Amina Hall"
    }
    response = client.post("/api/v1/auth/register", json=payload)
    assert response.status_code == 201
    data = response.get_json()
    assert "user" in data
    user = data["user"]
    assert user["email"] == "fatima@abu.edu.ng"
    assert user["phone"] == "+2348031234567"  # Normalized to +234
    assert user["matric_number"] == "U21CS2045"
    assert user["role"] == "STUDENT"
    assert "password" not in user
    assert "password_hash" not in user

def test_successful_staff_registration(client):
    """Test 1b: Successful staff registration requiring staff_number."""
    payload = {
        "full_name": "Dr. Kabir Sani",
        "email": "ksani@abu.edu.ng",
        "phone": "+2348039998877",
        "password": "StaffPassword123!",
        "role": "STAFF",
        "staff_number": "STF-4412"
    }
    response = client.post("/api/v1/auth/register", json=payload)
    assert response.status_code == 201
    data = response.get_json()
    assert data["user"]["staff_number"] == "STF-4412"
    assert data["user"]["role"] == "STAFF"

def test_multiple_staff_registered_without_matric_collision(client):
    """Regression Test: Multiple staff members without matric numbers do not collide on sparse/partial index."""
    staff1 = {
        "full_name": "Dr. Aisha Umar",
        "email": "aumar@abu.edu.ng",
        "phone": "+2348031110001",
        "password": "StaffPassword1!",
        "role": "STAFF",
        "staff_number": "STF-1001"
    }
    staff2 = {
        "full_name": "Prof. Lawal Musa",
        "email": "lmusa@abu.edu.ng",
        "phone": "+2348031110002",
        "password": "StaffPassword2!",
        "role": "STAFF",
        "staff_number": "STF-1002"
    }
    res1 = client.post("/api/v1/auth/register", json=staff1)
    res2 = client.post("/api/v1/auth/register", json=staff2)
    assert res1.status_code == 201
    assert res2.status_code == 201
    assert res1.get_json()["user"]["staff_number"] == "STF-1001"
    assert res2.get_json()["user"]["staff_number"] == "STF-1002"

def test_duplicate_email_registration_rejected(client, seed_user):
    """Test 2a: Duplicate email rejection returning 409 Conflict."""
    payload = {
        "full_name": "Another User",
        "email": seed_user["email"],  # Same email as seed_user
        "phone": "+2348039990000",
        "password": "NewPassword123!",
        "role": "STUDENT",
        "matric_number": "U22CS9999"
    }
    response = client.post("/api/v1/auth/register", json=payload)
    assert response.status_code == 409
    data = response.get_json()
    assert data["error"]["code"] == "RESOURCE_CONFLICT"
    assert "email" in data["error"]["message"]

def test_duplicate_phone_registration_rejected(client, seed_user):
    """Test 2b: Duplicate phone rejection returning 409 Conflict."""
    payload = {
        "full_name": "Another User",
        "email": "unique.email@abu.edu.ng",
        "phone": seed_user["phone"],  # Same phone as seed_user
        "password": "NewPassword123!",
        "role": "STUDENT",
        "matric_number": "U22CS9998"
    }
    response = client.post("/api/v1/auth/register", json=payload)
    assert response.status_code == 409
    data = response.get_json()
    assert data["error"]["code"] == "RESOURCE_CONFLICT"
    assert "phone" in data["error"]["message"]

def test_invalid_registration_input_validations(client):
    """Test 3: Comprehensive input validation checks (400 Bad Request)."""
    # 3a: Non-JSON body
    res = client.post("/api/v1/auth/register", data="not json", content_type="text/plain")
    assert res.status_code == 400
    assert res.get_json()["error"]["code"] == "VALIDATION_ERROR"

    # 3b: Malformed email
    res = client.post("/api/v1/auth/register", json={
        "full_name": "Valid Name",
        "email": "not-an-email",
        "phone": "+2348031112233",
        "password": "ValidPassword123!",
        "role": "STUDENT",
        "matric_number": "U20CS1002"
    })
    assert res.status_code == 400
    assert "email" in res.get_json()["error"]["details"]

    # 3c: Password too short (< 8 chars)
    res = client.post("/api/v1/auth/register", json={
        "full_name": "Valid Name",
        "email": "test@abu.edu.ng",
        "phone": "+2348031112233",
        "password": "short",
        "role": "STUDENT",
        "matric_number": "U20CS1003"
    })
    assert res.status_code == 400
    assert "password" in res.get_json()["error"]["details"]

    # 3d: Missing matric number for STUDENT
    res = client.post("/api/v1/auth/register", json={
        "full_name": "Valid Name",
        "email": "student@abu.edu.ng",
        "phone": "+2348031112233",
        "password": "ValidPassword123!",
        "role": "STUDENT"
    })
    assert res.status_code == 400
    assert "matric_number" in res.get_json()["error"]["details"]

def test_public_registration_cannot_grant_admin_or_driver(client):
    """Test 7: Attempting to register as ADMIN or DRIVER returns 403 Forbidden."""
    # Attempt ADMIN registration
    res_admin = client.post("/api/v1/auth/register", json={
        "full_name": "Malicious Admin Wannabe",
        "email": "fake.admin@abu.edu.ng",
        "phone": "+2348034445566",
        "password": "AdminPassword123!",
        "role": "ADMIN"
    })
    assert res_admin.status_code == 403
    assert res_admin.get_json()["error"]["code"] == "PRIVILEGED_ROLE_REGISTRATION_DENIED"

    # Attempt DRIVER registration
    res_driver = client.post("/api/v1/auth/register", json={
        "full_name": "Unvetted Driver",
        "email": "fake.driver@abu.edu.ng",
        "phone": "+2348037778899",
        "password": "DriverPassword123!",
        "role": "DRIVER"
    })
    assert res_driver.status_code == 403
    assert res_driver.get_json()["error"]["code"] == "PRIVILEGED_ROLE_REGISTRATION_DENIED"

def test_successful_login(client, seed_user):
    """Test 4: Successful login returns JWT access token and user object."""
    payload = {
        "email": seed_user["email"],
        "password": "SecurePass123!"
    }
    response = client.post("/api/v1/auth/login", json=payload)
    assert response.status_code == 200
    data = response.get_json()
    assert "access_token" in data
    assert data["token_type"] == "Bearer"
    assert data["user"]["email"] == seed_user["email"]
    assert "password_hash" not in data["user"]

def test_login_with_phone_and_matric_number(client, seed_user):
    """Test 4b: Login works with phone number or matric number as identifier."""
    # Login via phone
    res_phone = client.post("/api/v1/auth/login", json={
        "identifier": seed_user["phone"],
        "password": "SecurePass123!"
    })
    assert res_phone.status_code == 200
    assert "access_token" in res_phone.get_json()

    # Login via matric number
    res_matric = client.post("/api/v1/auth/login", json={
        "identifier": seed_user["matric_number"],
        "password": "SecurePass123!"
    })
    assert res_matric.status_code == 200
    assert "access_token" in res_matric.get_json()

def test_login_incorrect_password_rejected(client, seed_user):
    """Test 5: Incorrect password returns 401 AuthenticationError."""
    payload = {
        "email": seed_user["email"],
        "password": "WrongPassword999!"
    }
    response = client.post("/api/v1/auth/login", json=payload)
    assert response.status_code == 401
    assert response.get_json()["error"]["code"] == "INVALID_CREDENTIALS"

def test_login_nonexistent_user_rejected(client):
    """Test 5b: Login with non-existent user identifier returns 401."""
    payload = {
        "email": "doesnotexist@abu.edu.ng",
        "password": "SomePassword123!"
    }
    response = client.post("/api/v1/auth/login", json=payload)
    assert response.status_code == 401
    assert response.get_json()["error"]["code"] == "INVALID_CREDENTIALS"

