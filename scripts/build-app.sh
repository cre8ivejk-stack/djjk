#!/bin/bash
# 라노DJ 앱을 만들어 build/app.noindex/라노DJ.app 으로 묶는다.
# (안의 실행 파일 이름·묶음 id 는 djjk 그대로 둔다 — 저장된 곡 정보·폴더 권한이 그대로 이어지게)
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release

# 이름이 .noindex 로 끝나는 폴더는 맥 검색에서 빠진다 — 응용 프로그램에 등록한 라노DJ 하나만 보이게
APP="build/app.noindex/라노DJ.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp -f .build/release/djjk "$APP/Contents/MacOS/djjk"
cp -f Support/Info.plist "$APP/Contents/Info.plist"
cp -f Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# 독·파인더가 새 아이콘을 다시 읽게 묶음 날짜를 새로 한다
touch "$APP"
# 내 맥에서만 쓰는 서명(없어도 켜지지만 붙여 둔다)
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

echo "만들기 완료: $APP"
