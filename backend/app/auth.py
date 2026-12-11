import functools
import os
from datetime import datetime, timezone, timedelta
import bcrypt
import jwt
from bson import ObjectId
from bson.errors import InvalidId
from flask import request, current_app, g, has_app_context

from app.db import get_db
from app.errors import AuthenticationError, ForbiddenError

DEFAULT_FALLBACK_JWT_SECRET = "abu-ride-test-jwt-secret-key-at-least-32-bytes-for-sha256!"

def get_jwt_secret():
    """Retrieve active JWT secret from current_app or environment fallback."""
    if has_app_context():
        return current_app.config.get("JWT_SECRET_KEY", DEFAULT_FALLBACK_JWT_SECRET)
    return os.getenv("JWT_SECRET_KEY", DEFAULT_FALLBACK_JWT_SECRET)

def get_jwt_algorithm():
    """Retrieve active JWT algorithm."""
    if has_app_context():
        return current_app.config.get("JWT_ALGORITHM", "HS256")
    return os.getenv("JWT_ALGORITHM", "HS256")

def hash_password(password: str) -> str:
    """Hash plaintext password using bcrypt with standard cost factor 12."""
    if not password or len(password) < 8:
        raise ValueError("Password must be at least 8 characters long.")
    salt = bcrypt.gensalt(rounds=12)
    hashed = bcrypt.hashpw(password.encode("utf-8"), salt)
    return hashed.decode("utf-8")

def verify_password(plain_password: str, hashed_password: str) -> bool:
    """Verify plaintext password against bcrypt hash."""
    if not plain_password or not hashed_password:
        return False
    try:
        return bcrypt.checkpw(plain_password.encode("utf-8"), hashed_password.encode("utf-8"))
    except Exception:
        return False

def generate_token(user_id: str, role: str, email: str, expires_minutes: int = None) -> str:
    """Generate signed JWT access token."""
    if expires_minutes is None:
        if has_app_context():
            expires_minutes = current_app.config.get("JWT_ACCESS_TOKEN_EXPIRES_MINUTES", 1440)
        else:
            expires_minutes = 1440
    
    secret_key = get_jwt_secret()
    algorithm = get_jwt_algorithm()
    
    now = datetime.now(timezone.utc)
    payload = {
        "sub": str(user_id),
        "role": role,
        "email": email,
        "iat": now,
        "exp": now + timedelta(minutes=expires_minutes),
    }
    
    token = jwt.encode(payload, secret_key, algorithm=algorithm)
    return token

def decode_token(token: str) -> dict:
    """Decode and verify JWT access token."""
    secret_key = get_jwt_secret()
    algorithm = get_jwt_algorithm()
    
    try:
        payload = jwt.decode(token, secret_key, algorithms=[algorithm])
        return payload
    except jwt.ExpiredSignatureError:
        raise AuthenticationError("Access token has expired. Please log in again.", code="TOKEN_EXPIRED")
    except (jwt.InvalidTokenError, jwt.DecodeError):
        raise AuthenticationError("Invalid or corrupted access token.", code="TOKEN_INVALID")

def token_required(f):
    """Decorator to enforce and verify JWT Bearer authentication."""
    @functools.wraps(f)
    def decorated(*args, **kwargs):
        auth_header = request.headers.get("Authorization", "")
        if not auth_header:
            raise AuthenticationError("Authorization header is missing.", code="AUTH_HEADER_MISSING")
        
        parts = auth_header.split()
        if len(parts) != 2 or parts[0].lower() != "bearer":
            raise AuthenticationError("Authorization header must follow 'Bearer <token>' format.", code="AUTH_FORMAT_INVALID")
        
        token = parts[1]
        payload = decode_token(token)
        user_id_str = payload.get("sub")
        
        if not user_id_str:
            raise AuthenticationError("Token payload missing subject identifier.", code="TOKEN_PAYLOAD_INVALID")
        
        try:
            oid = ObjectId(user_id_str)
        except InvalidId:
            raise AuthenticationError("Token contains malformed subject identifier.", code="TOKEN_PAYLOAD_INVALID")
        
        db = get_db(current_app)
        user = db["users"].find_one({"_id": oid})
        
        if not user:
            raise AuthenticationError("User account belonging to this token no longer exists.", code="USER_NOT_FOUND")
        
        if not user.get("is_active", True):
            raise ForbiddenError("This account has been deactivated or suspended.", code="ACCOUNT_DEACTIVATED")
        
        # Attach sanitized user to Flask request context
        g.current_user = user
        return f(*args, **kwargs)
    
    return decorated

def roles_required(*allowed_roles):
    """Decorator enforcing Role-Based Access Control (RBAC)."""
    def decorator(f):
        @functools.wraps(f)
        def decorated(*args, **kwargs):
            if not hasattr(g, "current_user") or not g.current_user:
                raise AuthenticationError("Authentication is required before checking roles.")
            
            user_role = g.current_user.get("role")
            if user_role not in allowed_roles:
                raise ForbiddenError(
                    f"Action requires one of the following roles: {', '.join(allowed_roles)}. Your role is '{user_role}'.",
                    code="INSUFFICIENT_ROLE_PERMISSIONS"
                )
            return f(*args, **kwargs)
        return decorated
    return decorator
