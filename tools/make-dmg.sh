#!/bin/zsh
# Holds beta for Mac as a notarized DMG (build D2, 2026-11-28). The same path
# Shlinkly has shipped with since 2.1 (Obsidian, "Shlinkly - Phase 6 Backlog",
# release steps 4–6), as one script.
#
# Before, in Xcode: scheme Holds → My Mac → Product → Archive → Organizer →
# Distribute App → Custom → Direct Distribution → Export (into Downloads).
#
# Then: zsh ~/dev/holds/tools/make-dmg.sh "<exported folder>/Holds.app"
#
# What it does: checks the app, has Apple notarize it and staples the ticket,
# puts it into a disk image with a link to Applications, signs the image with
# the same Developer ID, has Apple notarize the image, staples it and checks
# both the way Gatekeeper does.
#
# Notary profile: "notary-shlinkly" from the keychain, the one Shlinkly uses
# (it belongs to the Apple ID and the team, not to an app). Another one:
# NOTARY_PROFILE=<name> zsh make-dmg.sh …
#
# Result: ~/dev/holds/build/dmg/Holds-<version>-<build>.dmg and a copy named
# Holds.dmg, the stable name for a download link. build/ is not in git.
#
# Release 1.0 (12), step 8: signs Holds.dmg for Sparkle with the Holds key in
# the keychain (generate_keys --account de.ahodge.Holds) and writes
# ~/dev/website/Website/holds-appcast.xml for this version. The appcast points
# at the GitHub release v<version>, asset Holds.dmg: upload that file there,
# then put the appcast on ahodge.de. Apps already installed find it there.

set -euo pipefail

APP="${1:-}"
PROFILE="${NOTARY_PROFILE:-notary-shlinkly}"
OUT="$HOME/dev/holds/build/dmg"

step() { print -P "%B$1%b" }
fail() { print -P "%F{red}%BStopped:%b $1%f"; exit 1 }

[[ -n "$APP" && -d "$APP" && "$APP" == *.app ]] || fail "give the path to the exported Holds.app, for example: zsh ~/dev/holds/tools/make-dmg.sh ~/Downloads/Holds\\ 2026-11-28\\ 18-30-00/Holds.app"

plist="$APP/Contents/Info.plist"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$plist")
build=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$plist")
name="Holds-$version-$build"

step "1/8 Checking Holds.app $version ($build)"
codesign --verify --deep --strict "$APP" || fail "the app's signature is broken."
# Read once, then search the text: a pipe into grep -q ends codesign early,
# and with pipefail that counts as a failure even when the line was found.
info=$(codesign -dvv "$APP" 2>&1)
authority=$(grep -m1 '^Authority=' <<< "$info" || true)
flags=$(grep -m1 'flags=' <<< "$info" || true)
print "   $authority"
print "   ${flags#*flags=}"
[[ "$authority" == *"Developer ID Application"* ]] || fail "Holds.app is not signed with Developer ID. Export it with Custom → Direct Distribution."
[[ "$flags" == *runtime* ]] || fail "Holds.app has no hardened runtime; Apple won't notarize it."
identity=${authority#Authority=}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

step "2/8 Apple notarizes the app (a few minutes)"
ditto -c -k --keepParent "$APP" "$work/Holds.zip"
xcrun notarytool submit "$work/Holds.zip" --keychain-profile "$PROFILE" --wait \
  || fail "the app was not notarized. Log: xcrun notarytool log <id> --keychain-profile $PROFILE"
xcrun stapler staple "$APP" >/dev/null

step "3/8 Building the disk image"
mkdir -p "$OUT" "$work/stage"
dmg="$OUT/$name.dmg"
rm -f "$dmg"
ditto "$APP" "$work/stage/Holds.app"
if command -v create-dmg >/dev/null; then
  create-dmg --volname "Holds" --window-size 540 320 --icon-size 96 \
    --icon "Holds.app" 140 150 --app-drop-link 400 150 --no-internet-enable \
    "$dmg" "$work/stage" >/dev/null
else
  ln -s /Applications "$work/stage/Applications"
  hdiutil create -volname "Holds" -srcfolder "$work/stage" -ov -format UDZO "$dmg" >/dev/null
fi

step "4/8 Signing it with $identity"
codesign --force --sign "$identity" --timestamp -i de.ahodge.Holds.dmg "$dmg"

step "5/8 Apple notarizes the disk image"
xcrun notarytool submit "$dmg" --keychain-profile "$PROFILE" --wait \
  || fail "the disk image was not notarized. Log: xcrun notarytool log <id> --keychain-profile $PROFILE"

step "6/8 Stapling the ticket"
xcrun stapler staple "$dmg" >/dev/null

step "7/8 Checking both as Gatekeeper would"
spctl --assess --type execute -vv "$APP" 2>&1 | sed 's/^/   /'
spctl --assess --type open --context context:primary-signature -vv "$dmg" 2>&1 | sed 's/^/   /'
cp -f "$dmg" "$OUT/Holds.dmg"

step "8/8 Signing Holds.dmg for updates and writing the appcast"
sign=$(find "$HOME/Library/Developer/Xcode/DerivedData" -path "*artifacts/sparkle/Sparkle/bin/sign_update" 2>/dev/null | head -1)
[[ -x "$sign" ]] || fail "sign_update not found. Build the Holds scheme in Xcode once, so Sparkle is downloaded."
attrs=$("$sign" --account de.ahodge.Holds "$OUT/Holds.dmg") || fail "sign_update could not sign. Is the Holds key in the keychain?"
[[ "$attrs" == *'sparkle:edSignature="'*'length="'* ]] || fail "sign_update gave no signature: $attrs"
minos=$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' "$plist" 2>/dev/null || print "14.6")
appcast="$HOME/dev/website/Website/holds-appcast.xml"
cat > "$appcast" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Holds</title>
    <link>https://ahodge.de/holds</link>
    <item>
      <title>Holds $version</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minos</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/notnvnton/holds/releases/download/v$version/Holds.dmg" $attrs type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML
print "   Appcast: $appcast"
print "   Upload $OUT/Holds.dmg to the GitHub release v$version, then the appcast to ahodge.de."

print ""
print -P "%BDone:%b $dmg"
print "Also as $OUT/Holds.dmg"
