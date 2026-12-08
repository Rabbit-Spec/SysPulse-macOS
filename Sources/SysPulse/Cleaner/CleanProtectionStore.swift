import Foundation
import SwiftUI
import AppKit
import Observation

/// CleanProtectionStore - 白名单防护规则存储与管理器
/// 配置文件持久化保存在 ~/.config/syspulse/whitelist，支持自定义增删改、通配符与注释。
@Observable
public final class CleanProtectionStore: @unchecked Sendable {
    public static let shared = CleanProtectionStore()

    public var rawText: String = ""
    public var activePatterns: [String] = []
    public var customPatterns: [String] = []
    public var isProtectionSheetPresented: Bool = false
    public var lastErrorMessage: String? = nil
    public var isWhitelistReadBlocked: Bool = false

    // UI state for CleanProtectionListView
    public var showingProtectionList: Bool = false
    public var protectionViewMode: Int = 0
    public var protectionSearchQuery: String = ""
    public var protectionNewPathInput: String = ""
    public var protectionEditorContent: String = ""
    public var showResetConfirm: Bool = false
    public var saveSuccessMessage: String? = nil

    private let lock = NSLock()
    private let primaryConfigURL: URL
    private let secondaryConfigURL: URL

    public static let defaultContent: String = """
# SysPulse 清理保护名单 - 受保护路径绝对不会被清理或删除
# 每行一个路径或通配符规则，以 # 开头的行为注释。
# 支持 $HOME、~ 相对家目录以及 * 通配符。

# 1. 通讯与办公软件核心数据
$HOME/Library/Caches/com.tencent.xinWeChat*
$HOME/Library/Caches/com.tencent.WeChat*
$HOME/Library/Caches/com.tencent.qq*
$HOME/Library/Caches/com.alibaba.DingTalkMac*
$HOME/Library/Caches/com.bytedance.feishu*
$HOME/Library/Caches/com.electron.lark*
$HOME/Library/Caches/com.tinyspeck.slackmacgap*
$HOME/Library/Caches/com.hnc.Discord*
$HOME/Library/Caches/ru.keepcoder.Telegram*

# 2. 现代代码编辑器、IDE 与扩展插件
$HOME/Library/Application Support/Cursor/*
$HOME/Library/Caches/Cursor/*
$HOME/Library/Application Support/Code/*
$HOME/Library/Caches/com.microsoft.VSCode*
$HOME/Library/Application Support/JetBrains*
$HOME/Library/Caches/JetBrains
$HOME/Library/Caches/com.jetbrains.toolbox*
$HOME/Library/Developer/Xcode/UserData/*

# 3. 机器学习、大模型权重与 AI 运行时
$HOME/.ollama/models/*
$HOME/.cache/huggingface*
$HOME/.cache/torch*

# 4. 开发语言依赖包与构建仓库
$HOME/.m2/repository/*
$HOME/.gradle/caches/*
$HOME/.gradle/daemon/*
$HOME/Library/Caches/pypoetry/virtualenvs*
$HOME/Library/Caches/ms-playwright*
$HOME/Library/Caches/tealdeer/tldr-pages

# 5. 网络代理与关键网络工具
$HOME/Library/Caches/com.nssurge.surge-mac/*
$HOME/Library/Application Support/com.nssurge.surge-mac/*
$HOME/Library/Caches/com.nssurge.surge-mac

# 6. 系统原生与云同步关键目录
$HOME/Library/Caches/com.apple.finder
$HOME/Library/Mobile Documents*
$HOME/Library/CloudStorage*
$HOME/Library/Caches/com.apple.FontRegistry*
$HOME/Library/Caches/com.apple.spotlight*
$HOME/Library/Caches/com.apple.Spotlight*
$HOME/Library/Caches/CloudKit*
"""

    public init() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        self.primaryConfigURL = home.appendingPathComponent(".config/syspulse/whitelist")
        self.secondaryConfigURL = home.appendingPathComponent("Library/Application Support/SysPulse/clean-whitelist.txt")

