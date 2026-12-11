import os
from app import create_app, socketio

# Instantiate application
app = create_app(os.getenv("FLASK_ENV", "development"))

if __name__ == "__main__":
    port = int(os.getenv("PORT", 5000))
    host = os.getenv("HOST", "0.0.0.0")
    debug = app.config.get("DEBUG", False)
    
    print(f"🚀 Starting ABU Ride Backend API on {host}:{port} (Debug: {debug})")
    socketio.run(app, host=host, port=port, debug=debug, allow_unsafe_werkzeug=True)

