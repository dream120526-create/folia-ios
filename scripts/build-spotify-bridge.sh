#!/bin/bash
# Build the librespot C ABI bridge for iOS arm64 (device) on a macOS runner.
# Output: Vendor/SpotifyBridge/{lib,include,Modules/CSpotifyBridge}
# The repo ships no binaries; this script runs in CI and is cached by version.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BRIDGE="$ROOT/native/librespot-bridge"
OUT="$ROOT/Vendor/SpotifyBridge"
TARGET="aarch64-apple-ios"
STATIC_LIB="libfolia_spotify_bridge.a"

if [ -f "$OUT/lib/$STATIC_LIB" ] && [ -f "$OUT/Modules/CSpotifyBridge/module.modulemap" ]; then
  echo "Spotify bridge already present at $OUT, skipping build."
  exit 0
fi

if [ ! -f "$BRIDGE/Cargo.toml" ]; then
  echo "error: bridge Cargo.toml not found at $BRIDGE" >&2
  exit 1
fi

echo "Installing Rust iOS target $TARGET ..."
rustup target add "$TARGET"

echo "Building librespot bridge ($TARGET, release) ..."
cargo build --release --target "$TARGET" --manifest-path "$BRIDGE/Cargo.toml"

mkdir -p "$OUT/lib" "$OUT/include" "$OUT/Modules/CSpotifyBridge"

cp "$BRIDGE/target/$TARGET/release/$STATIC_LIB" "$OUT/lib/"
cp "$BRIDGE/include/folia_spotify.h" "$OUT/include/"

# CSpotifyBridge Swift module: umbrella shim + link directives.
cat > "$OUT/Modules/CSpotifyBridge/shim.h" <<'EOF'
#ifndef CSPOTIFYBRIDGE_SHIM_H
#define CSPOTIFYBRIDGE_SHIM_H
#include "folia_spotify.h"
#endif
EOF

cat > "$OUT/Modules/CSpotifyBridge/module.modulemap" <<'EOF'
module CSpotifyBridge {
  header "shim.h"
  link "folia_spotify_bridge"
  link "Security"
  link "SystemConfiguration"
  export *
}
EOF

echo "Spotify bridge static lib installed:"
ls -la "$OUT/lib"
