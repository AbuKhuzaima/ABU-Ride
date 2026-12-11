import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/errors/api_exception.dart';
import '../../core/utils/idempotency.dart';
import '../../data/models/active_ride_model.dart';
import '../../data/models/landmark_model.dart';
import '../../data/models/quote_model.dart';
import '../../data/repositories/landmark_repository.dart';
import '../../data/repositories/quote_repository.dart';
import '../../data/repositories/ride_repository.dart';
import '../auth/session_manager.dart';

enum BookingStep {
  selectingLandmarks,
  quoteReady,
  bookingInProgress,
  bookingConfirmed,
  activeTrip,
}

class PassengerBookingProvider extends ChangeNotifier {
  final ILandmarkRepository landmarkRepository;
  final IQuoteRepository quoteRepository;
  final IRideRepository rideRepository;
  final SessionManager sessionManager;

  String _selectedCampus = 'SAMARU';
  List<LandmarkModel> _availableLandmarks = [];
  bool _isLoadingLandmarks = false;
  String? _landmarksError;
  final Map<String, List<LandmarkModel>> _landmarksByCampus = {};
  final Set<String> _loadedLandmarkCampuses = {};
  final Map<String, Future<void>> _landmarkRequests = {};

  LandmarkModel? _pickupLandmark;
  LandmarkModel? _destinationLandmark;
  RideLandmarkPoint? _pickupLocation;
  RideLandmarkPoint? _destinationLocation;
  String? _pickupInstructions;
  bool _isLocatingMe = false;
  String? _locationFixError;

  String _selectedVehicleCategory = 'TRICYCLE'; // 'TRICYCLE' or 'CAR'

  bool _isLoadingQuote = false;
  String? _quoteError;
  QuoteModel? _currentQuote;
  Timer? _countdownTimer;
  int _quoteCountdownSeconds = 0;
  Future<QuoteModel?>? _activeQuoteFuture;

  bool _isBooking = false;
  String? _bookingError;
  RideModel? _lastBookedRide;
  String? _currentIdempotencyKey;
  String? _idempotencyQuoteId;

  bool _isCancelling = false;
  String? _cancellationError;

  PassengerBookingProvider({
    required this.landmarkRepository,
    required this.quoteRepository,
    required this.rideRepository,
    required this.sessionManager,
  });

  // Getters
  String get selectedCampus => _selectedCampus;
  List<LandmarkModel> get availableLandmarks => _availableLandmarks;
  bool get isLoadingLandmarks => _isLoadingLandmarks;
  String? get landmarksError => _landmarksError;

  LandmarkModel? get pickupLandmark => _pickupLandmark;
  LandmarkModel? get destinationLandmark => _destinationLandmark;
  RideLandmarkPoint? get pickupLocation => _pickupLocation;
  RideLandmarkPoint? get destinationLocation => _destinationLocation;
  String? get pickupInstructions => _pickupInstructions;
  bool get isLocatingMe => _isLocatingMe;
  String? get locationFixError => _locationFixError;

  String get selectedVehicleCategory => _selectedVehicleCategory;

  bool get isLoadingQuote => _isLoadingQuote;
  String? get quoteError => _quoteError;
  QuoteModel? get currentQuote => _currentQuote;
  int get quoteCountdownSeconds => _quoteCountdownSeconds;
  bool get isQuoteExpired =>
      _currentQuote == null ||
      _currentQuote!.hasExpired ||
      _quoteCountdownSeconds <= 0;

  bool get isBooking => _isBooking;
  String? get bookingError => _bookingError;
  RideModel? get lastBookedRide => _lastBookedRide;
  String? get currentIdempotencyKey => _currentIdempotencyKey;
  String? get idempotencyQuoteId => _idempotencyQuoteId;

  bool get isCancelling => _isCancelling;
  String? get cancellationError => _cancellationError;

  bool get canRequestQuote =>
      (_pickupLocation != null || _pickupLandmark != null) &&
      (_destinationLocation != null || _destinationLandmark != null) &&
      (_pickupLandmark?.id != _destinationLandmark?.id);

  bool get canBookRide =>
      _currentQuote != null && !isQuoteExpired && !_isBooking;

