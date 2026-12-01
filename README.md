# 全能闹钟 (OmniAlarm)

一款专为 **iOS 26+** 打造的纯本地、零广告、无后台联网追踪的智能排班与节假日闹钟应用，原生集成 **AlarmKit**、**ActivityKit（锁屏与灵动岛实时活动）**、**AppIntents**、**WidgetKit** 与 **CoreHaptics**。

---

## 核心特性

- **7 大闹钟类型**：普通闹钟、轮班倒班闹钟（内置五套常用倒班模板，支持多班次自定义循环）、补班闹钟、指定日期闹钟、特殊周期闹钟（天/周/月/年）、月度闹钟、年度闹钟（公历/农历与除夕/闰年处理）。
- **四层调度优先级矩阵**：个人加班/休假覆盖 > 法定节假日/调休补班 > 轮班周期/单日跳过 > 基础重复规则。
- **iOS 26 AlarmKit 静音穿透引擎**：
  - 使用 `AlarmManager.shared.schedule` 调度系统级闹铃，支持静音模式与专注模式穿透；
  - 全局动态槽位预算管理（20 个 `.fixed` 槽位 + 永久周循环 `.relative` 槽位 + 60 槽位本地通知滚动兜底）；
  - 解锁/切回前台自动弹出全屏大屏响铃页（`FullScreenRingingView`），配合 `CoreHaptics` 复合强震波形与防误触滑动关闭。
- **跨设备备份与恢复**：
  - 支持导出/导入标准 JSON 备份、剪贴板一键导入、`我的 iPhone → 全能闹钟` 共享目录读取及「用其他 App 打开」；
  - 内置原生 `OKBackupImporter`，可直接解析 `.okbackup`（`OKBKUP02` + Raw Deflate + Plist + SQLite）。
- **自定义铃声管理**：支持导入外部音频（`mp3` / `m4a` / `wav` / `caf`）并自动裁剪转码为 29 秒内线性 PCM `.caf` 存入 `Library/Sounds/`。

---

## 项目结构

```text
OmniAlarm/
├── project.yml                         # XcodeGen 工程配置
├── OmniAlarm/
│   ├── OmniAlarmApp.swift              # App 入口与生命周期调度
│   ├── OmniAlarm.entitlements          # App Groups 配置
│   ├── Info.plist
│   ├── DesignSystem/                   # Liquid Glass 设计系统组件
│   ├── Models/                         # 闹钟模型、农历与法定节假日引擎
│   ├── Services/                       # AlarmKitEngine、调度算法、备份与铃声导入
│   ├── Shared/                         # 主工程与 WidgetExtension 共享模型及 AppIntents
│   ├── Views/                          # 首页、日程、提醒、全屏响铃与设置页
│   └── Resources/                      # 铃声音频、节假日 JSON 与图标资源
├── OmniAlarmWidget/                    # 锁屏/桌面小组件与 Live Activity 扩展
└── OmniAlarmTests/                     # 单元测试套件
```

---

## 构建与运行

1. **环境要求**：
   - macOS + Xcode 26+（iOS 26.0+ SDK）
   - [XcodeGen](https://github.com/yonaskolb/XcodeGen)（可选，用于通过 `project.yml` 重新生成工程）

2. **生成工程并运行测试**：
   ```bash
   xcodegen generate
   xcodebuild test \
     -project OmniAlarm.xcodeproj \
     -scheme OmniAlarm \
     -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
   ```

3. **真机签名提示**：
   - 在 Xcode 中为 `OmniAlarm` 与 `OmniAlarmWidgetExtension` 选择你的 Apple Developer Team；
   - 确保主程序与扩展均启用 **App Groups**（`group.com.personal.omnialarm`），并在首次启动时授予系统「闹钟」权限。

---

## 开源协议

[MIT License](LICENSE)
