import logging
from flask import Flask
from flask_cors import CORS
from flask_socketio import SocketIO

from app.config import config_by_name
from app.db import init_db, seed_development_landmarks
from app.errors import register_error_handlers
from app.routes.auth import auth_bp
from app.routes.health import health_bp
from app.routes.landmarks import landmarks_bp
from app.routes.quotes import quotes_bp
from app.routes.rides import rides_bp
from app.routes.drivers import drivers_bp
from app.routes.dev_simulation import dev_simulation_bp

# Initialize socketio instance without global wildcard CORS
socketio = SocketIO()

def create_app(config_name=None, custom_client=None, custom_db_name=None):
    """
    Application factory pattern for ABU Ride API.
    Allows injecting custom MongoDB clients (e.g. mongomock) and explicit isolated database names for testing.
    """
    app = Flask(__name__)
    
    # Configure logging
    logging.basicConfig(
        level=logging.INFO,
        format="[%(asctime)s] %(levelname)s in %(module)s: %(message)s"
    )

    # Load configuration
    if config_name is None:
        import os
        config_name = os.getenv("FLASK_ENV", "development")
        
    config_class = config_by_name.get(config_name, config_by_name["default"])
    app.config.from_object(config_class)

    # Apply explicit custom database name override (e.g., dynamically isolated test database)
    if custom_db_name:
        app.config["MONGO_DB_NAME"] = custom_db_name

    # Initialize Cross-Origin Resource Sharing (CORS)
    allowed_origins = app.config.get("CORS_ALLOWED_ORIGINS", "*")
    CORS(app, resources={r"/api/*": {"origins": allowed_origins}})

    # Initialize Flask-SocketIO
    socketio.init_app(app, cors_allowed_origins=allowed_origins, async_mode="threading")

    # Register Socket.IO event handlers
    from app.events import register_socket_events
    register_socket_events(socketio)

    # Initialize MongoDB connection and indexes
    db = init_db(app, custom_client=custom_client)

    # Seed development landmark placeholders if database is empty
    seed_development_landmarks(db)

    # Register centralized error handlers
    register_error_handlers(app)

    # Register route blueprints
    app.register_blueprint(auth_bp)
    app.register_blueprint(health_bp)
    app.register_blueprint(landmarks_bp)
    app.register_blueprint(quotes_bp)
    app.register_blueprint(rides_bp)
    app.register_blueprint(drivers_bp)

    # Register development simulation blueprint if explicitly enabled
    if app.config.get("DEV_SIMULATION_ENABLED", False):
        app.register_blueprint(dev_simulation_bp)

    return app

