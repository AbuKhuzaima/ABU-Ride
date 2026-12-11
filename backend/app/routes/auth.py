import re
from datetime import datetime, timezone
from bson import ObjectId
from flask import Blueprint, request, jsonify, current_app, g
from pymongo.errors import DuplicateKeyError

from app.db import get_db
from app.auth import (
    hash_password,
    verify_password,
    generate_token,
    token_required,
    roles_required,
)
from app.errors import (
    ValidationError,
    AuthenticationError,
    ConflictError,
    ForbiddenError,
)

auth_bp = Blueprint("auth", __name__, url_prefix="/api/v1/auth")

EMAIL_REGEX = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
PHONE_REGEX = re.compile(r"^\+?[0-9]{8,18}$")

def normalize_phone(phone_str: str) -> str:
    """Normalize phone number to standard format."""
    cleaned = re.sub(r"[\s\-\(\)]", "", phone_str)
    # Convert standard Nigerian local prefix 080/090/070/081 to international +234
    if cleaned.startswith("0") and len(cleaned) == 11:
        cleaned = "+234" + cleaned[1:]
    elif not cleaned.startswith("+") and cleaned.startswith("234"):
        cleaned = "+" + cleaned
    return cleaned

def sanitize_user(user_doc: dict) -> dict:
    """Strip password hash and sensitive internal fields from user document."""
    return {
        "id": str(user_doc["_id"]),
        "full_name": user_doc.get("full_name"),
        "email": user_doc.get("email"),
        "phone": user_doc.get("phone"),
        "role": user_doc.get("role"),
        "matric_number": user_doc.get("matric_number"),
        "staff_number": user_doc.get("staff_number"),
        "campus_residence": user_doc.get("campus_residence"),
        "department": user_doc.get("department"),
        "is_active": user_doc.get("is_active", True),
        "created_at": user_doc.get("created_at").isoformat() if isinstance(user_doc.get("created_at"), datetime) else str(user_doc.get("created_at")),
        "updated_at": user_doc.get("updated_at").isoformat() if isinstance(user_doc.get("updated_at"), datetime) else (str(user_doc.get("updated_at")) if user_doc.get("updated_at") else None),
    }

