#!/bin/sh
set -eu

app_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
app_folder=$(CDPATH= cd -- "$app_root/.." && pwd)
cd "$app_root"

destination="$app_folder/wechat_assistant.app"
mkdir -p "$app_root/build"
stage_root=$(mktemp -d "$app_root/build/package.XXXXXX")
staged_app="$stage_root/wechat_assistant.app"
previous_app="$stage_root/previous-wechat_assistant.app"
installed=0

cleanup() {
  if [ -d "$previous_app" ]; then
    if [ ! -e "$destination" ] && [ ! -L "$destination" ]; then
      if ! mv "$previous_app" "$destination"; then
        echo "无法恢复旧 App，恢复副本保留在：$previous_app" >&2
        return
      fi
    elif [ "$installed" -ne 1 ]; then
      echo "保留旧 App 的恢复副本：$previous_app" >&2
      return
    fi
  fi
  rm -rf "$stage_root"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

./Scripts/prepare_backend.sh
xcodegen generate
xcodebuild \
  -project WeChatAssistantGUI.xcodeproj \
  -scheme wechat_assistant \
  -configuration Release \
  -destination "platform=macOS" \
  -derivedDataPath "$stage_root/DerivedData" \
  CODE_SIGNING_ALLOWED=NO \
  build

built_app="$stage_root/DerivedData/Build/Products/Release/wechat_assistant.app"

if [ ! -d "$built_app" ]; then
  echo "Release App 构建产物缺失：$built_app" >&2
  exit 1
fi

/usr/bin/ditto "$built_app" "$staged_app"

if [ ! -x "$staged_app/Contents/MacOS/wechat_assistant" ]; then
  echo "打包后缺少可执行的微信助手主程序。" >&2
  exit 1
fi
/usr/bin/plutil -lint "$staged_app/Contents/Info.plist"

/usr/bin/python3 - "$staged_app/Contents/Resources/wx-cli" "$app_root/Resources/Backend/version.json" <<'PY'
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

if [ -z "$sign_identity" ]; then
  sign_identity=-
  echo "警告：未找到 Apple Development 证书，仅进行本机临时签名。" >&2
fi

/usr/bin/codesign \
  --force \
  --options runtime \
  --timestamp=none \
  --sign "$sign_identity" \
  "$staged_app"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$staged_app"

if [ -L "$destination" ] || { [ -e "$destination" ] && [ ! -d "$destination" ]; }; then
  echo "拒绝覆盖非 App 目录的目标：$destination" >&2
  exit 1
fi
if pgrep -f "$destination/Contents/MacOS/wechat_assistant" >/dev/null 2>&1; then
  echo "警告：目标 App 仍在运行；覆盖后请先退出旧进程，再打开新 App。" >&2
fi

if [ -d "$destination" ]; then
  mv "$destination" "$previous_app"
fi
mv "$staged_app" "$destination"
if ! /usr/bin/codesign --verify --deep --strict --verbose=2 "$destination"; then
  mv "$destination" "$stage_root/invalid-wechat_assistant.app"
  exit 1
fi
installed=1

if [ "$sign_identity" != "-" ]; then
  echo "使用 Apple Development 证书签名，未做公证。"
fi
echo "App: $destination"
