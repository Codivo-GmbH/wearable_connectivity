#!/bin/sh
# Lockstep check: every place that carries the release version must match.
# Usage: tool/check_version.sh [X.Y.Z]   (default: version of wearable_connectivity)
# Run from the repository root. Exit 1 on any mismatch.
set -eu
p=packages
want=${1:-$(sed -n 's/^version: //p' "$p/wearable_connectivity/pubspec.yaml")}
fail=0
check() { # file found
  if [ "$2" != "$want" ]; then echo "mismatch: $1 has '$2', expected '$want'"; fail=1; fi
}
for d in "$p"/*/; do
  check "${d}pubspec.yaml" "$(sed -n 's/^version: //p' "${d}pubspec.yaml")"
  check "${d}CHANGELOG.md" "$(sed -n 's/^## //p' "${d}CHANGELOG.md" | head -1)"
  # Dependencies between the packages: ^X.Y.Z
  for dep in $(sed -n 's/^  wearable_connectivity[a-z_]*: \^//p' "${d}pubspec.yaml"); do
    check "${d}pubspec.yaml (dependency)" "$dep"
  done
done
check "$p/wearable_connectivity_watchos/ios/wearable_connectivity_watchos.podspec" \
  "$(sed -n "s/^ *s.version *= *'\(.*\)'/\1/p" "$p/wearable_connectivity_watchos/ios/wearable_connectivity_watchos.podspec")"
for g in "$p/wearable_connectivity_wearos/wear/build.gradle.kts" "$p/wearable_connectivity_wearos/android/build.gradle.kts"; do
  check "$g" "$(sed -n 's/^version = "\(.*\)"/\1/p' "$g")"
done
snippets=$(grep -ho 'wearable_connectivity: \^[0-9.]*\|checkout v[0-9.]*\|from version [0-9.]*\|wearable-connectivity:[0-9.]*' "$p/wearable_connectivity/README.md" | grep -o '[0-9][0-9.]*[0-9]' || true)
[ -n "$snippets" ] || { echo "no version snippets found in the README (pattern outdated?)"; fail=1; }
for v in $snippets; do
  check "README snippet" "$v"
done
[ "$fail" = 0 ] && echo "version $want everywhere"
exit "$fail"
