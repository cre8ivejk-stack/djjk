#!/bin/bash
# 자동 시험 돌리기. Xcode 없이 Command Line Tools 만 있어도 되도록 시험 도구 위치를 알려 준다.
set -euo pipefail
cd "$(dirname "$0")/.."
FW=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
LIB=/Library/Developer/CommandLineTools/Library/Developer/usr/lib
# 시험들이 소리 엔진 하나를 함께 쓰므로 하나씩 차례로 돌린다(동시에 돌리면 덱 수십 개가 한꺼번에 울려
# 앱에서는 없는 엔진 끊김이 생기고, 싱크 시험이 틀리게 나온다). 동시에 돌리려면 --parallel 을 붙인다.
swift test --no-parallel \
  -Xswiftc -F"$FW" \
  -Xlinker -F"$FW" \
  -Xlinker -rpath -Xlinker "$FW" \
  -Xlinker -rpath -Xlinker "$LIB" "$@"
