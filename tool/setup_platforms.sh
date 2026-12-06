#!/usr/bin/env bash
# Generates the android/ and ios/ folders and adds the permissions and Google Maps key
# this app needs. Run once after cloning:  bash tool/setup_platforms.sh YOUR_MAPS_API_KEY
set -euo pipefail

KEY="${1:-YOUR_GOOGLE_MAPS_API_KEY}"
ORG="com.apexride.driver"

if [ ! -d android ] || [ ! -d ios ]; then
  flutter create . --org "$ORG" --platforms android,ios --project-name "$(grep '^name:' pubspec.yaml | awk '{print $2}')"
fi

MANIFEST=android/app/src/main/AndroidManifest.xml
if ! grep -q "com.google.android.geo.API_KEY" "$MANIFEST"; then
  # Permissions before <application>, Maps key inside it.
  perl -0pi -e 's#<application#<uses-permission android:name="android.permission.INTERNET"/>\n    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>\n    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>\n    <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>\n    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_LOCATION"/>\n    <uses-permission android:name="android.permission.WAKE_LOCK"/>\n    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>\n    <application#' "$MANIFEST"
  perl -0pi -e "s#(<application[^>]*>)#\$1\n        <meta-data android:name=\"com.google.android.geo.API_KEY\" android:value=\"$KEY\"/>#" "$MANIFEST"
  # Allow plain HTTP to a local development API.
  perl -0pi -e 's#<application#<application android:usesCleartextTraffic="true"#' "$MANIFEST"
fi

# Google Maps needs minSdk 21+; geolocator needs compileSdk 34+.
GRADLE=$(ls android/app/build.gradle* | head -1)
perl -pi -e 's/minSdk\s*=\s*flutter\.minSdkVersion/minSdk = 23/; s/minSdkVersion flutter\.minSdkVersion/minSdkVersion 23/' "$GRADLE"

PLIST=ios/Runner/Info.plist
if ! grep -q NSLocationWhenInUseUsageDescription "$PLIST"; then
  perl -0pi -e 's#<dict>#<dict>\n\t<key>NSLocationWhenInUseUsageDescription</key>\n\t<string>Apex Driver uses your location to match you with nearby trips and show passengers where you are.</string>\n\t<key>NSLocationAlwaysAndWhenInUseUsageDescription</key>\n\t<string>Apex Driver shares your location with your passenger while you are online, even when the app is in the background.</string>\n\t<key>UIBackgroundModes</key>\n\t<array><string>location</string></array>#' "$PLIST"
fi

APPDELEGATE=ios/Runner/AppDelegate.swift
if ! grep -q GMSServices "$APPDELEGATE"; then
  perl -0pi -e 's#import UIKit#import UIKit\nimport GoogleMaps#; s#(GeneratedPluginRegistrant.register)#GMSServices.provideAPIKey("'"$KEY"'")\n    $1#' "$APPDELEGATE"
fi

flutter pub get
echo "Done. Run: flutter run --dart-define=API_URL=http://<your-computer-ip>:3000"
