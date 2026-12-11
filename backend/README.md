# ABU Ride Backend Service — Milestone 2 (Campus Landmarks & Fare Quotes)

The core backend API service for the Ahmadu Bello University (ABU), Zaria intra-campus ride-hailing platform.

Milestone 2 builds on the authentication and persistence baseline by implementing campus landmarks discovery, road-network distance calculation, policy-driven vehicle category enforcement, and cryptographically locked fare quotes.

---

## 1. System Requirements & Tech Stack

- **Runtime:** Python 3.10+ (tested on Python 3.13)
- **Web Framework:** Flask 3.1.3 with Flask-Cors 6.0.5 and Flask-SocketIO 5.7.0
- **Database:** MongoDB 6.0+ (Community Edition)
- **Routing Provider:** Open Source Routing Machine (OSRM) HTTP integration with mock fallback
- **Integrity Lock:** HMAC-SHA256 with 32+ byte secret keys
- **Password Hashing:** `bcrypt` (12-round work factor)
- **Token Security:** `PyJWT` (HMAC-SHA256)
- **Testing:** `pytest` 9.1.1 with `mongomock` 4.3.0 for isolated in-memory unit testing

---

## 2. Directory Structure

```
backend/
├── app/
│   ├── __init__.py           # Flask application factory (create_app), CORS, SocketIO
│   ├── config.py             # Development, Testing, and Production configurations
│   ├── db.py                 # PyMongo connection, landmark seeding, index creation
│   ├── auth.py               # Bcrypt password hashing & JWT token issue/verify decorators
│   ├── errors.py             # Centralized JSON error handlers (400, 401, 403, 404, 409, 422, 500)
│   ├── services/
│   │   ├── __init__.py
│   │   ├── routing.py        # RouteProvider abstraction, OSRM client, MockRouteProvider
│   │   └── fare.py           # Deterministic fare calculation, price lock HMAC generation/verification
│   └── routes/
│       ├── __init__.py
│       ├── auth.py           # /api/v1/auth/register, /login, /me, and RBAC test routes
│       ├── health.py         # /api/v1/health with MongoDB ping inspection
│       ├── landmarks.py      # /api/v1/landmarks (filtered by campus & active status)
│       └── quotes.py         # /api/v1/quotes (creation, price-lock, and retrieval)
├── tests/
│   ├── __init__.py
│   ├── conftest.py           # Isolated in-memory mongomock test fixtures & route mocks
│   ├── test_auth.py          # Registration, login, validation, and privilege escalation tests
│   ├── test_roles.py         # JWT verification, expiry, and RBAC endpoint protection tests
│   ├── test_health.py        # Health status and database degradation tests
│   ├── test_landmarks.py     # Landmark listing, campus filtering, and status validation tests
│   ├── test_routing.py       # OSRM routing parser, timeouts, and no-straight-line fallback tests
│   └── test_quotes.py        # Fare formula, motorcycle restrictions, and price lock tests
├── .env.example              # Environment variables template
├── .gitignore                # Security and environment exclusions
├── Dockerfile                # Production container specification
├── docker-compose.yml        # Multi-container orchestration (MongoDB 6.0 + Flask API)
├── requirements.txt          # Pinned Python package dependencies
├── wsgi.py                   # Production server entrypoint
├── verify_runtime.py         # Independent end-to-end verification script
└── README.md                 # Setup and operational documentation
```

---

## 3. Quick Start & Local Setup

### 3.1 Environment Configuration

Copy the example environment file:
```bash
cp .env.example .env
```

Ensure `JWT_SECRET_KEY`, `SECRET_KEY`, and `PRICE_LOCK_SECRET` in `.env` are secure strings ($\ge 32$ characters).

### 3.2 Install Dependencies

Create and activate a virtual environment:
```bash
# Windows
python -m venv venv
venv\Scripts\activate

# Linux / macOS
python3 -m venv venv
source venv/bin/activate

# Install dependencies
pip install -r requirements.txt
```

### 3.3 Running Locally (Native)

Ensure MongoDB is running locally on port `27017` (e.g. `mongodb://localhost:27017/abu_ride`), then run:
```bash
python wsgi.py
```
The API server will listen on `http://0.0.0.0:5000`.

### 3.4 Running with Docker Compose

Run the API and MongoDB 6.0 together without local database setup:
```bash
docker-compose up --build
```

---

## 4. Running Automated Tests

All tests run completely in-memory using `mongomock` and require **no external MongoDB service or network access** (all routing calls are deterministically mocked in tests).

Run the test suite:
```bash
python -m pytest tests -v
```

