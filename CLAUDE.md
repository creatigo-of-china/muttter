# 喃喃 Muttter — Claude 配置

## 识别结果输出（MUST 遵守）

- **只做静默粘贴**：识别完成后，文字直接粘贴到光标位置（`OutputEngine.finalizeStreamedText`），不显示任何 UI
- **绝对不显示灰框**：`FloatingPillWindow.showDone()` 和 `showPreview()` **不得**在识别成功路径上调用
- `showDone` / `showPreview` 只在 `correctLast` (Cmd+Shift+Z) 流程中使用
- 用户多次明确反对在识别成功时出现右下角悬浮提示

## 粘贴机制

- 依赖 macOS **Accessibility（辅助功能）权限**
- 一次性用户授权，无技术绕过方案
- App 启动时已通过 `requestAccessibilityPermission()` 自动弹出系统授权对话框
- 授权路径：系统设置 → 隐私与安全性 → 辅助功能 → 喃喃 Muttter → 开启

## 项目结构

```
Sources/Muttter/
├── App/
│   ├── AppDelegate.swift       # 主协调，识别 pipeline
│   └── HotkeyManager.swift     # 全局热键
├── Core/
│   ├── SpeechEngine.swift      # WhisperKit 录音 + 转录
│   ├── AudioRouter.swift       # 设备检测（支持 RØDE/AirPods/USB）
│   └── OutputEngine.swift      # 粘贴到光标
├── UI/
│   ├── FloatingPillWindow.swift # 悬浮 Pill（仅用于错误 / correctLast）
│   └── FloatingMicButton.swift  # 悬浮麦克风按钮
└── Learning/
    └── PersonalAdapter.swift   # 个人词典 + 历史
```

## 设备兼容性

- **RØDE XCM-50 / RØDE 系列**：AudioRouter 关键词已包含 `RØDE`, `RODE`
- SpeechEngine 使用双路径路由：setDefaultInputDevice + directRoute AudioUnitSetProperty
- WhisperKit large-v3-turbo 模型路径：`~/Documents/huggingface/models/argmaxinc/whisperkit-coreml/openai_whisper-large-v3_turbo`
