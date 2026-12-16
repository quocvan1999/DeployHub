#!/bin/bash
# Tạo bản phát hành: đóng gói zip, ký EdDSA và cập nhật appcast.xml ở thư mục gốc repo.
# Cách dùng: scripts/release.sh 0.1.1 2
#   $1 = số phiên bản, $2 = số build (tăng dần mỗi bản).
# Tạo thêm bộ cài DMG và PKG trong build/installers.
# Sau đó bạn tự đưa zip và bộ cài lên GitHub Release, rồi commit appcast.xml.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?Cần số phiên bản, ví dụ 0.1.1}"
BUILD_NUM="${2:?Cần số build, ví dụ 2}"
GEN="$(swift build -c release --show-bin-path)/../../../artifacts/sparkle/Sparkle/bin/generate_appcast"
[ -x "$GEN" ] || GEN="$(find .build/artifacts -path '*/bin/generate_appcast' | head -1)"

DEPLOYHUB_VERSION="$VERSION" DEPLOYHUB_BUILD="$BUILD_NUM" ./scripts/build-app.sh

RELEASES="build/releases"
rm -rf "$RELEASES"
mkdir -p "$RELEASES"
ZIP="$RELEASES/DeployHub-$VERSION.zip"
ditto -c -k --sequesterRsrc --keepParent build/DeployHub.app "$ZIP"

# generate_appcast đọc khoá riêng trong Keychain, ký zip và ghi appcast.xml.
"$GEN" "$RELEASES" --download-url-prefix "https://github.com/quocvan1999/DeployHub/releases/download/v$VERSION/"
cp "$RELEASES/appcast.xml" appcast.xml
./scripts/make-installers.sh "$VERSION"
echo "Đã tạo $ZIP và cập nhật appcast.xml (v$VERSION, build $BUILD_NUM)"