  /// Load landmarks for the selected campus.
  Future<void> loadLandmarks({bool forceRefresh = false}) {
    final campus = _selectedCampus;
    if (!forceRefresh && _loadedLandmarkCampuses.contains(campus)) {
      return Future<void>.value();
    }

    final pending = _landmarkRequests[campus];
    if (pending != null) return pending;

    _isLoadingLandmarks = true;
    _landmarksError = null;
    notifyListeners();

    late final Future<void> request;
    request = () async {
      try {
        final list = await landmarkRepository.getLandmarks(
          campus: campus,
          isActive: 'true',
        );
        _landmarksByCampus[campus] = List.unmodifiable(list);
        _loadedLandmarkCampuses.add(campus);
        if (!_isDisposed && _selectedCampus == campus) {
          _availableLandmarks = _landmarksByCampus[campus]!;
          _isLoadingLandmarks = false;
          _landmarksError = null;
          notifyListeners();
        }
      } on ApiException catch (e) {
        if (!_isDisposed && _selectedCampus == campus) {
          _landmarksError = e.message;
          _isLoadingLandmarks = false;
          notifyListeners();
        }
      } catch (_) {
        if (!_isDisposed && _selectedCampus == campus) {
          _landmarksError = 'Unable to fetch campus landmarks.';
          _isLoadingLandmarks = false;
          notifyListeners();
        }
      } finally {
        if (identical(_landmarkRequests[campus], request)) {
          _landmarkRequests.remove(campus);
        }
      }
    }();
    _landmarkRequests[campus] = request;
    return request;
  }

  /// Change campus zone (SAMARU <-> KONGO).
  /// Invalidates incompatible selections and stale quotes.
  void setCampus(String campus) {
    final clean = campus.toUpperCase();
    if (_selectedCampus == clean) return;

    _selectedCampus = clean;
    _pickupLandmark = null;
    _destinationLandmark = null;
    _pickupLocation = null;
    _destinationLocation = null;
    _pickupInstructions = null;
    _clearQuoteInternal();
    _landmarksError = null;
    final cached = _landmarksByCampus[clean];
    _availableLandmarks = cached ?? [];
    _isLoadingLandmarks =
        cached == null && !_loadedLandmarkCampuses.contains(clean);
    notifyListeners();
    if (!_loadedLandmarkCampuses.contains(clean)) {
      loadLandmarks();
    } else {
      _isLoadingLandmarks = false;
    }
  }

  /// Select pickup landmark.
  void setPickupLandmark(LandmarkModel landmark) {
    if (landmark.campus != _selectedCampus) {
      _quoteError = 'Pickup must be located on $_selectedCampus campus.';
      notifyListeners();
      return;
    }

    if (_destinationLandmark?.id == landmark.id) {
      _quoteError = 'Pickup and destination cannot be the same landmark.';
      notifyListeners();
      return;
    }

    _pickupLandmark = landmark;
    _pickupLocation = RideLandmarkPoint(
      id: landmark.id,
      code: landmark.code,
      name: landmark.name,
      campus: landmark.campus,
      latitude: landmark.latitude,
      longitude: landmark.longitude,
      locationType: 'LANDMARK',
      pickupInstructions: _pickupInstructions,
    );
    _clearQuoteInternal();
    _quoteError = null;
    notifyListeners();

    if (canRequestQuote) {
      requestFareQuote();
    }
  }

  /// Select destination landmark.
  void setDestinationLandmark(LandmarkModel landmark) {
    if (landmark.campus != _selectedCampus) {
      _quoteError = 'Destination must be located on $_selectedCampus campus.';
      notifyListeners();
      return;
    }

    if (_pickupLandmark?.id == landmark.id) {
      _quoteError = 'Pickup and destination cannot be the same landmark.';
      notifyListeners();
      return;
    }

    _destinationLandmark = landmark;
    _destinationLocation = RideLandmarkPoint(
      id: landmark.id,
      code: landmark.code,
      name: landmark.name,
      campus: landmark.campus,
      latitude: landmark.latitude,
      longitude: landmark.longitude,
      locationType: 'LANDMARK',
    );
    _clearQuoteInternal();
    _quoteError = null;
    notifyListeners();

    if (canRequestQuote) {
      requestFareQuote();
    }
  }

