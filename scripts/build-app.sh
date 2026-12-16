#!/bin/bash
# Đóng gói DeployHub thành build/DeployHub.app (bản chạy cục bộ, chưa ký).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/DeployHub"
APP="build/DeployHub.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/DeployHub"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>DeployHub</string>
    <key>CFBundleDisplayName</key><string>DeployHub</string>
    <key>CFBundleIdentifier</key><string>com.deployhub.app</string>
    <key>CFBundleExecutable</key><string>DeployHub</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSDesktopFolderUsageDescription</key><string>DeployHub cần đọc thư mục Desktop để chọn tệp đưa lên App Service.</string>
    <key>NSDocumentsFolderUsageDescription</key><string>DeployHub cần đọc thư mục Documents để chọn tệp đưa lên App Service.</string>
    <key>NSDownloadsFolderUsageDescription</key><string>DeployHub cần đọc thư mục Downloads để chọn tệp đưa lên App Service.</string>
</dict>
</plist>
PLIST

# Ký bằng chứng chỉ ổn định để Keychain nhớ quyền truy cập qua các lần build.
# Đặt DEPLOYHUB_SIGN_ID để chọn chứng chỉ; mặc định là chứng chỉ Apple Development đầu tiên.
SIGN_ID="${DEPLOYHUB_SIGN_ID:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
if [ -n "$SIGN_ID" ]; then
    codesign --force --sign "$SIGN_ID" "$APP"
else
    codesign --force --sign - "$APP"
fi
echo "Đã tạo $APP"
