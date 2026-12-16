#!/bin/sh
set -eu

app_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$app_root"

./Scripts/prepare_backend.sh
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

echo "App: $app_root/build/DerivedData/Build/Products/Debug/wechat_assistant.app"
