#!/bin/bash
# 切换鸿蒙 default product 的签名配置
# 用法: ./switch_signing.sh <debug|release>
#   debug   -> 用调试证书（真机可直接 flutter run 安装）
#   release -> 用发布证书（上架 / 华为市场内测分发）
#
# 背景：flutter 构建固定传 product=default，一个 product 只能绑一个
# signingConfig，且本版 hvigor 的 buildModeSet 不允许指定 signingConfig，
# 因此 debug/release 无法静态分离，只能按场景切换 default 指向。
set -e
FILE="$(cd "$(dirname "$0")" && pwd)/build-profile.json5"
MODE="${1:-}"

show_current() {
  grep -n '"signingConfig"' "$FILE" | grep -v '"name"' | head -1
}

case "$MODE" in
  debug)
    sed -i '' 's/"signingConfig": "default"/"signingConfig": "debug"/' "$FILE"
    echo "✅ 已切换到调试签名（真机可装）"
    ;;
  release)
    sed -i '' 's/"signingConfig": "debug"/"signingConfig": "default"/' "$FILE"
    echo "✅ 已切换到发布签名（用于上架/内测分发）"
    ;;
  *)
    echo "用法: $0 <debug|release>"
    echo "当前: $(show_current)"
    exit 1
    ;;
esac
show_current
