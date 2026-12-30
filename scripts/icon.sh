#!/bin/zsh
# Compiles app/Resources/AppIcon.icon into the Assets.car that ships with the app. It needs the full Xcode, unlike building
# Scoot, so the result is kept in the repository. Run it after changing the icon. Icon Composer, part of Xcode, opens the icon.
set -e
cd "${0:A:h:h}"
xcrun --find actool >/dev/null 2>&1 || { echo "This needs the full Xcode, not just the Command Line Tools."; exit 1; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
xcrun actool app/Resources/AppIcon.icon --compile $work --app-icon AppIcon --platform macosx --target-device mac \
  --minimum-deployment-target 26.0 --output-partial-info-plist $work/partial.plist --output-format human-readable-text --errors --warnings
cp $work/Assets.car app/Resources/
echo "Compiled app/Resources/Assets.car"
