<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Resources/README-AppIcon-Dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="Resources/README-AppIcon-Light.png" />
    <img src="Resources/README-AppIcon-Light.png" width="124" height="124" alt="SysPulse Icon" />
  </picture>
  <h1>SysPulse</h1>
  <p><strong>System monitor, cleaner, and modular utility toolkit for macOS (Apple Silicon)</strong></p>

  <p>
    <a href="https://github.com/Rabbit-Spec/SysPulse-macOS/releases"><img src="https://img.shields.io/github/v/release/Rabbit-Spec/SysPulse-macOS?style=flat-square&color=00B4D8" alt="Latest Release" /></a>
    <a href="https://github.com/Rabbit-Spec/SysPulse-macOS/blob/main/LICENSE"><img src="https://img.shields.io/badge/License-MIT-2EC4B6?style=flat-square" alt="License: MIT" /></a>
    <img src="https://img.shields.io/badge/Platform-macOS%2026%2B%20%7C%20arm64-7209B7?style=flat-square" alt="Platform" />
    <a href="https://space.bilibili.com/7135720"><img src="https://img.shields.io/badge/Bilibili-汤圆__Lyric-FB7299?style=flat-square" alt="Bilibili" /></a>
  </p>

  <p><a href="README.md">简体中文</a> · <strong>English</strong></p>
</div>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Resources/SysPulse-Keynote-Dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="Resources/SysPulse-Keynote-Light.png" />
    <img src="Resources/SysPulse-Keynote-Light.png" width="100%" alt="SysPulse Overview" />
  </picture>
</p>

---

## Features

### 1. System Overview & Menu Bar
- **Hardware Monitoring**: Real-time metrics for CPU (super cores and performance cores), GPU, memory pressure, disk space, temperatures, and system power draw.
- **Menu Bar HUD**: Displays `CPU / GPU`, `RAM / Temp`, `Network Speed`, and `Power` in the menu bar, pausing animations automatically when the window is hidden or occluded.
- **Fans & Power**: Reads fan speeds with **Auto / Cooling / Max** modes and restores the system default fan policy on exit; shows internal battery, AC power, external UPS status, and Bluetooth battery levels for AirPods and Magic accessories; includes a clamshell sleep-prevention toggle.

### 2. Network Monitor & Speed Test
- **Per-App Traffic**: Tracks real-time upload/download rates and 24-hour usage per app or active socket, reading physical interfaces when a TUN proxy is active to avoid double counting.
- **Speed Test**: Uses macOS `networkQuality` to measure bandwidth, latency (RPM), and jitter.

### 3. Cleanup, Optimization, Apps & Disk Space
- **System Cleanup**: Scans system/app caches, browser caches, Xcode build artifacts, Arduino staging leftovers, logs, and Trash; supports custom exclusion folders, preserves caches of running critical services and Electron/Chromium apps, and skips build artifacts inside cloud folders such as iCloud Drive.
- **System Optimization**: Includes 18 maintenance checks (broken launch items, stale file associations, old caches, DNS and icon cache refresh) plus 6 quick fixes (input method, Notification Center, Universal Clipboard, Spotlight, Finder & Dock, Control Center).
- **App & Startup Manager**: Uninstalls apps along with leftover files and broken aliases/symlinks (with options to clear app data only or uninstall via Homebrew Cask), and manages LaunchAgents, LaunchDaemons, and Login Items.
- **Disk Space Analysis**: Breaks down storage usage by folder hierarchy and file category (including RAW photos, AI model weights, and build caches), with a Squarified Treemap view, largest-files list, and Quick Look preview.

### 4. Modules (Disabled by Default, Enable on Demand)
All optional modules stay off after installation and run no background tasks until enabled under **Modules** (`⌘7`), with drag-and-drop reordering:

- **PS Portal Bitrate Enhancer (v0.1.13)**: Unlocks PS Portal's LAN streaming bitrate cap with `65 / 100 / 200 Mbps` profiles, background auto-standby, and built-in Connection Diagnostics (environment checks, 6-step handshake trace, and sanitized report export); video streams directly to Portal without routing through the Mac.
- **Wi-Fi Low Latency (v0.1.2)**: Temporarily disables macOS `awdl0` to prevent background AirDrop scanning spikes during wireless streaming, restoring it automatically on exit.
- **LAN Device Scanner (v0.1.4)**: Discovers active devices on the local subnet with IP, MAC, hostname, and vendor lookup, supporting custom labels, icons, quick copy, and router DHCP `.csv` import.
- **UPS Power Manager (v0.1.8)**: Reads battery charge, load wattage, and runtime from USB UPS units; safely ejects external drives and triggers sleep or shutdown at configurable thresholds.
- **Antigravity Extension (v0.2.1)**: Integrates open-source Antigravity light/dark themes, Chinese UI localization, session telemetry, and quota sidebar toggles with hot-sync and restart-free updates.
- **AI Tool Cleaner (v0.1.4)**: Cleans caches, expired sessions, broken MCP/Hook configs, and Git worktrees across Claude, Codex, Cursor, Antigravity, Ollama, QwenWork, and DoubaoWork, with SQLite compaction.
- **Software Updater (v0.1.6)**: Checks and installs app and CLI updates across App Store, Homebrew, Sparkle, Tailscale, vendor direct downloads, and AI CLIs (Claude Code, Codex, Gemini CLI); filters out pre-release builds for stable apps and verifies code signatures and Team ID before replacement.
- **iOS Virtual Location (v0.1.4)**: Simulates iPhone GPS location over Bluetooth or USB without jailbreak, with map pin selection, place search, GCJ-02 coordinate offset, and timed restore (requires user-supplied accessory credentials).
- **Clipboard Cache Monitor (v0.0.1, contributed by @Vita)**: Tracks shared pasteboard cache disk usage on a configurable schedule (default every 30 minutes, with 1-hour and manual-only options), deduplicates hardlinks using filesystem metadata only, never reads clipboard contents or deletes files, sends tiered alerts at 10 GB and 50 GB (clicking notifications jumps directly to the module), and includes a Treemap view for the largest cache files with Finder reveal, copy path, and move-to-Trash context menu actions (disabled by default).

### 5. Permissions & Power Efficiency
- **Permission Center**: Manages Full Disk Access, Bluetooth, Notifications, Fan Control, and maintenance privileges in one place, using Touch ID after initial password setup.
- **Sleep & Idle Throttling**: Pauses background polling when the Mac sleeps, turns off the display, or hides the main window.

---

## Download & Installation

1. Download `SysPulse-v0.1.30.dmg` from [**GitHub Releases**](https://github.com/Rabbit-Spec/SysPulse-macOS/releases).
2. Open the DMG and drag **`SysPulse.app`** into **`Applications`**.
3. If macOS shows an unsigned developer prompt on first launch, run:
   ```bash
   sudo xattr -rd com.apple.quarantine /Applications/SysPulse.app
   ```

---

## Build from Source

SysPulse is built with **Swift 6 + SwiftUI + AppKit + IOKit**:

```bash
git clone https://github.com/Rabbit-Spec/SysPulse-macOS.git
cd SysPulse-macOS
./scripts/build_app.sh release
```

Built `.app` bundles and `.dmg` images are output to `../build/`.

---

## Author & License

- **Author**: [Rabbit-Spec](https://github.com/Rabbit-Spec)
- **Contributor**: @Vita (Clipboard Cache Monitor module)
- **Bilibili**: [汤圆_Lyric](https://space.bilibili.com/7135720)
- **License**: Released under the [MIT License](LICENSE).
- **References**: CleanMyMac, Mole, Cleer, Surge, accessory-location
