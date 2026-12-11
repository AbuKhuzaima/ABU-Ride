/// API endpoint path constants conforming to OpenAPI 3.1.0 specification
/// for the ABU Ride platform (`research/abu_ride_openapi.yaml`).
class ApiConstants {
  ApiConstants._();

  // Health
  static const String health = '/health';

  // Authentication & User Profile
  static const String register = '/auth/register';
  static const String login = '/auth/login';
  static const String me = '/auth/me';

  // Landmarks
  static const String landmarks = '/landmarks';
  static String landmarkDetails(String identifier) => '/landmarks/$identifier';

  // Fare Quotes
  static const String quotes = '/quotes';
  static String quoteDetails(String quoteId) => '/quotes/$quoteId';

  // Ride Booking & Lifecycle
  static const String bookRide = '/rides/book';
  static const String activeRide = '/rides/active';
  static const String rideHistory = '/rides/history';
  static String rideDetails(String rideId) => '/rides/$rideId';
  static String cancelRide(String rideId) => '/rides/$rideId/cancel';
  static String rideRating(String rideId) => '/rides/$rideId/rating';

  // Driver Operational Endpoints
  static const String driverProfile = '/drivers/profile';
  static const String driverAvailability = '/drivers/availability';
  static const String driverLocation = '/drivers/location';
  static const String driverEarnings = '/drivers/earnings';
  static const String availableOffers = '/rides/available-offers';
  static String acceptRide(String rideId) => '/rides/$rideId/accept';
  static String arriveRide(String rideId) => '/rides/$rideId/arrive';
  static String startTrip(String rideId) => '/rides/$rideId/start';
  static String completeTrip(String rideId) => '/rides/$rideId/complete';
  static String driverNavigationRoute(String rideId) =>
      '/rides/$rideId/navigation-route';

  // HTTP Header Keys
  static const String headerAuthorization = 'Authorization';
  static const String headerGuestToken = 'X-Guest-Token';
  static const String headerIdempotencyKey = 'Idempotency-Key';
  static const String headerContentType = 'Content-Type';
  static const String contentTypeJson = 'application/json';
}
