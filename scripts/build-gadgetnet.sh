#!/bin/bash
# Builds Native/gadgetnet (iroh, in Rust) into Native/GadgetNetFFI.xcframework
# and regenerates its Swift bindings in Sources/GadgetNet/. Needs Rust with the
# aarch64-apple-ios, aarch64-apple-ios-sim, x86_64-apple-ios (Intel simulators,
# which generic simulator builds include) and aarch64-apple-darwin targets.
# Package.swift links multiplayer only when the xcframework is there; without
# it, rooms answer "multiplayer isn't built into this app".
set -euo pipefail
cd "$(dirname "$0")/../Native/gadgetnet"
ROOT="$(cd ../.. && pwd)"
TARGETS=(aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios aarch64-apple-darwin)
export IPHONEOS_DEPLOYMENT_TARGET=18.0 IPHONESIMULATOR_DEPLOYMENT_TARGET=18.0 MACOSX_DEPLOYMENT_TARGET=15.0
# curve25519-dalek's x86_64 SIMD backend doesn't cross-compile for the simulator.
export CARGO_TARGET_X86_64_APPLE_IOS_RUSTFLAGS='--cfg curve25519_dalek_backend="serial"'
for target in "${TARGETS[@]}"; do
  cargo build --release --lib --target "$target"
done

OUT="$(mktemp -d)"
cargo run --quiet --features bindgen --bin uniffi-bindgen -- \
  --swift-sources --headers --modulemap --module-name gadgetnetFFI \
  --modulemap-filename module.modulemap \
  "target/aarch64-apple-darwin/release/libgadgetnet.a" "$OUT"
mkdir -p "$ROOT/Sources/GadgetNet" "$OUT/headers"
mv "$OUT"/*.swift "$ROOT/Sources/GadgetNet/"
mv "$OUT"/*.h "$OUT/module.modulemap" "$OUT/headers/"

# One simulator library for both architectures.
mkdir -p target/ios-simulator
lipo -create target/aarch64-apple-ios-sim/release/libgadgetnet.a target/x86_64-apple-ios/release/libgadgetnet.a \
  -output target/ios-simulator/libgadgetnet.a

rm -rf ../GadgetNetFFI.xcframework
args=()
for lib in target/aarch64-apple-ios/release target/ios-simulator target/aarch64-apple-darwin/release; do
  args+=(-library "$lib/libgadgetnet.a" -headers "$OUT/headers")
done
xcodebuild -create-xcframework "${args[@]}" -output ../GadgetNetFFI.xcframework
rm -rf "$OUT"
du -sh ../GadgetNetFFI.xcframework/*/libgadgetnet.a

# SwiftPM caches what Package.swift evaluated to, and whether the xcframework
# exists isn't part of that cache's key: drop the cache (it only costs a
# re-evaluation) so the next build links multiplayer.
rm -rf "$HOME/Library/Caches/org.swift.swiftpm/manifests"
