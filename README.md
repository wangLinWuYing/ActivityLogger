# ActivityLogger

**中文** | [English](README_EN.md)

一个轻量、纯本地的 **macOS 14+ 原生菜单栏应用**，用于记录和回顾日常操作量、活跃时段、应用分类节奏、专注块与项目用时。

基于 **Swift / SwiftUI / Charts / CryptoKit / Security / CommonCrypto / AppIntents** 构建，**零第三方依赖、不联网、无后台上传**。默认只记录统计元数据（不保存输入字符、剪贴板原文和鼠标坐标），并使用本机钥匙串密钥对日志进行逐行 AES-GCM 加密。

---

## 核心特性

- **菜单栏常驻**：不在 Dock 占图标。点击菜单栏铅笔图标可查看今日统计、展开「快速记一笔」（自动联想最近项目）、暂停/恢复采集或打开「活动中心」；日志容量超阈值时图标自动切换为红色警示三角。
- **活动概览、专注时段与 52 周热力图**：支持按 **日 / 周 / 近7天 / 月 / 近30天 / 本年**（周一为每周第一天）切换周期；提供可展开的**专注时段详情**、**应用分类分布**、**52 周 GitHub 风格年度贡献热力图**；点击任意日期、分类、应用或专注块均可直接下钻到时间轴。
- **应用分类与节奏指标**：支持在本地配置 `分类名: 关键词` 规则（预置开发、设计、沟通、浏览器、文档），纯基于时间戳与前台 App 自动识别**专注块**（≥ 10 分钟同分类连续活跃）和**应用切换频率**。
- **时间轴与导出**：支持按日期、类型、分类标签、应用名、项目或备注搜索筛选。「导出 CSV」仅导出筛选结果（不含备注正文）。
- **Markdown 报告导出**：在「本机助手」或「上周节奏回顾」中一键复制或导出结构化 Markdown 报告（可直接粘贴至 Obsidian、Notion 等，不含备注正文）。
- **静默周度回顾卡 & 本机助手**：每周在活动中心顶部静默呈现一张「上周节奏回顾」卡片（不发推送打扰，支持收起）。在 **macOS 26+ 且 Apple Intelligence 本机模型可用**时，支持手动点击「生成 / 本机润色」及快捷模板调用 `FoundationModels` 进行本地问答。
- **macOS 原生生态联动**：
  - 内置 **Apple 快捷指令（`AppIntents`）**：支持「记录项目用时」与「获取今日活动摘要」，可配合快捷指令、聚焦搜索或 Raycast 使用。
  - 可选开启 **只读聚合快照（`widget-snapshot.json`）**：默认关闭，开启后以 `0o600` 权限写入今日与近 7 天聚合数字（不含备注正文），供桌面小组件或外部脚本零开销读取。
- **加密每日聚合缓存**：历史日期的统计自动缓存于加密索引 `.cache/daily-index.al2idx`（随源文件或分类规则变动自动失效重建），支撑一年以上数据的年度热力图秒开。
- **加密备份、备份提醒与旧版迁移**：
  - 使用用户口令派生密钥（PBKDF2-HMAC-SHA256 + AES-GCM）导出/导入单文件 `.albak` 备份包，换机导入时自动用目标机器钥匙串密钥重加密并去重；超过 30 天未备份时低调提示。
  - 提供一次性「迁移旧版 JSONL」工具，仅提取统计字段转存为 `.al2`，原文件移至 `legacy-migrated/` 保留。
- **锁屏与休眠感知 & 安全清理**：监听系统休眠/唤醒与锁屏事件避免误计；超阈值（默认 30 MB）只提醒不自动删除，可在设置中手动二次确认后将 90 天前旧日志移入废纸篓。

---

## 快速开始

### 通过 Homebrew 安装（推荐）

```bash
brew install --cask wangLinWuYing/tap/activitylogger
```

更新到最新版本：

```bash
brew upgrade --cask wangLinWuYing/tap/activitylogger
```

> 由于为 ad-hoc 自签名版本，首次打开如遇系统拦截，请在 Finder 中右键「应用程序」里的 `ActivityLogger.app` → 点击「打开」确认一次。

### 环境要求（从源码构建）

- macOS 14.0 或更高版本
- 带 macOS 14+ SDK 的 Xcode / Swift 5.9+
- （可选）使用本机模型生成能力需要包含 `FoundationModels` 的 SDK，以及 macOS 26+ 且 Apple Intelligence 本机模型就绪

### 构建与运行

```bash
# 运行单元测试
swift test

# 额外执行一次临时钥匙串读写测试（结束后自动清理测试项）
ACTIVITY_TEST_KEYCHAIN=1 swift test

# 编译 release 并打包为 ad-hoc 签名的 .app（含应用图标）
./build.sh

# 启动应用
open dist/ActivityLogger.app
```

> 首次运行 `dist/ActivityLogger.app` 时，可在 Finder 中右键「打开」确认一次；`./build.sh` 不会自动替换 `/Applications` 中已安装的旧版本。升级安装前请先退出旧版进程。

### 权限说明

首次运行会打开「活动中心」。双击和按键计数需要在 **系统设置 → 隐私与安全性** 中授予以下权限：

- **辅助功能**
- **输入监控**

> 更换本地签名版本后，系统可能要求重新授权。未授予上述权限时，仍可正常使用项目备注、历史查询、快捷指令和报告功能。

---

## 指标计算方式与限制

