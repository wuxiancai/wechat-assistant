#!/bin/sh
set -eu

app_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
app_folder=$(CDPATH= cd -- "$app_root/.." && pwd)
cd "$app_root"

./Scripts/prepare_backend.sh
xcodegen generate
xcodebuild \
  -project WeChatAssistantGUI.xcodeproj \
  -scheme wechat_assistant \
  -configuration Release \
  -destination "platform=macOS" \
  -derivedDataPath build/ReleaseDerivedData \
  CODE_SIGNING_ALLOWED=NO \
  clean \
  build

built_app="$app_root/build/ReleaseDerivedData/Build/Products/Release/wechat_assistant.app"
destination="$app_folder/wechat_assistant.app"

if [ ! -d "$built_app" ]; then
  echo "Release App 构建产物缺失：$built_app" >&2
  exit 1
fi

if pgrep -f "$destination/Contents/MacOS/wechat_assistant" >/dev/null 2>&1; then
  echo "警告：目标 App 仍在运行；覆盖后请先退出旧进程，再打开新 App。" >&2
fi

/usr/bin/ditto "$built_app" "$destination"

/usr/bin/python3 - "$destination/Contents/Resources/wx-cli" "$app_root/Resources/Backend/version.json" <<'PY'
import hashlib
import json
import sys
from pathlib import Path

binary = Path(sys.argv[1])
expected = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))["binary_sha256"]
actual = hashlib.sha256(binary.read_bytes()).hexdigest()
if actual != expected:
    raise SystemExit(f"打包后的后端 SHA-256 不匹配：expected={expected} actual={actual}")
if not binary.stat().st_mode & 0o111:
    raise SystemExit("打包后的 wx-cli 不可执行")
print(f"packaged backend verified: {binary}")
PY

sign_identity=${SIGN_IDENTITY:-}
if [ -z "$sign_identity" ]; then
  sign_identity=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
fi

if [ -n "$sign_identity" ]; then
  /usr/bin/codesign \
    --force \
    --options runtime \
    --timestamp=none \
    --sign "$sign_identity" \
    "$destination"
  /usr/bin/codesign --verify --deep --strict --verbose=2 "$destination"
  echo "Signed with Apple Development identity: $sign_identity"
  echo "Gatekeeper note: 个人 Apple ID 证书无法公证，首次打开可能需要用户在系统设置中允许。"
else
  echo "警告：未找到 Apple Development 证书，App 未签名。" >&2
fi

echo "App: $destination"
