# watch_object_builder

`build_runner` builder for typed object transfer with
[wearable_connectivity](https://pub.dev/packages/wearable_connectivity): generates the Dart classes (Flutter
app) and the Swift types (native Apple Watch app) from one `.proto` file.

## Options (`build.yaml`)

| Option      | Default        | Meaning                                                        |
|-------------|----------------|----------------------------------------------------------------|
| `proto_dir` | `lib/proto`    | Folder with the `.proto` files; the `.pb.dart` files go here. Must be a build source (e.g. under `lib/`). |
| `swift_out` | = `proto_dir`  | Folder for the `.pb.swift` files that the watch target compiles. Must be inside the package the builder runs in. |

Subfolders are kept: `lib/proto/a/b.proto` → `<swift_out>/a/b.pb.swift`.

## Tools

No `protoc` installation is needed. On the first run the builder builds `protoc` and
`protoc-gen-swift` from swift-protobuf source with `swift build` (about a minute,
needs network once) and caches them in
`~/Library/Caches/watch_object_builder/swift-protobuf-<version>/bin` (about 10 MB).
The Dart code is generated in-process with `protoc_plugin`.

Requirements: macOS with Xcode 26+ (Swift 6.2).

## Limits

- One self-contained `.proto` per class: no `import` of other `.proto` files, no
  well-known types (`google/protobuf/*.proto`).
- `service` definitions are ignored.
