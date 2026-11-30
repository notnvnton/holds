#!/bin/zsh
# Holds for the Mac: build in Release and install into /Applications, without
# opening Xcode. The same steps as "Building and installing the beta (Mac)" in the plan:
# archive, copy the app out of the archive (as Distribute App > Copy App does),
# keep the installed app as backups/Holds-before-beta.app, start the new one.
#
#   zsh ~/dev/holds/tools/install-mac.sh          build number +1, version from the project
#   zsh ~/dev/holds/tools/install-mac.sh 0.5      the same, with version 0.5
#
# Rollback, as in the plan:
#   rm -rf /Applications/Holds.app && ditto ~/dev/holds/backups/Holds-before-beta.app /Applications/Holds.app && open /Applications/Holds.app

set -euo pipefail

ROOT="$HOME/dev/holds"
PROJECT="$ROOT/Holds/Holds.xcodeproj"
APP="/Applications/Holds.app"
BACKUP="$ROOT/backups/Holds-before-beta.app"
# Outside ~/dev, so no build files end up next to the code.
WORK="$HOME/Library/Caches/holds-install"
VERSION="${1:-}"

# xcodebuild must come from Xcode itself, not from the Command Line Tools.
if [[ "$(xcode-select -p)" != *Xcode*.app* ]]; then
  echo "xcodebuild points to $(xcode-select -p)."
  echo "Run once: sudo xcode-select -s /Applications/Xcode.app"
  exit 1
fi

# One more than the installed app's build number, and never below the
# project's own (build 6R): TestFlight takes that one, so both stay in step.
current=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist" 2>/dev/null || echo 0)
[[ "$current" == <-> ]] || current=0
project=$(grep -m1 -o '"CURRENT_PROJECT_VERSION": "[0-9]*"' "$PROJECT/project.xcproj" | grep -o '[0-9]*"$' | tr -d '"' || true)
[[ "$project" == <-> ]] || project=0
next=$((current + 1))
(( project > next )) && next=$project
settings=(CURRENT_PROJECT_VERSION="$next")
[[ -n "$VERSION" ]] && settings+=(MARKETING_VERSION="$VERSION")

# -allowProvisioningUpdates: since build 6G Holds uses iCloud key-value, which
# needs a provisioning profile. Xcode fetches or renews it with the account
# signed in under Xcode > Settings > Accounts.
echo "1/4 Building Holds, build $next (this takes a minute or two)…"
rm -rf "$WORK"
mkdir -p "$WORK"
if ! xcodebuild -project "$PROJECT" -scheme Holds -configuration Release \
    -archivePath "$WORK/Holds.xcarchive" -derivedDataPath "$WORK/DerivedData" \
    -allowProvisioningUpdates \
    "${settings[@]}" archive > "$WORK/build.log" 2>&1; then
  echo "Build failed. The errors:"
  grep -E "error:" "$WORK/build.log" | head -20 || true
  echo "Full log: $WORK/build.log"
  exit 1
fi

NEW="$WORK/Holds.xcarchive/Products/Applications/Holds.app"
if [[ ! -d "$NEW" ]]; then
  echo "The archive has no Holds.app. Log: $WORK/build.log"
  exit 1
fi

echo "2/4 Stopping Holds…"
killall Holds 2>/dev/null || true
sleep 2
if pgrep -x Holds > /dev/null; then
  echo "Holds is still running. Stop it in Xcode (the stop button) and run this again."
  exit 1
fi

echo "3/4 Installing, the old app goes to backups…"
mkdir -p "$ROOT/backups"
rm -rf "$BACKUP"
[[ -d "$APP" ]] && mv "$APP" "$BACKUP"
ditto "$NEW" "$APP"

echo "4/4 Starting Holds…"
open "$APP"
killall Dock 2>/dev/null || true

installed=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
build=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist")
echo "Done: Holds $installed ($build) in /Applications."
