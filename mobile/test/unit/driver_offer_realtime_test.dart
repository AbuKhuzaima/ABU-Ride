import 'package:flutter_test/flutter_test.dart';
import 'package:abu_ride_mobile/core/realtime/driver_offer_channel.dart';
import 'package:abu_ride_mobile/data/models/driver_profile_model.dart';
import 'package:abu_ride_mobile/data/models/user_model.dart';
import 'package:abu_ride_mobile/features/driver/driver_provider.dart';

import 'driver_provider_test.dart'
    show FakeDriverRepository, FakeSessionManager;

class FakeOfferChannel implements DriverOfferChannel {
  final void Function() connected;
  final void Function() offer;
  bool disposed = false;
  FakeOfferChannel(this.connected, this.offer);
  @override
  void connect() => connected();
  @override
  void dispose() => disposed = true;
}

void main() {
  test('connect, duplicate hints, reconnect and logout reconcile securely',
      () async {
    const user = UserModel(
        id: 'driver-1',
        email: 'driver@abu.edu.ng',
        fullName: 'Test Driver',
        role: 'DRIVER',
        phone: '+2348030000001',
        isActive: true);
    const profile = DriverProfileModel(
        driverId: 'driver-1',
        approvalStatus: 'APPROVED',
        isApproved: true,
        isActive: true,
        isSuspended: false,
        isAvailable: true,
        vehicleCategory: 'TRICYCLE',
        authorizedCampuses: ['SAMARU'],
        vehicleDetails: VehicleDetailsModel(
            plateNumber: 'ABU-1', make: 'Test', model: 'Test', color: 'Green'));
    final session = FakeSessionManager();
    final repo = FakeDriverRepository(mockProfile: profile);
    late FakeOfferChannel channel;
    final provider = DriverProvider(
        driverRepository: repo,
        sessionManager: session,
        offerSocketBaseUrl: 'http://test',
        offerTokenLoader: () async => 'driver-token',
        offerChannelFactory: (url, token, connected, offer) {
          expect(token, 'driver-token');
          return channel = FakeOfferChannel(connected, offer);
        });
    session.setUser(user);
    session.setDriverProfile(profile);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(repo.offerFetchCount, 1);
    channel.offer();
    channel.offer();
    channel.offer();
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(repo.offerFetchCount, 2);
    channel.connected();
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(repo.offerFetchCount, 3);
    await session.logout();
    expect(channel.disposed, isTrue);
    channel.offer();
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(repo.offerFetchCount, 3);
    provider.dispose();
    session.dispose();
  });
}
