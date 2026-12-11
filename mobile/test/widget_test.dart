import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:abu_ride_mobile/app.dart';
import 'package:abu_ride_mobile/core/config/app_config.dart';
import 'package:abu_ride_mobile/core/network/api_client.dart';
import 'package:abu_ride_mobile/core/storage/guest_storage_service.dart';
import 'package:abu_ride_mobile/core/storage/secure_storage_service.dart';
import 'package:abu_ride_mobile/features/auth/session_manager.dart';

import 'unit/api_client_test.dart' show MockSecureStorageService;
import 'unit/secure_storage_test.dart' show MockInMemoryStorageService;

void main() {
  testWidgets('ABU Ride App mounts and displays Splash screen',
      (WidgetTester tester) async {
    const config = AppConfig(
      apiBaseUrl: 'http://localhost:5000/api/v1',
      socketBaseUrl: 'http://localhost:5000',
    );
    final storage = MockSecureStorageService();
    final guestStorage = MockInMemoryStorageService();
    final apiClient = ApiClient(config: config, storageService: storage);
    final sessionManager =
        SessionManager(apiClient: apiClient, storageService: storage);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppConfig>.value(value: config),
          Provider<ISecureStorageService>.value(value: storage),
          Provider<IGuestStorageService>.value(value: guestStorage),
          Provider<ApiClient>.value(value: apiClient),
          ChangeNotifierProvider<SessionManager>.value(value: sessionManager),
        ],
        child: const AbuRideApp(),
      ),
    );

    // Verify splash branding elements
    expect(find.text('ABU RIDE'), findsOneWidget);
    expect(
        find.text('Ahmadu Bello University Campus Mobility'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });
}
