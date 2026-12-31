# ActivityLogger · 素时账本

> **The encrypted offline time ledger of [SuSuite (1 + 4)](https://github.com/wangLinWuYing/SuSuite).**  
> Understand your focus rhythm, golden hours, and weekly output — **zero permissions required by default, AES-GCM-256 encrypted on disk, zero cloud, MIT open-source**.

[中文文档](README.md) · [SuSuite Portal](https://wanglinwuying.github.io/SuSuite/) · [Protocol Spec](https://github.com/wangLinWuYing/SuSuite/blob/main/PROTOCOL.md) · [Privacy](https://github.com/wangLinWuYing/SuSuite/blob/main/PRIVACY.md)

---

## Highlights

- **Zero-Permission Focus Tracking**: Measures active foreground focus duration and category distribution immediately on launch — no Accessibility or Input Monitoring prompts unless you explicitly opt into optional mouse/keyboard telemetry.
- **Golden Hours Discovery**: Automatically finds your most productive consecutive 2-hour focus window each week.
- **AES-GCM-256 Local Vault**: Every daily `.al2` log is encrypted with a 256-bit key stored in your macOS Keychain. Never records typed content or clipboard text.
- **Shareable Porcelain Review Cards & Plain-Chat Briefs**: Export 4-card narrative PNGs or zero-Markdown weekly summaries for WeChat / Slack / Feishu.
- **SuSuite Context Sync**: Automatically receives completed CalendarTodo focus blocks, desensitized MarkWrite writing milestones, and Personal Workbench active project tags.

---

## Install (macOS 14+)

```bash
brew tap wangLinWuYing/tap
brew install --cask activitylogger
```

Or download `ActivityLogger-*-macOS.zip` from [GitHub Releases](https://github.com/wangLinWuYing/ActivityLogger/releases).

---

## Build & Test

```bash
swift test
./build.sh
```

---

## License

MIT © [wangLinWuYing](https://github.com/wangLinWuYing)
