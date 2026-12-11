import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'app.dart';
import 'core/config/app_config.dart';
import 'core/location/location_service.dart';
import 'core/network/api_client.dart';
import 'core/realtime/socket_contract.dart';
import 'core/realtime/socket_service.dart';
import 'core/storage/guest_storage_service.dart';
import 'core/storage/secure_storage_service.dart';
import 'core/theme/theme_provider.dart';
import 'data/repositories/driver_repository.dart';
import 'data/repositories/landmark_repository.dart';
import 'data/repositories/quote_repository.dart';
import 'data/repositories/ride_repository.dart';
import 'features/auth/session_manager.dart';
import 'features/driver/driver_provider.dart';
import 'features/passenger/passenger_booking_provider.dart';
import 'features/passenger/passenger_tracking_provider.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Environment configuration (defaults to Android emulator loopback / host development)
  final config = AppConfig.development();

  // Storage services
  final secureStorage = SecureStorageService();
  final guestStorage = GuestStorageService();

  // Central theme controller with restored persisted preference
  final themeProvider = ThemeProvider(storageService: secureStorage);
  await themeProvider.loadThemeMode();

  // API Client with automatic session invalidation callback
  late final SessionManager sessionManager;
  final apiClient = ApiClient(
    config: config,
    storageService: secureStorage,
    onUnauthorized: () {
      sessionManager.logout();
    },
  );

  sessionManager = SessionManager(
    apiClient: apiClient,
    storageService: secureStorage,
  );

  // Repositories
  final landmarkRepository = LandmarkRepository(apiClient: apiClient);
  final quoteRepository = QuoteRepository(apiClient: apiClient);
  final rideRepository = RideRepository(
    apiClient: apiClient,
    guestStorage: guestStorage,
  );
  final driverRepository = DriverRepository(apiClient: apiClient);

  // Real-time Socket.IO and Native Geolocation services
  final socketService = SocketService(socketBaseUrl: config.socketBaseUrl);
  final locationService = DevSimulationLocationService(
    delegate: const GeolocatorLocationService(),
  );

  final bookingProvider = PassengerBookingProvider(
    landmarkRepository: landmarkRepository,
    quoteRepository: quoteRepository,
    rideRepository: rideRepository,
    sessionManager: sessionManager,
  );
  final driverProvider = DriverProvider(
    driverRepository: driverRepository,
    sessionManager: sessionManager,
    locationService: locationService,
    offerSocketBaseUrl: config.socketBaseUrl,
  );
  final trackingProvider = PassengerTrackingProvider(
    socketService: socketService,
    sessionManager: sessionManager,
    guestStorage: guestStorage,
  );

  runApp(
    MultiProvider(
      providers: [
        Provider<AppConfig>.value(value: config),
        Provider<ISecureStorageService>.value(value: secureStorage),
        Provider<IGuestStorageService>.value(value: guestStorage),
        Provider<ApiClient>.value(value: apiClient),
        Provider<ISocketService>.value(value: socketService),
        Provider<ILocationService>.value(value: locationService),
        Provider<ILandmarkRepository>.value(value: landmarkRepository),
        Provider<IQuoteRepository>.value(value: quoteRepository),
        Provider<IRideRepository>.value(value: rideRepository),
        Provider<IDriverRepository>.value(value: driverRepository),
        ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
        ChangeNotifierProvider<SessionManager>.value(value: sessionManager),
        ChangeNotifierProvider<PassengerBookingProvider>.value(
            value: bookingProvider),
        ChangeNotifierProvider<DriverProvider>.value(value: driverProvider),
        ChangeNotifierProvider<PassengerTrackingProvider>.value(
            value: trackingProvider),
      ],
      child: const AbuRideApp(),
    ),
  );
}
