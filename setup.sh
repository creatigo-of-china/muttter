#!/bin/bash
# 喃喃 Muttter — 一键构建、安装并打开

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="Muttter"
DERIVED_DATA_PATH="${HOME}/Library/Developer/Xcode/DerivedData/${APP_NAME}-local"
BUILD_LOG="$(mktemp -t muttter-build.XXXXXX.log)"
APP_SOURCE="${DERIVED_DATA_PATH}/Build/Products/Debug/${APP_NAME}.app"
APP_DEST="${HOME}/Applications/${APP_NAME}.app"
MODEL_DIR="${HOME}/Documents/huggingface/models/argmaxinc/whisperkit-coreml/openai_whisper-large-v3_turbo"

echo "=== 喃喃 Muttter 本地安装 ==="

if ! xcode-select -p >/dev/null 2>&1; then
    echo "安装 Xcode Command Line Tools..."
    xcode-select --install
    echo "请完成安装后重新运行此脚本"
    exit 1
fi

echo "✓ Xcode 工具链已就绪"

if [ ! -d "${MODEL_DIR}" ]; then
    echo "⚠ 未找到本地 Whisper 模型目录：${MODEL_DIR}"
    echo "  App 可以打开，但没有模型时无法开始识别。"
fi

echo ""
echo "=== 构建 App ==="
if ! xcodebuild \
    -project "${ROOT_DIR}/Muttter.xcodeproj" \
    -scheme "${APP_NAME}" \
    -configuration Debug \
    -derivedDataPath "${DERIVED_DATA_PATH}" \
    DEVELOPMENT_TEAM="" \
    CODE_SIGN_STYLE=Manual \
    CODE_SIGN_IDENTITY="-" \
    build >"${BUILD_LOG}" 2>&1; then
    echo "构建失败，最近日志："
    tail -n 60 "${BUILD_LOG}"
    exit 1
fi
echo "✓ 构建完成"

if [ ! -d "${APP_SOURCE}" ]; then
    echo "未找到构建产物：${APP_SOURCE}"
    exit 1
fi

mkdir -p "${HOME}/Applications"
osascript -e 'tell application id "com.creatigo.muttter" to quit' >/dev/null 2>&1 || true
sleep 1
if [ -d "${APP_DEST}" ]; then
    rm -rf "${APP_DEST}"
fi
ditto "${APP_SOURCE}" "${APP_DEST}"
echo "✓ 已安装到 ${APP_DEST}"

open -na "${APP_DEST}"

echo ""
echo "=== 已打开喃喃 ==="
echo "首次使用请完成引导，并允许这些权限："
echo "  - 麦克风：用于录音识别"
echo "  - 辅助功能：用于把文字粘贴到当前光标位置"
echo "  - 自动化：首次触发粘贴时，系统可能会请求控制 System Events"
echo ""
echo "菜单栏出现 🎙 图标后即可使用"
echo "快捷键：⌘⇧Space 开始/停止录音"
