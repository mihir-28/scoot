#!/bin/zsh
setopt extendedglob
# Runs every test: the engine's, and the app's own code against a pretend phone.
cd "${0:A:h}"
export PATH="$HOME/.cargo/bin:$PATH"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
[[ -d $sdk ]] || sdk=$(xcrun --show-sdk-path)
(cd engine && cargo test --quiet --features virtual-device) > $work/engine.log 2>&1 &
engine=$!
(
  set -e
  cargo build --release --quiet --manifest-path engine/Cargo.toml --target-dir engine/target/pretend --features virtual-device
  cp engine/target/pretend/release/mtp-engine $work/
  swiftc -swift-version 5 -default-isolation MainActor -target arm64-apple-macos26.0 -sdk $sdk \
    app/Tests/*.swift app/Sources/^App.swift -o $work/apptest
  mkdir $work/phone
  MTP_PRETEND_PHONE=$work/phone $work/apptest
)
app=$?
wait $engine; result=$?
cat $work/engine.log
exit $(( app || result ))
