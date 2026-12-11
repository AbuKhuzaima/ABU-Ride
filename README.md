# ABU Ride

Unified intra-campus ride-hailing prototype for **Ahmadu Bello University (ABU), Zaria**, serving students, staff, and accredited campus drivers across **Samaru** and **Kongo** campuses.

## Architecture

- **Backend (`backend/`)**: Flask, Flask-SocketIO, PyMongo (MongoDB), bcrypt/JWT auth, OSRM road-network routing, HMAC-SHA256 price-locked fare quoting, atomic ride dispatch/state transitions, and private authenticated Socket.IO rooms.
- **Mobile (`mobile/`)**: Single unified Flutter application for both passengers (students/staff/guest booking) and approved drivers (online shift toggle, live dispatch queue, OSRM turn-by-turn route map, trip lifecycle controls, and trip/fare history).
- **API & Real-Time Contracts (`research/`)**:
  - `research/abu_ride_openapi.yaml` — OpenAPI 3.1 REST contract
  - `research/abu_ride_socketio_contract.md` — Authenticated Socket.IO event & room contract

## Key Features & Security Controls

- **Institutional RBAC**: Public registration is restricted to `STUDENT` and `STAFF`; driver accounts require administrative vetting and provisioning (`backend/admin_provision_driver.py`).
- **Policy-Driven Vehicle Categories**: Supports `TRICYCLE` and `CAR`; `MOTORCYCLE` is disabled by default (`MOTORCYCLE_SERVICE_ENABLED=false`).
- **Road-Network Fare Quoting**: Uses OSRM road distances with cryptographic HMAC price locks (`PRICE_LOCK_SECRET`) and never silently substitutes straight-line distances.
- **Real-Time Dispatch & Sync**: Authenticated private driver rooms (`driver_<id>`) deliver minimal offer hints while keeping REST offers/accept endpoints authoritative; passengers and assigned drivers sync state and telemetry via authorized `ride_<id>` rooms with automatic reconnect recovery.
- **Guest Session Isolation**: Guest booking tokens are stored separately from authenticated JWTs and scoped strictly to the booked ride.

## Quick Start

### 1. Backend

```bash
cd backend
cp .env.example .env
python -m venv venv
# Windows: venv\Scripts\activate  |  Linux/macOS: source venv/bin/activate
pip install -r requirements.txt
python wsgi.py
```

Or run with Docker Compose:

```bash
cd backend
docker-compose up --build
```

Run backend tests (from the repository root):

```bash
python -m pytest -q backend/tests
```

### 2. Flutter Mobile App

```bash
cd mobile
flutter pub get
# Android emulator (connects to host localhost:5000)
flutter run --dart-define=API_HOST=10.0.2.2:5000
# Physical Android device over USB with `adb reverse tcp:5000 tcp:5000`
flutter run --dart-define=API_HOST=127.0.0.1:5000
```

Run Flutter analysis and tests:

```bash
cd mobile
flutter analyze --no-pub
flutter test --no-pub --concurrency=1
```

*(Note: `mobile/test/integration/` expects the controlled local mock backend `backend/test_server.py` running on `127.0.0.1:5000`.)*
