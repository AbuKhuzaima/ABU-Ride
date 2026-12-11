import re
from datetime import datetime, timezone
from flask import Blueprint, request, jsonify, current_app, g
from bson import ObjectId
from bson.errors import InvalidId

from app.db import get_db
from app.auth import token_required, roles_required
from app.errors import ValidationError, NotFoundError, ConflictError
from app.landmarks_catalogue import is_point_within_campus

landmarks_bp = Blueprint("landmarks", __name__, url_prefix="/api/v1/landmarks")

VALID_CAMPUSES = {"SAMARU", "KONGO"}
VALID_CATEGORIES = {"GATE", "FACULTY", "HOSTEL", "ADMIN", "LIBRARY", "COMMERCIAL", "SPORTS", "HOTEL", "OTHER"}

def sanitize_landmark(doc: dict) -> dict:
    """Format MongoDB landmark document for public API response."""
    return {
        "id": str(doc["_id"]),
        "code": doc.get("code"),
        "name": doc.get("name"),
        "campus": doc.get("campus"),
        "location": {
            "type": "Point",
            "coordinates": doc.get("location", {}).get("coordinates", [0.0, 0.0])
        },
        "category": doc.get("category"),
        "aliases": doc.get("aliases", []),
        "description": doc.get("description"),
        "is_active": doc.get("is_active", True),
        "is_development_placeholder": doc.get("is_development_placeholder", False),
    }

@landmarks_bp.route("", methods=["GET"])
def list_landmarks():
    """
    List campus landmarks with optional filtering by campus, category, active status,
    and text search across names, aliases, descriptions, and codes.
    Query parameters:
      - campus: 'SAMARU' or 'KONGO' (case-insensitive)
      - category: filter by category
      - is_active: 'true' (default), 'false', or 'all'
      - q / search: keyword search query
    """
    campus_param = request.args.get("campus")
    category_param = request.args.get("category")
    is_active_param = request.args.get("is_active", "true").strip().lower()
    search_query = request.args.get("q") or request.args.get("search")

    query = {}

    # Campus filter
    if campus_param:
        campus_clean = campus_param.strip().upper()
        if campus_clean not in VALID_CAMPUSES:
            raise ValidationError(
                f"Invalid campus filter '{campus_param}'. Permissible campus values are: {', '.join(sorted(VALID_CAMPUSES))}.",
                details={"allowed_campuses": sorted(list(VALID_CAMPUSES))}
            )
        query["campus"] = campus_clean

    # Category filter
    if category_param:
        cat_clean = category_param.strip().upper()
        query["category"] = cat_clean

    # Active status filter
    if is_active_param == "true":
        query["is_active"] = True
    elif is_active_param == "false":
        query["is_active"] = False
    elif is_active_param == "all":
        pass  # No is_active filter
    else:
        raise ValidationError("Parameter 'is_active' must be one of: 'true', 'false', 'all'.")

    # Text / Alias Search filter
    if search_query:
        clean_search = search_query.strip()
        if clean_search:
            regex_pattern = re.compile(re.escape(clean_search), re.IGNORECASE)
            search_clause = {
                "$or": [
                    {"name": {"$regex": regex_pattern}},
                    {"code": {"$regex": regex_pattern}},
                    {"aliases": {"$elemMatch": {"$regex": regex_pattern}}},
                    {"category": {"$regex": regex_pattern}},
                    {"description": {"$regex": regex_pattern}},
                ]
            }
            if query:
                query = {"$and": [query, search_clause]}
            else:
                query = search_clause

    db = get_db(current_app)
    docs = list(db["landmarks"].find(query).sort("name", 1))

    return jsonify({
        "count": len(docs),
        "landmarks": [sanitize_landmark(d) for d in docs]
    }), 200

@landmarks_bp.route("/<identifier>", methods=["GET"])
def get_landmark(identifier: str):
    """Retrieve a single landmark by ObjectId or landmark code."""
    db = get_db(current_app)
    clean_id = identifier.strip()

    query = {"$or": [{"code": clean_id.upper()}]}
    try:
        oid = ObjectId(clean_id)
        query["$or"].append({"_id": oid})
    except InvalidId:
        pass

    doc = db["landmarks"].find_one(query)
    if not doc:
        raise NotFoundError(f"Landmark with identifier '{identifier}' was not found.")

    return jsonify({
        "landmark": sanitize_landmark(doc)
    }), 200

