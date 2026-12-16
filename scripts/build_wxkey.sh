#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
commit=606afbb985d511befedd0f696b18e1215cf9116f
source_dir="$root/.local-reader/src/wxkey-$commit"
output="$root/.local-reader/bin/wxkey"

command -v go >/dev/null 2>&1 || {
  echo "需要固定 wxkey 版本要求的 Go 1.26.5 或更新版本。" >&2
  exit 1
}

mkdir -p "$(dirname "$source_dir")" "$(dirname "$output")"
if [ ! -d "$source_dir/.git" ]; then
  git clone --filter=blob:none https://github.com/r266-tech/wxkey.git "$source_dir"
fi
git -C "$source_dir" checkout "$commit"
(
  cd "$source_dir"
  go build -trimpath -o "$output" ./cmd/wxkey
)
chmod 700 "$output"
echo "已构建 $output"