  /// Select custom pickup pin (from Locate Me or interactive map).
  void setCustomPickup({
    required double latitude,
    required double longitude,
    required String name,
    String? pickupInstructions,
  }) {
    _pickupInstructions = pickupInstructions;
    _pickupLandmark = LandmarkModel(
      id: 'custom_pickup_${DateTime.now().millisecondsSinceEpoch}',
      code: 'CUSTOM_PICKUP',
      name: name,
      campus: _selectedCampus,
      latitude: latitude,
      longitude: longitude,
      category: 'CUSTOM_PIN',
    );
    _pickupLocation = RideLandmarkPoint(
      name: name,
      campus: _selectedCampus,
      latitude: latitude,
      longitude: longitude,
      locationType: 'CUSTOM_PIN',
      pickupInstructions: pickupInstructions,
    );
    _clearQuoteInternal();
    _quoteError = null;
    notifyListeners();

    if (canRequestQuote) {
      requestFareQuote();
    }
  }

  /// Select custom destination pin (from interactive map).
  void setCustomDestination({
    required double latitude,
    required double longitude,
    required String name,
  }) {
    _destinationLandmark = LandmarkModel(
      id: 'custom_dest_${DateTime.now().millisecondsSinceEpoch}',
      code: 'CUSTOM_DEST',
      name: name,
      campus: _selectedCampus,
      latitude: latitude,
      longitude: longitude,
      category: 'CUSTOM_PIN',
    );
    _destinationLocation = RideLandmarkPoint(
      name: name,
      campus: _selectedCampus,
      latitude: latitude,
      longitude: longitude,
      locationType: 'CUSTOM_PIN',
    );
    _clearQuoteInternal();
    _quoteError = null;
    notifyListeners();

    if (canRequestQuote) {
      requestFareQuote();
    }
  }

  /// Set optional pickup instructions / landmark notes.
  void setPickupInstructions(String? instructions) {
    _pickupInstructions = instructions;
    if (_pickupLocation != null) {
      _pickupLocation = RideLandmarkPoint(
        id: _pickupLocation!.id,
        code: _pickupLocation!.code,
        name: _pickupLocation!.name,
        campus: _pickupLocation!.campus,
        latitude: _pickupLocation!.latitude,
        longitude: _pickupLocation!.longitude,
        locationType: _pickupLocation!.locationType,
        pickupInstructions: instructions,
      );
    }
    notifyListeners();
  }

  /// Locate Me: Query hardware GPS and set custom pickup at user coordinates.
  Future<void> locateMe() async {
    _isLocatingMe = true;
    _locationFixError = null;
    notifyListeners();

    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        _locationFixError = 'Location services are disabled on your device.';
        _isLocatingMe = false;
        notifyListeners();
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          _locationFixError = 'Location permission was denied.';
          _isLocatingMe = false;
          notifyListeners();
          return;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        _locationFixError =
            'Location permissions are permanently denied. Please enable in settings.';
        _isLocatingMe = false;
        notifyListeners();
        return;
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );

      final accuracyLabel = position.accuracy > 0
          ? ' (±${position.accuracy.toStringAsFixed(0)}m)'
          : '';