@landmarks_bp.route("", methods=["POST"])
@token_required
@roles_required("ADMIN")
def create_landmark():
    """
    Administrative creation of a new verified campus landmark.
    Requires ADMIN role.
    """
    if not request.is_json:
        raise ValidationError("Request body must be JSON.")
    data = request.get_json(silent=True) or {}

    code = str(data.get("code", "")).strip().upper()
    name = str(data.get("name", "")).strip()
    campus = str(data.get("campus", "")).strip().upper()
    category = str(data.get("category", "OTHER")).strip().upper()
    description = str(data.get("description", "")).strip()
    aliases = data.get("aliases", [])
    if isinstance(aliases, str):
        aliases = [a.strip() for a in aliases.split(",") if a.strip()]

    if not code:
        raise ValidationError("Landmark code is required.", details={"field": "code"})
    if not name:
        raise ValidationError("Landmark name is required.", details={"field": "name"})
    if campus not in VALID_CAMPUSES:
        raise ValidationError(f"Campus must be one of {sorted(list(VALID_CAMPUSES))}.", details={"field": "campus"})
    if category not in VALID_CATEGORIES:
        category = "OTHER"

    # Coordinates validation
    coords = None
    if "coordinates" in data and isinstance(data["coordinates"], (list, tuple)) and len(data["coordinates"]) >= 2:
        try:
            coords = [float(data["coordinates"][0]), float(data["coordinates"][1])]
        except (ValueError, TypeError):
            pass
    elif "latitude" in data and "longitude" in data:
        try:
            coords = [float(data["longitude"]), float(data["latitude"])]
        except (ValueError, TypeError):
            pass

    if not coords or len(coords) < 2:
        raise ValidationError("Valid [longitude, latitude] coordinates are required.")

    lng, lat = coords[0], coords[1]
    if not (-180.0 <= lng <= 180.0 and -90.0 <= lat <= 90.0):
        raise ValidationError("Geographic coordinates are out of valid range.")

    db = get_db(current_app)
    existing = db["landmarks"].find_one({"code": code})
    if existing:
        raise ConflictError(f"Landmark with code '{code}' already exists.", details={"code": code})

    now = datetime.now(timezone.utc).replace(microsecond=0)
    new_doc = {
        "code": code,
        "name": name,
        "campus": campus,
        "location": {"type": "Point", "coordinates": [lng, lat]},
        "category": category,
        "aliases": aliases,
        "description": description,
        "is_active": bool(data.get("is_active", True)),
        "is_development_placeholder": False,
        "created_at": now,
        "updated_at": now,
    }

    insert_res = db["landmarks"].insert_one(new_doc)
    new_doc["_id"] = insert_res.inserted_id

    return jsonify({
        "message": "Landmark created successfully.",
        "landmark": sanitize_landmark(new_doc)
    }), 201

@landmarks_bp.route("/<identifier>", methods=["PUT", "PATCH"])
@token_required
@roles_required("ADMIN")
def update_landmark(identifier: str):
    """
    Administrative update of an existing campus landmark.
    Requires ADMIN role.
    """
    if not request.is_json:
        raise ValidationError("Request body must be JSON.")
    data = request.get_json(silent=True) or {}

    db = get_db(current_app)
    clean_id = identifier.strip()

    query = {"$or": [{"code": clean_id.upper()}]}
    try:
        oid = ObjectId(clean_id)
        query["$or"].append({"_id": oid})
    except InvalidId:
        pass

    landmark = db["landmarks"].find_one(query)
    if not landmark:
        raise NotFoundError(f"Landmark '{identifier}' not found.")

    update_fields = {"updated_at": datetime.now(timezone.utc).replace(microsecond=0)}

    if "name" in data and str(data["name"]).strip():
        update_fields["name"] = str(data["name"]).strip()

    if "category" in data and str(data["category"]).strip().upper() in VALID_CATEGORIES:
        update_fields["category"] = str(data["category"]).strip().upper()

    if "description" in data:
        update_fields["description"] = str(data["description"]).strip()

    if "is_active" in data:
        update_fields["is_active"] = bool(data["is_active"])

    if "aliases" in data:
        aliases = data["aliases"]
        if isinstance(aliases, str):
            aliases = [a.strip() for a in aliases.split(",") if a.strip()]
        if isinstance(aliases, list):
            update_fields["aliases"] = aliases

    if "coordinates" in data and isinstance(data["coordinates"], (list, tuple)) and len(data["coordinates"]) >= 2:
        try:
            update_fields["location"] = {
                "type": "Point",
                "coordinates": [float(data["coordinates"][0]), float(data["coordinates"][1])]
            }
        except (ValueError, TypeError):
            pass

    db["landmarks"].update_one({"_id": landmark["_id"]}, {"$set": update_fields})
    updated = db["landmarks"].find_one({"_id": landmark["_id"]})

    return jsonify({
        "message": "Landmark updated successfully.",
        "landmark": sanitize_landmark(updated)
    }), 200

@landmarks_bp.route("/<identifier>", methods=["DELETE"])
@token_required
@roles_required("ADMIN")
def deactivate_landmark(identifier: str):
    """
    Administrative deactivation (soft delete) of a campus landmark.
    Requires ADMIN role.
    """
    db = get_db(current_app)
    clean_id = identifier.strip()

    query = {"$or": [{"code": clean_id.upper()}]}
    try:
        oid = ObjectId(clean_id)
        query["$or"].append({"_id": oid})
    except InvalidId:
        pass

    landmark = db["landmarks"].find_one(query)
    if not landmark:
        raise NotFoundError(f"Landmark '{identifier}' not found.")

    now = datetime.now(timezone.utc).replace(microsecond=0)
    db["landmarks"].update_one(
        {"_id": landmark["_id"]},
        {"$set": {"is_active": False, "updated_at": now}}
    )

    return jsonify({
        "message": f"Landmark '{landmark.get('name')}' deactivated successfully.",
        "landmark_code": landmark.get("code"),
        "is_active": False
    }), 200
