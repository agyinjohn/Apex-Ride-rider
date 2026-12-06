# Apex Ride Driver App

Flutter app for Apex Ride drivers and couriers. Talks to [Apex-ride-backend](https://github.com/agyinjohn/Apex-ride-backend).

## Features

- Phone sign-in (numbers registered as passengers cannot sign in here), with resend and clear messages when a session expires or an account is suspended
- Vehicle and licence setup; drivers can go online only after Apex verifies them. The home screen shows exactly what is missing (vehicle, verification, or fees owed)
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

Demo drivers are seeded by the backend (`+233200000001` to `+233200000007`) and are already verified. A new number signs up as an unverified driver; approve it from the admin dashboard.

## Tests

```bash
flutter test                                                        # models and widgets
APEX_API_URL=http://localhost:3000 flutter test test/backend_contract_test.dart
```

The contract test signs in as a seeded driver and a new passenger, then runs a full multi-stop trip and a passenger cancellation through the real backend, parsing every response with the app's own models. The backend must run with `NODE_ENV=development`.

## Production notes

- Background location uses geolocator's built-in Android foreground service and iOS background updates. The setup script adds the permissions (including notifications on Android 13+) and the iOS `location` background mode. Ask drivers to exclude the app from battery optimisation on aggressive Android brands.
- Send offers through FCM push as well, so drivers get them when the app is fully closed.
