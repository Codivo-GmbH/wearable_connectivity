# wearable_connectivity_example

- iOS: Flutter app on the iPhone plus a native SwiftUI app on the Apple Watch
  (`ios/WatchApp`).
- Android: the same Flutter app runs on the phone and on the Wear OS watch.
  Instead of the Flutter app, the watch can run the native Kotlin app in
  `wear_native` (own Gradle build: `cd wear_native && ./gradlew installDebug`).
  Both use the applicationId `de.codivo.wearableconnectivity.example`, so only
  one of them can be installed on the watch at a time.

Each button and each received item logs one line (`[example]` in the Flutter
app, `[watch]` in the native watch apps).

- `dart run build_runner build` regenerates `lib/proto/greeting.pb.dart` and
  `ios/WatchApp/Generated/greeting.pb.swift` from `lib/proto/greeting.proto`.
  The Java lite class of `wear_native` is generated once by hand (command in
  its header).
- The watch target links `WearableConnectivityKit` from the repository root;
  the watch app uses only that service.
- Signing for a device run: create `ios/Signing.local.xcconfig` (ignored) with
  `DEVELOPMENT_TEAM = <your team id>`. Committed project files keep the team
  empty.
- Queued transfers (user info, files, objects) need a real iPhone and Apple
  Watch; messages and application context also work on a simulator pair.
