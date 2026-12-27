#!/bin/bash
# 두 번 눌러 라노DJ 를 켠다. 처음이거나 코드가 바뀌었으면 먼저 앱을 새로 만든다.
cd "$(dirname "$0")"

BIN="build/app.noindex/라노DJ.app/Contents/MacOS/djjk"
if [ ! -f "$BIN" ] || [ -n "$(find Sources Support Package.swift -newer "$BIN" 2>/dev/null | head -1)" ]; then
  echo "라노DJ 앱을 만드는 중이에요. 처음에는 1~2분쯤 걸려요..."
  if ! ./scripts/build-app.sh; then
    echo ""
    echo "앱 만들기에 실패했어요. 이 창의 내용을 리더에게 알려 주세요."
    read -n 1 -s -r -p "아무 키나 누르면 창이 닫혀요."
    exit 1
  fi
fi

open "build/app.noindex/라노DJ.app"
echo "라노DJ 를 켰어요. 이 창은 닫아도 돼요."
