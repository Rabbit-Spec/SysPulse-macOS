<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Resources/README-AppIcon-Dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="Resources/README-AppIcon-Light.png" />
    <img src="Resources/README-AppIcon-Light.png" width="124" height="124" alt="SysPulse Icon" />
  </picture>
  <h1>SysPulse</h1>
  <p><strong>macOS (Apple Silicon) 系统监测、清理与扩展模块管理工具</strong></p>

  <p>
    <a href="https://github.com/Rabbit-Spec/SysPulse-macOS/releases"><img src="https://img.shields.io/github/v/release/Rabbit-Spec/SysPulse-macOS?style=flat-square&color=00B4D8" alt="Latest Release" /></a>
    <a href="https://github.com/Rabbit-Spec/SysPulse-macOS/blob/main/LICENSE"><img src="https://img.shields.io/badge/License-MIT-2EC4B6?style=flat-square" alt="License: MIT" /></a>
    <img src="https://img.shields.io/badge/Platform-macOS%2026%2B%20%7C%20arm64-7209B7?style=flat-square" alt="Platform" />
    <a href="https://space.bilibili.com/7135720"><img src="https://img.shields.io/badge/Bilibili-汤圆__Lyric-FB7299?style=flat-square" alt="Bilibili" /></a>
  </p>

  <p><strong>简体中文</strong> · <a href="README_EN.md">English</a></p>
</div>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Resources/SysPulse-Keynote-Dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="Resources/SysPulse-Keynote-Light.png" />
    <img src="Resources/SysPulse-Keynote-Light.png" width="100%" alt="SysPulse 功能总览" />
  </picture>
</p>

---

## 功能说明

### 1. 状态总览与菜单栏
- **硬件监测**：实时查看 CPU（区分超级核与性能核）、GPU、内存压力、磁盘空间、核心温度与整机功耗。
- **菜单栏显示**：在顶部菜单栏显示 `CPU / GPU`、`内存 / 温度`、`上下行网速` 与 `实时功耗`，窗口退到后台或被遮挡时自动暂停动画。
- **风扇与电池**：读取风扇转速并支持 **自动 / 散热 / 全速** 切换，退出应用时自动恢复系统默认风扇策略；显示内置电池、市电、外置 UPS 以及 AirPods、妙控键鼠板等蓝牙外设电量；支持合盖防休眠开关。

### 2. 网络监控与测速
- **流量统计**：按应用或活跃连接查看实时上下行网速与 24 小时累计流量，开启代理时优先统计物理网卡避免网速重复计算。
- **网络测速**：调用系统 `networkQuality` 测试上下行带宽、延迟与抖动。

### 3. 系统清理、优化、应用与空间
- **系统清理**：扫描系统与应用缓存、浏览器缓存、Xcode 构建缓存、Arduino 下载残留、日志与废纸篓；支持手动添加保护目录，自动跳过运行中的关键服务与 Electron/Chromium 应用缓存，并排除 iCloud 云盘等云目录内的构建产物。
- **系统优化**：提供 18 项系统常规检查（清理失效启动项、残留关联、旧缓存、刷新 DNS 与图标缓存等）及 6 项常见异常快捷修复（重启输入法、通知中心、剪贴板、Spotlight、访达与程序坞、控制中心）。
- **应用管理**：卸载已安装应用并同步清理残留数据与失效替身（Alias / Symlink），支持仅清理数据保留应用本体、联动 Homebrew Cask 卸载；集中查看并管理开机启动项与后台服务。
- **空间分析**：按目录层级与文件类型统计磁盘占用（识别 RAW 照片、AI 模型与开发缓存），提供空间地图（Treemap 矩形树图）、大文件排行与 Quick Look 快速预览。

### 4. 模块中心（默认关闭，按需启用）
首次安装后模块均处于关闭状态，可在顶部导航栏 **「模块」**（`⌘7`）按需开启或拖拽调整顺序：