@auth_bp.route("/register", methods=["POST"])
def register():
    """
    Public registration endpoint.
    Permits registration for STUDENT and STAFF roles.
    Rejects privileged roles (DRIVER, ADMIN) during public signup.
    """
    if not request.is_json:
        raise ValidationError("Request Content-Type must be application/json.")
    
    data = request.get_json(silent=True)
    if not data:
        raise ValidationError("Empty or invalid JSON body provided.")

    # 1. Extract and validate required fields
    full_name = str(data.get("full_name", "")).strip()
    email = str(data.get("email", "")).strip().lower()
    raw_phone = str(data.get("phone", "")).strip()
    password = data.get("password")
    role = str(data.get("role", "STUDENT")).strip().upper()
    campus_residence = str(data.get("campus_residence", "")).strip() or None

    errors = {}

    if not full_name or len(full_name) < 3 or len(full_name) > 100:
        errors["full_name"] = "Full name must be between 3 and 100 characters."

    if not email or not EMAIL_REGEX.match(email) or len(email) > 120:
        errors["email"] = "A valid email address (max 120 characters) is required."

    if not raw_phone or not PHONE_REGEX.match(re.sub(r"[\s\-\(\)]", "", raw_phone)):
        errors["phone"] = "A valid phone number with 8-18 digits is required."
    phone = normalize_phone(raw_phone)

    if not password or not isinstance(password, str) or len(password) < 8 or len(password) > 128:
        errors["password"] = "Password must be a string between 8 and 128 characters long."

    if campus_residence and len(campus_residence) > 100:
        errors["campus_residence"] = "Campus residence must not exceed 100 characters."

    # 2. Enforce Role Restrictions
    ALLOWED_PUBLIC_ROLES = {"STUDENT", "STAFF"}
    PRIVILEGED_ROLES = {"ADMIN", "DRIVER"}

    if role in PRIVILEGED_ROLES:
        raise ForbiddenError(
            f"Public registration cannot grant privileged role '{role}'. "
            "Driver onboarding requires institutional vetting with ABU Security; "
            "Admin roles are provisioned internally.",
            code="PRIVILEGED_ROLE_REGISTRATION_DENIED"
        )

    if role not in ALLOWED_PUBLIC_ROLES:
        errors["role"] = f"Invalid role specified. Allowed values are: {', '.join(sorted(ALLOWED_PUBLIC_ROLES))}."

    # 3. Role-specific institutional identifiers
    matric_number = None
    staff_number = None

    if role == "STUDENT":
        raw_matric = data.get("matric_number")
        if not raw_matric or not str(raw_matric).strip():
            errors["matric_number"] = "Matriculation number is required for student registration."
        else:
            matric_number = str(raw_matric).strip().upper()
            if len(matric_number) < 5 or len(matric_number) > 30:
                errors["matric_number"] = "Matriculation number must be between 5 and 30 characters."

    elif role == "STAFF":
        raw_staff = data.get("staff_number")
        if not raw_staff or not str(raw_staff).strip():
            errors["staff_number"] = "Staff identification number is required for staff registration."
        else:
            staff_number = str(raw_staff).strip().upper()
            if len(staff_number) < 4 or len(staff_number) > 30:
                errors["staff_number"] = "Staff number must be between 4 and 30 characters."

    if errors:
        raise ValidationError("Validation failed on submitted fields.", details=errors)

    # 4. Check for duplicates in MongoDB
    db = get_db(current_app)
    existing_user = db["users"].find_one({
        "$or": [
            {"email": email},
            {"phone": phone},
            *([{"matric_number": matric_number}] if matric_number else []),
            *([{"staff_number": staff_number}] if staff_number else [])
        ]
    })

    if existing_user:
        conflict_field = "email"
        if existing_user.get("email") == email:
            conflict_field = "email"
        elif existing_user.get("phone") == phone:
            conflict_field = "phone"
        elif matric_number and existing_user.get("matric_number") == matric_number:
            conflict_field = "matric_number"
        elif staff_number and existing_user.get("staff_number") == staff_number:
            conflict_field = "staff_number"

        raise ConflictError(
            f"An account with this {conflict_field} already exists.",
            details={"field": conflict_field}
        )

    # 5. Create user record with bcrypt password hash
    now = datetime.now(timezone.utc)
    hashed = hash_password(password)

    user_doc = {
        "full_name": full_name,
        "email": email,
        "phone": phone,
        "password_hash": hashed,
        "role": role,
        "is_active": True,
        "created_at": now,
        "updated_at": now,
    }
    if matric_number:
        user_doc["matric_number"] = matric_number
    if staff_number:
        user_doc["staff_number"] = staff_number
    if campus_residence:
        user_doc["campus_residence"] = campus_residence

    try:
        result = db["users"].insert_one(user_doc)
        user_doc["_id"] = result.inserted_id
    except DuplicateKeyError as ex:
        # Gracefully handle database-level race condition
        raise ConflictError("A user with one of these unique attributes already exists.")

    return jsonify({
        "message": "User registered successfully.",
        "user": sanitize_user(user_doc)
    }), 201

@auth_bp.route("/login", methods=["POST"])
def login():
    """
    Authenticate user via email, phone, or matriculation number with password.
    Returns JWT Bearer access token upon success.
    """
    if not request.is_json:
        raise ValidationError("Request Content-Type must be application/json.")
    
    data = request.get_json(silent=True)
    if not data:
        raise ValidationError("Empty or invalid JSON body provided.")

    identifier = str(data.get("identifier") or data.get("email") or "").strip()
    password = data.get("password")

    if not identifier or not password:
        raise ValidationError("Both login identifier (email/phone/matric) and password are required.")

    if len(identifier) > 120 or len(str(password)) > 128:
        raise AuthenticationError("Invalid login credentials provided.", code="INVALID_CREDENTIALS")

    db = get_db(current_app)

    # Match identifier against email, normalized phone, or matric number
    normalized_id = identifier.lower()
    normalized_phone_candidate = normalize_phone(identifier)
    upper_matric_candidate = identifier.upper()

    user = db["users"].find_one({
        "$or": [
            {"email": normalized_id},
            {"phone": normalized_phone_candidate},
            {"matric_number": upper_matric_candidate},
            {"staff_number": upper_matric_candidate}
        ]
    })

    if not user:
        raise AuthenticationError("Invalid login credentials provided.", code="INVALID_CREDENTIALS")

    # Verify password hash
    if not verify_password(password, user.get("password_hash")):
        raise AuthenticationError("Invalid login credentials provided.", code="INVALID_CREDENTIALS")

    if not user.get("is_active", True):
        raise ForbiddenError("This account is currently suspended or inactive.", code="ACCOUNT_INACTIVE")

    # Issue JWT token
    token = generate_token(
        user_id=str(user["_id"]),
        role=user.get("role", "STUDENT"),
        email=user.get("email")
    )

    expires_minutes = current_app.config.get("JWT_ACCESS_TOKEN_EXPIRES_MINUTES", 1440)

    return jsonify({
        "message": "Authentication successful.",
        "access_token": token,
        "token_type": "Bearer",
        "expires_in_minutes": expires_minutes,
        "user": sanitize_user(user)
    }), 200

