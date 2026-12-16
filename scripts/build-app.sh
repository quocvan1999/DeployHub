#!/bin/bash
# Đóng gói DeployHub thành build/DeployHub.app, kèm Sparkle để tự cập nhật.
# DEPLOYHUB_VERSION và DEPLOYHUB_BUILD đặt số phiên bản; mặc định 0.1.0 / 1.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${DEPLOYHUB_VERSION:-0.1.0}"
BUILD_NUM="${DEPLOYHUB_BUILD:-1}"
FEED_URL="https://raw.githubusercontent.com/quocvan1999/DeployHub/main/appcast.xml"
ED_PUBLIC_KEY="bssL3KSz5QsvHCVkDKisO1Sb1tX4p2wno+P3WsA8mM8="

swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"
APP="build/DeployHub.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN_DIR/DeployHub" "$APP/Contents/MacOS/DeployHub"
cp scripts/icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
ditto "$BIN_DIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/DeployHub" 2>/dev/null || true

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>DeployHub</string>
    <key>CFBundleDisplayName</key><string>DeployHub</string>
    <key>CFBundleIdentifier</key><string>com.deployhub.app</string>
    <key>CFBundleExecutable</key><string>DeployHub</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD_NUM}</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSDesktopFolderUsageDescription</key><string>DeployHub cần đọc thư mục Desktop để chọn tệp đưa lên App Service.</string>
    <key>NSDocumentsFolderUsageDescription</key><string>DeployHub cần đọc thư mục Documents để chọn tệp đưa lên App Service.</string>
    <key>NSDownloadsFolderUsageDescription</key><string>DeployHub cần đọc thư mục Downloads để chọn tệp đưa lên App Service.</string>
    <key>SUFeedURL</key><string>${FEED_URL}</string>
    <key>SUPublicEDKey</key><string>${ED_PUBLIC_KEY}</string>
    <key>SUEnableAutomaticChecks</key><true/>
    <key>SUAutomaticallyUpdate</key><true/>
</dict>
</plist>
PLIST

# Ký bằng chứng chỉ ổn định để Keychain nhớ quyền truy cập qua các lần build.
# Đặt DEPLOYHUB_SIGN_ID để chọn chứng chỉ; mặc định là chứng chỉ Apple Development đầu tiên.
SIGN_ID="${DEPLOYHUB_SIGN_ID:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
if [ -z "$SIGN_ID" ]; then SIGN_ID="-"; fi
codesign --force --deep --sign "$SIGN_ID" "$APP"
echo "Đã tạo $APP (phiên bản $VERSION, build $BUILD_NUM)"
