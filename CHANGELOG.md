# Changelog · 素时账本（ActivityLogger）

All notable changes to ActivityLogger are documented in this file.

## [3.5.1] - 2027-01-01
### Added
- **Elevated「项目投入分布」Project Ledger Card**: Ranked Pine-Jade share bars with `%` breakdown, active Workbench project badge (clickable to `suworkbench://project`), 1-click Timeline drill-down, and prefilled `+ 记一笔`.
- **Workbench Project Context Sync (`project.activated` + Cold-Start Hydration)**: Receives active project context from Personal Workbench, displays a clickable quiet pill in the menu bar popover, prefills「快速记一笔」, and auto-tags untitled CalendarTodo focus sessions.
- **Plain-Chat Weekly Brief (`WeeklyBrief.plainChatText`)**: Zero-Markdown weekly rhythm summary ready to paste into WeChat, WeCom, Feishu, or DingTalk.
- **Menu Bar Polish**: Added `⌘,` Settings shortcut and explicit `"退出素时账本"` quit item; `writer`/`office` presets auto-enable read-only snapshot export.

### Fixed
- **Zero-Permission Heatmap & Charts**: Introduced `OverviewMetricAxis` so 52-week heatmaps, monthly grids, and hourly bar charts plot active focus duration when optional mouse/keyboard trackers are disabled (default mode).

## [3.5.0] - 2026-12-31
### Added
- **Zero-Permission Default Onboarding**: Tracks active foreground focus time out of the box with no Accessibility or Input Monitoring prompts; mouse/keyboard/clipboard metrics are strictly opt-in under Settings → 高级统计.
- **Golden Hours Analyzer**: Automatically discovers your peak consecutive 2-hour deep-focus window.
- **4-Card Narrative Porcelain Review PNGs**: Export gentle weekly review cards with optional desensitized MarkWrite word-count milestones.

## [3.4.0] - 2026-12-30
### Added
- **SuSuite (`1 + 4`) Local Integration**: `activitylogger://` URL scheme, scene presets (`writer` / `office` / `quiet`), and cross-app theme sync.
- **Encrypted `.albak` Backups**: Password-protected AES-GCM-256 portable archives with deduplicated import.
