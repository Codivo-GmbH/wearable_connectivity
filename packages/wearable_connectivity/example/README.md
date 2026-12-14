# wearable_connectivity_example

Flutter app on the iPhone plus a native SwiftUI app on the Apple Watch
(`ios/WatchApp`). Each button and each received item logs one line
(`[example]` on the phone, `[watch]` on the watch).

- `dart run build_runner build` regenerates `lib/proto/greeting.pb.dart` and
  `ios/WatchApp/Generated/greeting.pb.swift` from `lib/proto/greeting.proto`.
- The watch target links `WatchObjectTransfer` from the repository root.
- Signing for a device run: create `ios/Signing.local.xcconfig` (ignored) with
  `DEVELOPMENT_TEAM = <your team id>`. Committed project files keep the team
  empty.
- Queued transfers (user info, files, objects) need a real iPhone and Apple
  Watch; messages and application context also work on a simulator pair.
