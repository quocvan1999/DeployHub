#!/bin/bash
# Tạo bộ cài từ zip đã phát hành (build/releases/DeployHub-<phiên bản>.zip):
#   1. DeployHub-<phiên bản>.dmg: mở ra, kéo DeployHub vào Applications.
#   2. DeployHub-<phiên bản>-Installer.dmg: chứa gói PKG. Cài xong, ổ đĩa được đẩy ra tự động.
# Cách dùng: scripts/make-installers.sh 0.1.1
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?Cần số phiên bản, ví dụ 0.1.1}"
ZIP="build/releases/DeployHub-$VERSION.zip"
OUT="build/installers"
[ -f "$ZIP" ] || { echo "Không thấy $ZIP"; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
rm -rf "$OUT"
mkdir -p "$OUT"

# Lấy đúng app từ zip đã phát hành để bộ cài khớp với bản Sparkle đang dùng.
ditto -x -k "$ZIP" "$WORK/extract"
APP="$WORK/extract/DeployHub.app"

# 1. DMG kéo vào Applications
DMG_STAGE="$WORK/dmg"
mkdir -p "$DMG_STAGE"
ditto "$APP" "$DMG_STAGE/DeployHub.app"
ln -s /Applications "$DMG_STAGE/Applications"
hdiutil create -quiet -volname "DeployHub $VERSION" -srcfolder "$DMG_STAGE" -ov -format UDZO "$OUT/DeployHub-$VERSION.dmg"

# 2. PKG: cài app vào /Applications, rồi đẩy ổ đĩa cài đặt ra sau khi xong.
PKG_ROOT="$WORK/pkgroot"
PKG_SCRIPTS="$WORK/pkgscripts"
mkdir -p "$PKG_ROOT" "$PKG_SCRIPTS"
ditto "$APP" "$PKG_ROOT/DeployHub.app"
cat > "$PKG_SCRIPTS/postinstall" <<'POST'
#!/bin/sh
# Đẩy ổ đĩa cài đặt ra sau vài giây, để tiến trình cài kịp kết thúc.
/usr/bin/nohup /bin/sh -c 'sleep 3; /usr/sbin/diskutil eject "/Volumes/DeployHub Installer" >/dev/null 2>&1' >/dev/null 2>&1 &
exit 0
POST
chmod +x "$PKG_SCRIPTS/postinstall"
pkgbuild \
    --root "$PKG_ROOT" \
    --install-location /Applications \
    --identifier com.deployhub.app \
    --version "$VERSION" \
    --scripts "$PKG_SCRIPTS" \
    "$WORK/DeployHub-$VERSION.pkg" >/dev/null

PKG_STAGE="$WORK/pkgdmg"
mkdir -p "$PKG_STAGE"
cp "$WORK/DeployHub-$VERSION.pkg" "$PKG_STAGE/"
hdiutil create -quiet -volname "DeployHub Installer" -srcfolder "$PKG_STAGE" -ov -format UDZO "$OUT/DeployHub-$VERSION-Installer.dmg"

echo "Đã tạo bộ cài trong $OUT:"
ls -1 "$OUT"
