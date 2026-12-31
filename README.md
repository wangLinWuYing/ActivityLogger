# 素时账本 · ActivityLogger

**中文** | [English](README_EN.md)

[![CI](https://github.com/wangLinWuYing/ActivityLogger/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/wangLinWuYing/ActivityLogger/actions/workflows/ci.yml)
![macOS 14.0+](https://img.shields.io/badge/macOS-14.0+-000000?logo=apple&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-0-1E8C76)
![MIT License](https://img.shields.io/badge/License-MIT-blue)
[![Latest Release](https://img.shields.io/github/v/release/wangLinWuYing/ActivityLogger?label=Release)](https://github.com/wangLinWuYing/ActivityLogger/releases/latest)

**一款不联网、免高危权限的 macOS 14+ 原生时间与专注账本。** 属于 [素序 · SuSuite（1 + 4）](https://wanglinwuying.github.io/SuSuite/) 开源免费效率生态。

默认安静记录前台专注时长、52 周热力图与「黄金心流 2 小时时段」，**不读取键盘输入文字、不要求辅助功能/输入监控权限、不上传服务器**。全部日志使用本机钥匙串密钥逐行 AES-GCM 加密。

<p align="center">
  <img src="https://raw.githubusercontent.com/wangLinWuYing/SuSuite/main/assets/screenshots/activitylogger.png" alt="素时账本 ActivityLogger 52 周专注热力图与黄金心流界面" width="840" />
</p>

> 隐私承诺与权限说明请见 [PRIVACY.md](PRIVACY.md)，版本演进请见 [CHANGELOG.md](CHANGELOG.md)。

---

## 核心特性（v3.5.0）

- **默认免高危权限 · 去极客化专注视窗**：开箱即用估算前台专注时长与每日专注目标细进度条；菜单栏与总览默认隐藏双击/按键统计与缺权限警告，极客指标可随时在设置中按需打开。
- **黄金心流时段发现 & 52 周热力图**：自动从 24 小时分布里找出你最容易进入心流的连续 2 小时窗口；在免权限模式下，52 周热力图、月历热力图与趋势图全部直接以**专注活跃分钟**驱动。
- **4 张素瓷叙事复盘组图 & 群聊纯文本周报**：任意日/周/月/年周期一键导出 1080×1350 素瓷单张明信片或 **4 张去极客化叙事复盘组图**（自动融入墨写脱敏字数产出）；周报卡片支持一键「复制群聊纯文本」直贴微信/飞书。
- **静默周度回顾 & 可选脱敏复盘**：支持 macOS 26 本机模型，也支持在 macOS 14/15 按需接入本机 Ollama / DeepSeek / Kimi（仅发送脱敏汇总数字，绝不上传备注正文）。
- **本机加密 & 零服务器 iCloud 备份**：逐行 AES-GCM 加密 + 钥匙串密钥；支持一键将口令加密的 `.albak` 备份包落盘至 `iCloud 云盘 / SuSuite / ActivityLogger-Backups/` 跨机迁移。
- **素序 1 + 4 本地联动**：自动接收 CalendarTodo 番茄钟专注段与墨写 MarkWrite 写作里程碑，支持一键切换「写作者 / 上班族 / 安静单品」联动套餐与外观同步。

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

**默认模式（推荐）无需授予任何高危系统权限**：安装后直接开启前台专注时长估算、52 周热力图、黄金心流时段发现、明信片导出与加密备份。

仅当你主动在「设置」中勾选进阶的「双击统计」或「输入段数统计」时，才需按需在 **系统设置 → 隐私与安全性** 中授予辅助功能或输入监控权限。

---

## 指标计算方式与限制

| 指标 | 计算方式与限制 |
| --- | --- |
| **前台专注与空闲（默认开启）** | 免高危权限，每 15 秒按当前前台应用估算，连续 5 分钟无操作后计为空闲；休眠、锁屏、长时间停顿和跨午夜采样间隔会被跳过。 |
| **黄金心流时段** | 自动从 24 小时分布里找出累计专注时长最高的连续 2 小时窗口，用于辅助安排创作与深度工作。 |
| **专注块与切换** | 仅基于本地时间戳和分类规则：相邻有应用记录间隔 ≤ 5 分钟且同分类持续 ≥ 10 分钟视为一段专注块；相邻记录间隔 ≤ 30 分钟且应用名不同计为一次切换。 |
| **双击 / 剪贴板 / 输入（默认关闭，按需开启）** | 仅记录统计次数与段落，绝不保存具体输入的字符、剪贴板原文和鼠标坐标。 |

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

本应用是零依赖、纯本地 macOS 效率四件套 [素序 · SuSuite](https://wanglinwuying.github.io/SuSuite/)（[总览仓库](https://github.com/wangLinWuYing/SuSuite)）的一部分，四款工具可完全独立使用，安装在一起可自动联动与同步浅色/深色外观（支持 `activitylogger://dashboard`、`activitylogger://log` 与 CalendarTodo 专注 / MarkWrite 写作里程碑自动记账）：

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
