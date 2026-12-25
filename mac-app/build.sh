#!/bin/bash
# build/BlogPaste.app을 만듭니다. 인자를 universal로 주면 인텔 맥에서도 도는 앱을 만듭니다.
set -euo pipefail
cd "$(dirname "$0")"

args=(-c release)
if [ "${1:-}" = "universal" ]; then args+=(--arch arm64 --arch x86_64); fi
swift build "${args[@]}"

app=build/BlogPaste.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
cp "$(swift build "${args[@]}" --show-bin-path)/BlogPaste" "$app/Contents/MacOS/"
codesign --force --sign - "$app"      # 개발자 인증서 없이 이 앱이 바뀌지 않았다는 표시만 합니다
codesign --verify --strict "$app"
echo "만들었습니다: $PWD/$app"