### Test Coverage Highlights (46 Tests):
- ✅ Student & Staff registration with matric/staff number normalization.
- ✅ Duplicate email, phone, and matriculation number rejection (`409 Conflict`).
- ✅ Public registration rejection of `ADMIN` and `DRIVER` roles (`403 Forbidden`).
- ✅ Multi-identifier login (email, normalized phone, or matriculation number).
- ✅ Missing, malformed, tampered, and expired JWT access token rejection.
- ✅ Role-Based Access Control (`@roles_required`) verification.
- ✅ Landmark listing and filtering by campus (`SAMARU`, `KONGO`) and active status.
- ✅ OSRM road distance provider with strict timeout and connection failure handling.
- ✅ Guarantee that road routing failures never silently substitute straight-line distance.
- ✅ Fare calculation for `CAR` and `TRICYCLE` with unapproved placeholder parameters.
- ✅ Motorcycle policy restriction enforcement (`422 Unprocessable Entity` when disabled).
- ✅ Cryptographic HMAC-SHA256 price lock signature generation and tampering rejection.
- ✅ Quote expiration verification with controllable clocks.
- ✅ Quote ownership enforcement preventing unauthorized access to another user's quote.

---

## 5. API Reference

### Base URL: `/api/v1`

### 1. List Landmarks (`GET /api/v1/landmarks`)
**Query Parameters:**
- `campus` (optional): `SAMARU` or `KONGO` (case-insensitive)
- `is_active` (optional): `true` (default), `false`, or `all`

**Sample Response (`200 OK`):**
```json
{
  "count": 5,
  "landmarks": [
    {
      "id": "660c1d8f1b8a9c0012a1b010",
      "code": "LND_SAMARU_NORTH_GATE",
      "name": "Samaru North Gate (Dev Placeholder)",
      "campus": "SAMARU",
      "location": {
        "type": "Point",
        "coordinates": [7.6481, 11.1578]
      },
      "category": "GATE",
      "is_active": true,
      "is_development_placeholder": true
    }
  ]
}
```

---

### 2. Request Fare Quote (`POST /api/v1/quotes`)
Generates a deterministic fare estimate based on road network distance and returns a cryptographic price lock hash valid for 5 minutes. Accessible to both authenticated users and guests.

**Sample Request (Tricycle):**
```json
POST /api/v1/quotes
Content-Type: application/json
Authorization: Bearer <optional_jwt_token>

{
  "pickup_code": "LND_SAMARU_NORTH_GATE",
  "destination_code": "LND_SAMARU_SENATE",
  "vehicle_category": "TRICYCLE"
}
```

**Sample Response (`201 Created`):**
```json
{
  "message": "Fare quote generated successfully.",
  "quote": {
    "id": "660c1d8f1b8a9c0012a1b020",
    "user_id": "660c1a2f1b8a9c0012a1b001",
    "pickup": {
      "code": "LND_SAMARU_NORTH_GATE",
      "name": "Samaru North Gate (Dev Placeholder)",
      "campus": "SAMARU",
      "coordinates": [7.6481, 11.1578]
    },
    "destination": {
      "code": "LND_SAMARU_SENATE",
      "name": "Senate Building Roundabout (Dev Placeholder)",
      "campus": "SAMARU",
      "coordinates": [7.6524, 11.1523]
    },
    "vehicle_category": "TRICYCLE",
    "distance_meters": 1800,
    "duration_seconds": 360,
    "fare_breakdown": {
      "base_fare": 100.0,
      "currency": "NGN",
      "distance_fare": 90.0,
      "duration_fare": 60.0,
      "minimum_fare": 100.0,
      "raw_total": 250.0,
      "total_fare": 250.0,
      "is_unapproved_development_estimate": true
    },
    "price_lock_hash": "7011556ca633de300bfc34ab2ed78765d0e76f467fa80a06e511814c85029e49",
    "is_expired": false,
    "expires_at": "2026-10-28T08:12:55Z",
    "created_at": "2026-10-28T08:07:55Z"
  }
}
```

---

### 3. Retrieve Quote (`GET /api/v1/quotes/<quote_id>`)
Verifies cryptographic HMAC integrity lock and returns 422 if parameters have been altered. Enforces ownership check if associated with a user account.

---

## 6. Policy & Configuration Guarantees

1. **Motorcycle Policy Restriction:**
   Motorcycle passenger operations (`MOTORCYCLE`) are disabled by default (`MOTORCYCLE_SERVICE_ENABLED=false`). Requests specifying `MOTORCYCLE` are rejected with `422 Unprocessable Entity` (`MOTORCYCLE_SERVICE_DISABLED`) until formally approved by university authorities.
2. **Road-Distance Integrity:**
   The backend uses road-network routing via OSRM. If a road route cannot be calculated, the service raises an explicit error (`422 NO_ROAD_ROUTE_FOUND` or `503 ROUTING_PROVIDER_UNAVAILABLE`) and **never** falls back silently to straight-line Euclidean distance.
3. **Unapproved Development Parameters:**
   All fare rates (Base, per-KM, per-minute) are developmental placeholders configured via environment variables and explicitly flagged as `is_unapproved_development_estimate: true`.
