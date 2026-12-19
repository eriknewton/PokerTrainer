#!/bin/sh
# Builds the endgame library for every Apple platform the app runs on and packs the results into
# Solver/PTEndgame.xcframework, which Package.swift links as the binary target "PTEndgame".
# Run from anywhere: sh Solver/endgame/build-xcframework.sh
#
# Failure mode worth knowing: a slice missing from the framework does not fail here; it fails later,
# when Xcode builds for that platform, with "no library for this platform was found".
# The real simulator slice is built only when its Rust target is installed
# (rustup target add aarch64-apple-ios-sim); otherwise the simulator gets a stand-in that refuses
# every request, which looks like "the Strong opponent never calculates" in the simulator only.
set -eu
cd "$(dirname "$0")"
OUT=../PTEndgame.xcframework
LIB=libpt_endgame.a

MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --offline --lib --target aarch64-apple-darwin
IPHONEOS_DEPLOYMENT_TARGET=17.0 cargo build --release --offline --lib --target aarch64-apple-ios
set -- -library "target/aarch64-apple-darwin/release/$LIB" -headers include \
       -library "target/aarch64-apple-ios/release/$LIB" -headers include
if rustup target list --installed | grep -qx aarch64-apple-ios-sim; then
  IPHONEOS_DEPLOYMENT_TARGET=17.0 cargo build --release --offline --lib --target aarch64-apple-ios-sim
  set -- "$@" -library "target/aarch64-apple-ios-sim/release/$LIB" -headers include
else
  # Without the Rust simulator target the simulator gets a stand-in that answers "error" to every
  # request, so the app builds and the Strong opponent plays its ordinary rules there.
  echo "note: aarch64-apple-ios-sim is not installed; the simulator slice is the stand-in, not the real library" >&2
  STUB=target/simulator-stub
  mkdir -p "$STUB"
  xcrun --sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=17.0 -O2 \
    -c simulator-stub/pt_endgame_stub.c -o "$STUB/pt_endgame_stub.o"
  xcrun libtool -static -o "$STUB/$LIB" "$STUB/pt_endgame_stub.o"
  set -- "$@" -library "$STUB/$LIB" -headers include
fi
rm -rf "$OUT"
xcodebuild -create-xcframework "$@" -output "$OUT"
