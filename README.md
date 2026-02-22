# 喃喃 Muttter

> 中英文混合语音输入，Loupe 风格，vibe coding 专用

## 使用

1. 运行 `./setup.sh` 或用 Xcode 打开 `Package.swift`
2. 运行 App，菜单栏出现 🎙 图标
3. **⌘⇧Space** — 开始录音
4. 说话，停顿 1.5 秒自动识别
5. 右下角浮动预览，**Enter** 粘贴 / **Esc** 取消

## 热键

| 热键 | 功能 |
|------|------|
| ⌘⇧Space | 开始/停止录音 |
| ⌘⇧V | 粘贴上一条 |
| ⌘⇧Z | 纠正上一条 |

## 环境变量

```bash
export ANTHROPIC_API_KEY="sk-ant-..."  # Claude 语义纠错（推荐）
```

也可在 App 设置界面填写（菜单栏 → 设置）。

## 技术栈

- **Apple SFSpeechRecognizer** — 实时流式识别，无需下载模型
- **Claude claude-haiku-4-5** — 语义纠错，修正编程术语
- **Carbon RegisterEventHotKey** — 全局热键，无需 Accessibility 权限
- **NSPanel** — Loupe 风格浮动 Pill，始终置顶
- **CoreAudio** — AirPods 自动检测与切换
