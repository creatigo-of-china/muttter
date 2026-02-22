#!/bin/bash
# 喃喃 Muttter — 一键环境设置

set -e
echo "=== 喃喃 Muttter 环境设置 ==="

# 检查 Xcode Command Line Tools
if ! xcode-select -p &>/dev/null; then
    echo "安装 Xcode Command Line Tools..."
    xcode-select --install
    echo "请完成安装后重新运行此脚本"
    exit 1
fi

echo "✓ Xcode 工具链已就绪"

# 设置 API Key（可选，也可在 App 设置界面填写）
if [ -z "$ANTHROPIC_API_KEY" ]; then
    echo ""
    echo "请输入 Anthropic API Key（用于语义纠错，按 Enter 跳过）："
    read -s key
    if [ -n "$key" ]; then
        # 写入 shell profile
        echo "export ANTHROPIC_API_KEY=\"$key\"" >> ~/.zshrc
        export ANTHROPIC_API_KEY="$key"
        echo "✓ API Key 已保存到 ~/.zshrc"
    else
        echo "跳过 API Key（可在 App 设置中填写）"
    fi
else
    echo "✓ ANTHROPIC_API_KEY 已设置"
fi

echo ""
echo "=== 打开 Xcode ==="
echo "在 Xcode 中完成以下步骤："
echo "1. File → Open → 选择 Package.swift"
echo "2. 选择 Muttter scheme"
echo "3. Product → Run (⌘R)"
echo ""
echo "首次运行需要："
echo "  - 系统会请求麦克风权限 → 点击允许"
echo "  - 系统会请求语音识别权限 → 点击允许"
echo "  - 系统会请求自动化权限 → 点击允许"
echo ""
echo "运行后在菜单栏看到 🎙 图标即表示就绪"
echo "快捷键 ⌘⇧Space 开始说话"
echo ""

# 打开 Xcode
open -a Xcode Package.swift 2>/dev/null || echo "请手动用 Xcode 打开 Package.swift"

echo "=== 设置完成 ==="