@auth_bp.route("/me", methods=["GET"])
@token_required
def get_current_user_profile():
    """Return profile data for the authenticated user from JWT Bearer token."""
    return jsonify({
        "user": sanitize_user(g.current_user)
    }), 200

@auth_bp.route("/me", methods=["PATCH", "PUT"])
@token_required
def update_current_user_profile():
    """
    Safe profile update endpoint.
    Permits updating non-sensitive institutional profile attributes (full_name, campus_residence, department).
    Strictly forbids role escalation, phone alteration, matric/staff number spoofing, or password tampering.
    """
    from pymongo import ReturnDocument
    user_id = str(g.current_user["_id"])
    db = get_db(current_app)

    if not request.is_json:
        raise ValidationError("Request payload must be application/json.")

    data = request.get_json(silent=True) or {}
    if not data:
        raise ValidationError("Empty update payload provided.")

    # Security: Strictly forbid altering security-critical or institutional credentials
    prohibited_fields = {
        "role", "email", "phone", "matric_number", "staff_number",
        "_id", "password_hash", "password", "is_active", "approval_status"
    }
    attempted_prohibited = [f for f in data.keys() if f in prohibited_fields]
    if attempted_prohibited:
        raise ForbiddenError(
            f"Modifying field(s) '{', '.join(attempted_prohibited)}' is strictly prohibited.",
            code="IMMUTABLE_PROFILE_FIELD",
            details={"forbidden_fields": attempted_prohibited}
        )

    now = datetime.now(timezone.utc).replace(microsecond=0)
    update_set = {"updated_at": now}

    if "full_name" in data:
        raw_name = data.get("full_name")
        if not raw_name or not isinstance(raw_name, str):
            raise ValidationError("Field 'full_name' must be a non-empty string.")
        name = raw_name.strip()
        if len(name) < 2 or len(name) > 100:
            raise ValidationError("Field 'full_name' must be between 2 and 100 characters in length.")
        update_set["full_name"] = name

    if "campus_residence" in data:
        raw_res = data.get("campus_residence")
        if raw_res is not None and not isinstance(raw_res, str):
            raise ValidationError("Field 'campus_residence' must be a string or null.")
        update_set["campus_residence"] = raw_res.strip()[:100] if raw_res else None

    if "department" in data:
        raw_dept = data.get("department")
        if raw_dept is not None and not isinstance(raw_dept, str):
            raise ValidationError("Field 'department' must be a string or null.")
        update_set["department"] = raw_dept.strip()[:100] if raw_dept else None

    if len(update_set) <= 1:
        # Only 'updated_at' was set, no valid fields provided
        raise ValidationError("No permitted editable fields found in payload. Allowed fields: 'full_name', 'campus_residence', 'department'.")

    updated_user = db["users"].find_one_and_update(
        {"_id": ObjectId(user_id)},
        {"$set": update_set},
        return_document=ReturnDocument.AFTER
    )

    if not updated_user:
        raise NotFoundError("User record not found.")

    return jsonify({
        "message": "Profile updated successfully.",
        "user": sanitize_user(updated_user)
    }), 200

@auth_bp.route("/protected-driver-test", methods=["GET"])
@token_required
@roles_required("DRIVER", "ADMIN")
def driver_protected_test():
    """Test endpoint demonstrating RBAC role restriction for DRIVER or ADMIN."""
    return jsonify({
        "message": f"Welcome, authorized operator {g.current_user.get('full_name')} (Role: {g.current_user.get('role')})."
    }), 200

@auth_bp.route("/protected-admin-test", methods=["GET"])
@token_required
@roles_required("ADMIN")
def admin_protected_test():
    """Test endpoint demonstrating RBAC role restriction for ADMIN only."""
    return jsonify({
        "message": f"Welcome, system administrator {g.current_user.get('full_name')}."
    }), 200

