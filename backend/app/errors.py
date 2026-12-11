from flask import jsonify
from werkzeug.exceptions import HTTPException
from pymongo.errors import DuplicateKeyError

class APIError(Exception):
    """Base API Exception."""
    status_code = 500
    code = "INTERNAL_SERVER_ERROR"
    message = "An unexpected server error occurred."

    def __init__(self, message=None, code=None, status_code=None, details=None):
        if message is not None:
            self.message = message
        if code is not None:
            self.code = code
        if status_code is not None:
            self.status_code = status_code
        self.details = details or {}
        super().__init__(self.message)

    def __str__(self):
        return self.message

    def to_dict(self):
        rv = {"code": self.code, "message": self.message}
        if self.details:
            rv["details"] = self.details
        return {"error": rv}

class ValidationError(APIError):
    status_code = 400
    code = "VALIDATION_ERROR"
    message = "Invalid request payload or parameters."

class AuthenticationError(APIError):
    status_code = 401
    code = "AUTHENTICATION_FAILED"
    message = "Authentication credentials missing, invalid, or expired."

class ForbiddenError(APIError):
    status_code = 403
    code = "PERMISSION_DENIED"
    message = "You do not have permission to perform this action."

class NotFoundError(APIError):
    status_code = 404
    code = "RESOURCE_NOT_FOUND"
    message = "The requested resource was not found."

class ConflictError(APIError):
    status_code = 409
    code = "RESOURCE_CONFLICT"
    message = "A resource with these identifying attributes already exists."

class InvalidStateTransitionError(APIError):
    status_code = 409
    code = "INVALID_STATE_TRANSITION"
    message = "The requested ride state transition is invalid."

def register_error_handlers(app):
    """Register centralized JSON error handlers on the Flask app."""

    @app.errorhandler(APIError)
    def handle_api_error(error):
        return jsonify(error.to_dict()), error.status_code

    @app.errorhandler(DuplicateKeyError)
    def handle_duplicate_key_error(error):
        # Extract duplicate field info if possible
        details = {}
        msg = str(error)
        code = "RESOURCE_CONFLICT"
        if "email" in msg:
            details["field"] = "email"
            message = "An account with this email address already exists."
        elif "phone" in msg:
            details["field"] = "phone"
            message = "An account with this phone number already exists."
        elif "matric_number" in msg:
            details["field"] = "matric_number"
            message = "An account with this matriculation number already exists."
        elif "staff_number" in msg:
            details["field"] = "staff_number"
            message = "An account with this staff number already exists."
        elif "quote_id" in msg:
            details["field"] = "quote_id"
            code = "QUOTE_ALREADY_CONSUMED"
            message = "This fare quote has already been used to create a ride booking."
        elif "idempotency" in msg:
            details["field"] = "idempotency_key"
            code = "IDEMPOTENCY_CONFLICT"
            message = "Idempotency key collision under concurrent request processing."
        else:
            message = "A duplicate record was detected for a unique field."

        conflict = ConflictError(message=message, code=code, details=details)
        return jsonify(conflict.to_dict()), conflict.status_code

    @app.errorhandler(HTTPException)
    def handle_http_exception(error):
        response = {
            "error": {
                "code": error.name.upper().replace(" ", "_"),
                "message": error.description,
            }
        }
        return jsonify(response), error.code

    @app.errorhandler(Exception)
    def handle_generic_exception(error):
        app.logger.exception(f"Unhandled exception: {error}")
        response = {
            "error": {
                "code": "INTERNAL_SERVER_ERROR",
                "message": "An internal server error occurred.",
            }
        }
        return jsonify(response), 500

