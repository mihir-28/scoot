#!/bin/zsh
# Builds Scoot.app into build.noindex/, a name Spotlight skips, so search shows only the installed app. Use --pretend for a copy with a pretend phone, for testing.
set -e
cd "${0:A:h:h}"
export PATH="$HOME/.cargo/bin:$PATH"
name="Scoot"; features=(); target=engine/target
if [[ "$1" == --pretend ]]; then name="Scoot (Pretend)"; features=(--features virtual-device); target=engine/target/pretend; fi

# The 26.5 SDK builds SwiftUI without needing the full Xcode.
sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
[[ -d $sdk ]] || sdk=$(xcrun --show-sdk-path)
app="build.noindex/$name.app/Contents"
rm -rf "build.noindex/$name.app"; mkdir -p "$app/MacOS" "$app/Resources"

# Keep this Mac's user name and folders out of the program.
RUSTFLAGS="--remap-path-prefix=$HOME=/build" cargo build --release --quiet --manifest-path engine/Cargo.toml --target-dir $target $features &
engine=$!
swiftc -O -whole-module-optimization -num-threads $(sysctl -n hw.ncpu) -parse-as-library -swift-version 5 -default-isolation MainActor \
  -target arm64-apple-macos26.0 -sdk $sdk app/Sources/**/*.swift -o "$app/MacOS/Scoot"
wait $engine

cp $target/release/mtp-engine "$app/MacOS/"
cp app/Resources/Info.plist "$app/"
[[ "$1" == --pretend ]] && plutil -replace CFBundleIdentifier -string local.scoot.pretend "$app/Info.plist"
scripts/licenses.sh "$app/Resources/Licenses.txt"
cp app/Resources/AppIcon.icns app/Resources/Assets.car "$app/Resources/"
codesign --force --sign - "$app/MacOS/mtp-engine"
codesign --force --sign - "build.noindex/$name.app"
echo "Built build.noindex/$name.app"
