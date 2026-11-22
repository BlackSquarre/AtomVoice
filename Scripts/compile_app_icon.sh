#!/bin/sh
set -eu

bundle_path=${1:?Usage: compile_app_icon.sh app-bundle minimum-macos-version}
minimum_macos=${2:?Missing minimum macOS version}
resources="$bundle_path/Contents/Resources"
plist="$bundle_path/Contents/Info.plist"
icon_plist=$(mktemp "${TMPDIR:-/tmp}/atomvoice-icon-plist.XXXXXX")
trap 'rm -f "$icon_plist"' EXIT

# 编译分层外观及旧版 macOS 使用的静态图标，再同步打包元数据。
xcrun --sdk macosx actool --platform macosx --target-device mac \
    --minimum-deployment-target "$minimum_macos" --app-icon AppIcon \
    --compile "$resources" --output-partial-info-plist "$icon_plist" \
    --warnings --notices --output-format human-readable-text Resources/AppIcon.icon

test -s "$resources/Assets.car"
test -s "$resources/AppIcon.icns"
for key in CFBundleIconName CFBundleIconFile; do
    value=$(plutil -extract "$key" raw -expect string "$icon_plist")
    plutil -replace "$key" -string "$value" "$plist"
done
