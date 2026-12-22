# Flutter stock client

Flutter and BLoC Cubit pilot source for a connected manager or worker. Register and manage staff on the web. Use email and password or the separate demo pass mode, switch workspaces and sign out from the app. View free and reserved units, submit positive whole-unit production, and review orders. Use the web pilot for reservations. Passes and pending retries are in memory only. Verify the balance after an interrupted session. Durable encrypted offline storage and native release signing are pending.

From this directory run flutter pub get, flutter analyze and flutter test. To generate a local native host without changing this source tree, run the following from a checkout on a Flutter workstation.

```sh
flutter create --platforms=android,ios --project-name ifarm ../local_mobile
cp pubspec.yaml ../local_mobile/
cp lib/main.dart ../local_mobile/lib/
cd ../local_mobile
flutter pub get
flutter run --dart-define=API_URL=https://your-verified-test-api.example
```

Use a test API reachable by the device. Do not embed access passes in builds. Native application identifiers and certificates must be configured before distribution.