        self.load()
    }

    public var ruleCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return activePatterns.count
    }

    /// Thread-safe fail-closed check used by background cleaning engines before deleting files.
    public func readFailureReason() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return isWhitelistReadBlocked ? (lastErrorMessage ?? "清理保护名单异常，已阻止自动清理") : nil
    }

    public var configFilePath: String {
        primaryConfigURL.path
    }

    // MARK: - Load & Save

    public func load() {
        lock.lock()
        defer { lock.unlock() }

        let fm = FileManager.default

        // 1. Ensure directory exists
        let configDir = primaryConfigURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: configDir.path) {
            try? fm.createDirectory(at: configDir, withIntermediateDirectories: true)
        }

        // 2. Read from primary or fallback (fail-closed if an existing file cannot be read)
        var content: String? = nil
        if fm.fileExists(atPath: primaryConfigURL.path) {
            do {
                content = try String(contentsOf: primaryConfigURL, encoding: .utf8)
            } catch {
                self.isWhitelistReadBlocked = true
                self.lastErrorMessage = "清理保护名单存在但无法读取 (\(error.localizedDescription))，已强制阻断自动清理。"
                self.activePatterns = []
                self.customPatterns = []
                return
            }
        } else if fm.fileExists(atPath: secondaryConfigURL.path) {
            do {
                content = try String(contentsOf: secondaryConfigURL, encoding: .utf8)
            } catch {
                self.isWhitelistReadBlocked = true
                self.lastErrorMessage = "备份保护名单无法读取 (\(error.localizedDescription))，已强制阻断自动清理。"
                self.activePatterns = []
                self.customPatterns = []
                return
            }
        }

        // 3. Only if neither file existed yet, populate with defaults
        if content == nil {
            content = Self.defaultContent
            do {
                try content?.write(to: primaryConfigURL, atomically: true, encoding: .utf8)
                let secDir = secondaryConfigURL.deletingLastPathComponent()
                if !fm.fileExists(atPath: secDir.path) {
                    try fm.createDirectory(at: secDir, withIntermediateDirectories: true)
                }
                try? content?.write(to: secondaryConfigURL, atomically: true, encoding: .utf8)
            } catch {
                self.isWhitelistReadBlocked = true
                self.lastErrorMessage = "初始化默认清理保护名单失败 (\(error.localizedDescription))，已阻断自动清理。"
                self.activePatterns = []
                self.customPatterns = []
                return
            }
        }

        self.isWhitelistReadBlocked = false
        self.lastErrorMessage = nil
        self.rawText = content ?? Self.defaultContent
        self.protectionEditorContent = self.rawText
        parsePatterns(from: self.rawText)
    }

    public func save(text: String) {
        lock.lock()
        defer { lock.unlock() }

        self.rawText = text
        self.protectionEditorContent = text
        let fm = FileManager.default

        let configDir = primaryConfigURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: configDir.path) {
            try? fm.createDirectory(at: configDir, withIntermediateDirectories: true)
        }

        do {
            try text.write(to: primaryConfigURL, atomically: true, encoding: .utf8)
            try? text.write(to: secondaryConfigURL, atomically: true, encoding: .utf8)
            self.lastErrorMessage = nil
            self.isWhitelistReadBlocked = false
        } catch {
            self.lastErrorMessage = "保存保护名单失败: \(error.localizedDescription)"
        }

        parsePatterns(from: text)
    }

    public func resetToDefaults() {
        save(text: Self.defaultContent)
    }

    @discardableResult
    public func addFolderNameRule(_ folderName: String) -> String? {
        let cleaned = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "")
        guard !cleaned.isEmpty, cleaned != "." && cleaned != ".." else { return nil }
        return addRawPattern("*/\(cleaned)")
    }

    @discardableResult
    public func addPath(_ path: String) -> String? {
        var trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.count > 1 && trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else { return nil }

        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        var patternToAdd = trimmed
        if patternToAdd.hasPrefix(homePath) {
            patternToAdd = "$HOME" + patternToAdd.dropFirst(homePath.count)
        } else if patternToAdd.hasPrefix("~") {
            patternToAdd = "$HOME" + patternToAdd.dropFirst(1)
        }

        return addRawPattern(patternToAdd)
    }

    @discardableResult
    private func addRawPattern(_ patternToAdd: String) -> String? {
        // 避免重复写入相同规则
        if activePatterns.contains(patternToAdd) {
            return patternToAdd
        }

        var updated = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !updated.contains("# 用户自定义保护路径") {
            updated += "\n\n# 用户自定义保护路径\n"
        } else {
            updated += "\n"
        }
        updated += patternToAdd + "\n"

        save(text: updated)
        return patternToAdd
    }

    public func removePattern(_ pattern: String) {
        let lines = rawText.components(separatedBy: .newlines)
        let normalizedTarget = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = lines.filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed != normalizedTarget && trimmed != normalizedTarget.replacingOccurrences(of: "$HOME", with: "~")
        }
        save(text: filtered.joined(separator: "\n"))
    }

    // MARK: - Pattern Parsing & Matching

    private func parsePatterns(from text: String) {
        let lines = text.components(separatedBy: .newlines)
        var patterns: [String] = []
        var customList: [String] = []
        var isCustomSection = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("#") {
                if trimmed.contains("用户自定义") {
                    isCustomSection = true
                }
                continue
            }

            patterns.append(trimmed)
            if isCustomSection {
                customList.append(trimmed)
            }
        }

        self.activePatterns = patterns
        self.customPatterns = customList
    }

    /// Fast safe protection evaluation across any thread
    public func isProtected(path: String) -> Bool {
        matchedPattern(for: path) != nil
    }

    private static func stripTrailingSlashes(_ path: String) -> String {
        var result = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while result.count > 1 && result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }

    private static func normalizePathVariants(_ rawPath: String) -> [String] {
        let cleaned = stripTrailingSlashes(URL(fileURLWithPath: rawPath).standardized.path)
        var variants: [String] = [cleaned]
        let symlinkPairs: [(alias: String, canonical: String)] = [
            ("/tmp", "/private/tmp"),
            ("/var", "/private/var"),
            ("/etc", "/private/etc")
        ]
        for pair in symlinkPairs {
            if cleaned == pair.alias || cleaned.hasPrefix(pair.alias + "/") {
                variants.append(pair.canonical + String(cleaned.dropFirst(pair.alias.count)))
            } else if cleaned == pair.canonical || cleaned.hasPrefix(pair.canonical + "/") {
                variants.append(pair.alias + String(cleaned.dropFirst(pair.canonical.count)))
            }
        }
        return variants
    }

    /// Returns the first matching whitelist rule pattern if protected, otherwise nil.
    public func matchedPattern(for path: String) -> String? {
        lock.lock()
        let patterns = self.activePatterns
        let customs = Set(self.customPatterns)
        lock.unlock()

        let home = Self.stripTrailingSlashes(FileManager.default.homeDirectoryForCurrentUser.standardized.path)
        let targetVariants = Self.normalizePathVariants(path)
        let standardizedTarget = targetVariants[0]

        // Built-in guard for modern macOS FileProvider cloud sync roots (Dropbox, OneDrive, Google Drive, etc.)
        let cloudStorageRoot = "\(home)/Library/CloudStorage"
        if standardizedTarget == cloudStorageRoot || standardizedTarget.hasPrefix(cloudStorageRoot + "/") {
            return "$HOME/Library/CloudStorage*"
        }

        let jetbrainsCacheRoot = "\(home)/Library/Caches/JetBrains"
        let isJetBrainsVersionedChild: Bool = {
            guard standardizedTarget.hasPrefix(jetbrainsCacheRoot + "/") else { return false }
            let rel = String(standardizedTarget.dropFirst(jetbrainsCacheRoot.count + 1))
            guard let firstSeg = rel.split(separator: "/").first.map(String.init) else { return false }
            return JetBrainsCacheVersionPolicy.isObsoleteVersionCacheFolder(named: firstSeg, home: home)
        }()

        for pattern in patterns {
            let trimmedPattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedPattern.isEmpty { continue }

            if isJetBrainsVersionedChild && !customs.contains(trimmedPattern) && trimmedPattern == "$HOME/Library/Caches/JetBrains*" {
                continue
            }

            let expandedRaw = trimmedPattern
                .replacingOccurrences(of: "$HOME", with: home)
                .replacingOccurrences(of: "~", with: home)
            let expandedPattern = Self.stripTrailingSlashes(expandedRaw)

            // 0. Global folder name rule (`*/<FolderName>` or `named:<FolderName>`)
            if expandedPattern.hasPrefix("*/") {
                let targetName = String(expandedPattern.dropFirst(2))
                if !targetName.isEmpty && !targetName.contains("/") {
                    let components = URL(fileURLWithPath: standardizedTarget).pathComponents
                    if components.contains(targetName) {
                        return pattern
                    }
                }
            } else if expandedPattern.hasPrefix("named:") {
                let targetName = String(expandedPattern.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !targetName.isEmpty && URL(fileURLWithPath: standardizedTarget).pathComponents.contains(targetName) {
                    return pattern
                }
            }

            // 1. Wildcard Pattern (ends with *)
            if expandedPattern.hasSuffix("*") {
                let prefixRaw = String(expandedPattern.dropLast())
                let prefixVariants = prefixRaw.hasPrefix("/") ? Self.normalizePathVariants(prefixRaw) : [prefixRaw]
                for target in targetVariants {
                    for prefix in prefixVariants {
                        let normalizedPrefix = (prefix.count > 1 && prefixRaw.hasSuffix("/")) ? prefix + "/" : prefix
                        if target.hasPrefix(normalizedPrefix) {
                            return pattern
                        }
                    }
                }
                continue
            }

            let patternVariants = expandedPattern.hasPrefix("/")
                ? Self.normalizePathVariants(expandedPattern)
                : [expandedPattern]

            // 2 & 3. Exact & directory containment match across /tmp <-> /private/tmp equivalents
            for target in targetVariants {
                for candPattern in patternVariants {
                    if target == candPattern {
                        return pattern
                    }
                    let prefix = candPattern == "/" ? "/" : candPattern + "/"
                    if target.hasPrefix(prefix) {
                        return pattern
                    }
                }
            }

            // 4. In case pattern is a Bundle ID or specific folder name
            if !expandedPattern.contains("/") && standardizedTarget.contains(expandedPattern) {
                return pattern
            }
        }

        return nil
    }
}

