# Apex Ride Driver App

Flutter app for Apex Ride drivers and couriers. Talks to [Apex-ride-backend](https://github.com/agyinjohn/Apex-ride-backend).

## Features

- Phone sign-in (numbers registered as passengers cannot sign in here)
- Vehicle and licence setup; drivers can go online only after Apex verifies them
- Go online / offline, with GPS streamed every 10 m of movement plus a 4-second heartbeat
- Trip offers with a 15-second countdown: fare, distance to pickup, trip distance, payment method, passenger rating
- Trip flow: navigate to pickup, "I have arrived" (checked against GPS on the server), start with the passenger's 4-digit PIN, complete
- Turn-by-turn through Google Maps, masked calling, cancel before pickup
- Trip summary showing cash to collect, the Apex fee and your earnings
- Earnings: today's trips, fares, fees and net, plus a wallet statement (a negative balance means fees owed from cash trips)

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

## Production notes

- Keep location running in the background with a foreground service (Android) and the `location` background mode (iOS). The setup script adds the permissions; use a package such as `flutter_background_service` to run the stream.
- Send offers through FCM push as well, so drivers get them when the app is closed.