| 指标 | 计算方式与限制 |
| --- | --- |
| **操作量** | 双击次数、剪贴板变化次数、输入段数之和。按键数不会重复计入操作量。 |
| **双击** | 使用系统点击序号判定，要求两次点击的前台应用一致，无需记录坐标。 |
| **剪贴板变化** | 每 0.5 秒比较 `changeCount`，同一间隔多次变化会合并。前后前台应用相同时显示推测来源，切换时不归因；后台更新也可能触发变化。 |
| **输入** | 不读取字符和键码。统计非 Command / Control 组合的按下事件（含退格和方向键），一般空闲 2.5 秒后合为一段。按键数不能代表中文或英文字数。 |
| **活跃与空闲** | **默认关闭**。开启后约每 15 秒按当时的前台应用估算，连续 5 分钟无操作后计为空闲；休眠、锁屏、长时间停顿和跨午夜采样间隔会被跳过。仅作估算，不代表工作成果。 |
| **专注块与切换** | 仅基于本地时间戳和分类规则：相邻有应用记录间隔 ≤ 5 分钟且同分类持续 ≥ 10 分钟视为一段专注块；相邻记录间隔 ≤ 30 分钟且应用名不同计为一次切换。 |

---

## 数据与隐私

- **存储路径**：默认保存于 `~/Library/Application Support/ActivityLogger/logs/`，可在设置中更换（更换时不会自动移动旧文件）。
- **忽略名单**：按应用名称关键词（忽略大小写）匹配跳过；`ActivityLogger` 自身始终被忽略，默认预置密码管理工具关键词。
- **本地加密（`.al2` 与 `.al2idx`）**：新记录按本地日期写入 `yyyy-MM-dd.al2`，每行独立使用 **AES-GCM** 加密后 Base64 编码；历史聚合索引 `.cache/daily-index.al2idx` 同样以 AES-GCM 加密。256 位密钥仅保存在本机登录钥匙串中（`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`）。
  - 密钥不可用时仅提示错误，**不会降级为明文写入**。
  - **换机或重装系统前请先使用「导出加密备份…」保存 `.albak` 文件**；单独复制 `.al2` 到另一台机器无法解密。
- **旧版兼容（`.jsonl`）**：若目录中存在 1.0 版本的明文 JSONL 文件，分析层在解码时会自动丢弃原文和坐标；可在设置中使用「迁移旧版 JSONL」安全转存。
- **安全边界**：本地加密不限制已解锁会话内应用对统计与备注的展示，请妥善保管系统账户、导出的 CSV/Markdown 文件、可选快照文件和备份口令。

---

## 项目结构

```text
ActivityLogger/
├── Package.swift
├── build.sh                        # 构建并打包 ad-hoc 签名的 .app
├── LICENSE                         # MIT License
├── README.md / README_EN.md
├── .github/workflows/
│   ├── ci.yml                      # PR / push 自动测试与 release 构建
│   └── release.yml                 # 推 v* tag 自动打包并发布 GitHub Release
├── Resources/
│   ├── Info.plist
│   └── AppIcon.icns                # 应用图标
├── Docs/DESIGN.md                  # 设计记录
├── Sources/ActivityLogger/
│   ├── App/ActivityLoggerApp.swift # 生命周期、MenuBarExtra、活动中心与设置窗口
│   ├── Core/                       # 采集、加密写入、钥匙串、备份迁移、每日索引缓存、快捷指令、快照与权限
│   ├── Analysis/                   # 聚合统计、分类与专注块、周度回顾卡、CSV/Markdown 导出、本机模型封装
│   └── UI/                         # 菜单栏弹窗、概览与 52 周热力图、时间轴、本机助手与设置页
└── Tests/ActivityLoggerTests/
    └── ActivityTests.swift
```

---

## 素序 · SuSuite 原生效率生态

本应用是零依赖、纯本地 macOS 效率四件套 [素序 · SuSuite](https://wanglinwuying.github.io/LocalSuite/)（[总览仓库](https://github.com/wangLinWuYing/LocalSuite)）的一部分，四款工具可完全独立使用，安装在一起可自动联动与同步浅色/深色外观（支持 `activitylogger://dashboard`、`activitylogger://log` 与 CalendarTodo 专注 / MarkWrite 写作里程碑自动记账）：

| 应用 | 定位 | 联动能力 |
| --- | --- | --- |
| [ClipStack](https://github.com/wangLinWuYing/ClipStack) | 剪贴板历史 · OCR · 粘贴栈 | `⌘K` 一键转待办或送入 MarkWrite 素材箱，开会时自动隐身暂停 |
| [CalendarTodo](https://github.com/wangLinWuYing/CalendarTodo) | 屏幕边缘日程 · 待办 · 番茄钟 | 叠加展示 ActivityLogger 7 天节奏，专注完成自动记入项目用时 |
| [MarkWrite](https://github.com/wangLinWuYing/MarkWrite) | 中文长篇 Markdown 写作 · EPUB | 保存时广播脱敏写作里程碑，支持一键打开三合一复盘周报 |
| **ActivityLogger**（当前） | 加密操作节奏 · 专注块 · 复盘 | 本地 AES-GCM 加密归档，向外输出脱敏只读聚合快照 |

---

## 相关文档与协议

- [设计记录（Docs/DESIGN.md）](Docs/DESIGN.md)
- [自动化测试（Tests/ActivityLoggerTests/ActivityTests.swift）](Tests/ActivityLoggerTests/ActivityTests.swift)
- [许可证（MIT）](LICENSE)
