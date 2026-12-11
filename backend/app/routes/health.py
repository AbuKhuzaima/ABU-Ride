from datetime import datetime, timezone
from flask import Blueprint, jsonify, current_app
from app.db import check_db_health

health_bp = Blueprint("health", __name__, url_prefix="/api/v1")

@health_bp.route("/health", methods=["GET"])
def health_check():
    """
    Health check endpoint reporting API and database connectivity status.
    Returns 200 OK when fully operational, or 503 Service Unavailable when degraded.
    """
    db_healthy, db_details = check_db_health(current_app)
    
    status_code = 200 if db_healthy else 503
    payload = {
        "status": "healthy" if db_healthy else "degraded",
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "service": current_app.config.get("APP_NAME", "ABU Ride API"),
        "version": current_app.config.get("APP_VERSION", "0.1.0"),
        "components": {
            "api": {"status": "up"},
            "database": db_details
        }
    }
    
    return jsonify(payload), status_code

