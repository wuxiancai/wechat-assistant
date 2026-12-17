#!/bin/sh
set -eu

app_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
repo_root=$(CDPATH= cd -- "$app_root/../.." && pwd)
version_file="$repo_root/backend/version.json"
license_file="$repo_root/third_party/pandorafuture-wx-cli/LICENSE"
resource_dir="$app_root/Resources/Backend"

if [ ! -f "$version_file" ] || [ ! -f "$license_file" ]; then
  echo "后端版本或许可文件缺失。" >&2
  exit 1
fi

backend_version=$(/usr/bin/python3 -c \
  'import json, sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["version"])' \
  "$version_file")
vendor_binary="$repo_root/vendor/wx-cli/$backend_version/wx-cli"

source_binary=${WXCLI_BINARY_PATH:-}
if [ -z "$source_binary" ] && [ -x "$vendor_binary" ]; then
  source_binary=$vendor_binary
fi
if [ -z "$source_binary" ]; then
  source_binary=$(command -v wx-cli || true)
fi
if [ -z "$source_binary" ] || [ ! -x "$source_binary" ]; then
  echo "未找到 wx-cli；请恢复仓库内置的 vendor/wx-cli/$backend_version/wx-cli，或设置 WXCLI_BINARY_PATH。" >&2
  exit 1
fi

mkdir -p "$resource_dir"
install -m 0755 "$source_binary" "$resource_dir/wx-cli"
install -m 0644 "$version_file" "$resource_dir/version.json"
install -m 0644 "$license_file" "$resource_dir/LICENSE"

/usr/bin/python3 - "$resource_dir/wx-cli" "$version_file" <<'PY'
import hashlib
import json
import sys
from pathlib import Path

binary = Path(sys.argv[1])
expected = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))["binary_sha256"]
actual = hashlib.sha256(binary.read_bytes()).hexdigest()
if actual != expected:
    binary.unlink(missing_ok=True)
    raise SystemExit(f"后端 SHA-256 不匹配：expected={expected} actual={actual}")
print(f"backend prepared: {binary}")
PY
