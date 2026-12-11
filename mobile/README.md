# ABU Ride — Single Mobile Application (Flutter)

Ahmadu Bello University (ABU) Intra-Campus Ride-Hailing Platform client application, serving students, staff, and provisioned drivers across Samaru and Kongo campuses.

---

## 1. Single-App Architecture

ABU Ride uses **ONE unified Flutter mobile application** for both passengers and administratively approved drivers:
- **Students & Staff:** Register and authenticate to request rides, select campus pickup/destination landmarks, and track trip status.
- **Approved Drivers:** Authenticate with provisioned driver accounts. When operational status is approved (`is_approved: true`, `approval_status: APPROVED`), the driver console enables shift availability toggling (`is_available`), accredited vehicle badge display, and incoming dispatch queue management.
- **Pending/Suspended Drivers:** Routed to accreditation notice explaining physical inspection with the ABU Security Services Division.
- **Dual Mode (Approved Drivers as Passengers):** Approved drivers can toggle into passenger mode directly from their console or home screen when using the service as a rider.

---

## 2. Directory Structure

```
mobile/
├── analysis_options.yaml           # Linting rules
├── pubspec.yaml                    # Flutter dependencies & assets configuration
├── README.md                       # Mobile client architecture & dev guide
├── android/                        # Android project configuration & manifest
├── lib/
│   ├── main.dart                   # Application entry point & provider injection
│   ├── app.dart                    # MaterialApp, routes & theme definition
│   ├── core/
│   │   ├── config/                 # Environment & host IP configuration
│   │   ├── constants/              # API endpoints matching OpenAPI 3.1.0 contract
│   │   ├── errors/                 # Backend error envelope parsing (ApiException)
│   │   ├── network/                # Centralized ApiClient with Bearer injection & timeouts
│   │   ├── realtime/               # Socket.IO v4 protocol specification & interface
│   │   ├── storage/                # Encrypted storage (ISecureStorageService, IGuestStorageService)
│   │   └── theme/                  # Material 3 ABU brand styling (Green #006633 & Gold #D4AF37)
│   ├── data/
│   │   └── models/                 # OpenAPI DTOs (User, AuthResponse, DriverProfile, ActiveRide, Health)
│   ├── features/
│   │   ├── auth/                   # SessionManager & authentication presentation
│   │   │   ├── session_manager.dart
│   │   │   └── presentation/       # Splash, Login, Register screens
│   │   ├── passenger/              # Passenger dashboard & landmark selectors
│   │   ├── driver/                 # Driver console, vehicle details & pending review screen
│   │   └── profile/                # User profile, institutional credentials & secure logout
│   └── shared/
│       └── widgets/                # Reusable buttons, text fields, badges & error banners
└── test/
    └── unit/                       # Deterministic mocked unit tests
        ├── api_client_test.dart
        ├── models_test.dart
        ├── secure_storage_test.dart
        └── session_hydration_test.dart
```

---

## 3. Environment & Network Configuration

The backend runs on Flask at port 5000. Mobile clients connect depending on the execution target:

| Target Platform | Base URL | Notes |
| :--- | :--- | :--- |
| **Android Emulator** | `http://10.0.2.2:5000/api/v1` | Default Android loopback alias mapping to Windows host |
| **iOS Simulator** | `http://localhost:5000/api/v1` | Standard localhost loopback |
| **Physical Android Device** | `http://<HOST_LAN_IP>:5000/api/v1` | Device and workstation must be on same campus Wi-Fi |
| **Desktop / Web** | `http://localhost:5000/api/v1` | Direct local execution |

### Specifying Custom Host IP
Configure via `AppConfig.development(customHost: '192.168.1.50:5000')` or pass environment flag:
```bash
flutter run --dart-define=API_HOST=192.168.1.50:5000
```

---

## 4. Security & Cryptographic Invariants

1. **Role Security (SEC-01 & SEC-02):**
   - Public registration allows only `STUDENT` and `STAFF`.
   - Driver privileges cannot be self-assigned; they require administrative vetting and profile provisioning in `driver_profiles`.
2. **Multiple Active Trip Prevention (SEC-04):**
   - Handled via backend partial unique index. The mobile client intercepts `409 ACTIVE_RIDE_ALREADY_EXISTS` and recovers the existing ride via `GET /rides/active`.
3. **Guest Session Boundary (SEC-05):**
   - Guest booking credentials (`guest_booking_token`, `guest_ride_id`) are stored separately via `IGuestStorageService`.
   - Guest tokens are NEVER sent to `GET /rides/active`. Recovery occurs strictly via `GET /rides/{id}` with header `X-Guest-Token`.
4. **Socket.IO Real-Time Handshake (SEC-06 & SEC-07):**
   - Handshake authentication transmits tokens strictly via `auth: {"token": "<JWT>"}` or `auth: {"guest_token": "<token>"}`.
   - Credentials are NEVER placed in URL query strings.

