# 喃喃 Muttter

> 中英文混合语音输入，Loupe 风格，vibe coding 专用

## 使用

1. 运行 `./setup.sh`，脚本会本地构建并安装到 `~/Applications/Muttter.app`
2. 首次打开完成引导，并允许麦克风与辅助功能权限
3. 菜单栏出现 🎙 图标
4. **⌘⇧Space** — 开始/停止录音
5. 说话后停顿片刻，识别结果会粘贴到当前光标位置

## 热键

| 热键 | 功能 |
|------|------|
| ⌘⇧Space | 开始/停止录音 |
| ⌘⇧V | 粘贴上一条 |
| ⌘⇧Z | 纠正上一条 |

## 环境要求

- 需要本地 Whisper 模型目录：`~/Documents/huggingface/models/argmaxinc/whisperkit-coreml/openai_whisper-large-v3_turbo`
- 无需额外 API Key，当前版本完全本地运行

## 技术栈

- **WhisperKit + large-v3-turbo** — 本地流式识别
- **Carbon RegisterEventHotKey** — 全局热键，无需 Accessibility 权限
- **NSPanel** — Loupe 风格浮动 Pill，始终置顶
- **CoreAudio** — AirPods 自动检测与切换
- **PersonalAdapter** — 本地纠错学习与历史记录
