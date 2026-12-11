import 'package:flutter/foundation.dart';

import '../../core/constants/api_constants.dart';
import '../../core/errors/api_exception.dart';
import '../../core/network/api_client.dart';
import '../../core/storage/secure_storage_service.dart';
import '../../data/models/active_ride_model.dart';
import '../../data/models/auth_response_model.dart';
import '../../data/models/driver_profile_model.dart';
import '../../data/models/user_model.dart';

enum SessionStatus {
  initial,
  restoring,
  authenticated,
  unauthenticated,
  error,
}

/// Centralized state manager for user authentication, driver profile hydration,
/// active ride recovery, and role-aware navigation.
class SessionManager extends ChangeNotifier {
  final ApiClient apiClient;
  final ISecureStorageService storageService;

  SessionStatus _status = SessionStatus.initial;
  UserModel? _currentUser;
  DriverProfileModel? _driverProfile;
  RideModel? _activeRide;
  String _activeMode = 'passenger'; // 'passenger' or 'driver'
  String? _errorMessage;
  int _activeRideFetchGeneration = 0;

  SessionManager({
    required this.apiClient,
    required this.storageService,
  });

  SessionStatus get status => _status;
  UserModel? get currentUser => _currentUser;
  DriverProfileModel? get driverProfile => _driverProfile;
  RideModel? get activeRide => _activeRide;
  String get activeMode => _activeMode;
  String? get errorMessage => _errorMessage;

  bool get isAuthenticated =>
      _status == SessionStatus.authenticated && _currentUser != null;
  bool get isDriverRole =>
      _currentUser?.isDriver == true || _currentUser?.isAdmin == true;
  bool get isApprovedDriver => _driverProfile?.isOperational == true;
  bool get isInDriverMode => _activeMode == 'driver' && isApprovedDriver;

  /// Startup session restoration:
  /// 1. Reads saved JWT from secure storage.
  /// 2. Validates session with backend via GET /auth/me.
  /// 3. If driver, fetches GET /drivers/profile.
  /// 4. Recovers non-terminal ride via GET /rides/active.
  Future<void> restoreSession() async {
    _status = SessionStatus.restoring;
    _errorMessage = null;
    notifyListeners();

    try {
      final token = await storageService.getAuthToken();
      if (token == null || token.isEmpty) {
        _setUnauthenticated();
        return;
      }

      // 1. Fetch sanitized user profile
      final userJson = await apiClient.get(ApiConstants.me, requiresAuth: true);
      if (userJson is! Map<String, dynamic> || userJson['user'] == null) {
        await storageService.clearAuthSession();
        _setUnauthenticated();
        return;
      }

      _currentUser =
          UserModel.fromJson(userJson['user'] as Map<String, dynamic>);
      await storageService.saveUserId(_currentUser!.id);
      await storageService.saveUserRole(_currentUser!.role);

      // 2. Hydrate driver profile if role permits
      if (isDriverRole) {
        await _fetchDriverProfileSilently();
      }

      // 3. Recover active ride
      await _fetchActiveRideSilently();

      // 4. Mode selection with active-trip lock and persisted preference
      if (_activeRide != null &&
          _activeRide!.driverId == _currentUser!.id &&
          !_activeRide!.isTerminal) {
        _activeMode = 'driver';
      } else if (_activeRide != null &&
          _activeRide!.passengerId == _currentUser!.id &&
          !_activeRide!.isTerminal) {
        _activeMode = 'passenger';
      } else if (isApprovedDriver) {
        final savedMode = await storageService.getActiveMode();
        _activeMode = savedMode ?? 'driver';
      } else {
        _activeMode = 'passenger';
      }

      _status = SessionStatus.authenticated;
      notifyListeners();
    } on UnauthorizedException {
      await storageService.clearAuthSession();
      _setUnauthenticated();
    } on ApiException catch (e) {
      _errorMessage = e.message;
      _status = SessionStatus.error;
      notifyListeners();
    } catch (e) {
      _errorMessage = 'Failed to restore session. Please check your network.';
      _status = SessionStatus.error;
      notifyListeners();
    }
  }

  /// Authenticate with identifier (email/phone/matric) and password.
  Future<void> login({
    required String identifier,
    required String password,
  }) async {
    _errorMessage = null;
    notifyListeners();

    try {
      final responseJson = await apiClient.post(
        ApiConstants.login,
        body: {
          'identifier': identifier.trim(),
          'password': password,
        },
        requiresAuth: false,
      );

      final authResponse =
          AuthResponseModel.fromJson(responseJson as Map<String, dynamic>);
      _activeRideFetchGeneration++;
      _activeRide = null;
      _driverProfile = null;
      _currentUser = authResponse.user;

      await storageService.saveAuthToken(authResponse.accessToken);
      await storageService.saveUserId(authResponse.user.id);
      await storageService.saveUserRole(authResponse.user.role);

      // Hydrate driver operational profile if applicable
      if (isDriverRole) {
        await _fetchDriverProfileSilently();
      }

      // Recover active ride
      await _fetchActiveRideSilently();

      if (isApprovedDriver) {
        _activeMode = 'driver';
      } else {
        _activeMode = 'passenger';
      }

      _status = SessionStatus.authenticated;
      notifyListeners();
    } on ApiException catch (e) {
      _errorMessage = e.message;
      notifyListeners();
      rethrow;
    } catch (e) {
      _errorMessage = 'An unexpected error occurred during login.';
      notifyListeners();
      rethrow;
    }
  }

