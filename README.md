# Apex Ride Driver App

Flutter app for Apex Ride drivers and couriers. Talks to [Apex-ride-backend](https://github.com/agyinjohn/Apex-ride-backend).

## Features

- Phone sign-in (numbers registered as passengers cannot sign in here), with resend and clear messages when a session expires or an account is suspended
- Vehicle and licence setup; drivers can go online only after Apex verifies them. The home screen shows exactly what is missing (vehicle, documents, verification, or fees owed)
- Documents: photo of the licence, Ghana Card, vehicle registration, roadworthy and insurance (with expiry dates) and a profile photo, taken with the camera or chosen from the gallery. Each shows whether it is being checked, approved, rejected (with the reason) or expiring soon. Approval of the last one lets the driver go online; an expired document takes them offline until they upload the renewed one
- Go online / offline, with GPS streamed every 10 m of movement plus a 4-second heartbeat. Location keeps flowing with the screen off (foreground service on Android, background location on iOS)
- Picks up where it left off after an app restart: an online driver or a trip in progress resumes GPS automatically
- Trip offers with a 15-second countdown, sound and vibration: fare, passenger name and rating, stops, distance and time, payment method
- Trip flow: navigate to pickup, "I have arrived" (checked against GPS on the server), start with the passenger's 4-digit PIN, "Arrived at stop" for each extra stop, complete (with a warning if you are far from the drop-off)
- Route and all stops drawn on the map; turn-by-turn through Google Maps with remaining stops as waypoints
- Masked calling, emergency alert (SOS), cancel before pickup
- Clear messages when a trip ends without you: passenger cancelled, Apex support ended it, or it was reassigned because your phone lost contact
- Reconnects on its own and catches up on anything missed while offline
- Trip summary showing cash to collect, the Apex fee and your earnings
- Earnings: today and the last 7 days, recent trips, and a wallet statement. A negative balance means fees owed from cash trips, shown against the limit at which trips pause
- Pay Apex fees by MoMo or card (Paystack): all of it or part, with a note when a part payment is not enough to go online again. The balance updates as soon as the payment is confirmed
- Cash out earnings from Wallet and MoMo trips to an MTN, Telecel or AirtelTigo MoMo wallet (Paystack Transfers): all or part, from GH₵10. A cash-out that fails comes back to the balance, with a notification either way
- Push notifications for trip requests (ringing, high priority), cancellations, reassignments and payments. Opening the app from a trip request shows it with the time left to accept

## How it fits together

`DriverState` (a `ChangeNotifier`) holds the API client, the socket connection, online status, the latest GPS position, the current offer and the active trip.

```
GPS stream ──> DriverState ──socket "driver:location"──> API ──> Redis GEO (dispatch pool)
                    ▲                                         └──> passenger app (live car)
  "trip:offer" ─────┘  ──> offer sheet ──> POST /trips/:id/accept
  "trip:updated" ───┘  ──> trip screen  ──> arrive / start (PIN) / complete
```

If the socket drops, location falls back to `POST /drivers/me/location`.

## Run it

```bash
bash tool/setup_platforms.sh YOUR_MAPS_API_KEY
flutter run --dart-define=API_URL=http://10.0.2.2:3000        # Android emulator
```

Demo drivers are seeded by the backend (`+233200000001` to `+233200000007`) and are already verified. A new number signs up as an unverified driver: upload the documents in the app, then approve them on the admin site's Verification page.

## Push notifications

Optional. Without these settings the app works as before and gets offers only while it is open.

1. In the [Firebase console](https://console.firebase.google.com), create a project (one for both apps is fine) and add an Android app with package `com.apexride.driver.apex_ride_driver` and an iOS app with that bundle ID.
2. From each app's settings, copy the values into `--dart-define`s. No Firebase file goes into the repository:

```bash
flutter run \
  --dart-define=API_URL=https://api.example.com \
  --dart-define=FIREBASE_PROJECT_ID=your-project \
  --dart-define=FIREBASE_SENDER_ID=123456789012 \
  --dart-define=FIREBASE_ANDROID_API_KEY=... --dart-define=FIREBASE_ANDROID_APP_ID=1:123456789012:android:... \
  --dart-define=FIREBASE_IOS_API_KEY=...     --dart-define=FIREBASE_IOS_APP_ID=1:123456789012:ios:...
```

3. iOS only: upload an APNs key in Firebase (Project settings, Cloud Messaging) and turn on Push Notifications in Xcode (Runner, Signing & Capabilities). The setup script already adds the `remote-notification` background mode.
4. Give the backend the project's service account (`FCM_SERVICE_ACCOUNT`, see the backend README).

After sign-in the app asks for notification permission and registers with `POST /me/devices`; signing out removes it. On Android the setup script creates three channels: Trip requests and Trip updates (high importance) and Payments and account. Drivers can change each one in system settings.

## Tests

```bash
flutter test                                                        # models and widgets
APEX_API_URL=http://localhost:3000 flutter test test/backend_contract_test.dart
```

The contract test signs in as a seeded driver and a new passenger, then runs a full multi-stop trip and a passenger cancellation through the real backend, parsing every response with the app's own models. The backend must run with `NODE_ENV=development`.

## Production notes

- Background location uses geolocator's built-in Android foreground service and iOS background updates. The setup script adds the permissions (including notifications on Android 13+) and the iOS `location` background mode. Ask drivers to exclude the app from battery optimisation on aggressive Android brands.
- Cash-outs need Transfers turned on in Paystack with the transfer OTP off; see the backend README.
- Paystack checkout opens in an in-app browser. For MoMo the driver approves a prompt on their phone; the sheet checks the payment every few seconds and the server also learns of it from Paystack's webhook.
