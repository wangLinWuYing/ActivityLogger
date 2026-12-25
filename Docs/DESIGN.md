# ActivityLogger 设计文档（Design Record）

> 以下第 1 至 8 节保留 1.0 的历史设计。2.0 的隐私、存储和分析行为以第 10 节和 [使用说明](../README.md) 为准。

## 1. 需求背景

在 macOS 上开发一个本地自用的菜单栏小工具，持续记录以下三类操作：

1. **鼠标双击**
2. **复制操作**
3. **键盘打字**

记录内容写入本地一个文件夹；当文件夹总大小超过 **30 MB** 时提醒用户。

## 2. 已确认的设计决策（用户拍板）

| # | 决策点 | 结论 |
|---|---|---|
| 1 | 键盘打字记录粒度 | **A：记录实际打出的文本内容**（以“连续输入会话”聚合为文本段落，同时记录按键数） |
| 2 | 复制记录内容 | 记录**从哪个 App 复制**，以及**复制到的具体文本**；图片/文件只记类型与数量 |
| 3 | 超过 30MB 后的行为 | **只提醒，数据原样保留**，不做任何自动删除 |
| 4 | 存储格式 | **按天滚动的 JSONL 文件**（`yyyy-MM-dd.jsonl`，每行一条事件，肉眼可读） |
| 5 | 记录文件夹路径 | **用户在设置中自行配置**，默认 `~/Library/Application Support/ActivityLogger/logs/` |
| 6 | 目标系统 | **macOS Tahoe 26.6.2**；工程最低部署目标 macOS 14（SwiftUI 新 API 可用） |

其他已确认前提：**本地自己使用**；技术栈为 Swift + SwiftUI 原生；形态为菜单栏常驻应用（不占 Dock）。

## 3. 总体架构

```
┌─────────────────────────────────────────────┐
│              菜单栏 UI（SwiftUI）             │
│  MenuRootView / SettingsView / 状态与统计     │
└───────────────▲───────────────▲─────────────┘
                │ @Published    │
┌───────────────┴───────────────┴─────────────┐
│ EventMonitor   ClipboardWatcher   Settings  │
│ (CGEventTap)   (NSPasteboard 轮询) 配置中心  │
│ 鼠标双击/按键   复制变化                        │
└───────┬──────────────┬──────────────────────┘
        │ 按键          │
        ▼              │
   TextComposer        │
   聚合成文本段         │
        │              │
        └──────┬───────┘
               ▼
          Recorder（统一入口）
               │
       ┌───────┴────────┐
       ▼                ▼
  StatsStore        LogWriter（串行队列）
  内存统计          按天追加 JSONL
                        │
                        ▼
                  用户配置的本地文件夹
                        │
              StorageMeter（实时累加 + 60s 实扫）
                        │ 超过阈值
                        ▼
        UNUserNotification 系统通知 + 图标变红
```

### 模块职责

| 文件 | 职责 |
|---|---|
| `Core/EventMonitor.swift` | CGEventTap 全局监听左键点击与按键；按系统 `doubleClickInterval` 判定双击；tap 被超时回收时自动重启 |
| `Core/TextComposer.swift` | 离散按键 → 连续文本段：同 App、相邻按键 ≤ 空闲秒数（默认 2.5s）拼成一段；退格删字符；快捷键/切 App/Esc/暂停触发落盘 |
| `Core/ClipboardWatcher.swift` | 每 0.5s 对比 `NSPasteboard.changeCount`，变化时读取文本/类型/数量，来源取当前前台 App |
| `Core/LogWriter.swift` | 专用串行队列，JSON 编码后按天追加一行；写入字节实时上报 StorageMeter |
| `Core/StorageMeter.swift` | 文件夹总大小计量（写入累加 + 每 60s 目录实扫）；超阈值发通知，超限期间每天最多提醒 1 次；降回阈值以下自动复位 |
| `Core/PermissionManager.swift` | 辅助功能 / 输入监控权限状态轮询与系统设置页跳转 |
| `Core/Settings.swift` | UserDefaults 持久化全部配置、忽略名单匹配、SMAppService 开机启动 |
| `Core/Models.swift` | `LogEvent` 模型、工厂方法、时间格式化 |
| `App/ActivityLoggerApp.swift` | App 生命周期、菜单栏 Scene、启动引导 |
| `UI/MenuRootView.swift` | 菜单栏弹窗：状态、今日统计、容量、权限引导、暂停/打开目录/设置/退出 |
| `UI/SettingsView.swift` | 目录选择、阈值、三类开关、断句秒数、开机启动、忽略名单、权限与隐私说明 |

## 4. 数据格式（JSONL）

文件：`<配置目录>/2026-09-15.jsonl`，每行一条 JSON，nil 字段省略：

```json
{"time":"2026-09-15T02:10:11.234Z","type":"doubleClick","app":"Safari","x":1204,"y":318}
{"time":"2026-09-15T02:10:20.118Z","type":"copy","app":"备忘录","content_type":"text","text":"需要复制的原文","length":7}
{"time":"2026-09-15T02:10:35.502Z","type":"typing","app":"Xcode","text":"hello world","length":11,"key_count":11,"started_at":"2026-09-15T02:10:29.001Z","ended_at":"2026-09-15T02:10:35.502Z","flush_reason":"idle"}
{"time":"2026-09-15T02:10:00.000Z","type":"lifecycle","app":"ActivityLogger","message":"start"}
```

