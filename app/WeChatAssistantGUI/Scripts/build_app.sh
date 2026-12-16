#!/bin/sh
set -eu

app_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$app_root"

xcodegen generate
xcodebuild \
  -project WeChatAssistantGUI.xcodeproj \
  -scheme wechat_assistant \
  -configuration Debug \
  -destination "platform=macOS" \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO \
  clean \
  build

app_path="$app_root/build/DerivedData/Build/Products/Debug/wechat_assistant.app"
packaged_wxcli=$(find "$app_path" -type f -name wx-cli -print -quit)
if [ -n "$packaged_wxcli" ]; then
  echo "构建产物中不应包含 wx-cli：$packaged_wxcli" >&2
  exit 1
fi

echo "App: $app_path"
