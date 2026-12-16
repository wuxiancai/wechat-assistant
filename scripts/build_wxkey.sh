#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
commit=606afbb985d511befedd0f696b18e1215cf9116f
source_dir="$root/.local-reader/src/wxkey-$commit"
output="$root/.local-reader/bin/wxkey"
patch_file="$root/third_party/wxkey/runtime-salt.patch"

command -v go >/dev/null 2>&1 || {
  echo "需要固定 wxkey 版本要求的 Go 1.26.5 或更新版本。" >&2
  exit 1
}

mkdir -p "$(dirname "$source_dir")" "$(dirname "$output")"
if [ ! -d "$source_dir/.git" ]; then
  git clone --filter=blob:none https://github.com/r266-tech/wxkey.git "$source_dir"
fi
git -C "$source_dir" checkout "$commit"
git -C "$source_dir" restore --source "$commit" --staged --worktree -- .
if git -C "$source_dir" apply --check "$patch_file"; then
  git -C "$source_dir" apply "$patch_file"
elif ! git -C "$source_dir" apply --reverse --check "$patch_file"; then
  echo "wxkey 补丁无法应用或已存在冲突修改。" >&2
  exit 1
fi
(
  cd "$source_dir"
  go test ./...
  go build -trimpath -o "$output" ./cmd/wxkey
)
chmod 700 "$output"
echo "已构建 $output"
