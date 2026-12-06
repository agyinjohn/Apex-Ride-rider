import 'package:apex_ride_driver/screens/documents_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a rejected or expired document needs action; one being checked does not', () {
    DriverDocument doc(String status) => DriverDocument.fromJson({
          'type': 'GHANA_CARD', 'label': 'Ghana Card', 'needsExpiry': true, 'status': status,
          'expiresAt': '2027-06-01T00:00:00.000Z', 'expiresSoon': false, 'rejectReason': 'Blurry', 'mime': 'image/png',
        });
    expect(doc('REJECTED').needsAction, isTrue);
    expect(doc('EXPIRED').needsAction, isTrue);
    expect(doc('MISSING').needsAction, isTrue);
    expect(doc('PENDING').needsAction, isFalse);
    expect(doc('APPROVED').needsAction, isFalse);
    expect(doc('APPROVED').expiresAt!.year, 2027);
    expect(doc('PENDING').hint, contains('Ghana Card'));
  });
}