- `time/started_at/ended_at` 为 UTC ISO8601 毫秒；文件名按**本地日期**切分。
- 非文本复制：`content_type` 为 `image` / `file` / UTI 字符串 / `empty`，文件复制带 `item_count`。
- `flush_reason`：`idle`（停顿断句）/ `shortcut`（Cmd/Ctrl 组合键）/ `appSwitch`（切 App）/ `escape` / `manualPause` / `ignoredApp` / `appExit`。

## 5. 权限模型与系统限制（重要）

1. **辅助功能 + 输入监控**：CGEventTap 监听全局事件所必需，首次启动在菜单栏引导授权，授权后轮询自动感知，无需重启。
2. **Secure Input 天然不可记录**：密码框、1Password 等场景下 macOS 直接屏蔽全局按键事件，程序收不到，无法也不应绕过。
3. **中文输入法限制（已知边界）**：全局事件通道只能拿到拼音按键字母，拿不到组词后上屏的汉字；英文及直接上屏字符完整。如需记录上屏汉字，需要走辅助功能读取文本控件（不稳定、侵入性强），本期不做。
4. **非沙盒应用**：沙盒禁止监听其他进程事件，因此不走 Mac App Store，本地编译 + ad-hoc 自签名自用。
5. **纯本地、不联网**：程序没有任何网络请求代码；图片/文件复制不保存二进制本体。
6. **忽略名单**：默认预置密码类 App 关键词，可在设置中增改；名称包含即忽略。

## 6. 容量提醒策略（对应决策 3）

- 实时累加 + 每 60 秒实扫双保险；阈值默认 30 MB，可调。
- 超过阈值：macOS 原生通知一次 + 菜单栏图标变红三角；超限期间每自然日最多再提醒一次。
- **不删除、不移动、不截断任何记录**；用户手动清理到阈值以下后状态自动复位。

## 7. 非目标（本期不做）

- 不做云同步、不做数据上传；不做统计图表分析；不做录屏/截图；不记录鼠标移动轨迹与单击；不做 App 沙盒与 Mac App Store 上架。

## 8. 构建与运行

见仓库根目录 `README.md`。核心命令：`./build.sh` 生成 `dist/ActivityLogger.app`（ad-hoc 签名），首次运行需在系统设置中授予两项权限。

## 9. 变更记录

- 2026-09-15：按需求对话建立项目与设计基线（v1.0.0）。
- 2026-09-15：修复设置 Scene 名称冲突、字符串插值及系统 API 调用的编译错误，以及构建脚本输出提示时的变量边界错误；补齐授权后重试事件监听、撤销授权后停止监听，以及成功启动后清除对应旧错误的逻辑。
- 2026-12-25：2.0 改为仅统计操作，增加本地加密、今日恢复、时长估算、活动中心和本机助手。
- 2026-12-25：2.1 增加口令加密备份/恢复（.albak）、旧版 JSONL 迁移、Markdown 报告、菜单栏快速记一笔、休眠/锁屏感知、应用分类、专注块/切换频率、热力图图例、CI、图标与 90 天旧日志移入废纸篓。
- 2026-12-25：2.2 增加专注时段详情与点击下钻、近期项目联想、近7天/近30天/本年与 52 周热力图、30 天备份提醒。
- 2026-12-25：2.3 增加 Apple Shortcuts（AppIntents）、可选只读桌面聚合快照（widget-snapshot.json）、静默上周节奏回顾卡。
- 2026-12-25：3.0 增加 AES-GCM 加密每日聚合缓存（.cache/daily-index.al2idx）加速年度热力图，新增 GitHub Actions tag 自动发布流与英文 README。

## 10. 2.0 实现

1. EventMonitor 仅检查系统双击状态、前台应用和组合键标志。TextComposer 只累计按键次数、应用和时间。ClipboardWatcher 只比较剪贴板变化计数，同时观察两次采样的前台应用。三者均不获取原文。
2. UsageMeter 由用户在设置或概览独立开启。每 15 秒采样，连续 300 秒没有操作后标为空闲，间隔超过 25 秒不计。时长只是一种估算。主动输入的项目备注使用单独的 journal 事件。
3. LogWriter 在串行队列按事件的本地日期写入 .al2。每行是 CryptoKit AES.GCM 产生的独立密封数据，经 Base64 编码。密钥在本机钥匙串。写入成功后才更新 StatsStore，启动、跨日、重新打开菜单和更换目录时重新汇总当天数据。正常退出时等待写入队列完成。
4. Archive 可读旧版 JSONL 和加密数据。Activity 只解码统计所需字段，丢弃旧文本和坐标，遇到损坏数据跳过并显示提示。Dashboard 按本地日、周、月查询当前及上一周期。Summary 区分操作、时长采样和手动项目用时。时间轴导出排除备注正文。
5. Report 按固定规则生成事实摘要和常见问题。AssistantPanel 在用户明确点击生成时才调用 SystemLanguageModel，模型无法使用时提供统计结果。程序不调用云端模型。
