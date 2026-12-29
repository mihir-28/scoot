#!/bin/zsh
# Tests Scoot, then updates the copy in Applications and ~/Downloads/Scoot.zip. Stops at the first problem.
setopt pipefail
cd "${0:A:h:h}"
new=build.noindex/Scoot.app app=/Applications/Scoot.app zip=~/Downloads/Scoot.zip
services=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
stop() { echo "Stopped: $1"; exit 1; }

scripts/build.sh > $work/build.log 2>&1 & build=$!
scripts/test.sh > $work/test.log 2>&1 & tests=$!
wait $build || { grep -E '(error|warning):' $work/build.log; stop "it didn't build"; }
wait $tests || { grep -E 'error|FAIL|panicked' $work/test.log; stop "a test failed"; }
defaults delete local.scoot.tests 2>/dev/null
echo "Tests passed ($(grep -c '^ok' $work/test.log) app checks)"
grep -rlaq "$USER" $new && stop "your user name is inside the app"

ditto -c -k --norsrc --noextattr --keepParent $new $work/Scoot.zip && ditto -x -k $work/Scoot.zip $work/check \
  && codesign --verify --deep --strict $work/check/Scoot.app && diff -rq $new $work/check/Scoot.app || stop "the zip is damaged"
mv -f $work/Scoot.zip $zip && echo "Zip updated"
$services -u $work/check/Scoot.app 2>/dev/null; $services -u $PWD/$new 2>/dev/null

if [[ -e $app ]]; then
  [[ $(defaults read $app/Contents/Info CFBundleIdentifier) == local.scoot.app ]] || stop "another app is called Scoot"
  # Never cut off a copy, over USB or Wi-Fi.
  running=$(pgrep -f "^$app/Contents/MacOS" | paste -sd, -)
  if [[ -n $running ]]; then
    lsof -p $running 2>/dev/null | grep -qE '\.(mtp|scoot)-.*\.partial' && stop "a copy is running, so the app was not updated"
    osascript -e 'tell application id "local.scoot.app" to quit' >/dev/null
    for i in {1..40}; do pgrep -f "^$app/Contents/MacOS" >/dev/null || break; sleep 0.25; done
    pgrep -f "^$app/Contents/MacOS" >/dev/null && stop "Scoot is still open, so the app was not updated"
  fi
  rm -rf $app
fi
ditto $new $app && codesign --verify --deep --strict $app && diff -rq $new $app || stop "the app didn't copy properly"
$services -f $app
echo "App updated"
open $app