      setCustomPickup(
        latitude: position.latitude,
        longitude: position.longitude,
        name: 'Current Location$accuracyLabel',
        pickupInstructions:
            'GPS fix at (${position.latitude.toStringAsFixed(5)}, ${position.longitude.toStringAsFixed(5)})',
      );
    } catch (e) {
      _locationFixError = 'Unable to acquire GPS fix. Please select on map.';
    } finally {
      _isLocatingMe = false;
      notifyListeners();
    }
  }

  /// Swaps pickup and destination landmarks if at least one is set.
  void swapLandmarks() {
    if (_pickupLandmark == null && _destinationLandmark == null) return;
    final temp = _pickupLandmark;
    _pickupLandmark = _destinationLandmark;
    _destinationLandmark = temp;
    final tempLoc = _pickupLocation;
    _pickupLocation = _destinationLocation;
    _destinationLocation = tempLoc;
    _clearQuoteInternal();
    _quoteError = null;
    notifyListeners();

    if (canRequestQuote) {
      requestFareQuote();
    }
  }

  /// Clears only the pickup landmark.
  void clearPickupLandmark() {
    if (_pickupLandmark == null && _pickupLocation == null) return;
    _pickupLandmark = null;
    _pickupLocation = null;
    _pickupInstructions = null;
    _clearQuoteInternal();
    _quoteError = null;
    notifyListeners();
  }

  /// Clears only the destination landmark.
  void clearDestinationLandmark() {
    if (_destinationLandmark == null && _destinationLocation == null) return;
    _destinationLandmark = null;
    _destinationLocation = null;
    _clearQuoteInternal();
    _quoteError = null;
    notifyListeners();
  }

  /// Select vehicle category (TRICYCLE or CAR).
  void setVehicleCategory(String category) {
    final clean = category.toUpperCase();
    if (clean == 'MOTORCYCLE') {
      _quoteError = 'Motorcycle service is currently unavailable.';
      notifyListeners();
      return;
    }

    if (_selectedVehicleCategory == clean) return;
    _selectedVehicleCategory = clean;
    _clearQuoteInternal();
    notifyListeners();

    if (canRequestQuote) {
      requestFareQuote();
    }
  }

  /// Request a deterministic fare quote with cryptographic lock from the backend.
  Future<QuoteModel?> requestFareQuote() async {
    if (_activeQuoteFuture != null) {
      return _activeQuoteFuture;
    }
    if (!canRequestQuote) return null;

    _isLoadingQuote = true;
    _quoteError = null;
    _currentQuote = null;
    _currentIdempotencyKey = null; // Fresh quote requires fresh key on booking
    _stopCountdown();
    notifyListeners();

    _activeQuoteFuture = () async {
      try {
        final bool isBothLandmarks = (_pickupLocation?.isLandmark ?? true) &&
            (_destinationLocation?.isLandmark ?? true) &&
            !(_pickupLandmark?.id.startsWith('custom_') ?? false) &&
            !(_destinationLandmark?.id.startsWith('custom_') ?? false);

        QuoteResponseModel quoteResp;
        if (isBothLandmarks &&
            _pickupLandmark != null &&
            _destinationLandmark != null) {
          quoteResp = await quoteRepository.requestQuote(
            pickupLandmarkId: _pickupLandmark!.id,
            destinationLandmarkId: _destinationLandmark!.id,
            vehicleCategory: _selectedVehicleCategory,
          );
        } else {
          quoteResp = await quoteRepository.requestQuote(
            pickupLocation:
                _pickupLocation?.toJson() ?? _pickupLandmark?.toJson(),
            destinationLocation: _destinationLocation?.toJson() ??
                _destinationLandmark?.toJson(),
            vehicleCategory: _selectedVehicleCategory,
          );
        }

        _currentQuote = quoteResp.quote;
        _isLoadingQuote = false;
        _startCountdown(_currentQuote!.remainingSeconds);
        notifyListeners();
        return _currentQuote;
      } on UnprocessableException catch (e) {
        _isLoadingQuote = false;
        if (e.code == 'MOTORCYCLE_SERVICE_DISABLED') {
          _quoteError = 'Motorcycle service is currently unavailable.';
        } else if (e.code == 'PICKUP_DESTINATION_SAME') {
          _quoteError = 'Pickup and destination cannot be the same landmark.';
        } else if (e.code == 'CAMPUS_MISMATCH') {
          _quoteError =
              'Pickup and destination must belong to the same campus zone.';
        } else if (e.code == 'INVALID_LANDMARK') {
          _quoteError = 'Selected landmark is invalid or inactive.';
        } else {
          _quoteError = e.message;
        }
        notifyListeners();
        return null;
      } on ApiException catch (e) {
        _isLoadingQuote = false;
        _quoteError = e.message;
        notifyListeners();
        return null;
      } catch (e) {
        _isLoadingQuote = false;
        _quoteError = 'Unable to calculate fare quote. Check connection.';
        notifyListeners();
        return null;
      } finally {
        _activeQuoteFuture = null;
      }
    }();

    return _activeQuoteFuture;
  }

  /// Book ride using current quote and atomic idempotency key.
  Future<RideModel?> bookRide({
    String? notes,
    String? guestName,
    String? guestPhone,
  }) async {
    // Prevent duplicate concurrent submission
    if (_isBooking) {
      return null;
    }

    if (!canBookRide) {
      _bookingError = 'Please generate an active fare quote before booking.';
      notifyListeners();
      return null;
    }

    _isBooking = true;
    _bookingError = null;
    notifyListeners();

    // Generate fresh idempotency key if new quote or initial attempt; reuse on retry of same quote
    if (_currentIdempotencyKey == null ||
        _idempotencyQuoteId != _currentQuote!.id) {
      _currentIdempotencyKey = IdempotencyUtils.generateKey();
      _idempotencyQuoteId = _currentQuote!.id;
    }

    try {
      final ride = await rideRepository.bookRide(
        quoteId: _currentQuote!.id,
        idempotencyKey: _currentIdempotencyKey!,
        notes: notes,
        pickupInstructions: _pickupInstructions,
        guestToken: _currentQuote!.guestBookingToken,
        passengerName: guestName,
        passengerPhone: guestPhone,
      );

      _isBooking = false;
      _lastBookedRide = ride;
      _currentIdempotencyKey = null;
      _clearQuoteInternal();

      // Refresh active ride in SessionManager
      await sessionManager.refreshActiveRide();
      notifyListeners();
      return ride;
    } on ConflictException catch (e) {
      _isBooking = false;
      if (e.code == 'ACTIVE_RIDE_ALREADY_EXISTS') {
        _bookingError =
            'You already have an active trip in progress. Reconnecting...';
        await sessionManager.refreshActiveRide();
      } else if (e.code == 'QUOTE_ALREADY_CONSUMED') {
        _bookingError =
            'This quote has already been booked. Please generate a new quote.';
        _clearQuoteInternal();
      } else {
        _bookingError = e.message;
      }
      notifyListeners();
      return null;
    } on UnprocessableException catch (e) {
      _isBooking = false;
      if (e.code == 'QUOTE_EXPIRED') {
        _bookingError = 'Fare quote expired. Requesting a fresh quote...';
        _clearQuoteInternal();
        requestFareQuote();
      } else if (e.code == 'NO_DRIVERS_AVAILABLE') {
        _bookingError =
            'No drivers are currently available for this route. Please try again shortly.';
      } else if (e.code == 'PICKUP_DESTINATION_SAME') {
        _bookingError = 'Pickup and destination cannot be the same landmark.';
      } else if (e.code == 'CAMPUS_MISMATCH') {
        _bookingError =
            'Pickup and destination must belong to the same campus zone.';
      } else {
        _bookingError = e.message;
      }
      notifyListeners();
      return null;
    } on ApiException catch (e) {
      _isBooking = false;
      _bookingError = e.message;
      notifyListeners();
      return null;
    } catch (e) {
      _isBooking = false;
      _bookingError = 'Booking failed. Please check connection and retry.';
      notifyListeners();
      return null;
    }
  }

  /// Cancel current active ride.
  Future<bool> cancelActiveRide({String? reason}) async {
    final activeRide = sessionManager.activeRide;
    if (activeRide == null) return false;

    _isCancelling = true;
    _cancellationError = null;
    notifyListeners();

    try {
      await rideRepository.cancelRide(
        activeRide.id,
        reason: reason ?? 'Cancelled by passenger',
        guestToken: _currentQuote?.guestBookingToken,
      );

      _isCancelling = false;
      await sessionManager.refreshActiveRide();
      notifyListeners();
      return true;
    } on ConflictException catch (e) {
      _isCancelling = false;
      if (e.code == 'TRIP_ALREADY_IN_PROGRESS') {
        _cancellationError =
            'Trip has already started and can no longer be cancelled.';
      } else if (e.code == 'CANNOT_CANCEL_COMPLETED_RIDE') {
        _cancellationError = 'This trip has already completed.';
      } else {
        _cancellationError = e.message;
      }
      notifyListeners();
      return false;
    } on ApiException catch (e) {
      _isCancelling = false;
      _cancellationError = e.message;
      notifyListeners();
      return false;
    } catch (e) {
      _isCancelling = false;
      _cancellationError = 'Failed to cancel ride. Please try again.';
      notifyListeners();
      return false;
    }
  }

  void clearCancellationError() {
    _cancellationError = null;
    notifyListeners();
  }

  void clearQuoteError() {
    _quoteError = null;
    notifyListeners();
  }

  void clearBookingError() {
    _bookingError = null;
    notifyListeners();
  }

  void _startCountdown(int seconds) {
    _stopCountdown();
    _quoteCountdownSeconds = seconds;
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_quoteCountdownSeconds > 0) {
        _quoteCountdownSeconds--;
        notifyListeners();
      } else {
        _stopCountdown();
        notifyListeners();
      }
    });
  }

  void _stopCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
  }

  void _clearQuoteInternal() {
    _stopCountdown();
    _currentQuote = null;
    _quoteCountdownSeconds = 0;
    _quoteError = null;
    _currentIdempotencyKey = null;
    _idempotencyQuoteId = null;
  }

  void clearQuote() {
    _clearQuoteInternal();
    notifyListeners();
  }

  bool _isDisposed = false;

  @override
  void dispose() {
    _isDisposed = true;
    _stopCountdown();
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) {
      super.notifyListeners();
    }
  }
}
