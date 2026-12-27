#!/bin/zsh
# Builds CoolCharge.app with Sparkle embedded and ad-hoc signed.
#
# Optional overrides, for local update tests only (Resources/Info.plist is not edited):
#   COOLCHARGE_VERSION     CFBundleShortVersionString
#   COOLCHARGE_BUILD       CFBundleVersion
#   COOLCHARGE_FEED_URL    SUFeedURL
#   COOLCHARGE_PUBLIC_KEY  SUPublicEDKey
set -euo pipefail

project_dir="${0:A:h:h}"
app_dir="$project_dir/CoolCharge.app"
cache_root="${TMPDIR:-/tmp}/coolcharge-build-cache"

cd "$project_dir"
zsh "$project_dir/Scripts/generate-icon.sh"
mkdir -p "$cache_root/clang" "$cache_root/swiftpm"
export CLANG_MODULE_CACHE_PATH="$cache_root/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$cache_root/swiftpm"
build_args=(-c release --disable-sandbox --only-use-versions-from-resolved-file)
swift build $build_args -Xswiftc -gnone
bin_dir="$(swift build $build_args -Xswiftc -gnone --show-bin-path)"

# Start from an empty bundle so nothing from an earlier build gets signed or shipped.
rm -rf "$app_dir"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources" "$app_dir/Contents/Frameworks" "$app_dir/Contents/Helpers"
executable="$app_dir/Contents/MacOS/CoolCharge"
plist="$app_dir/Contents/Info.plist"
framework="$app_dir/Contents/Frameworks/Sparkle.framework"

cp "$bin_dir/CoolCharge" "$executable"
cp "$bin_dir/CoolChargeFan" "$app_dir/Contents/Helpers/CoolChargeFan"
# ditto keeps the framework's symlinks; a plain copy would break its signature.
ditto "$bin_dir/Sparkle.framework" "$framework"
if ! otool -l "$executable" | grep -F "path @executable_path/../Frameworks " >/dev/null; then
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$executable"
fi

cp "$project_dir/Resources/Info.plist" "$plist"
override() {
  if [[ -n "$2" ]]; then
    plutil -replace "$1" -string "$2" "$plist"
  fi
}
override CFBundleShortVersionString "${COOLCHARGE_VERSION:-}"
override CFBundleVersion "${COOLCHARGE_BUILD:-}"
override SUFeedURL "${COOLCHARGE_FEED_URL:-}"
override SUPublicEDKey "${COOLCHARGE_PUBLIC_KEY:-}"

xcrun actool \
  "$project_dir/Resources/Assets.xcassets" \
  --compile "$app_dir/Contents/Resources" \
  --platform macosx \
  --minimum-deployment-target 13.0 \
  --app-icon AppIcon \
  --output-partial-info-plist "$cache_root/asset-info.plist" \
  >/dev/null

# Sign inside-out, in the order Sparkle documents for manual signing. No --deep: it would
# drop the Downloader service's entitlements. No hardened runtime: its library validation
# can stop an ad-hoc signed app from loading an ad-hoc signed framework.
codesign --force --sign - "$framework/Versions/B/XPCServices/Installer.xpc"
codesign --force --sign - --preserve-metadata=entitlements "$framework/Versions/B/XPCServices/Downloader.xpc"
codesign --force --sign - "$framework/Versions/B/Autoupdate"
codesign --force --sign - "$framework/Versions/B/Updater.app"
codesign --force --sign - "$framework"
codesign --force --sign - "$app_dir/Contents/Helpers/CoolChargeFan"
codesign --force --sign - "$app_dir"
codesign --verify --deep --strict "$app_dir"

echo "$app_dir"
