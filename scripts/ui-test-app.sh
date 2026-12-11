#!/bin/bash
# Arayüz testleri (Tests/MacUI, XCUITest) için uygulamanın Debug kopyasını hazırlar ve yolunu yazar:
#   dist/ui-test/KDDownloadManager UI Test.app
#
# - Debug derleme: test kancaları (KD_SUPPORT_DIR, KD_ARCHIVE, KD_BRIDGE_PORT, KD_OPEN_PANEL, KD_UI_TEST) yalnızca
#   Debug'da var.
# - Ayrı paket kimliği (…uitest): tek kopya denetimi (SingleInstance) kurulu uygulamayı görmez, XCUITest'in
#   launch/terminate'i yalnızca bu kopyaya dokunur; ayarlar da ayrı alanda.
# - Info.plist'te magnet: ve .torrent kaydı yok (sistem bu kopyayı açıcı olarak tanımasın).
# - Gömülü araçlar dist/tools'tan (yoksa scripts/bundle-tools.sh); ad-hoc imza.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="dist/ui-test/KDDownloadManager UI Test.app"
[[ -x dist/tools/bin/aria2c ]] || scripts/bundle-tools.sh >&2

swift build >&2
BIN="$(swift build --show-bin-path)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
cp "$BIN/KDDownloadManager" "$APP/Contents/MacOS/"
for bundle in "$BIN"/*.bundle; do cp -R "$bundle" "$APP/Contents/Resources/"; done
scripts/strings.sh compile "$APP/Contents/Resources" >&2
cp -R dist/tools/bin dist/tools/lib "$APP/Contents/Helpers/"
cp -R dist/tools/yt-dlp dist/tools/yt-dlp.version "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>tr</string></array>
    <key>CFBundleExecutable</key><string>KDDownloadManager</string>
    <key>CFBundleIdentifier</key><string>com.kadirgul.KDDownloadManager.uitest</string>
    <key>CFBundleName</key><string>KDDownloadManager UI Test</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.0.0</string>
    <key>CFBundleVersion</key><string>0</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null
codesign --force --deep --sign - "$APP" >&2 2>/dev/null
echo "$PWD/$APP"
