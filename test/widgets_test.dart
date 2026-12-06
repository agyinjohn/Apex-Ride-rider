import 'package:apex_ride_driver/core/driver_state.dart';
import 'package:apex_ride_driver/core/models.dart';
import 'package:apex_ride_driver/screens/login_screen.dart';
import 'package:apex_ride_driver/screens/offer_sheet.dart';
import 'package:apex_ride_driver/screens/cash_out_sheet.dart';
import 'package:apex_ride_driver/screens/pay_fees_sheet.dart';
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
  feesTests();
  cashOutTests();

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

/// Driver state with the network calls replaced, for the fee payment sheet.
class _FeeState extends DriverState {
  final calls = <String>[];
  @override
  Future<({String reference, String? checkoutUrl})> startFeePayment(int amount) async {
    calls.add('start $amount');
    return (reference: 'APX-1', checkoutUrl: null);
  }

  @override
  Future<void> simulatePayment(String reference) async {
    calls.add('paid $reference');
    profile = {...?profile, 'walletBalance': -15000};
  }
}

void feesTests() {
  testWidgets('fee sheet pays all or part of what is owed', (tester) async {
    final state = _FeeState()..profile = {'walletBalance': -25000, 'maxDebt': 20000};
    bool? result;
    await tester.pumpWidget(host(state, Builder(builder: (context) {
      return TextButton(onPressed: () async => result = await showPayFeesSheet(context), child: const Text('open'));
    })));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('GH₵250'), findsOneWidget);
    expect(find.textContaining('puts you back online'), findsOneWidget);

    // Part payment that still leaves the driver over the limit is allowed, with a warning.
    await tester.tap(find.text('Pay part of it'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '10');
    await tester.pumpAndSettle();
    expect(find.text('Pay at least GH₵50 to go online again.'), findsOneWidget);

    // More than owed is refused in the sheet.
    await tester.enterText(find.byType(TextField), '300');
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('with MoMo or card'));
    await tester.pumpAndSettle();
    expect(find.text('You owe GH₵250'), findsOneWidget);
    expect(state.calls, isEmpty);

    await tester.enterText(find.byType(TextField), '100');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pay GH₵100 with MoMo or card'));
    await tester.pumpAndSettle();
    expect(state.calls, ['start 10000']);

    // No Paystack on this server: development builds can simulate the payment.
    expect(find.text('Payments are not set up'), findsOneWidget);
    await tester.tap(find.text('Simulate payment'));
    await tester.pumpAndSettle();
    expect(state.calls.last, 'paid APX-1');
    expect(result, isTrue);
  });
}

/// Driver state with the cash-out calls replaced.
class _CashOutState extends DriverState {
  final calls = <String>[];
  Map<String, dynamic>? account;
  @override
  Future<Map<String, dynamic>> payoutOverview() async => _overview(15000);
  @override
  Future<Map<String, dynamic>> setPayoutAccount(String network, String number, String name) async {
    calls.add('account $network $number $name');
    account = {'network': network, 'number': '+233${number.replaceAll(' ', '').substring(1)}', 'name': name};
    return _overview(15000);
  }

  @override
  Future<Map<String, dynamic>> requestPayout(int amount) async {
    calls.add('payout $amount');
    return _overview(15000 - amount, payouts: [
      {'reference': 'apx-po-1', 'amount': amount, 'status': 'PENDING', 'network': 'TELECEL', 'number': '+233201234567'},
    ]);
  }

  Map<String, dynamic> _overview(int balance, {List<Map<String, dynamic>> payouts = const []}) =>
      {'account': account, 'balance': balance, 'available': balance, 'minimum': 1000, 'payouts': payouts};
}

void cashOutTests() {
  testWidgets('cash-out asks for a MoMo wallet once, then sends all or part', (tester) async {
    final state = _CashOutState()..me = {'name': 'Ama Mensah', 'phone': '+233201234567'};
    bool? result;
    await tester.pumpWidget(host(state, Builder(builder: (context) {
      return TextButton(onPressed: () async => result = await showCashOutSheet(context), child: const Text('open'));
    })));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // No wallet yet: prefilled from the driver's own name and number.
    expect(find.text('Where should we send your money?'), findsOneWidget);
    expect(find.widgetWithText(TextField, '0201234567'), findsOneWidget);
    await tester.tap(find.text('Telecel Cash'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(state.calls, ['account TELECEL 0201234567 Ama Mensah']);

    expect(find.text('GH₵150'), findsOneWidget);
    expect(find.text('Telecel Cash · 0201234567'), findsOneWidget);
    await tester.tap(find.text('Some of it'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '5');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send to MoMo'));
    await tester.pumpAndSettle();
    expect(find.text('The smallest cash-out is GH₵10'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '60');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send GH₵60 to MoMo'));
    await tester.pumpAndSettle();
    expect(state.calls.last, 'payout 6000');
    expect(find.text('GH₵60 is on its way'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });
}