- **PS Portal 串流画质增强（v0.1.15）**：解锁 PS Portal 局域网串流码率上限，支持 `65 / 100 / 200 Mbps` 三档切换、后台自动待命与内置「连接诊断」（环境检查、6 步握手追踪与脱敏导出），连接后画面直连不经过 Mac 转发。
- **Wi-Fi 低延迟（v0.1.2）**：临时关闭 macOS `awdl0` 接口，减少隔空投送后台扫描造成的无线串流抖动，停用或退出时自动恢复。
- **局域网设备扫描（v0.1.4）**：扫描当前网段在线设备的 IP、MAC、名称与硬件厂商，支持设备改名、自定义图标及导入路由器 DHCP 静态分配 `.csv` 表。
- **UPS 电源管理（v0.1.8）**：读取主流 USB UPS 电量、负载功耗与预计续航；支持按断电阈值自动推出外置硬盘并执行睡眠或关机。
- **Antigravity 扩展（v0.2.1）**：集成开源 Antigravity 黑白双主题、中文界面、会话状态栏与模型额度侧边栏扩展，支持配置热同步与免重启热更新。
- **AI 工具清理（v0.1.4）**：清理 Claude、Codex、Cursor、Antigravity、Ollama、千问、豆包等工具的缓存、超期对话、失效 MCP / Hook 配置与 Git Worktree，支持 SQLite 数据库压缩。
- **软件更新中心（v0.1.6）**：统一检查并更新 App Store、Homebrew、Sparkle、Tailscale 及官网渠道的已安装应用，覆盖 Claude Code、Codex、Gemini CLI 等 AI 命令行工具；正式版自动过滤测试版更新，替换前校验代码签名与开发者身份。
- **iOS 虚拟定位（v0.1.4）**：无需越狱，通过蓝牙或 USB 修改 iPhone 定位，支持地图选点、地点搜索、国内坐标纠偏与定时恢复（需自行导入配件凭据）。
- **剪贴板缓存监控（v0.0.1，由 @Vita 贡献）**：定时统计系统共享剪贴板缓存磁盘占用（默认每 30 分钟，支持 1 小时或仅手动），仅读取文件元数据、按硬链接去重，不读取剪贴板内容，也不自动删除文件；达到 10 GB 与 50 GB 时分级提醒，点击通知直达详情页；内置「缓存大文件」矩形树图（Treemap），支持单击在访达中定位及右键菜单（在访达中显示、复制路径、移入废纸篓）（默认关闭）。

### 5. 权限与电源控制
- **权限管理**：集中查看并授权完全磁盘访问、蓝牙、通知、风扇控制与系统维护权限；首次输入系统密码后支持切换为 Touch ID 验证。
- **后台节流**：Mac 睡眠、息屏或隐藏窗口时自动暂停后台轮询，唤醒后恢复。

---

## 下载与安装

1. 前往 [**GitHub Releases**](https://github.com/Rabbit-Spec/SysPulse-macOS/releases) 页面下载 `SysPulse-v0.1.31.dmg`。
2. 双击打开 DMG 镜像，将 **`SysPulse.app`** 拖入 **`Applications`（应用程序）** 文件夹。
3. 首次打开若遇到未签名开发者提示，可在终端运行以下命令放行：
   ```bash
   sudo xattr -rd com.apple.quarantine /Applications/SysPulse.app
   ```

---

## 从源码编译

SysPulse 使用 **Swift 6 + SwiftUI + AppKit + IOKit** 编写：

```bash
git clone https://github.com/Rabbit-Spec/SysPulse-macOS.git
cd SysPulse-macOS
./scripts/build_app.sh release
```

编译完成后，生成的应用包与 DMG 镜像位于 `../build/` 目录下。

---

## 作者与开源协议

- **作者**：[Rabbit-Spec](https://github.com/Rabbit-Spec)
- **功能贡献**：@Vita（剪贴板缓存监控模块）
- **Bilibili 频道**：[汤圆_Lyric](https://space.bilibili.com/7135720)
- **开源协议**：本项目基于 [MIT License](LICENSE) 开源。
- **功能参考**：「CleanMyMac」、「Mole」、「Cleer」、「Surge」、「accessory-location」
