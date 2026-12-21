#!/bin/zsh
# The App Store flavour of the release (mac4DSTEM#121): archive with automatic signing, export a signed installer
# package with ExportOptions-AppStore.plist, then check what is inside it. Uploads nothing; tools/release.sh --store
# --upload does that as its own step.
#
#   tools/release/build-app-store.sh <out-dir>
#
# Needs Xcode signed in to Paul's Apple ID (team 3B8SMSSAX4): -allowProvisioningUpdates lets Xcode create the
# "Apple Distribution" and "Mac Installer Distribution" certificates and the App Store profiles on first use.
# The build number comes from the version: 5.6.0 is 5060000 (major, two digits minor, two digits patch, 00), so each release's
# is higher than the last, which App Store Connect requires. A second upload of the same version needs a higher one:
# STORE_BUILD_NUMBER=5060001 (#547).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$(dirname "$0")/../lib/developer-dir.sh"
resolve_mac4dstem_developer_dir
. "$(dirname "$0")/../lib/release-arch.sh"

OUT="${1:?usage: build-app-store.sh <out-dir>}"
TEAM="${DEVELOPMENT_TEAM:-3B8SMSSAX4}"
ARCHIVE="$OUT/mac4DSTEM-store.xcarchive"
EXPORT="$OUT/store"
mkdir -p "$OUT"
rm -rf "$ARCHIVE" "$EXPORT"

VERSION="$(sed -n 's/^MARKETING_VERSION = //p' "$ROOT/Config/Version.xcconfig")"
[[ "$VERSION" =~ '^([0-9]+)\.([0-9]{1,2})\.([0-9]{1,2})$' ]] \
  || { echo "FAIL: MARKETING_VERSION '$VERSION' in Config/Version.xcconfig is not major.minor.patch" >&2; exit 1; }
BUILD_NUMBER="${STORE_BUILD_NUMBER:-$(( match[1] * 1000000 + match[2] * 10000 + match[3] * 100 ))}"
echo "store build number: $VERSION ($BUILD_NUMBER)"

# MACEM_STORE_BUILD=YES is the one switch the store build flips: the Sparkle updater (#122) compiles only when it is
# not set, because the App Store refuses an app that updates itself.
xcodebuild archive \
  -project "$ROOT/FourDSTEMStudio.xcodeproj" -scheme FourDSTEMStudio \
  -configuration Release -destination "$MAC4DSTEM_RELEASE_DESTINATION" \
  -archivePath "$ARCHIVE" \
  "$MAC4DSTEM_ARCH_PIN" \
  -allowProvisioningUpdates \
  CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM="$TEAM" \
  MACEM_STORE_BUILD=YES \
  "CURRENT_PROJECT_VERSION=$BUILD_NUMBER"

xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$EXPORT" \
  -exportOptionsPlist "$ROOT/tools/release/ExportOptions-AppStore.plist" \
  -allowProvisioningUpdates

PKG="$(print -l "$EXPORT"/*.pkg(N) | head -1)"
[[ -f "$PKG" ]] || { echo "FAIL: the export wrote no .pkg to $EXPORT" >&2; exit 1; }

# What App Review checks first, checked here on the product, not on the settings.
pkgutil --check-signature "$PKG" | grep -q "Installer Distribution\|3rd Party Mac Developer Installer" \
  || { echo "FAIL: $PKG is not signed with an installer distribution certificate" >&2; exit 1; }
# The store build is named "4DSTEM Studio" (Config/Version.xcconfig MACEM_APP_NAME_YES): App Review refuses "Mac" in an app's
# name (guideline 5.2.5). Read the name from there, then check the product carries it, under the unchanged bundle identifier.
STORE_NAME="$(sed -n 's/^MACEM_APP_NAME_YES = //p' "$ROOT/Config/Version.xcconfig")"
[[ -n "$STORE_NAME" ]] || { echo "FAIL: Config/Version.xcconfig sets no MACEM_APP_NAME_YES" >&2; exit 1; }
APP="$ARCHIVE/Products/Applications/$STORE_NAME.app"
EXE="$APP/Contents/MacOS/$STORE_NAME"
[[ -x "$EXE" ]] || { echo "FAIL: the archive holds no $STORE_NAME.app with its executable" >&2; exit 1; }
for key in CFBundleName CFBundleDisplayName; do
  name="$(/usr/libexec/PlistBuddy -c "Print :$key" "$APP/Contents/Info.plist" 2>/dev/null)"
  [[ "$name" == "$STORE_NAME" ]] || { echo "FAIL: the store app's $key is '$name', not '$STORE_NAME'" >&2; exit 1; }
  [[ "${name:l}" != *mac* ]] || { echo "FAIL: the store app's $key '$name' contains \"mac\" (guideline 5.2.5)" >&2; exit 1; }
done
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")" == com.mac4dstem.mac4DSTEM ]] \
  || { echo "FAIL: the store app's bundle identifier changed; App Store updates need com.mac4dstem.mac4DSTEM" >&2; exit 1; }
assert_mac4dstem_bundle_arm64_only "$APP"
codesign -d --entitlements :- "$APP" > "$OUT/store-entitlements.plist" 2>/dev/null
[[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.app-sandbox' "$OUT/store-entitlements.plist" 2>/dev/null)" == true ]] \
  || { echo "FAIL: the store app is not sandboxed" >&2; exit 1; }
if /usr/libexec/PlistBuddy -c 'Print :com.apple.security.get-task-allow' "$OUT/store-entitlements.plist" >/dev/null 2>&1; then
  echo "FAIL: the store app contains get-task-allow" >&2; exit 1
fi
for bundle in "$APP" "$APP"/Contents/PlugIns/*.appex(N) "$APP"/Contents/XPCServices/*.xpc(N); do
  [[ -f "$bundle/Contents/Resources/PrivacyInfo.xcprivacy" ]] || { echo "FAIL: no privacy manifest in ${bundle:t}" >&2; exit 1; }
done
[[ "$(/usr/libexec/PlistBuddy -c 'Print :ITSAppUsesNonExemptEncryption' "$APP/Contents/Info.plist" 2>/dev/null)" == false ]] \
  || { echo "FAIL: Info.plist does not answer the export-compliance question" >&2; exit 1; }
[[ ! -d "$APP/Contents/Frameworks/Sparkle.framework" ]] || { echo "FAIL: Sparkle is in the store build" >&2; exit 1; }
# Nor any trace of it: no load command or symbol in the executable, no feed in Info.plist, no installer exception.
if otool -L "$EXE" | grep -i sparkle >/dev/null || nm -u "$EXE" | grep -E '_OBJC_CLASS_\$_SPU|Sparkle' >/dev/null; then
  echo "FAIL: the store executable links Sparkle" >&2; exit 1
fi
# The store build drops unused load commands (-dead_strip_dylibs); the HDF5 frameworks are kept as needed, so it links what
# the download links, Sparkle aside.
for library in FormatoLibHDF5 FormatoLibSZ FormatoLibAEC; do
  otool -L "$EXE" | grep "@rpath/$library.framework" >/dev/null \
    || { echo "FAIL: the store executable lost its $library load command" >&2; exit 1; }
done
! /usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$APP/Contents/Info.plist" >/dev/null 2>&1 \
  || { echo "FAIL: the store build's Info.plist names an update feed (it read Info-Direct.plist)" >&2; exit 1; }
if grep -q 'temporary-exception' "$OUT/store-entitlements.plist"; then
  echo "FAIL: the store build carries a temporary entitlement exception (it read FourDSTEMStudio-Direct.entitlements)" >&2; exit 1
fi

echo "$PKG"
