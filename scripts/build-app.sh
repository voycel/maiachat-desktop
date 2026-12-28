#!/bin/zsh
# Builds MaiaChat.app (universal, macOS 15+) and MaiaChat-mac-universal.dmg without Xcode.
# Usage: scripts/build-app.sh [version] [build]   → dist/MaiaChat.app, dist/MaiaChat-mac-universal.dmg
# Local builds use ad hoc signing. Distribution requires an explicit Developer ID and separate notarisation.
set -euo pipefail

version=${1:-2.3.10}
build=${2:-26}
root=${0:A:h:h}
dist=$root/dist
app=$dist/MaiaChat.app
icon_source=$root/Assets/AppIcon.png

cd "$root"
[[ "$version" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' && "$build" =~ '^[0-9]+$' ]] || { echo "Invalid version or build" >&2; exit 1; }
[[ ! -L "$dist" && ! -L "$app" ]] || { echo "Refusing symlinked distribution paths" >&2; exit 1; }
swift test --filter MediaCatalogTests
swift build -c release --arch arm64 --arch x86_64

rm -rf "$app" "$dist/dmg" "$dist/MaiaChat.iconset" "$dist/MaiaChat-mac-universal.dmg"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$dist/MaiaChat.iconset"
# The universal output folder differs between toolchains (Command Line Tools vs Xcode), so ask SwiftPM.
bin_path="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
cp "$bin_path/MaiaChat" "$app/Contents/MacOS/MaiaChat"
if [[ -d "$bin_path/MaiaChat_MaiaChat.bundle" ]]; then
  cp -R "$bin_path/MaiaChat_MaiaChat.bundle" "$app/Contents/Resources/MaiaChat_MaiaChat.bundle"
fi

for size in 16 32 128 256 512; do
  if [[ -f "$icon_source" ]]; then
    sips -z $size $size "$icon_source" --out "$dist/MaiaChat.iconset/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) "$icon_source" --out "$dist/MaiaChat.iconset/icon_${size}x${size}@2x.png" >/dev/null
  fi
done
if [[ -f "$icon_source" ]]; then
  iconutil -c icns "$dist/MaiaChat.iconset" -o "$app/Contents/Resources/AppIcon.icns"
fi
rm -rf "$dist/MaiaChat.iconset"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.maiachat.mac</string>
  <key>CFBundleName</key><string>MaiaChat</string>
  <key>CFBundleDisplayName</key><string>MaiaChat</string>
  <key>CFBundleExecutable</key><string>MaiaChat</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$build</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHumanReadableCopyright</key><string>MaiaChat</string>
  <key>NSAppleEventsUsageDescription</key><string>MaiaChat launches coding CLIs (Claude Code, Codex, OpenCode) in Terminal pre-configured for your active local Apple Silicon engine.</string>
  <key>NSScreenCaptureUsageDescription</key><string>MaiaChat captures the screen only when you explicitly run local Computer Control to verify UI state and guide pointer actions.</string>
  <!-- Google PKCE sign-in callback (maiachat://auth?code=...). -->
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>CFBundleURLName</key><string>com.maiachat.mac.auth</string>
      <key>CFBundleURLSchemes</key><array><string>maiachat</string></array>
    </dict>
  </array>
  <!-- Drop images or text files on the Dock icon, or Open With ▸ MaiaChat. -->
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Image or text</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array><string>public.image</string><string>public.text</string></array>
    </dict>
  </array>
  <!-- Services ▸ Ask MaiaChat: the system share path for selected text and files (no share extension without Xcode). -->
  <key>NSServices</key>
  <array>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>Ask MaiaChat</string></dict>
      <key>NSMessage</key><string>askMaiaChat</string>
      <key>NSPortName</key><string>MaiaChat</string>
      <key>NSSendTypes</key><array><string>public.utf8-plain-text</string><string>public.file-url</string></array>
      <key>NSRequiredContext</key><dict/>
    </dict>
  </array>
</dict>
</plist>
PLIST
printf 'APPL????' > "$app/Contents/PkgInfo"
plutil -lint "$app/Contents/Info.plist"

architectures=$(lipo -archs "$app/Contents/MacOS/MaiaChat")
[[ "$architectures" == "arm64 x86_64" || "$architectures" == "x86_64 arm64" ]] || { echo "Unexpected slices: $architectures" >&2; exit 1; }
catalog="$app/Contents/Resources/MaiaChat_MaiaChat.bundle/Contents/Resources/MediaCatalog"
diff -qr "$root/Sources/MaiaChat/Resources/MediaCatalog" "$catalog"
if [[ -n "${MAIACHAT_DEVELOPER_ID:-}" ]]; then
  [[ "$MAIACHAT_DEVELOPER_ID" == "Developer ID Application: "* ]] || exit 1
  codesign --force --options runtime --timestamp --sign "$MAIACHAT_DEVELOPER_ID" --identifier com.maiachat.mac "$app"
else
  codesign --force --sign - --identifier com.maiachat.mac "$app"
fi
codesign --verify --deep --strict --verbose=2 "$app"

mkdir -p "$dist/dmg"
cp -R "$app" "$dist/dmg/"
ln -s /Applications "$dist/dmg/Applications"
if [[ -f "$root/Assets/README-INSTALL-MAC.txt" ]]; then
  cp "$root/Assets/README-INSTALL-MAC.txt" "$dist/dmg/README-INSTALL-MAC.txt"
elif [[ -f "$dist/README-INSTALL-MAC.txt" ]]; then
  cp "$dist/README-INSTALL-MAC.txt" "$dist/dmg/README-INSTALL-MAC.txt"
fi
hdiutil create -volname MaiaChat -srcfolder "$dist/dmg" -ov -format UDZO "$dist/MaiaChat-mac-universal.dmg"
rm -rf "$dist/dmg"
shasum -a 256 "$dist/MaiaChat-mac-universal.dmg"
