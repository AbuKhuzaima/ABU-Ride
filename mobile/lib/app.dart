import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/theme/app_theme.dart';
import 'core/theme/theme_provider.dart';
import 'features/auth/presentation/login_screen.dart';
import 'features/auth/presentation/register_screen.dart';
import 'features/auth/presentation/splash_screen.dart';
import 'features/driver/presentation/driver_home_screen.dart';
import 'features/driver/presentation/driver_pending_screen.dart';
import 'features/history/presentation/history_screen.dart';
import 'features/passenger/presentation/passenger_home_screen.dart';
import 'features/profile/presentation/profile_screen.dart';

/// Root application widget configuring routes, theme, and navigation.
class AbuRideApp extends StatelessWidget {
  const AbuRideApp({super.key});

  @override
  Widget build(BuildContext context) {
    final themeProvider = context.watch<ThemeProvider?>();

    return MaterialApp(
      title: 'ABU Ride',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeProvider?.themeMode ?? ThemeMode.system,
      initialRoute: '/',
      routes: {
        '/': (context) => const SplashScreen(),
        '/login': (context) => const LoginScreen(),
        '/register': (context) => const RegisterScreen(),
        '/passenger-home': (context) => const PassengerHomeScreen(),
        '/driver-home': (context) => const DriverHomeScreen(),
        '/driver-pending': (context) => const DriverPendingScreen(),
        '/profile': (context) => const ProfileScreen(),
        '/history': (context) => const HistoryScreen(),
      },
    );
  }
}