  /// Register a new student or staff account (public registration).
  Future<void> register({
    required String fullName,
    required String email,
    required String phone,
    required String password,
    required String role, // STUDENT or STAFF only
    String? matricNumber,
    String? staffNumber,
    String? campusResidence,
  }) async {
    _errorMessage = null;

    final body = <String, dynamic>{
      'full_name': fullName.trim(),
      'email': email.trim().toLowerCase(),
      'phone': phone.trim(),
      'password': password,
      'role': role.toUpperCase(),
    };

    if (role.toUpperCase() == 'STUDENT' && matricNumber != null) {
      body['matric_number'] = matricNumber.trim().toUpperCase();
    }
    if (role.toUpperCase() == 'STAFF' && staffNumber != null) {
      body['staff_number'] = staffNumber.trim().toUpperCase();
    }
    if (campusResidence != null && campusResidence.trim().isNotEmpty) {
      body['campus_residence'] = campusResidence.trim();
    }

    try {
      await apiClient.post(
        ApiConstants.register,
        body: body,
        requiresAuth: false,
      );
    } on ApiException catch (e) {
      _errorMessage = e.message;
      notifyListeners();
      rethrow;
    }
  }

  /// Log out the user and clear persisted tokens.
  Future<void> logout() async {
    _activeRideFetchGeneration++;
    await storageService.clearAuthSession();
    _currentUser = null;
    _driverProfile = null;
    _activeRide = null;
    _activeMode = 'passenger';
    _errorMessage = null;
    _status = SessionStatus.unauthenticated;
    notifyListeners();
  }

  /// Toggle UI experience between passenger and driver mode (approved drivers only).
  /// Strictly prevents switching to passenger mode when engaged in an active driver trip,
  /// and prevents switching to driver mode if engaged in an active passenger trip.
  bool toggleAppMode() {
    if (!isApprovedDriver) return false;

    // Prevent switching to passenger if active trip as driver
    if (_activeRide != null &&
        _activeRide!.driverId == _currentUser?.id &&
        !_activeRide!.isTerminal) {
      _errorMessage =
          'Cannot switch to passenger mode while on an active driver trip.';
      notifyListeners();
      return false;
    }

    // Prevent switching to driver if active trip as passenger
    if (_activeRide != null &&
        _activeRide!.passengerId == _currentUser?.id &&
        !_activeRide!.isTerminal) {
      _errorMessage =
          'Cannot switch to driver mode while you have an active ride request.';
      notifyListeners();
      return false;
    }

    _activeMode = _activeMode == 'driver' ? 'passenger' : 'driver';
    storageService.saveActiveMode(_activeMode);
    _errorMessage = null;
    notifyListeners();
    return true;
  }

  /// Update safe profile fields (full_name, campus_residence, department).
  Future<bool> updateProfile({
    String? fullName,
    String? campusResidence,
    String? department,
  }) async {
    final body = <String, dynamic>{};
    if (fullName != null) {
      body['full_name'] = fullName.trim();
    }
    if (campusResidence != null) {
      body['campus_residence'] = campusResidence.trim();
    }
    if (department != null) {
      body['department'] = department.trim();
    }

    try {
      final response = await apiClient.patch(
        ApiConstants.me,
        body: body,
        requiresAuth: true,
      );
      if (response is Map<String, dynamic> && response['user'] != null) {
        _currentUser =
            UserModel.fromJson(response['user'] as Map<String, dynamic>);
        _errorMessage = null;
        notifyListeners();
        return true;
      }
      return false;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      notifyListeners();
      rethrow;
    } catch (e) {
      _errorMessage = 'Failed to update profile: $e';
      notifyListeners();
      return false;
    }
  }

  /// Update driver profile in-memory after operational actions (e.g. availability toggle).
  void setDriverProfile(DriverProfileModel profile) {
    _driverProfile = profile;
    notifyListeners();
  }

  /// Refresh driver profile from backend.
  Future<void> refreshDriverProfile() async {
    if (!isAuthenticated || !isDriverRole) return;
    await _fetchDriverProfileSilently();
    notifyListeners();
  }

  /// Refresh active ride from backend.
  Future<void> refreshActiveRide() async {
    if (!isAuthenticated) return;
    await _fetchActiveRideSilently();
    notifyListeners();
  }

  /// Returns whether an authoritative refresh completed, for retry on outages.
  Future<bool> refreshActiveRideWithResult() async {
    if (!isAuthenticated) return false;
    final succeeded = await _fetchActiveRideSilently();
    if (succeeded) notifyListeners();
    return succeeded;
  }

  Future<void> _fetchDriverProfileSilently() async {
    try {
      final json =
          await apiClient.get(ApiConstants.driverProfile, requiresAuth: true);
      if (json is Map<String, dynamic> && json['driver_profile'] != null) {
        _driverProfile = DriverProfileModel.fromJson(
          json['driver_profile'] as Map<String, dynamic>,
        );
      }
    } catch (_) {
      // Driver profile might be unprovisioned; handled cleanly in UI
      _driverProfile = null;
    }
  }

  Future<bool> _fetchActiveRideSilently() async {
    final generation = ++_activeRideFetchGeneration;
    final userId = _currentUser?.id;
    try {
      final json =
          await apiClient.get(ApiConstants.activeRide, requiresAuth: true);
      if (json is Map<String, dynamic>) {
        final activeResp = ActiveRideResponseModel.fromJson(json);
        if (generation == _activeRideFetchGeneration &&
            userId == _currentUser?.id) {
          _activeRide = activeResp.activeRide;
          return true;
        }
      }
    } catch (_) {
      // Retain the last known state until a successful authoritative refresh.
    }
    return false;
  }

  void _setUnauthenticated() {
    _activeRideFetchGeneration++;
    _currentUser = null;
    _driverProfile = null;
    _activeRide = null;
    _activeMode = 'passenger';
    _status = SessionStatus.unauthenticated;
    notifyListeners();
  }
}
