#!/bin/bash
# 双击同步到 GitHub：提交并推送所有改动到私有仓库
# 用法：双击运行，或在终端执行 ./同步GitHub.command
set -euo pipefail
cd "$(dirname "$0")"

echo "========================================"
echo "   FanCtrl 同步到 GitHub"
echo "========================================"

# 检查是否有改动
if [ -z "$(git status --porcelain)" ]; then
    echo ""
    echo "✅ 没有待提交的改动，仓库已是最新。"
    echo "   https://github.com/qinghe1234/FanCtrl"
    read -r -p "按回车关闭窗口... " _
    exit 0
fi

echo ""
echo "待提交的改动："
git status --short
echo ""

# 提交信息：回车用默认（时间戳），也可以输入自定义说明
DEFAULT_MSG="update $(date '+%Y-%m-%d %H:%M')"
read -r -p "提交说明（直接回车用默认「$DEFAULT_MSG」）：" MSG
if [ -z "$MSG" ]; then
    MSG="$DEFAULT_MSG"
fi

git add -A
git commit -m "$MSG"
# 推送：HTTP/1.1 更稳定（本机网络对 HTTP/2 偶发 framing 错误）；失败自动重试一次
if ! git -c http.version=HTTP/1.1 push origin main; then
    echo "⚠️ 第一次推送失败，5 秒后重试…"
    sleep 5
    git -c http.version=HTTP/1.1 push origin main
fi

echo ""
echo "========================================"
echo "✅ 已推送到 https://github.com/qinghe1234/FanCtrl"
echo "========================================"
git log --oneline -3
echo ""
read -r -p "按回车关闭窗口... " _
