#!/bin/bash
# djjk 앱을 만들어 build/djjk.app 으로 묶는다.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release

APP="build/djjk.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp -f .build/release/djjk "$APP/Contents/MacOS/djjk"
cp -f Support/Info.plist "$APP/Contents/Info.plist"
# 내 맥에서만 쓰는 서명(없어도 켜지지만 붙여 둔다)
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

echo "만들기 완료: $APP"
