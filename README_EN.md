# ActivityLogger

[中文文档](README.md) | **English**

A lightweight, local-only **macOS 14+ native menu bar app** for reviewing your daily operation volume, active hours, app category rhythm, focus blocks, and project time.

Built purely with **Swift, SwiftUI, Charts, CryptoKit, Security, CommonCrypto, and AppIntents** — **zero third-party dependencies, no network calls, no cloud sync**. It records statistical metadata only (never keystroke characters, clipboard text, or cursor coordinates), encrypted line-by-line with AES-GCM using a device-bound macOS Keychain key.

---

## Highlights

- **Menu Bar Native**: Lives in the menu bar with no Dock icon. Check today's counts, expand **Quick Note** (with recent project suggestions), pause/resume tracking, or open the Activity Center.
- **Overview, Focus Blocks & 52-Week Heatmap**: Switch across **Day / Week / Last 7 Days / Month / Last 30 Days / Year** (weeks start on Monday). View expandable focus blocks (≥ 10 min same-category streaks), app switch counts, category distribution, and a 52-week GitHub-style activity heatmap. Click any day, category, or app to drill down into the timeline.
- **Timeline & Exports**: Filter by date, type, app, category, project, or note. Export filtered results as CSV or copy/export a structured **Markdown report** (notes are excluded from all exports).
- **Silent Weekly Brief & On-Device Assistant**: Deterministic summary, quick Q&A, and a quiet "Last Week's Rhythm" card every week. On **macOS 26+ with Apple Intelligence**, optionally click Generate / Polish to query the on-device `FoundationModels` LLM with aggregated stats only.
- **Encrypted Backup & Legacy Migration**:
  - Export/import a password-protected `.albak` archive (PBKDF2-HMAC-SHA256 + AES-GCM) for migrating across Macs; imports re-encrypt with the target Mac's Keychain key and deduplicate automatically.
  - One-click migration for legacy v1 `.jsonl` files (drops text/coordinates, moves originals to `legacy-migrated/`).
- **macOS Ecosystem Integration**:
  - Built-in **Apple Shortcuts (`AppIntents`)**: *Log Project Time* and *Get Today's Activity Summary*.
  - Opt-in read-only aggregate snapshot (`widget-snapshot.json`, `0o600`, no notes) for widgets, Raycast, or SwiftBar.
- **Encrypted Daily Index Cache**: Historical daily summaries are cached in `.cache/daily-index.al2idx` (AES-GCM encrypted, automatically invalidated on source file or rule changes) for instant annual heatmap loading.
- **Sleep/Lock Awareness & Safe Cleanup**: Pauses duration estimation on sleep/lock. Storage threshold alerts (default 30 MB) never auto-delete; optional manual cleanup moves 90+ day old logs to Trash after confirmation.

---

## Install

### Homebrew (Recommended)

```bash
brew install --cask wangLinWuYing/tap/activitylogger
```

To upgrade:

```bash
brew upgrade --cask wangLinWuYing/tap/activitylogger
```

> Because the app is ad-hoc signed, right-click `ActivityLogger.app` in Finder → **Open** on first launch if Gatekeeper prompts.

## Build from Source

Requires macOS 14+ and Xcode / Swift 5.9+. On-device LLM generation requires macOS 26+ SDK & runtime with Apple Intelligence enabled.

```bash
# Run unit tests
swift test

# Run full suite including temporary Keychain verification
ACTIVITY_TEST_KEYCHAIN=1 swift test

# Build release and package ad-hoc signed .app bundle
./build.sh

# Launch the built app
open dist/ActivityLogger.app
```

> Double-click and keystroke counting require **Accessibility** and **Input Monitoring** permissions in **System Settings → Privacy & Security**. After replacing an ad-hoc signed build, macOS may ask to re-enable those permissions.

---

## Privacy & Security

- Logs are stored locally at `~/Library/Application Support/ActivityLogger/logs/` (`yyyy-MM-dd.al2`, `0o600`).
- Each line is sealed with AES-GCM using a 256-bit key stored in the login Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). If the Keychain key is unavailable, writes fail safely without falling back to plaintext.
- Export an `.albak` encrypted backup before wiping or migrating to a new Mac.

---

## License

[MIT](LICENSE)
