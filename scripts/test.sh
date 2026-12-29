#!/bin/zsh
setopt extendedglob
# Runs every test: the engine's, and the app's own code against a pretend phone.
# scripts/test.sh engine or scripts/test.sh app runs only one of the two.
cd "${0:A:h:h}"
export PATH="$HOME/.cargo/bin:$PATH"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
[[ -d $sdk ]] || sdk=$(xcrun --show-sdk-path)
engine() { (cd engine && cargo test --quiet --features virtual-device) }
app() (
  set -e
  swiftc -j $(sysctl -n hw.ncpu) -swift-version 5 -default-isolation MainActor -target arm64-apple-macos26.0 -sdk $sdk \
    app/Tests/*.swift app/Sources/**/^App.swift(.) -o $work/apptest & swift=$!
  cargo build --release --quiet --manifest-path engine/Cargo.toml --target-dir engine/target/pretend --features virtual-device
  cp engine/target/pretend/release/mtp-engine $work/
  wait $swift
  mkdir $work/phone
  MTP_PRETEND_PHONE=$work/phone $work/apptest
)
case $1 in
  engine|app) $1; exit ;;
  "") ;;
  *) echo "Usage: scripts/test.sh [engine|app]"; exit 2 ;;
esac
engine > $work/engine.log 2>&1 & engine=$!
app; app=$?
wait $engine; result=$?
cat $work/engine.log
exit $(( app || result ))