/// 识别 ~/Library/Caches/JetBrains/<Product><YYYY.N> 旧版本 IDE 缓存，仅对无对应已装版本的旧子目录放行
public enum JetBrainsCacheVersionPolicy {
    public struct ParsedCacheVersion: Sendable {
        public let productKey: String
        public let majorMinor: String
    }

    private static let productAliases: [(cachePrefix: String, bundleKeywords: [String])] = [
        ("intellijidea", ["intellij idea", "intellijidea"]),
        ("pycharm", ["pycharm"]),
        ("webstorm", ["webstorm"]),
        ("goland", ["goland"]),
        ("clion", ["clion"]),
        ("phpstorm", ["phpstorm"]),
        ("rubymine", ["rubymine"]),
        ("datagrip", ["datagrip"]),
        ("rider", ["rider"]),
        ("rustrover", ["rustrover"]),
        ("dataspell", ["dataspell"]),
        ("aqua", ["aqua"])
    ]

    public static func parseCacheFolderName(_ name: String) -> ParsedCacheVersion? {
        let lower = name.lowercased()
        guard let matched = productAliases.first(where: { lower.hasPrefix($0.cachePrefix) }) else {
            return nil
        }
        let remainder = String(lower.dropFirst(matched.cachePrefix.count))
        guard let regex = try? NSRegularExpression(pattern: #"^(?:ce)?(20\d{2}\.\d+)(?:$|\D)"#),
              let hit = regex.firstMatch(in: remainder, range: NSRange(location: 0, length: (remainder as NSString).length)),
              let range = Range(hit.range(at: 1), in: remainder) else {
            return nil
        }
        return ParsedCacheVersion(productKey: matched.cachePrefix, majorMinor: String(remainder[range]))
    }

    public static func installedIDEVersions(home: String = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path) -> Set<String> {
        let fm = FileManager.default
        let searchRoots = [
            "/Applications",
            "/Applications/JetBrains Toolbox",
            "\(home)/Applications",
            "\(home)/Applications/JetBrains Toolbox",
            "\(home)/Library/Application Support/JetBrains/Toolbox/apps"
        ]

        var installedKeys = Set<String>()
        for root in searchRoots {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue else { continue }
            let rootURL = URL(fileURLWithPath: root, isDirectory: true)
            guard let enumerator = fm.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            while let entry = enumerator.nextObject() as? URL {
                let relDepth = entry.pathComponents.count - rootURL.pathComponents.count
                if relDepth > 4 {
                    enumerator.skipDescendants()
                    continue
                }
                guard entry.pathExtension.lowercased() == "app" else { continue }
                enumerator.skipDescendants()

                guard let fresh = FreshBundleInfo.read(at: entry, requireBundleID: false) else { continue }
                let bidLower = fresh.bundleID.lowercased()
                let nameLower = (fresh.displayName ?? fresh.bundleName ?? entry.deletingPathExtension().lastPathComponent).lowercased()
                guard bidLower.hasPrefix("com.jetbrains.") || productAliases.contains(where: { alias in
                    alias.bundleKeywords.contains { nameLower.contains($0) }
                }) else {
                    continue
                }
                guard let shortVer = fresh.shortVersion ?? fresh.buildVersion else { continue }
                let parts = shortVer.split(separator: ".")
                guard parts.count >= 2 else { continue }
                let majorMinor = "\(parts[0]).\(parts[1])"

                for alias in productAliases where alias.bundleKeywords.contains(where: { nameLower.contains($0) || bidLower.contains($0.replacingOccurrences(of: " ", with: "")) }) {
                    installedKeys.insert("\(alias.cachePrefix)|\(majorMinor)")
                }
            }
        }
        return installedKeys
    }

    public static func isObsoleteVersionCacheFolder(named name: String, home: String = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path) -> Bool {
        guard let parsed = parseCacheFolderName(name) else {
            return false
        }
        let installed = installedIDEVersions(home: home)
        return !installed.contains("\(parsed.productKey)|\(parsed.majorMinor)")
    }
}
