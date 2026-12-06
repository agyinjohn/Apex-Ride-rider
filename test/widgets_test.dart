import 'package:apex_ride_driver/core/driver_state.dart';
import 'package:apex_ride_driver/core/models.dart';
import 'package:apex_ride_driver/screens/login_screen.dart';
import 'package:apex_ride_driver/screens/offer_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

Offer sampleOffer() => Offer.fromJson({
      'tripId': 't1', 'expiresInS': 15, 'category': 'ECONOMY', 'serviceType': 'RIDE', 'paymentMethod': 'CASH',
      'fare': 3600, 'pickup': {'address': 'Oxford Street, Osu', 'lat': 5.556, 'lng': -0.1822},
      'dropoff': {'address': 'Accra Mall', 'lat': 5.6214, 'lng': -0.1737},
      'stops': [{'address': 'Makola Market', 'lat': 5.5495, 'lng': -0.2087}],
      'tripDistanceM': 9899, 'tripDurationS': 1620, 'toPickupM': 450, 'toPickupEtaS': 120,
      'passengerName': 'Ama', 'passengerRating': 4.9,
    });

Widget host(DriverState state, Widget child) =>
    ChangeNotifierProvider.value(value: state, child: MaterialApp(home: Scaffold(body: child)));

void main() {
  testWidgets('offer sheet shows the fare, passenger, stops and counts down', (tester) async {
    final state = DriverState()..offer = sampleOffer();
    await tester.pumpWidget(host(state, Builder(builder: (context) {
      return TextButton(onPressed: () => showOfferSheet(context), child: const Text('open'));
    })));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('GH₵36'), findsOneWidget);
    expect(find.textContaining('Ama'), findsOneWidget);
    expect(find.textContaining('★ 4.9'), findsOneWidget);
    expect(find.text('Stop: Makola Market'), findsOneWidget);
    expect(find.textContaining('about 27 min'), findsOneWidget);
    expect(find.textContaining('collect cash'), findsOneWidget);
    expect(find.text('Accept'), findsOneWidget);

    // The offer is withdrawn (e.g. passenger cancelled): the sheet closes itself.
    state.offer = null;
    state.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Accept'), findsNothing);
  });

  testWidgets('sign-in screen explains why the driver was signed out', (tester) async {
    final state = DriverState()..signedOutReason = 'Account suspended. Contact support.';
    await tester.pumpWidget(ChangeNotifierProvider.value(value: state, child: const MaterialApp(home: LoginScreen())));
    expect(find.text('Account suspended. Contact support.'), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await tester.pump();
    expect(find.textContaining('Enter your phone number'), findsOneWidget); // validated before any request
  });
}
