import Foundation
import SwiftUI
import AppKit
import CoreServices
import Carbon
import Darwin
import Observation

@Observable
@MainActor
public final class AppUninstallerEngine {
    public static let shared = AppUninstallerEngine()

    public var status: UninstallerStatus = .idle
    public var scanProgress: Double = 0.0
    public var currentScanningApp: String = ""

    public var installedApps: [InstalledAppInfo] = [] {
        didSet {
            recomputeCategoryStats()
            recomputeFilteredDisplayItems()
        }
    }
    public var orphanedResidues: [OrphanedResidueItem] = [] {
        didSet {
            recomputeCategoryStats()
            recomputeFilteredDisplayItems()
            recomputeFilteredOrphans()
        }
    }

    public var selectedCategory: AppCategoryFilter = .all {
        didSet {
            if oldValue != selectedCategory {
                recomputeFilteredDisplayItems()
            }
        }
    }
    public var selectedItemIDs: Set<UUID> = []
    public var expandedAppIDs: Set<UUID> = []

    public var selectedAppIDs: Set<UUID> = []
    public var selectedResidueIDs: Set<UUID> = []
    public var excludedComponentIDs: Set<UUID> = []
    public var commandLineTools: [CommandLineToolItem] = [] {
        didSet { recomputeFilteredCommandLineTools() }
    }
    public var selectedCliToolIDs: Set<UUID> = []
    public var collapsedCliSources: Set<CommandLineToolSource> = []
    public var ignoredOrphanPaths: Set<String> = [] {
        didSet {
            UserDefaults.standard.set(Array(ignoredOrphanPaths), forKey: "SP_Uninstaller_IgnoredOrphans")
            recomputeFilteredOrphans()
        }
    }
    public var useHomebrewZapWhenAvailable: Bool = false
    public var hoveredCliToolID: UUID? = nil
    public var selectedTab: UninstallerSubTab = .installedApps

    public var searchQuery: String = "" {
        didSet {
            if oldValue != searchQuery {
                recomputeFilteredDisplayItems()
                recomputeFilteredCommandLineTools()
                recomputeFilteredOrphans()
            }
        }
    }
    public var sortOption: AppSortOption = .sizeDesc {
        didSet {
            if oldValue != sortOption {
                recomputeFilteredDisplayItems()
            }
        }
    }
    public var sortOrder: ProcessSortOrder = .descending {
        didSet {
            if oldValue != sortOrder {
                recomputeFilteredDisplayItems()
            }
        }
    }

    public var deleteMode: UninstallerDeleteMode = .moveToTrash {
        didSet {
            UserDefaults.standard.set(deleteMode.rawValue, forKey: "SP_Uninstaller_DeleteMode")
        }
    }

    public var isOptionsPresented: Bool = false
    public var hoveredItemID: UUID? = nil

    public var lastUninstallDate: Date? = nil
    public var lastUninstalledBytes: Int64 = 0
    public var lastUninstalledCount: Int = 0
    public var statusMessage: String = ""
    public var lastRemainingSystemExtensions: [String] = []
    public var officialUninstallerAlertApp: InstalledAppInfo? = nil

    private var currentScanTask: Task<Void, Never>? = nil

    public init() {
        let savedBytes = UserDefaults.standard.integer(forKey: "PG_Uninstaller_LastFreedBytes")
        if savedBytes > 0 {
            self.lastUninstalledBytes = Int64(savedBytes)
        }
        if let savedDate = UserDefaults.standard.object(forKey: "PG_Uninstaller_LastDate") as? Date {
            self.lastUninstallDate = savedDate
        }
        if let savedMode = UserDefaults.standard.string(forKey: "SP_Uninstaller_DeleteMode"),
           let mode = UninstallerDeleteMode(rawValue: savedMode) {
            self.deleteMode = mode
        }
        let ignored = UserDefaults.standard.stringArray(forKey: "SP_Uninstaller_IgnoredOrphans") ?? []
        self.ignoredOrphanPaths = Set(ignored)
    }

    // MARK: - State Checks

    public var isScanning: Bool {
        if case .scanning = status { return true }
        return false
    }

    public var isUninstalling: Bool {
        if case .uninstalling = status { return true }
        return false
    }

    // MARK: - Computed Totals & Formatted Strings

    public var totalAppsBytes: Int64 {
        installedApps.reduce(0) { $0 + $1.totalSizeBytes }
    }

    public var totalOrphanedBytes: Int64 {
        orphanedResidues.reduce(0) { $0 + $1.sizeBytes }
    }

    public var totalAllBytes: Int64 {
        totalAppsBytes + totalOrphanedBytes
    }

    public func removableBytes(for app: InstalledAppInfo) -> Int64 {
        app.components
            .filter { $0.isSafeToTrash && !excludedComponentIDs.contains($0.id) }
            .reduce(0) { $0 + $1.sizeBytes }
    }

    public var selectedBytes: Int64 {
        var seenPaths = Set<String>()
        var total: Int64 = 0
        for app in installedApps where selectedItemIDs.contains(app.id) || selectedAppIDs.contains(app.id) {
            for comp in app.components where comp.isSafeToTrash && !excludedComponentIDs.contains(comp.id) {
                let p = comp.path.standardizedFileURL.path
                if seenPaths.insert(p).inserted {
                    total += comp.sizeBytes
                }
            }
        }
        for res in orphanedResidues where selectedItemIDs.contains(res.id) || selectedResidueIDs.contains(res.id) {
            let p = res.path.standardizedFileURL.path
            if seenPaths.insert(p).inserted {
                total += res.sizeBytes
            }
        }
        return total
    }

    public var selectedAppsBytes: Int64 {
        var seenPaths = Set<String>()
        var total: Int64 = 0
        for app in installedApps where selectedItemIDs.contains(app.id) || selectedAppIDs.contains(app.id) {
            for comp in app.components where comp.isSafeToTrash && !excludedComponentIDs.contains(comp.id) {
                let p = comp.path.standardizedFileURL.path
                if seenPaths.insert(p).inserted {
                    total += comp.sizeBytes
                }
            }
        }
        return total
    }

    public var selectedResiduesBytes: Int64 {
        orphanedResidues
            .filter { selectedItemIDs.contains($0.id) || selectedResidueIDs.contains($0.id) }
            .reduce(0) { $0 + $1.sizeBytes }
    }

    public var formattedSelectedBytes: String {
        formatBytes(selectedBytes)
    }

    public var formattedTotalAllBytes: String {
        formatBytes(totalAllBytes)
    }

    public var lastUninstallDescription: String {
        guard let date = lastUninstallDate else {
            return "还没卸载过"
        }
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            let df = DateFormatter()
            df.dateFormat = "HH:mm"
            return "今天 \(df.string(from: date)) 已卸载"
        } else {
            let df = DateFormatter()
            df.dateFormat = "MM-dd HH:mm"
            return "上次卸载于 \(df.string(from: date))"
        }
    }

    // MARK: - Category Stats (Cached in Single Pass)

    private var cachedCategoryCounts: [AppCategoryFilter: Int] = [:]
    private var cachedCategoryBytes: [AppCategoryFilter: Int64] = [:]
    public private(set) var cachedFilteredDisplayItems: [UninstallerRowItem] = []

    private func recomputeCategoryStats() {
        var userCount = 0
        var userBytes: Int64 = 0
        var unusedCount = 0
        var unusedBytes: Int64 = 0
        var sysCount = 0
        var sysBytes: Int64 = 0

        for app in installedApps {
            if app.isSystemApp {
                sysCount += 1
                sysBytes += app.totalSizeBytes
            } else {
                userCount += 1
                userBytes += app.totalSizeBytes
                if app.isUnused {
                    unusedCount += 1
                    unusedBytes += app.totalSizeBytes
                }
            }
        }

        cachedCategoryCounts = [
            .all: installedApps.count,
            .user: userCount,
            .unused: unusedCount,
            .system: sysCount
        ]
        cachedCategoryBytes = [
            .all: userBytes + sysBytes,
            .user: userBytes,
            .unused: unusedBytes,
            .system: sysBytes
        ]
    }

    private func recomputeFilteredDisplayItems() {
        var baseItems: [UninstallerRowItem] = []
        switch selectedCategory {
        case .all:
            baseItems = installedApps.map { .app($0) }
        case .user:
            baseItems = installedApps.filter { !$0.isSystemApp }.map { .app($0) }
        case .unused:
            baseItems = installedApps.filter { $0.isUnused && !$0.isSystemApp }.map { .app($0) }
        case .system:
            baseItems = installedApps.filter { $0.isSystemApp }.map { .app($0) }
        }

        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            baseItems = baseItems.filter {
                $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q)
            }
        }

        let isAsc = (sortOrder == .ascending)
        switch sortOption {
        case .sizeDesc:
            baseItems.sort { isAsc ? $0.sizeBytes < $1.sizeBytes : $0.sizeBytes > $1.sizeBytes }
        case .nameAsc:
            baseItems.sort { isAsc ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.name.localizedStandardCompare($1.name) == .orderedDescending }
        case .lastUsed:
            baseItems.sort { i1, i2 in
                let d1 = Self.itemLastUsedDate(i1)
                let d2 = Self.itemLastUsedDate(i2)
                return isAsc ? d1 < d2 : d1 > d2
            }
        case .installDate:
            baseItems.sort { i1, i2 in
                let d1 = Self.itemInstallDate(i1)
                let d2 = Self.itemInstallDate(i2)
                return isAsc ? d1 < d2 : d1 > d2
            }
        }

        cachedFilteredDisplayItems = baseItems
    }

    public func categoryCount(_ cat: AppCategoryFilter) -> Int {
        cachedCategoryCounts[cat] ?? 0
    }

    public func categoryBytes(_ cat: AppCategoryFilter) -> Int64 {
        cachedCategoryBytes[cat] ?? 0
    }

    // MARK: - Unified Row Items for Display

    public var filteredDisplayItems: [UninstallerRowItem] {
        cachedFilteredDisplayItems
    }

    private static func itemLastUsedDate(_ item: UninstallerRowItem) -> Date {
        switch item {
        case .app(let a): return a.lastUsedDate ?? Date.distantPast
        case .residue(let r): return r.lastModifiedDate ?? Date.distantPast
        }
    }

    private static func itemInstallDate(_ item: UninstallerRowItem) -> Date {
        switch item {
        case .app(let a): return a.installDate ?? Date.distantPast
        case .residue(let r): return r.lastModifiedDate ?? Date.distantPast
        }
    }

    public var filteredApps: [InstalledAppInfo] {
        var list = installedApps
        if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let q = searchQuery.lowercased()
            list = list.filter {
                $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q)
            }
        }
        switch sortOption {
        case .sizeDesc:
            list.sort { $0.totalSizeBytes > $1.totalSizeBytes }
        case .nameAsc:
            list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .lastUsed:
            list.sort {
                ($0.lastUsedDate ?? Date.distantPast) > ($1.lastUsedDate ?? Date.distantPast)
            }
        case .installDate:
            list.sort {
                ($0.installDate ?? Date.distantPast) > ($1.installDate ?? Date.distantPast)
            }
        }
        return list
    }

    // MARK: - Sorting Controls

    public func toggleSort(option: AppSortOption) {
        if sortOption == option {
            sortOrder = (sortOrder == .ascending) ? .descending : .ascending
        } else {
            sortOption = option
            sortOrder = (option == .nameAsc) ? .ascending : .descending
        }
    }

    // MARK: - Selection Controls

    public func isItemSelected(_ id: UUID) -> Bool {
        selectedItemIDs.contains(id) || selectedAppIDs.contains(id) || selectedResidueIDs.contains(id)
    }

    public func toggleSelection(for id: UUID) {
        if let app = installedApps.first(where: { $0.id == id }), app.officialUninstallerMessage != nil {
            officialUninstallerAlertApp = app
            statusMessage = "\(app.name) 需使用官方卸载程序移除"
            return
        }
        if selectedItemIDs.contains(id) || selectedAppIDs.contains(id) || selectedResidueIDs.contains(id) {
            selectedItemIDs.remove(id)
            selectedAppIDs.remove(id)
            selectedResidueIDs.remove(id)
        } else {
            selectedItemIDs.insert(id)
            selectedAppIDs.insert(id)
            selectedResidueIDs.insert(id)
        }
    }

    public func selectAll() {
        let selectableIDs = filteredDisplayItems.filter { row in
            guard !row.isSystemApp else { return false }
            if case .app(let app) = row, app.officialUninstallerMessage != nil {
                return false
            }
            return true
        }.map(\.id)
        selectedItemIDs.formUnion(selectableIDs)
        selectedAppIDs.formUnion(selectableIDs)
    }

    public func deselectAll() {
        let currentIDs = Set(filteredDisplayItems.map(\.id))
        selectedItemIDs.subtract(currentIDs)
        selectedAppIDs.subtract(currentIDs)
        selectedResidueIDs.subtract(currentIDs)
    }

    public func toggleAppSelection(_ id: UUID) {
        toggleSelection(for: id)
    }

    public func selectAllApps() {
        let userAppIDs = filteredApps.filter { !$0.isSystemApp && $0.officialUninstallerMessage == nil }.map(\.id)
        selectedAppIDs.formUnion(userAppIDs)
        selectedItemIDs.formUnion(userAppIDs)
    }

    public func deselectAllApps() {
        selectedAppIDs.removeAll()
        selectedItemIDs.removeAll()
    }

    public func toggleResidueSelection(_ id: UUID) {
        toggleSelection(for: id)
    }

    public func selectAllResidues() {
        let rIDs = Set(visibleOrphanedResidues.map(\.id))
        selectedResidueIDs.formUnion(rIDs)
        selectedItemIDs.formUnion(rIDs)
    }

    public func deselectAllResidues() {
        let rIDs = Set(visibleOrphanedResidues.map(\.id))
        selectedResidueIDs.subtract(rIDs)
        selectedItemIDs.subtract(rIDs)
    }

    public func toggleAppExpanded(_ id: UUID) {
        if expandedAppIDs.contains(id) {
            expandedAppIDs.remove(id)
        } else {
            expandedAppIDs.insert(id)
        }
    }

    public func isComponentIncluded(_ component: AppSpaceComponent) -> Bool {
        !excludedComponentIDs.contains(component.id)
    }

    public func toggleComponentIncluded(_ component: AppSpaceComponent) {
        guard component.type != .appBundle else { return }
        if excludedComponentIDs.contains(component.id) {
            excludedComponentIDs.remove(component.id)
        } else {
            excludedComponentIDs.insert(component.id)
        }
    }

    public private(set) var cachedFilteredCommandLineTools: [CommandLineToolItem] = []
    public private(set) var cachedVisibleOrphanedResidues: [OrphanedResidueItem] = []

    private func recomputeFilteredCommandLineTools() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = q.isEmpty ? commandLineTools : commandLineTools.filter {
            $0.name.lowercased().contains(q)
                || $0.displayTitle.lowercased().contains(q)
                || $0.source.rawValue.lowercased().contains(q)
        }
        cachedFilteredCommandLineTools = base.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private func recomputeFilteredOrphans() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = orphanedResidues.filter { !ignoredOrphanPaths.contains($0.path.path) }
        let filtered = q.isEmpty ? base : base.filter {
            $0.originalAppName.lowercased().contains(q)
                || $0.bundleID.lowercased().contains(q)
                || $0.path.path.lowercased().contains(q)
        }
        cachedVisibleOrphanedResidues = filtered.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    public var filteredCommandLineTools: [CommandLineToolItem] {
        cachedFilteredCommandLineTools
    }

    public var visibleOrphanedResidues: [OrphanedResidueItem] {
        cachedVisibleOrphanedResidues
    }

    public func toggleCliSourceCollapsed(_ source: CommandLineToolSource) {
        if collapsedCliSources.contains(source) {
            collapsedCliSources.remove(source)
        } else {
            collapsedCliSources.insert(source)
        }
    }

    public func muteOrphanedResidue(_ residue: OrphanedResidueItem) {
        ignoredOrphanPaths.insert(residue.path.path)
        selectedItemIDs.remove(residue.id)
        selectedResidueIDs.remove(residue.id)
        recomputeCategoryStats()
        recomputeFilteredDisplayItems()
    }

    public func clearIgnoredOrphans() {
        ignoredOrphanPaths.removeAll()
        startScan()
    }

    // MARK: - Scanning Pipeline

    public func startScan() {
        currentScanTask?.cancel()
        status = .scanning(progress: 0.05, currentApp: "正在检索已安装应用…")
        scanProgress = 0.05
        currentScanningApp = "正在检索已安装应用…"
        installedApps = []
        orphanedResidues = []
        commandLineTools = []
        selectedItemIDs.removeAll()
        selectedAppIDs.removeAll()
        selectedResidueIDs.removeAll()
        excludedComponentIDs.removeAll()

        let currentIgnored = self.ignoredOrphanPaths
        StartupItemManager.shared.startScan()

        currentScanTask = Task.detached(priority: .userInitiated) { [weak self] in
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser

            // 0. Discover Homebrew Caskroom mapping & SystemExtensions db snapshot
            let caskMapping = Self.discoverHomebrewCasks(fm: fm)
            let systemExtRecords = Self.loadSystemExtensionsDatabase()

            // 1. Gather all application URLs
            var appURLs: [URL] = []
            var seenAppStdPaths = Set<String>()
            var knownBundleIDs = Set<String>()
            var knownAppNames = Set<String>()
            var searchDirs: [(dir: URL, primaryVisible: Bool)] = [
                (URL(fileURLWithPath: "/Applications", isDirectory: true), true),
                (home.appendingPathComponent("Applications", isDirectory: true), true),
                (URL(fileURLWithPath: "/Library/Input Methods", isDirectory: true), false),
                (home.appendingPathComponent("Library/Input Methods", isDirectory: true), false)
            ]
            if let volumes = try? fm.contentsOfDirectory(
                at: URL(fileURLWithPath: "/Volumes", isDirectory: true),
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) {
                for vol in volumes {
                    let volApps = vol.appendingPathComponent("Applications", isDirectory: true)
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: volApps.path, isDirectory: &isDir), isDir.boolValue {
                        searchDirs.append((volApps, false))
                    }
                }
            }

            for entryDir in searchDirs {
                let dir = entryDir.dir
                if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                    for item in items {
                        if item.pathExtension == "app" {
                            let std = item.standardizedFileURL.path
                            if seenAppStdPaths.insert(std).inserted {
                                if !entryDir.primaryVisible {
                                    knownAppNames.insert(item.deletingPathExtension().lastPathComponent.lowercased())
                                    if let fresh = FreshBundleInfo.read(at: item) {
                                        knownBundleIDs.insert(fresh.bundleID.lowercased())
                                    }
                                    continue
                                }
                                appURLs.append(item)
                            }
                        } else if entryDir.primaryVisible,
                                  (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                            if let subItems = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                                for sub in subItems where sub.pathExtension == "app" {
                                    let std = sub.standardizedFileURL.path
                                    if seenAppStdPaths.insert(std).inserted {
                                        appURLs.append(sub)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            var scannedAppList: [InstalledAppInfo] = []

            if let selfBid = Bundle.main.bundleIdentifier {
                knownBundleIDs.insert(selfBid.lowercased())
            }
            knownAppNames.insert(Bundle.main.bundleURL.deletingPathExtension().lastPathComponent.lowercased())

            let running = NSWorkspace.shared.runningApplications
            var runningMap: [String: pid_t] = [:]
            for r in running {
                if let bid = r.bundleIdentifier {
                    runningMap[bid] = r.processIdentifier
                    knownBundleIDs.insert(bid.lowercased())
                }
                if let locName = r.localizedName, !locName.isEmpty {
                    knownAppNames.insert(locName.lowercased())
                }
                if let rURL = r.bundleURL {
                    knownAppNames.insert(rURL.deletingPathExtension().lastPathComponent.lowercased())
                }
            }

            let systemAppDirs = [
                URL(fileURLWithPath: "/System/Applications", isDirectory: true),
                URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
                URL(fileURLWithPath: "/System/Library/CoreServices", isDirectory: true)
            ]
            for sysDir in systemAppDirs {
                if let items = try? fm.contentsOfDirectory(at: sysDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for item in items where item.pathExtension == "app" {
                        knownAppNames.insert(item.deletingPathExtension().lastPathComponent.lowercased())
                        if let freshInfo = FreshBundleInfo.read(at: item) {
                            knownBundleIDs.insert(freshInfo.bundleID.lowercased())
                        }
                    }
                }
            }

            let activeInputSourceID = await MainActor.run {
                Self.currentActiveInputSourceID()?.lowercased()
            }

            // Cache user & system LaunchAgents/Daemons & Receipts for fast per-app correlation
            let groupContainersDir = home.appendingPathComponent("Library/Group Containers", isDirectory: true)
            let groupContainerEntries = (try? fm.contentsOfDirectory(at: groupContainersDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            let receiptsDir = URL(fileURLWithPath: "/private/var/db/receipts", isDirectory: true)
            let receiptEntries = (try? fm.contentsOfDirectory(at: receiptsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []

            let totalApps = max(1, appURLs.count)
            var lastProgressReportAt = CFAbsoluteTimeGetCurrent()
            for (idx, appURL) in appURLs.enumerated() {
                if Task.isCancelled { return }
                let appName = appURL.deletingPathExtension().lastPathComponent
                let now = CFAbsoluteTimeGetCurrent()
                if idx == 0 || (now - lastProgressReportAt) >= 0.12 {
                    lastProgressReportAt = now
                    let progress = 0.05 + 0.58 * (Double(idx) / Double(totalApps))
                    await self?.updateScanProgress(progress: progress, appName: "分析空间: \(appName)")
                }

                guard let freshInfo = FreshBundleInfo.read(at: appURL, requireBundleID: false) else { continue }
                let bid = freshInfo.bundleID.isEmpty ? "com.unknown.\(appName.lowercased())" : freshInfo.bundleID
                let bidLower = bid.lowercased()
                knownBundleIDs.insert(bidLower)
                if bidLower.hasSuffix("-setapp") {
                    knownBundleIDs.insert(String(bidLower.dropLast("-setapp".count)))
                }
                knownAppNames.insert(appName.lowercased())

                let displayName = freshInfo.displayName
                    ?? freshInfo.bundleName
                    ?? appName
                knownAppNames.insert(displayName.lowercased())

                Self.collectEmbeddedSubBundleIdentifiers(
                    in: appURL,
                    fm: fm,
                    bundleIDs: &knownBundleIDs,
                    appNames: &knownAppNames
                )
                let version = freshInfo.shortVersion
                    ?? freshInfo.buildVersion
                    ?? "1.0"

                let isSys = Self.isBuiltInSystemApp(appURL: appURL, bundleID: bid)
                let isRun = runningMap[bid] != nil
                let runPid = runningMap[bid]
                let resValues = try? appURL.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
                let installDate = resValues?.creationDate
                let lastUsed = Self.queryLastUsedDate(url: appURL) ?? resValues?.contentModificationDate

                let components = Self.collectAppComponents(
                    appURL: appURL,
                    bundleID: bid,
                    appName: appName,
                    displayName: displayName,
                    isSystemApp: isSys,
                    includeAppBundle: true,
                    home: home,
                    groupContainerEntries: groupContainerEntries,
                    receiptEntries: receiptEntries,
                    fm: fm
                )

                let matchedExtensions = Self.matchSystemExtensions(
                    appURL: appURL,
                    bundleID: bid,
                    records: systemExtRecords,
                    fm: fm
                )
                let officialMsg = Self.officialUninstallerGuidance(bundleID: bid, appURL: appURL, fm: fm)

                let warnings = Self.collectUninstallWarnings(
                    appURL: appURL,
                    bundleID: bid,
                    activeInputSourceID: activeInputSourceID,
                    components: components,
                    systemExtensions: matchedExtensions,
                    officialUninstallerMessage: officialMsg,
                    fm: fm
                )

                let caskMatch = caskMapping[bidLower]
                    ?? caskMapping[appName.lowercased()]
                    ?? caskMapping[displayName.lowercased()]
                let isMAS = Self.isAppStoreInstalledApp(at: appURL, fm: fm)
                let installSource: AppInstallSource = isMAS ? .appStore : (caskMatch != nil ? .homebrew : .direct)
                let hasLogin = fm.fileExists(atPath: appURL.appendingPathComponent("Contents/Library/LoginItems").path)
                    || components.contains(where: { $0.type == .launchAgents || $0.type == .launchDaemons })

                scannedAppList.append(
                    InstalledAppInfo(
                        name: displayName,
                        bundleID: bid,
                        bundleURL: appURL,
                        version: version,
                        lastUsedDate: lastUsed,
                        installDate: installDate,
                        isRunning: isRun,
                        runningPID: runPid,
                        isSystemApp: isSys,
                        installSource: installSource,
                        caskMatch: caskMatch,
                        hasLaunchRegistrations: hasLogin,
                        officialUninstallerMessage: officialMsg,
                        detectedSystemExtensions: matchedExtensions,
                        uninstallWarnings: warnings,
                        components: components
                    )
                )
            }

            // 3. Scan for Orphaned Residues
            await self?.updateScanProgress(progress: 0.72, appName: "正在排查无主沙盒、HTTP 存储与残留…")
            let activeServiceIDs = SystemCleanerEngine.activeBackgroundServiceIdentifiers()
            let discoveredOrphans = Self.detectOrphanedResidues(
                home: home,
                fm: fm,
                installedBundleIDs: knownBundleIDs,
                installedAppNames: knownAppNames,
                activeServiceIDs: activeServiceIDs,
                ignoredPaths: currentIgnored
            )

            // 4. Scan Command Line Tools (Cellar / ~/.local/bin / npm / pipx)
            await self?.updateScanProgress(progress: 0.88, appName: "正在盘点本机命令行工具与 CLI 体积…")
            let cliTools = Self.scanCommandLineTools(home: home, fm: fm)

            await self?.finishScan(apps: scannedAppList, orphans: discoveredOrphans, cliTools: cliTools)
        }
    }

    public func cancelScan() {
        currentScanTask?.cancel()
        currentScanTask = nil
        self.scanProgress = 0.0
        self.currentScanningApp = ""
        self.status = .idle
    }

    private func updateScanProgress(progress: Double, appName: String) {
        self.status = .scanning(progress: progress, currentApp: appName)
        self.scanProgress = progress
        self.currentScanningApp = appName
    }

    private func finishScan(apps: [InstalledAppInfo], orphans: [OrphanedResidueItem], cliTools: [CommandLineToolItem]) {
        self.installedApps = apps
        self.orphanedResidues = orphans
        self.commandLineTools = cliTools
        var defaultExcluded = Set<UUID>()
        for app in apps {
            for comp in app.components where comp.confidence == .review {
                defaultExcluded.insert(comp.id)
            }
        }
        self.excludedComponentIDs = defaultExcluded
        self.scanProgress = 1.0
        self.currentScanningApp = ""
        self.status = .completed
        self.statusMessage = "扫描就绪：检测到 \(apps.count) 款应用，\(cliTools.count) 项 CLI 工具，发现 \(orphans.count) 项无主残留"
    }

    // MARK: - Homebrew Caskroom & Command Line Tools Discovery

    nonisolated private static func isAppStoreInstalledApp(at appURL: URL, fm: FileManager) -> Bool {
        if fm.fileExists(atPath: appURL.appendingPathComponent("Contents/_MASReceipt/receipt").path) {
            return true
        }
        // iOS/iPadOS apps on Apple Silicon store iTunesMetadata.plist inside Wrapper/
        let wrapperURL = appURL.appendingPathComponent("Wrapper", isDirectory: true)
        if fm.fileExists(atPath: wrapperURL.appendingPathComponent("iTunesMetadata.plist").path) {
            return true
        }
        return false
    }

    nonisolated private static func discoverHomebrewCasks(fm: FileManager) -> [String: HomebrewCaskMatch] {
        var map: [String: HomebrewCaskMatch] = [:]
        for rootPath in ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"] {
            let rootURL = URL(fileURLWithPath: rootPath, isDirectory: true)
            guard let tokens = try? fm.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for tokenURL in tokens {
                let token = tokenURL.lastPathComponent
                guard let versions = try? fm.contentsOfDirectory(at: tokenURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]),
                      let verURL = versions.first(where: { !$0.lastPathComponent.hasPrefix(".") }) else {
                    continue
                }
                let ver = verURL.lastPathComponent
                let match = HomebrewCaskMatch(token: token, caskroomPath: tokenURL, installedVersion: ver)
                map[token.lowercased()] = match
                map[token.replacingOccurrences(of: "-", with: " ").lowercased()] = match
                if let subItems = try? fm.contentsOfDirectory(at: verURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for item in subItems where item.pathExtension == "app" {
                        let nameKey = item.deletingPathExtension().lastPathComponent.lowercased()
                        map[nameKey] = match
                        if let fresh = FreshBundleInfo.read(at: item) {
                            map[fresh.bundleID.lowercased()] = match
                        }
                    }
                }
                // Parse Caskroom/.metadata/*/*/*/Casks/<token>.json for moved .app artifacts
                let metadataRoot = tokenURL.appendingPathComponent(".metadata", isDirectory: true)
                if let mdEnum = fm.enumerator(at: metadataRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    while let mdFile = mdEnum.nextObject() as? URL {
                        guard mdFile.pathExtension.lowercased() == "json" else { continue }
                        if let data = try? Data(contentsOf: mdFile),
                           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                            if let names = obj["name"] as? [String] {
                                for n in names where !n.isEmpty {
                                    map[n.lowercased()] = match
                                }
                            }
                            if let artifacts = obj["artifacts"] as? [[String: Any]] {
                                for art in artifacts {
                                    if let apps = art["app"] as? [Any] {
                                        for appItem in apps {
                                            if let appFile = appItem as? String, appFile.lowercased().hasSuffix(".app") {
                                                let stem = URL(fileURLWithPath: appFile).deletingPathExtension().lastPathComponent.lowercased()
                                                map[stem] = match
                                            }
                                        }
                                    }
                                    if let uninstall = art["uninstall"] as? [[String: Any]] {
                                        for u in uninstall {
                                            for key in ["quit", "launchctl"] {
                                                if let qStr = u[key] as? String {
                                                    map[qStr.lowercased()] = match
                                                } else if let qArr = u[key] as? [String] {
                                                    for qStr in qArr { map[qStr.lowercased()] = match }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return map
    }

    nonisolated private static func scanCommandLineTools(home: URL, fm: FileManager) -> [CommandLineToolItem] {
        var items: [CommandLineToolItem] = []
        var seenKeys = Set<String>()

        // Snapshot running process executable basenames
        let psOut = runSimpleCommand("/bin/ps", args: ["-axo", "comm"]).lowercased()
        let runningComms = Set(psOut.split(separator: "\n").map { URL(fileURLWithPath: String($0)).lastPathComponent })

        // 1. Homebrew Cellar (/opt/homebrew/Cellar & /usr/local/Cellar) + INSTALL_RECEIPT.json 被依赖反查
        var brewEntries: [(name: String, ver: String, size: Int64, url: URL, binDir: URL?, runtimeDeps: [String])] = []
        var reverseDepCounts: [String: Int] = [:]

        for cellarPath in ["/opt/homebrew/Cellar", "/usr/local/Cellar"] {
            let cellarURL = URL(fileURLWithPath: cellarPath, isDirectory: true)
            guard let formulas = try? fm.contentsOfDirectory(at: cellarURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for fURL in formulas {
                let name = fURL.lastPathComponent
                let versions = (try? fm.contentsOfDirectory(at: fURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                guard let latestVerURL = versions.last(where: { !$0.lastPathComponent.hasPrefix(".") }) else { continue }
                let ver = latestVerURL.lastPathComponent
                let sz = calculateDirectorySize(url: fURL)
                let binDir = latestVerURL.appendingPathComponent("bin")

                var deps: [String] = []
                let receiptURL = latestVerURL.appendingPathComponent("INSTALL_RECEIPT.json")
                if let rData = try? Data(contentsOf: receiptURL),
                   let rJSON = try? JSONSerialization.jsonObject(with: rData) as? [String: Any],
                   let rDeps = rJSON["runtime_dependencies"] as? [[String: Any]] {
                    for depObj in rDeps {
                        if let depName = (depObj["full_name"] as? String)?.split(separator: "/").last.map(String.init) {
                            deps.append(depName.lowercased())
                            reverseDepCounts[depName.lowercased(), default: 0] += 1
                        }
                    }
                }
                seenKeys.insert("brew:\(name.lowercased())")
                seenKeys.insert("bin:\(name.lowercased())")
                brewEntries.append((name, ver, sz, fURL, binDir, deps))
            }
        }
        for entry in brewEntries {
            let depCnt = reverseDepCounts[entry.name.lowercased()] ?? 0
            let isPinned = isHomebrewFormulaPinned(entry.name, fm: fm)
            let isProtected = isPinned || CleanProtectionStore.shared.isProtected(path: entry.url.path)
            items.append(
                CommandLineToolItem(
                    name: entry.name,
                    displayTitle: entry.name,
                    source: .homebrewFormula,
                    installURL: entry.url,
                    binaryURL: entry.binDir,
                    version: entry.ver,
                    sizeBytes: entry.size,
                    isRunning: runningComms.contains(entry.name.lowercased()),
                    formulaName: entry.name,
                    dependentFormulaCount: depCnt,
                    isPinnedOrProtected: isProtected
                )
            )
        }

        // 2. Standalone CLI tools in ~/.local/bin, /usr/local/bin, ~/.cargo/bin, ~/.bun/bin, ~/.deno/bin
        let localBinDirs: [(URL, CommandLineToolSource, String)] = [
            (home.appendingPathComponent(".local/bin", isDirectory: true), .userLocalBin, "独立二进制"),
            (URL(fileURLWithPath: "/usr/local/bin", isDirectory: true), .systemLocalBin, "系统二进制"),
            (home.appendingPathComponent(".cargo/bin", isDirectory: true), .cargoBin, "Cargo CLI"),
            (home.appendingPathComponent(".bun/bin", isDirectory: true), .bunOrDeno, "Bun 工具"),
            (home.appendingPathComponent(".deno/bin", isDirectory: true), .bunOrDeno, "Deno 工具")
        ]
        for (dir, source, verLabel) in localBinDirs {
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsHiddenFiles]) else {
                continue
            }
            for entry in entries {
                let name = entry.lastPathComponent
                guard !seenKeys.contains("bin:\(name.lowercased())") else { continue }
                let resolved = entry.resolvingSymlinksInPath()
                if resolved.path.contains("/Cellar/") { continue }
                let sz: Int64 = {
                    if let attrs = try? fm.attributesOfItem(atPath: resolved.path),
                       let s = attrs[.size] as? Int64 {
                        return s
                    }
                    return 0
                }()
                guard sz > 0 else { continue }
                seenKeys.insert("bin:\(name.lowercased())")
                items.append(
                    CommandLineToolItem(
                        name: name,
                        displayTitle: name,
                        source: source,
                        installURL: entry,
                        binaryURL: resolved,
                        version: verLabel,
                        sizeBytes: sz,
                        isRunning: runningComms.contains(name.lowercased())
                    )
                )
            }
        }

        // 3. Global npm packages
        let npmRoots = [
            URL(fileURLWithPath: "/opt/homebrew/lib/node_modules", isDirectory: true),
            URL(fileURLWithPath: "/usr/local/lib/node_modules", isDirectory: true),
            home.appendingPathComponent(".npm-global/lib/node_modules", isDirectory: true)
        ]
        for npmRoot in npmRoots {
            guard let pkgs = try? fm.contentsOfDirectory(at: npmRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for pkg in pkgs {
                let pkgName = pkg.lastPathComponent
                guard pkgName != "npm", pkgName != "corepack" else { continue }
                if pkgName.hasPrefix("@") {
                    if let scoped = try? fm.contentsOfDirectory(at: pkg, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                        for sub in scoped {
                            let full = "\(pkgName)/\(sub.lastPathComponent)"
                            guard seenKeys.insert("npm:\(full.lowercased())").inserted else { continue }
                            let sz = calculateDirectorySize(url: sub)
                            guard sz > 1024 * 64 else { continue }
                            let ver = readPackageJSONVersion(at: sub.appendingPathComponent("package.json")) ?? "npm"
                            items.append(CommandLineToolItem(name: full, displayTitle: full, source: .npmGlobal, installURL: sub, binaryURL: nil, version: ver, sizeBytes: sz, isRunning: false))
                        }
                    }
                } else {
                    guard seenKeys.insert("npm:\(pkgName.lowercased())").inserted else { continue }
                    let sz = calculateDirectorySize(url: pkg)
                    guard sz > 1024 * 64 else { continue }
                    let ver = readPackageJSONVersion(at: pkg.appendingPathComponent("package.json")) ?? "npm"
                    items.append(CommandLineToolItem(name: pkgName, displayTitle: pkgName, source: .npmGlobal, installURL: pkg, binaryURL: nil, version: ver, sizeBytes: sz, isRunning: runningComms.contains(pkgName.lowercased())))
                }
            }
        }

        // 4. pipx / uv & nvm / fnm / mise / pyenv runtimes
        let envRoots: [(URL, CommandLineToolSource, String)] = [
            (home.appendingPathComponent(".local/pipx/venvs", isDirectory: true), .uvOrPipx, "pipx 虚拟环境"),
            (home.appendingPathComponent(".local/share/uv/tools", isDirectory: true), .uvOrPipx, "uv 工具环境"),
            (home.appendingPathComponent(".nvm/versions/node", isDirectory: true), .nodeVersionManager, "nvm Node"),
            (home.appendingPathComponent(".local/share/fnm/node-versions", isDirectory: true), .nodeVersionManager, "fnm Node"),
            (home.appendingPathComponent(".pyenv/versions", isDirectory: true), .nodeVersionManager, "pyenv Python")
        ]
        for (root, source, verLabel) in envRoots {
            guard let pkgs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for pkg in pkgs {
                let name = pkg.lastPathComponent
                let sz = calculateDirectorySize(url: pkg)
                guard sz > 1024 * 100 else { continue }
                items.append(
                    CommandLineToolItem(
                        name: name,
                        displayTitle: source == .nodeVersionManager ? "\(verLabel) \(name)" : name,
                        source: source,
                        installURL: pkg,
                        binaryURL: pkg.appendingPathComponent("bin/\(name)"),
                        version: verLabel,
                        sizeBytes: sz,
                        isRunning: runningComms.contains(name.lowercased())
                    )
                )
            }
        }

        return items.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    nonisolated private static func readPackageJSONVersion(at url: URL) -> String? {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ver = json["version"] as? String, !ver.isEmpty else {
            return nil
        }
        return ver
    }

    nonisolated private static func isHomebrewFormulaPinned(_ formula: String, fm: FileManager = .default) -> Bool {
        let optPin = "/opt/homebrew/var/homebrew/pinned/\(formula)"
        let intelPin = "/usr/local/var/homebrew/pinned/\(formula)"
        return fm.fileExists(atPath: optPin) || fm.fileExists(atPath: intelPin)
    }

    nonisolated private static func runSimpleCommand(_ path: String, args: [String], timeoutSeconds: TimeInterval = 45) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_INSTALL_CLEANUP"] = "1"
        env["HOMEBREW_NO_AUTOREMOVE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["SUDO_ASKPASS"] = "/usr/bin/false"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do {
            try p.run()
            let deadline = Date().addingTimeInterval(timeoutSeconds)
            while p.isRunning && Date() < deadline {
                usleep(50_000)
            }
            if p.isRunning {
                p.terminate()
                return ""
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }

    // MARK: - Orphaned Residue Detection Engine

    nonisolated private static func collectEmbeddedSubBundleIdentifiers(
        in appURL: URL,
        fm: FileManager,
        bundleIDs: inout Set<String>,
        appNames: inout Set<String>
    ) {
        let subDirs = [
            appURL.appendingPathComponent("Contents/Library/LoginItems", isDirectory: true),
            appURL.appendingPathComponent("Contents/PlugIns", isDirectory: true),
            appURL.appendingPathComponent("Contents/XPCServices", isDirectory: true),
            appURL.appendingPathComponent("Contents/Helpers", isDirectory: true),
            appURL.appendingPathComponent("Contents/Frameworks", isDirectory: true)
        ]
        let validExtensions: Set<String> = ["app", "appex", "xpc", "bundle", "plugin"]

        for dir in subDirs where fm.fileExists(atPath: dir.path) {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for item in items where validExtensions.contains(item.pathExtension.lowercased()) {
                appNames.insert(item.deletingPathExtension().lastPathComponent.lowercased())
                if let subInfo = FreshBundleInfo.read(at: item, requireBundleID: false) {
                    if !subInfo.bundleID.isEmpty {
                        bundleIDs.insert(subInfo.bundleID.lowercased())
                    }
                    if let name = subInfo.displayName {
                        appNames.insert(name.lowercased())
                    }
                    if let name = subInfo.bundleName {
                        appNames.insert(name.lowercased())
                    }
                }
            }
        }
    }

    nonisolated private static func isProtectedOrSystemResidue(name: String, path: String) -> Bool {
        // 1. Honor SysPulse unified CleanProtectionStore whitelist (e.g. CloudKit*, Cursor, WeChat, Surge, etc.)
        if CleanProtectionStore.shared.isProtected(path: path) {
            return true
        }

        let lower = name.lowercased()

        // 2. Apple / macOS bundle prefixes
        let protectedPrefixes = [
            "com.apple.", "group.com.apple.", "system.", "mobile.", "apple.", "darwin.",
            "clouddocs", "addressbook", "callhistory", "mail", "safari", "calendars",
            "reminders", "notes", "photos", "findmy", "messages", "shortcuts",
            "sentry", "crashpad", "bugsnag"
        ]
        if protectedPrefixes.contains(where: { lower.hasPrefix($0) }) {
            return true
        }

        // 3. Exact macOS system frameworks, cloud sync services, and shared runtime SDK folders
        let protectedExactNames: Set<String> = [
            "apple", "cloudkit", "clouddocs", "cloudphotos", "icloud",
            "geoservices", "passkit", "familycircle", "gamekit",
            "sirientitycache", "siritts", "animoji", "addressbook",
            "callhistorydb", "callhistorytransactions", "facetime", "music",
            "fileprovider", "mobilesync", "crashreporter", "differentialprivacy",
            "intelligenceflow", "knowledge", "categories", "caches",
            "sharedfilelist", "syncservices", "coredata", "icdd", "ubiquity",
            "spotlight", "dictionaryservices", "fontcollections", "keychains",
            "webkit", "amsdatamigratortool", "avatarkit", "homekit",
            "mediaservices", "protectedcloudstorage", "contextstoreagent",
            "replayd", "akd", "gamed", "biometrickit", "triald", "biome",
            "duetexpertd", "coreduet", "proapps", "motion", "installation",
            "syspulse",
            // Shared crash/telemetry SDKs & developer runtimes
            "sentrycrash", "chrome_crashpad_handler", "cctclearcutlogger",
            "phtphenotype", "gippseudonymousid", "homebrew", "pip", "uv",
            "yarn", "pnpm", "npm", "node-gyp", "ms-playwright", "huggingface",
            "torch", "pypoetry", "tealdeer", "typescript", "go-build", "swiftpm",
            // Multi-app vendor root folders
            "google", "microsoft", "adobe", "steam", "jetbrains", "bytedance",
            "mozilla", "oracle", "atlassian", "autodesk", "blackmagic design",
            "parallels software", "epic", "unity", "valve", "vmware", "docker",
            "anthropic", "openai"
        ]
        return protectedExactNames.contains(lower)
    }

    nonisolated private static func normalizedCandidateIdentifiers(for rawName: String) -> [String] {
        var candidates: [String] = []
        let lower = rawName.lowercased()
        candidates.append(lower)

        // Strip Team ID prefix like "2BUA8C4S2C.com.1password.browser-helper"
        if let firstDot = lower.firstIndex(of: ".") {
            let prefix = String(lower[..<firstDot])
            let suffix = String(lower[lower.index(after: firstDot)...])
            if prefix.count == 10, prefix.allSatisfy({ $0.isLetter || $0.isNumber }), !suffix.isEmpty {
                candidates.append(suffix)
            }
        }

        // Strip "group." container prefix
        for base in candidates where base.hasPrefix("group.") {
            candidates.append(String(base.dropFirst("group.".count)))
        }

        // Strip crash SDK prefixes such as "bugsnag-shared-com.nssurge.surge-mac"
        for prefix in ["bugsnag-shared-", "sentry-"] where lower.hasPrefix(prefix) {
            candidates.append(String(lower.dropFirst(prefix.count)))
        }

        return candidates
    }

    nonisolated private static func isOwnedByInstalledApp(
        rawName: String,
        installedBundleIDs: Set<String>,
        installedAppNames: Set<String>
    ) -> Bool {
        let candidates = normalizedCandidateIdentifiers(for: rawName)

        for candidate in candidates {
            if installedBundleIDs.contains(candidate) || installedAppNames.contains(candidate) {
                return true
            }

            // Sub-helper or daemon identifiers such as "<installedBid>.helper" / ".server" / "-mac"
            for bid in installedBundleIDs where bid.count >= 5 {
                if candidate.hasPrefix(bid + ".") || candidate.hasPrefix(bid + "-") || candidate.hasPrefix(bid + "_") {
                    return true
                }
            }

            // Folder name prefixed by an installed app's name (e.g. "DaVinci Resolve Welcome", "Microsoft Edge Beta")
            for appName in installedAppNames where appName.count >= 4 {
                if candidate == appName
                    || candidate.hasPrefix(appName + " ")
                    || candidate.hasPrefix(appName + "-")
                    || candidate.hasPrefix(appName + ".")
                    || candidate.hasPrefix(appName + "installer") {
                    return true
                }
            }
        }

        // Check if bundled FolderNotes.json maps this bundle ID to a currently installed app display name
        if let resolvedDisplayName = FolderNotesCatalog.shared.appDisplayName(forBundleID: rawName)?.lowercased(),
           installedAppNames.contains(resolvedDisplayName) {
            return true
        }

        return false
    }

    nonisolated private static func collectAppComponents(
        appURL: URL,
        bundleID bid: String,
        appName: String,
        displayName: String,
        isSystemApp isSys: Bool,
        includeAppBundle: Bool,
        home: URL,
        groupContainerEntries: [URL],
        receiptEntries: [URL],
        fm: FileManager
    ) -> [AppSpaceComponent] {
        var components: [AppSpaceComponent] = []
        var indexByPath: [String: Int] = [:]

        func appendComponent(
            type: AppSpaceComponentType,
            url: URL,
            isDir: Bool = true,
            minBytes: Int64 = 0,
            isSafeToTrash: Bool = true,
            confidence: AppResidueConfidence = .auto,
            evidence: String
        ) {
            let stdPath = url.standardizedFileURL.path
            if let existingIdx = indexByPath[stdPath] {
                let existing = components[existingIdx]
                // 浏览器/用户资料等低置信度规则覆盖先前同名匹配的高置信度默认项
                if existing.confidence == .auto && confidence == .review {
                    components[existingIdx] = AppSpaceComponent(
                        id: existing.id,
                        type: type,
                        path: existing.path,
                        sizeBytes: existing.sizeBytes,
                        isSafeToTrash: isSafeToTrash,
                        confidence: .review,
                        evidenceLabel: evidence
                    )
                }
                return
            }
            guard fm.fileExists(atPath: stdPath) else { return }
            let sz = isDir
                ? Self.calculateDirectorySize(url: url)
                : ((try? fm.attributesOfItem(atPath: stdPath)[.size] as? Int64) ?? 4096)
            guard sz >= minBytes else { return }
            indexByPath[stdPath] = components.count
            components.append(
                AppSpaceComponent(
                    type: type,
                    path: url,
                    sizeBytes: sz,
                    isSafeToTrash: isSafeToTrash,
                    confidence: confidence,
                    evidenceLabel: evidence
                )
            )
        }

        // 1. App Bundle
        if includeAppBundle {
            appendComponent(type: .appBundle, url: appURL, isSafeToTrash: !isSys, confidence: .auto, evidence: "应用本体路径")
        }
        // 2. Containers & Application Scripts
        appendComponent(type: .containers, url: home.appendingPathComponent("Library/Containers/\(bid)", isDirectory: true), minBytes: 1024 * 8, evidence: "Bundle ID 精确匹配")
        appendComponent(type: .applicationScripts, url: home.appendingPathComponent("Library/Application Scripts/\(bid)", isDirectory: true), minBytes: 1024, evidence: "脚本容器匹配")
        // 3. Group Containers
        let bidLower = bid.lowercased()
        for gc in groupContainerEntries {
            let gcNameLower = gc.lastPathComponent.lowercased()
            if gcNameLower.contains(bidLower) {
                appendComponent(type: .groupContainers, url: gc, minBytes: 1024 * 8, confidence: .review, evidence: "共享群组容器（建议复核）")
            }
        }
        // 4. Application Support
        appendComponent(type: .appSupport, url: home.appendingPathComponent("Library/Application Support/\(bid)", isDirectory: true), minBytes: 1024 * 8, evidence: "Bundle ID 精确匹配")
        appendComponent(type: .appSupport, url: home.appendingPathComponent("Library/Application Support/\(appName)", isDirectory: true), minBytes: 1024 * 8, confidence: .auto, evidence: "应用名称精确匹配")
        // 5. Caches, HTTPStorages, WebKit
        appendComponent(type: .caches, url: home.appendingPathComponent("Library/Caches/\(bid)", isDirectory: true), minBytes: 1024 * 8, evidence: "Bundle ID 缓存匹配")
        appendComponent(type: .httpStorages, url: home.appendingPathComponent("Library/HTTPStorages/\(bid)", isDirectory: true), minBytes: 1024, evidence: "网络存储目录")
        appendComponent(type: .httpStorages, url: home.appendingPathComponent("Library/HTTPStorages/\(bid).binarycookies"), isDir: false, evidence: "BinaryCookies 凭证")
        appendComponent(type: .webKit, url: home.appendingPathComponent("Library/WebKit/\(bid)", isDirectory: true), minBytes: 1024, evidence: "WebKit 沙盒数据")
        // 6. Preferences & SyncedPreferences
        appendComponent(type: .preferences, url: home.appendingPathComponent("Library/Preferences/\(bid).plist"), isDir: false, evidence: "偏好设置文件")
        appendComponent(type: .syncedPreferences, url: home.appendingPathComponent("Library/SyncedPreferences/\(bid).plist"), isDir: false, evidence: "云同步偏好")
        // 7. Saved Application State
        appendComponent(type: .savedState, url: home.appendingPathComponent("Library/Saved Application State/\(bid).savedState", isDirectory: true), evidence: "窗口恢复状态")
        // 8. LaunchAgents & Logs
        appendComponent(type: .launchAgents, url: home.appendingPathComponent("Library/LaunchAgents/\(bid).plist"), isDir: false, evidence: "用户自启代理")
        appendComponent(type: .logs, url: home.appendingPathComponent("Library/Logs/\(appName)", isDirectory: true), minBytes: 1024 * 8, evidence: "应用运行日志")
        appendComponent(type: .logs, url: home.appendingPathComponent("Library/Logs/\(bid)", isDirectory: true), minBytes: 1024 * 8, evidence: "Bundle ID 日志")
        // 9. Privileged Helper / Global Daemons / System Library (.review, selectable when non-SIP)
        Self.appendSystemLibraryRemnants(
            bundleID: bid,
            appName: appName,
            displayName: displayName,
            receiptEntries: receiptEntries,
            fm: fm,
            append: { type, targetURL, isDir, safeToTrash, conf, ev in
                appendComponent(type: type, url: targetURL, isDir: isDir, minBytes: 0, isSafeToTrash: safeToTrash, confidence: conf, evidence: ev)
            }
        )

        // 10.5 System Plugins, Input Methods, QuickLook, PreferencePanes, Audio HAL Drivers
        Self.appendSystemExtensionsAndPlugins(
            bundleID: bid,
            appName: appName,
            displayName: displayName,
            home: home,
            fm: fm,
            append: { type, targetURL, isDir, safeToTrash, conf, ev in
                appendComponent(type: type, url: targetURL, isDir: isDir, minBytes: 0, isSafeToTrash: safeToTrash, confidence: conf, evidence: ev)
            }
        )

        // 10.8 内嵌 appfiles.json 自声明关联路径
        Self.appendDeclaredAppFilesJSON(
            in: appURL,
            home: home,
            fm: fm,
            append: { type, targetURL, isDir, ev in
                appendComponent(type: type, url: targetURL, isDir: isDir, minBytes: 0, isSafeToTrash: true, confidence: .review, evidence: ev)
            }
        )

        // 11. Targeted AI / Cross-Tool & Browser Nested Components
        Self.appendExtraKnownComponents(
            bundleID: bid,
            appName: appName,
            appURL: appURL,
            home: home,
            fm: fm,
            appendComponent: { type, targetURL, isDir, confidence, evidence in
                appendComponent(type: type, url: targetURL, isDir: isDir, minBytes: 0, isSafeToTrash: true, confidence: confidence, evidence: evidence)
            }
        )

        return components
    }

    nonisolated private static func appendSystemExtensionsAndPlugins(
        bundleID: String,
        appName: String,
        displayName: String,
        home: URL,
        fm: FileManager,
        append: (AppSpaceComponentType, URL, Bool, Bool, AppResidueConfidence, String) -> Void
    ) {
        let bidLower = bundleID.lowercased()
        let appNorm = appName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let displayNorm = displayName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        let pluginDirectories: [(url: URL, type: AppSpaceComponentType, isSafe: Bool, confidence: AppResidueConfidence, evidence: String)] = [
            (URL(fileURLWithPath: "/Library/Audio/Plug-Ins/HAL", isDirectory: true), .helperTools, true, .review, "系统 HAL 音频驱动（建议复核）"),
            (home.appendingPathComponent("Library/Audio/Plug-Ins/HAL", isDirectory: true), .appSupport, true, .auto, "用户 HAL 音频插件"),
            (URL(fileURLWithPath: "/Library/QuickLook", isDirectory: true), .appSupport, true, .review, "系统 QuickLook 预览插件"),
            (home.appendingPathComponent("Library/QuickLook", isDirectory: true), .appSupport, true, .auto, "用户 QuickLook 预览插件"),
            (URL(fileURLWithPath: "/Library/PreferencePanes", isDirectory: true), .preferences, true, .review, "系统偏好设置面板"),
            (home.appendingPathComponent("Library/PreferencePanes", isDirectory: true), .preferences, true, .auto, "用户偏好设置面板"),
            (URL(fileURLWithPath: "/Library/Input Methods", isDirectory: true), .appSupport, true, .review, "系统输入法组件"),
            (home.appendingPathComponent("Library/Input Methods", isDirectory: true), .appSupport, true, .auto, "用户输入法组件"),
            (home.appendingPathComponent("Library/Screen Savers", isDirectory: true), .appSupport, true, .auto, "用户屏幕保护程序")
        ]

        for entry in pluginDirectories {
            guard let items = try? fm.contentsOfDirectory(at: entry.url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
                continue
            }
            for item in items {
                let itemNameLower = item.deletingPathExtension().lastPathComponent.lowercased()
                let freshBID = FreshBundleInfo.read(at: item, requireBundleID: false)?.bundleID.lowercased() ?? ""
                let matchesBID = (!bidLower.isEmpty && (freshBID == bidLower || freshBID.hasPrefix(bidLower + ".") || itemNameLower == bidLower || itemNameLower.hasPrefix(bidLower + ".")))
                let matchesAppName = (appNorm.count >= 4 && itemNameLower == appNorm) || (displayNorm.count >= 4 && itemNameLower == displayNorm)
                if matchesBID || matchesAppName {
                    let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? true
                    append(entry.type, item, isDir, entry.isSafe, entry.confidence, entry.evidence)
                }
            }
        }
    }

    nonisolated private static func appendDeclaredAppFilesJSON(
        in appURL: URL,
        home: URL,
        fm: FileManager,
        append: (AppSpaceComponentType, URL, Bool, String) -> Void
    ) {
        let jsonURL = appURL.appendingPathComponent("Contents/Resources/appfiles.json", isDirectory: false)
        guard fm.fileExists(atPath: jsonURL.path),
              let data = try? Data(contentsOf: jsonURL),
              let parsed = try? JSONSerialization.jsonObject(with: data) else {
            return
        }

        var rawPaths: [String] = []
        if let arr = parsed as? [String] {
            rawPaths = arr
        } else if let dict = parsed as? [String: Any] {
            for value in dict.values {
                if let str = value as? String {
                    rawPaths.append(str)
                } else if let strArr = value as? [String] {
                    rawPaths.append(contentsOf: strArr)
                }
            }
        }

        let protectedRoots: Set<String> = [
            "/", "/System", "/Users", "/Applications", "/Library", "/bin", "/sbin", "/usr", "/private", home.path
        ]
        for raw in rawPaths {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let expanded: String
            if trimmed == "~" {
                continue
            } else if trimmed.hasPrefix("~/") {
                expanded = home.appendingPathComponent(String(trimmed.dropFirst(2))).path
            } else if trimmed.hasPrefix("/") {
                expanded = trimmed
            } else {
                continue
            }
            let targetURL = URL(fileURLWithPath: expanded).standardizedFileURL
            guard !protectedRoots.contains(targetURL.path), !targetURL.path.contains("/../") else { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: targetURL.path, isDirectory: &isDir) else { continue }
            append(.appSupport, targetURL, isDir.boolValue, "应用内置清单声明路径 (appfiles.json)")
        }
    }

    @MainActor
    private static func currentActiveInputSourceID() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let rawPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
            return nil
        }
        return Unmanaged<CFString>.fromOpaque(rawPtr).takeUnretainedValue() as String
    }

    private struct SystemExtensionRecord: Sendable {
        let identifier: String
        let originPath: String
        let teamID: String
        let state: String
        let isDriverKit: Bool
    }

    nonisolated private static func loadSystemExtensionsDatabase() -> [SystemExtensionRecord] {
        let dbURL = URL(fileURLWithPath: "/Library/SystemExtensions/db.plist")
        guard let data = try? Data(contentsOf: dbURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let extensions = plist["extensions"] as? [[String: Any]] else {
            return []
        }
        var result: [SystemExtensionRecord] = []
        for entry in extensions {
            let identifier = (entry["identifier"] as? String) ?? ""
            let originPath = (entry["originPath"] as? String) ?? ""
            let teamID = (entry["teamID"] as? String) ?? ""
            let state = (entry["state"] as? String) ?? ""
            let cats = (entry["categories"] as? [String]) ?? []
            let isDext = cats.contains { $0.localizedCaseInsensitiveContains("driver_extension") }
                || (entry["bundlePath"] as? String)?.lowercased().hasSuffix(".dext") == true
            if !identifier.isEmpty || !originPath.isEmpty {
                result.append(SystemExtensionRecord(identifier: identifier, originPath: originPath, teamID: teamID, state: state, isDriverKit: isDext))
            }
        }
        return result
    }

    nonisolated private static func matchSystemExtensions(
        appURL: URL,
        bundleID: String,
        records: [SystemExtensionRecord],
        fm: FileManager
    ) -> [String] {
        var found: [String] = []
        var seen = Set<String>()
        let appStd = appURL.standardizedFileURL.path.lowercased()
        let bidLower = bundleID.lowercased()
        let isDedicatedVendorDriverHost = bidLower.contains("razer") || bidLower.contains("logi") || bidLower.contains("logitech")

        for subDir in ["Contents/Library/SystemExtensions", "Contents/Library/DriverExtensions"] {
            let dirURL = appURL.appendingPathComponent(subDir, isDirectory: true)
            if let files = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for f in files {
                    let ext = f.pathExtension.lowercased()
                    if ext == "systemextension" || ext == "dext" {
                        let name = f.lastPathComponent
                        if seen.insert(name.lowercased()).inserted {
                            found.append(name)
                        }
                    }
                }
            }
        }

        for rec in records {
            if rec.state.lowercased().contains("terminated") { continue }
            let originLower = rec.originPath.lowercased()
            let idLower = rec.identifier.lowercased()
            let matchOrigin = !originLower.isEmpty && (originLower == appStd || originLower.hasPrefix(appStd + "/"))
            let matchBID = !bidLower.isEmpty && (idLower == bidLower || idLower.hasPrefix(bidLower + "."))
            let matchVendorDriver = isDedicatedVendorDriverHost && rec.isDriverKit &&
                ((bidLower.contains("razer") && (idLower.contains("razer") || originLower.contains("razer"))) ||
                 ((bidLower.contains("logi") || bidLower.contains("logitech")) && (idLower.contains("logi") || originLower.contains("logi"))))
            if matchOrigin || matchBID || matchVendorDriver {
                let label = rec.identifier.isEmpty ? URL(fileURLWithPath: rec.originPath).lastPathComponent : rec.identifier
                if seen.insert(label.lowercased()).inserted {
                    found.append(rec.isDriverKit ? "\(label) (DriverKit)" : label)
                }
            }
        }
        return found
    }

    nonisolated private static func officialUninstallerGuidance(bundleID: String, appURL: URL, fm: FileManager) -> String? {
        let lower = bundleID.lowercased()
        if lower == "com.bitdefender.vpn" || lower == "com.bitdefender.antivirusformac" {
            return "Bitdefender 包含系统扩展与内核级网络组件，请使用 /Library/Bitdefender/ 或官方卸载工具执行完整移除。"
        }
        let guardedVendors: [(String, String)] = [
            ("com.crowdstrike.", "CrowdStrike Falcon 属于企业安全代理，请通过管理员策略或官方卸载工具移除。"),
            ("com.sentinelone.", "SentinelOne 属于终端安全代理，请使用官方卸载工具移除。"),
            ("com.sentinel-labs.", "SentinelOne 属于终端安全代理，请使用官方卸载工具移除。"),
            ("com.microsoft.wdav", "Microsoft Defender 需使用官方卸载脚本清理系统扩展与配置描述文件。"),
            ("com.microsoft.defender", "Microsoft Defender 需使用官方卸载脚本清理系统扩展与配置描述文件。"),
            ("com.malwarebytes.", "Malwarebytes 建议通过应用菜单中的官方卸载入口移除后台防护驱动。"),
            ("com.avast.", "Avast 需通过官方卸载程序清理系统级防护组件。"),
            ("com.avg.", "AVG 需通过官方卸载程序清理系统级防护组件。"),
            ("com.kaspersky.", "Kaspersky 需使用官方卸载工具移除内核及网络过滤扩展。"),
            ("com.intego.", "Intego 安全套件请使用自带官方卸载工具移除系统扩展。"),
            ("com.paloaltonetworks.", "GlobalProtect VPN 请使用官方安装包内的卸载程序移除。"),
            ("com.cisco.anyconnect", "Cisco AnyConnect 请使用官方自带卸载工具移除系统服务。"),
            ("com.cisco.secureclient", "Cisco Secure Client 请使用官方自带卸载工具移除系统服务。"),
            ("com.adobe.gcclient", "Adobe Genuine Service 请使用官方清理工具移除。")
        ]
        for (prefix, msg) in guardedVendors where lower.hasPrefix(prefix) {
            return msg
        }
        return nil
    }

    nonisolated private static func appendSystemLibraryRemnants(
        bundleID bid: String,
        appName: String,
        displayName: String,
        receiptEntries: [URL],
        fm: FileManager,
        append: (AppSpaceComponentType, URL, Bool, Bool, AppResidueConfidence, String) -> Void
    ) {
        let bidLower = bid.lowercased()
        let parts = bidLower.split(separator: ".")
        let sharedVendorRoots: Set<String> = ["com.apple", "com.microsoft", "com.adobe", "com.google"]
        let threePartPrefix: String? = {
            guard parts.count >= 3, parts[2].count >= 3 else { return nil }
            let root2 = "\(parts[0]).\(parts[1])"
            if sharedVendorRoots.contains(root2) { return nil }
            return "\(parts[0]).\(parts[1]).\(parts[2])"
        }()

        let helperURL = URL(fileURLWithPath: "/Library/PrivilegedHelperTools/\(bid)")
        append(.helperTools, helperURL, false, true, .review, "系统特权后台组件（移除前自动校验引用）")

        // Exact + safe prefix matching across /Library/LaunchDaemons and /Library/LaunchAgents
        let launchDirs: [(path: String, type: AppSpaceComponentType, desc: String)] = [
            ("/Library/LaunchDaemons", .launchDaemons, "系统级守护进程（卸载时先 bootout 停用）"),
            ("/Library/LaunchAgents", .launchAgents, "全局自启代理（卸载时先 bootout 停用）")
        ]
        for entry in launchDirs {
            let dirURL = URL(fileURLWithPath: entry.path, isDirectory: true)
            guard let files = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for plist in files where plist.pathExtension.lowercased() == "plist" {
                let stem = plist.deletingPathExtension().lastPathComponent.lowercased()
                if StartupItemManager.isProtectedSecurityOrSystemLabel(stem) { continue }
                let matchesExact = (stem == bidLower || stem.hasPrefix(bidLower + "."))
                let matches3Seg = threePartPrefix.map { stem == $0 || stem.hasPrefix($0 + ".") } ?? false
                if matchesExact || matches3Seg {
                    append(entry.type, plist, false, true, .review, entry.desc)
                }
            }
        }

        // /Library/Application Support, Caches, Logs, Preferences (including Vendor.localized folders like Logitech.localized/LogiOptionsPlus)
        var sysAppSupportCandidates: [URL] = [
            URL(fileURLWithPath: "/Library/Application Support/\(bid)", isDirectory: true),
            URL(fileURLWithPath: "/Library/Application Support/\(appName)", isDirectory: true),
            URL(fileURLWithPath: "/Library/Application Support/\(displayName)", isDirectory: true)
        ]
        if bidLower == "com.logi.optionsplus" || appName.localizedCaseInsensitiveContains("logi options") {
            sysAppSupportCandidates.append(URL(fileURLWithPath: "/Library/Application Support/Logitech.localized/LogiOptionsPlus", isDirectory: true))
            let installerBundle = URL(fileURLWithPath: "/Applications/Utilities/Logi Options+ Driver Installer.bundle", isDirectory: true)
            append(.helperTools, installerBundle, true, true, .review, "Logi Options+ 系统驱动安装器组件")
        }
        for url in sysAppSupportCandidates {
            append(.appSupport, url, true, true, .review, "系统资源库应用数据（建议复核）")
        }

        append(.caches, URL(fileURLWithPath: "/Library/Caches/\(bid)", isDirectory: true), true, true, .review, "系统级运行缓存")
        append(.logs, URL(fileURLWithPath: "/Library/Logs/\(appName)", isDirectory: true), true, true, .review, "系统级运行日志")
        append(.preferences, URL(fileURLWithPath: "/Library/Preferences/\(bid).plist"), false, true, .review, "系统级偏好配置")

        // Installer Receipts remain non-trashable metadata for safety
        for rec in receiptEntries where rec.lastPathComponent.lowercased().hasPrefix(bidLower) {
            append(.receipts, rec, false, false, .review, "系统安装票据")
        }
    }

    nonisolated private static func collectUninstallWarnings(
        appURL: URL,
        bundleID: String,
        activeInputSourceID: String?,
        components: [AppSpaceComponent],
        systemExtensions: [String],
        officialUninstallerMessage: String?,
        fm: FileManager
    ) -> [String] {
        var warnings: [String] = []
        let bidLower = bundleID.lowercased()

        if let officialMsg = officialUninstallerMessage {
            warnings.append(officialMsg)
        }

        if let activeID = activeInputSourceID,
           !bidLower.isEmpty,
           (activeID == bidLower || activeID.hasPrefix(bidLower + ".")) {
            warnings.append("该应用当前正作为活跃输入法使用，卸载后系统将自动切回默认输入法。")
        }

        if !systemExtensions.isEmpty {
            let listText = systemExtensions.joined(separator: "、")
            warnings.append("检测到驱动或系统扩展（\(listText)），卸载后请在「系统设置 › 登录项与扩展」中确认是否残留。")
        }

        if components.contains(where: { $0.path.path.contains("/Library/Audio/Plug-Ins/HAL/") }) {
            warnings.append("检测到 CoreAudio HAL 音频驱动组件，卸载后建议重启音频服务或重新登录以彻底生效。")
        }

        for relDir in ["Contents/MacOS", "Contents/Resources"] {
            let dirURL = appURL.appendingPathComponent(relDir, isDirectory: true)
            if let files = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: [.isExecutableKey], options: [.skipsHiddenFiles]),
               files.contains(where: {
                   let name = $0.lastPathComponent.lowercased()
                   let isExec = fm.isExecutableFile(atPath: $0.path)
                   return isExec && (name.hasPrefix("uninstall") || name.contains("uninstaller"))
               }) {
                warnings.append("应用包内自带官方卸载程序，如涉及深层驱动建议优先运行自带卸载器。")
                break
            }
        }

        return warnings
    }

    public nonisolated static func moveResidueIntoTrashSubfolder(_ url: URL, folderName: String, fm: FileManager = .default) throws {
        guard fm.fileExists(atPath: url.path) else { return }
        let cleanFolderName = folderName
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let targetDirName = cleanFolderName.isEmpty ? "SysPulse 残留文件" : cleanFolderName
        let trashRoot = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
        let groupFolder = trashRoot.appendingPathComponent(targetDirName, isDirectory: true)
        do {
            if !fm.fileExists(atPath: groupFolder.path) {
                try fm.createDirectory(at: groupFolder, withIntermediateDirectories: true)
            }
            var dest = groupFolder.appendingPathComponent(url.lastPathComponent)
            if fm.fileExists(atPath: dest.path) {
                let ext = url.pathExtension
                let stem = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
                let stamp = Int(Date().timeIntervalSince1970)
                let uniqueName = ext.isEmpty ? "\(stem)-\(stamp)" : "\(stem)-\(stamp).\(ext)"
                dest = groupFolder.appendingPathComponent(uniqueName)
            }
            try fm.moveItem(at: url, to: dest)
        } catch {
            try fm.trashItem(at: url, resultingItemURL: nil)
        }
    }

    nonisolated public static func isBuiltInSystemApp(appURL: URL, bundleID: String) -> Bool {
        let rawPath = appURL.path
        let resolvedPath = appURL.resolvingSymlinksInPath().path
        for path in [rawPath, resolvedPath] {
            if path.hasPrefix("/System/") || path.hasPrefix("/Library/Apple/") {
                return true
            }
        }

        var st = Darwin.stat()
        if Darwin.lstat(rawPath, &st) == 0,
           (st.st_flags & UInt32(SF_RESTRICTED | SF_IMMUTABLE)) != 0 {
            return true
        }

        let coreProtectedAppleBundleIDs: Set<String> = [
            "com.apple.finder",
            "com.apple.safari",
            "com.apple.systempreferences",
            "com.apple.appstore",
            "com.apple.terminal",
            "com.apple.activitymonitor",
            "com.apple.console",
            "com.apple.diskutility",
            "com.apple.keychainaccess",
            "com.apple.migrationassistant",
            "com.apple.voiceoverutility",
            "com.apple.screensharing",
            "com.apple.launchpad.launcher",
            "com.apple.installer",
            "com.apple.archiveutility"
        ]
        return coreProtectedAppleBundleIDs.contains(bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    public nonisolated static func scanRemnantsForTrashedApp(at trashedAppURL: URL) -> InstalledAppInfo? {
        let fm = FileManager.default
        guard trashedAppURL.pathExtension.lowercased() == "app",
              fm.fileExists(atPath: trashedAppURL.path),
              let freshInfo = FreshBundleInfo.read(at: trashedAppURL, requireBundleID: true) else {
            return nil
        }

        let bidLower = freshInfo.bundleID.lowercased()
        let selfBundleID = Bundle.main.bundleIdentifier?.lowercased() ?? "com.rabbit.syspulse"
        guard !bidLower.isEmpty, !Self.isBuiltInSystemApp(appURL: trashedAppURL, bundleID: bidLower), bidLower != selfBundleID else {
            return nil
        }

        // Guard: if another live copy with the same bundleID still exists on disk, do NOT suggest cleaning its data!
        let home = fm.homeDirectoryForCurrentUser
        let liveRoots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/Applications/Setapp", isDirectory: true)
        ]
        for root in liveRoots {
            guard let top = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
                continue
            }
            for item in top {
                if item.pathExtension.lowercased() == "app" {
                    if FreshBundleInfo.read(at: item, requireBundleID: true)?.bundleID.lowercased() == bidLower {
                        return nil
                    }
                } else if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                          let subItems = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for sub in subItems where sub.pathExtension.lowercased() == "app" {
                        if FreshBundleInfo.read(at: sub, requireBundleID: true)?.bundleID.lowercased() == bidLower {
                            return nil
                        }
                    }
                }
            }
        }

        let appName = trashedAppURL.deletingPathExtension().lastPathComponent
        let displayName = freshInfo.displayName ?? freshInfo.bundleName ?? appName
        let groupContainersDir = home.appendingPathComponent("Library/Group Containers", isDirectory: true)
        let groupContainerEntries = (try? fm.contentsOfDirectory(at: groupContainersDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []

        let allComponents = collectAppComponents(
            appURL: trashedAppURL,
            bundleID: freshInfo.bundleID,
            appName: appName,
            displayName: displayName,
            isSystemApp: false,
            includeAppBundle: false,
            home: home,
            groupContainerEntries: groupContainerEntries,
            receiptEntries: [],
            fm: fm
        )
        let trashPrefix = home.appendingPathComponent(".Trash").path + "/"
        let safeComponents = allComponents.filter {
            $0.isSafeToTrash && !$0.path.path.hasPrefix(trashPrefix) && !CleanProtectionStore.shared.isProtected(path: $0.path.path)
        }
        guard !safeComponents.isEmpty else { return nil }

        return InstalledAppInfo(
            name: displayName,
            bundleID: freshInfo.bundleID,
            bundleURL: trashedAppURL,
            version: freshInfo.shortVersion ?? freshInfo.buildVersion ?? "1.0",
            isRunning: false,
            isSystemApp: false,
            hasLaunchRegistrations: safeComponents.contains { $0.type == .launchAgents || $0.type == .launchDaemons },
            components: safeComponents
        )
    }

    nonisolated private static func appendExtraKnownComponents(
        bundleID: String,
        appName: String,
        appURL: URL,
        home: URL,
        fm: FileManager,
        appendComponent: (AppSpaceComponentType, URL, Bool, AppResidueConfidence, String) -> Void
    ) {
        let bidLower = bundleID.lowercased()
        let appLower = appName.lowercased()

        // 1. Orca 留下的跨 AI 工具插件与 Hook 文件
        if bidLower == "com.stablyai.orca" || appLower == "orca" {
            let orcaTargets: [(String, Bool, String)] = [
                (".orca", true, "Orca 配置与本地状态"),
                (".orca/agent-hooks", true, "Orca Agent Hooks 目录"),
                (".config/amp/plugins/orca-agent-status.ts", false, "Amp Orca 插件脚本"),
                (".config/amp/plugins/orca-titlebar-spinner.ts", false, "Amp Orca 标题栏插件"),
                (".config/amp/plugins/orca-prefill.ts", false, "Amp Orca 预填充插件"),
                (".copilot/hooks/orca.json", false, "Copilot Orca Hook 配置"),
                (".grok/hooks/orca-status.json", false, "Grok Orca 状态 Hook"),
                (".hermes/plugins/orca-status", true, "Hermes Orca 状态插件")
            ]
            for (rel, isDir, desc) in orcaTargets {
                appendComponent(.appSupport, home.appendingPathComponent(rel, isDirectory: isDir), isDir, .auto, desc)
            }
        }

        // 2. cmux 留下的跨 AI 工具扩展与会话 Hook 文件
        if bidLower == "com.cmuxterm.app" || appLower == "cmux" {
            let cmuxTargets: [(String, Bool, String)] = [
                (".cmux", true, "cmux 运行时配置与数据"),
                (".cmuxterm", true, "cmux 终端状态目录"),
                (".config/cmux", true, "cmux XDG 配置目录"),
                (".grok/hooks/cmux-session.json", false, "Grok cmux 会话 Hook"),
                (".copilot/hooks/cmux.json", false, "Copilot cmux Hook 配置"),
                (".config/amp/plugins/cmux-session.ts", false, "Amp cmux 会话插件"),
                (".pi/agent/extensions/cmux-session.ts", false, "Pi Agent cmux 扩展"),
                (".omp/agent/extensions/cmux-omp-session.ts", false, "OMP cmux 会话扩展"),
                (".campfire/agent/extensions/cmux-campfire-session.ts", false, "Campfire cmux 会话扩展"),
                (".kiro/agents/cmux.json", false, "Kiro cmux Agent 配置"),
                (".kiro/hooks/cmux.json", false, "Kiro cmux Hook 配置")
            ]
            for (rel, isDir, desc) in cmuxTargets {
                appendComponent(.appSupport, home.appendingPathComponent(rel, isDirectory: isDir), isDir, .auto, desc)
            }
        }

        // 3. WorkBuddy 数据目录与登录认证凭据
        if bidLower == "com.tencent.workbuddy.mac"
            || bidLower == "com.workbuddy.workbuddy"
            || bidLower == "com.workbuddy.workbuddy-ai"
            || appLower.contains("workbuddy") {
            let wbTargets: [(String, Bool, String)] = [
                (".workbuddy", true, "WorkBuddy 本地工作区与配置"),
                (".workbuddy-ai", true, "WorkBuddy AI 会话与缓存"),
                (".workbuddy-key-fallback", false, "WorkBuddy 备用密钥信息"),
                ("Library/Application Support/WorkBuddy AI", true, "WorkBuddy AI 应用数据"),
                ("Library/Application Support/CodeBuddyExtension/Data/Public/auth/workbuddy-desktop.info", false, "WorkBuddy 登录认证信息")
            ]
            for (rel, isDir, desc) in wbTargets {
                appendComponent(.appSupport, home.appendingPathComponent(rel, isDirectory: isDir), isDir, .auto, desc)
            }
            let authDir = home.appendingPathComponent("Library/Application Support/CodeBuddyExtension/Data/Public/auth", isDirectory: true)
            if let authFiles = try? fm.contentsOfDirectory(at: authDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for file in authFiles where file.lastPathComponent.lowercased().contains("workbuddy")
                    && file.lastPathComponent.lowercased().hasSuffix(".observation.json") {
                    appendComponent(.appSupport, file, false, .auto, "WorkBuddy 登录观测状态")
                }
            }
        }

        // 4. OpenCode：仅当没有其他 OpenCode .app 或 CLI 副本使用时才列出共享配置与对话数据
        if bidLower == "ai.opencode.desktop" || bidLower == "dev.opencode.desktop" || appLower == "opencode" {
            if !hasOtherOpenCodeInstallation(excluding: appURL, home: home, fm: fm) {
                let openCodeShared: [(AppSpaceComponentType, String, String)] = [
                    (.appSupport, ".config/opencode", "OpenCode 配置目录（无其他副本使用）"),
                    (.appSupport, ".local/share/opencode", "OpenCode 会话与共享数据"),
                    (.savedState, ".local/state/opencode", "OpenCode 运行状态数据"),
                    (.caches, ".cache/opencode", "OpenCode 编译与下载缓存")
                ]
                for (type, rel, desc) in openCodeShared {
                    appendComponent(type, home.appendingPathComponent(rel, isDirectory: true), true, .auto, desc)
                }
            }
        }

        // 5. 浏览器嵌套配置（.review 默认需用户确认，防止误删书签与密码）与离线缓存（.auto）
        let browserDataMap: [String: (supportRel: [String], cachesRel: [String])] = [
            "com.google.chrome": (["Library/Application Support/Google/Chrome"], ["Library/Caches/Google/Chrome"]),
            "com.google.chrome.beta": (["Library/Application Support/Google/Chrome Beta"], ["Library/Caches/Google/Chrome Beta"]),
            "com.google.chrome.dev": (["Library/Application Support/Google/Chrome Dev"], ["Library/Caches/Google/Chrome Dev"]),
            "com.google.chrome.canary": (["Library/Application Support/Google/Chrome Canary"], ["Library/Caches/Google/Chrome Canary"]),
            "org.chromium.chromium": (["Library/Application Support/Chromium"], ["Library/Caches/Chromium"]),
            "com.microsoft.edgemac": (["Library/Application Support/Microsoft Edge"], ["Library/Caches/Microsoft Edge"]),
            "com.microsoft.edgemac.beta": (["Library/Application Support/Microsoft Edge Beta"], ["Library/Caches/Microsoft Edge Beta"]),
            "com.microsoft.edgemac.dev": (["Library/Application Support/Microsoft Edge Dev"], ["Library/Caches/Microsoft Edge Dev"]),
            "com.microsoft.edgemac.canary": (["Library/Application Support/Microsoft Edge Canary"], ["Library/Caches/Microsoft Edge Canary"]),
            "com.brave.browser": (["Library/Application Support/BraveSoftware/Brave-Browser"], ["Library/Caches/BraveSoftware/Brave-Browser"]),
            "com.brave.browser.beta": (["Library/Application Support/BraveSoftware/Brave-Browser-Beta"], ["Library/Caches/BraveSoftware/Brave-Browser-Beta"]),
            "com.brave.browser.nightly": (["Library/Application Support/BraveSoftware/Brave-Browser-Nightly"], ["Library/Caches/BraveSoftware/Brave-Browser-Nightly"]),
            "company.thebrowser.browser": (["Library/Application Support/Arc"], []),
            "company.thebrowser.dia": (["Library/Application Support/Dia"], []),
            "com.ardia.browser": (["Library/Application Support/com.ardia.browser"], ["Library/Caches/com.ardia.browser/Chromium"]),
            "com.operasoftware.opera": (["Library/Application Support/com.operasoftware.Opera"], ["Library/Caches/com.operasoftware.Opera"]),
            "net.imput.helium": (["Library/Application Support/net.imput.helium"], ["Library/Caches/net.imput.helium"]),
            "com.duckduckgo.macos.browser": (["Library/Containers/com.duckduckgo.macos.browser/Data/Library/Application Support"], []),
            "net.mullvad.mullvadbrowser": (["Library/Application Support/MullvadBrowser"], ["Library/Caches/MullvadBrowser"]),
            "org.mozilla.librewolf": (["Library/Application Support/LibreWolf"], ["Library/Caches/LibreWolf"]),
            "one.ablaze.floorp": (["Library/Application Support/Floorp"], ["Library/Caches/Floorp"]),
            "net.waterfox.waterfox": (["Library/Application Support/Waterfox"], ["Library/Caches/Waterfox"]),
            "org.torproject.torbrowser": (["Library/Application Support/TorBrowser-Data"], []),
            "org.mozilla.firefox": (["Library/Application Support/Firefox"], ["Library/Caches/Firefox"]),
            "com.vivaldi.vivaldi": (["Library/Application Support/Vivaldi"], []),
            "app.zen-browser.zen": (["Library/Application Support/zen"], ["Library/Caches/zen"]),
            "com.kagi.kagimacos": (["Library/Application Support/Orion"], [])
        ]
        if let mapped = browserDataMap[bidLower] {
            for rel in mapped.supportRel {
                appendComponent(.appSupport, home.appendingPathComponent(rel, isDirectory: true), true, .review, "浏览器个人配置与历史数据（含书签/密码，建议复核）")
            }
            for rel in mapped.cachesRel {
                appendComponent(.caches, home.appendingPathComponent(rel, isDirectory: true), true, .auto, "浏览器离线缓存")
            }
        }

        // 5.5 Cage 虚拟机与下载镜像 (.review 默认不勾选)
        if bidLower == "io.github.lee-xeo.claude-cage" || bidLower == "io.github.lee-xeo.claude-cage-client" {
            appendComponent(.appSupport, home.appendingPathComponent(".claude-cage", isDirectory: true), true, .review, "Cage 虚拟机环境与运行状态（建议复核）")
            appendComponent(.appSupport, home.appendingPathComponent(".claude-cage-downloads", isDirectory: true), true, .review, "Cage 虚拟机镜像下载缓存（建议复核）")
        }

        // 6. Xcode 派生编译缓存 (.auto 清理，不触碰受保护的 UserData 与项目 Archives)
        if bidLower == "com.apple.dt.xcode" {
            appendComponent(.caches, home.appendingPathComponent("Library/Developer/Xcode/DerivedData", isDirectory: true), true, .auto, "Xcode 编译派生缓存 (DerivedData)")
        }
    }

    nonisolated private static func hasOtherOpenCodeInstallation(excluding appURL: URL, home: URL, fm: FileManager) -> Bool {
        let excludedStd = appURL.standardizedFileURL.path
        let appRoots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/Applications/Setapp", isDirectory: true)
        ]
        for root in appRoots {
            guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
            for item in items {
                if item.pathExtension.lowercased() == "app" {
                    let nameLower = item.deletingPathExtension().lastPathComponent.lowercased()
                    if nameLower == "opencode" && item.standardizedFileURL.path != excludedStd {
                        return true
                    }
                } else if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                          let subItems = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for sub in subItems where sub.pathExtension.lowercased() == "app" {
                        if sub.deletingPathExtension().lastPathComponent.lowercased() == "opencode"
                            && sub.standardizedFileURL.path != excludedStd {
                            return true
                        }
                    }
                }
            }
        }

        let cliPaths = [
            "/opt/homebrew/bin/opencode",
            "/opt/homebrew/bin/opencode2",
            "/usr/local/bin/opencode",
            "/usr/local/bin/opencode2",
            home.appendingPathComponent(".local/bin/opencode").path,
            home.appendingPathComponent(".opencode/bin/opencode").path,
            home.appendingPathComponent(".opencode2/bin/opencode2").path,
            home.appendingPathComponent(".bun/bin/opencode").path,
            home.appendingPathComponent(".cargo/bin/opencode").path
        ]
        for bin in cliPaths where fm.isExecutableFile(atPath: bin) {
            let resolved = URL(fileURLWithPath: bin).resolvingSymlinksInPath().standardizedFileURL.path
            if !resolved.hasPrefix(excludedStd + "/") {
                return true
            }
        }
        return false
    }

    nonisolated private static func detectOrphanedResidues(
        home: URL,
        fm: FileManager,
        installedBundleIDs: Set<String>,
        installedAppNames: Set<String>,
        activeServiceIDs: Set<String>,
        ignoredPaths: Set<String>
    ) -> [OrphanedResidueItem] {
        var orphans: [OrphanedResidueItem] = []

        func shouldSkipOrphanCandidate(name: String, url: URL) -> Bool {
            if ignoredPaths.contains(url.path) {
                return true
            }
            if isProtectedOrSystemResidue(name: name, path: url.path) {
                return true
            }
            if isOwnedByInstalledApp(
                rawName: name,
                installedBundleIDs: installedBundleIDs,
                installedAppNames: installedAppNames
            ) {
                return true
            }
            let candidates = normalizedCandidateIdentifiers(for: name)
            for cand in candidates {
                if activeServiceIDs.contains(cand)
                    || (cand.count >= 4 && activeServiceIDs.contains(where: { $0.contains(cand) || cand.contains($0) })) {
                    return true
                }
            }
            return false
        }

        let directoryTargets: [(relPath: String, type: AppSpaceComponentType, minBytes: Int64, stripExt: Bool, confidence: AppResidueConfidence, evidence: String)] = [
            ("Library/Containers", .containers, 1024 * 1024, false, .auto, "未匹配到宿主沙盒应用"),
            ("Library/Group Containers", .groupContainers, 1024 * 1024, false, .review, "孤儿共享群组容器（建议复核）"),
            ("Library/Application Scripts", .applicationScripts, 64 * 1024, false, .auto, "孤儿应用脚本容器"),
            ("Library/Application Support", .appSupport, 1024 * 1024 * 2, false, .auto, "未匹配到宿主支持目录"),
            ("Library/Saved Application State", .savedState, 64 * 1024, true, .auto, "残留窗口状态目录"),
            ("Library/Caches", .caches, 1024 * 1024 * 5, false, .auto, "未匹配到宿主运行缓存"),
            ("Library/HTTPStorages", .httpStorages, 1024 * 128, false, .auto, "孤儿 HTTP 网络存储"),
            ("Library/WebKit", .webKit, 1024 * 256, false, .auto, "孤儿 WebKit 缓存容器")
        ]

        for target in directoryTargets {
            let rootURL = home.appendingPathComponent(target.relPath, isDirectory: true)
            guard let subItems = try? fm.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
                continue
            }
            for sub in subItems {
                let rawID = target.stripExt ? sub.deletingPathExtension().lastPathComponent : sub.lastPathComponent
                if shouldSkipOrphanCandidate(name: rawID, url: sub) { continue }
                let size = calculateDirectorySize(url: sub)
                if size > target.minBytes {
                    let readable = humanReadableResidueName(identifier: rawID)
                    orphans.append(
                        OrphanedResidueItem(
                            originalAppName: readable,
                            bundleID: rawID,
                            componentType: target.type,
                            path: sub,
                            sizeBytes: size,
                            lastModifiedDate: (try? sub.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                            confidence: target.confidence,
                            evidenceLabel: target.evidence
                        )
                    )
                }
            }
        }

        // Target E: LaunchAgents (~/Library/LaunchAgents)
        let launchAgentsURL = home.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        if let subItems = try? fm.contentsOfDirectory(at: launchAgentsURL, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
            for sub in subItems where sub.pathExtension == "plist" {
                let name = sub.deletingPathExtension().lastPathComponent
                if StartupItemManager.isProtectedSecurityOrSystemLabel(name) { continue }
                if shouldSkipOrphanCandidate(name: name, url: sub) { continue }

                // 若 plist 引用的 Program / ProgramArguments[0] 可执行文件仍在磁盘上，说明宿主仍存在，不误判为孤立残留
                if let pData = try? Data(contentsOf: sub),
                   let plist = try? PropertyListSerialization.propertyList(from: pData, options: [], format: nil) as? [String: Any] {
                    let execPath = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first
                    if let execPath, execPath.hasPrefix("/"), fm.fileExists(atPath: execPath) {
                        continue
                    }
                    if let label = plist["Label"] as? String, StartupItemManager.isProtectedSecurityOrSystemLabel(label) {
                        continue
                    }
                }

                let sz = (try? fm.attributesOfItem(atPath: sub.path)[.size] as? Int64) ?? 2048
                let readable = humanReadableResidueName(identifier: name)
                orphans.append(
                    OrphanedResidueItem(
                        originalAppName: readable,
                        bundleID: name,
                        componentType: .launchAgents,
                        path: sub,
                        sizeBytes: sz,
                        lastModifiedDate: (try? sub.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                        confidence: .auto,
                        evidenceLabel: "孤儿用户自启代理 Plist"
                    )
                )
            }
        }

        return orphans
    }

    // MARK: - Safe Uninstallation Execution

    public func executeUninstall() {
        guard !isUninstalling && !isScanning else { return }
        let activeSelectedIDs = selectedItemIDs.union(selectedAppIDs).union(selectedResidueIDs)
        guard !activeSelectedIDs.isEmpty else { return }

        let protection = CleanProtectionStore.shared
        if let readFailure = protection.readFailureReason() {
            statusMessage = readFailure
            return
        }

        let updatingPaths = SoftwareAppLifecycleReservation.shared.updatingAppPaths
        let blockedUpdatingApps = installedApps.filter {
            activeSelectedIDs.contains($0.id) && updatingPaths.contains($0.bundleURL.standardizedFileURL.path)
        }
        let officialOnlyApps = installedApps.filter {
            activeSelectedIDs.contains($0.id) && $0.officialUninstallerMessage != nil
        }

        let appsToUninstall = installedApps.filter {
            activeSelectedIDs.contains($0.id)
                && !$0.isSystemApp
                && $0.officialUninstallerMessage == nil
                && !updatingPaths.contains($0.bundleURL.standardizedFileURL.path)
        }
        let residuesToClean = orphanedResidues.filter { activeSelectedIDs.contains($0.id) }
        guard !appsToUninstall.isEmpty || !residuesToClean.isEmpty else {
            if let blocked = blockedUpdatingApps.first {
                statusMessage = "\(blocked.name) 正在更新中，暂不支持同时卸载"
            } else if let official = officialOnlyApps.first {
                officialUninstallerAlertApp = official
                statusMessage = "\(official.name) 需使用官方卸载程序移除"
            }
            return
        }

        let lockedPaths = Set(appsToUninstall.map { $0.bundleURL.standardizedFileURL.path })
        SoftwareAppLifecycleReservation.shared.uninstallingAppPaths.formUnion(lockedPaths)
        self.lastRemainingSystemExtensions = []

        status = .uninstalling(progress: 0.1, currentApp: "正在准备安全卸载…")

        // Graceful app termination stays on MainActor (fast IPC call)
        let runningBundleIDs = appsToUninstall.filter(\.isRunning).map(\.bundleID)
        for app in appsToUninstall {
            if app.isRunning, let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == app.bundleID }) {
                running.terminate()
            }
        }

        // Snapshot safe URLs to remove so the background task only operates on Sendable values
        let excludedIDs = self.excludedComponentIDs
        let zapWithBrew = self.useHomebrewZapWhenAvailable
        let selectedAppIDSet = Set(appsToUninstall.map(\.id))
        let unselectedApps = self.installedApps.filter { !selectedAppIDSet.contains($0.id) }
        let unselectedSharedDataPaths: Set<String> = Set(unselectedApps.flatMap { other in
            other.components.filter { $0.type != .appBundle }.map { $0.path.standardizedFileURL.path }
        })
        let reportedExtensions = appsToUninstall.flatMap(\.detectedSystemExtensions)

        let home = FileManager.default.homeDirectoryForCurrentUser
        let fm = FileManager.default
        var handledQueuePaths = Set<String>()
        let appPayloads: [(id: UUID, name: String, bundleID: String, bundleURL: URL, caskToken: String?, hasOtherCopy: Bool, agentPlists: [URL], targets: [(url: URL, sizeBytes: Int64)])] = appsToUninstall.map { app in
            let cliProtectedPaths = Self.sharedCLIProtectedPaths(for: app, home: home, fm: fm)
            var uniqueTargets: [(url: URL, sizeBytes: Int64)] = []
            for comp in app.components where comp.isSafeToTrash && !excludedIDs.contains(comp.id) && !protection.isProtected(path: comp.path.path) {
                let stdPath = comp.path.standardizedFileURL.path
                if comp.type != .appBundle && (unselectedSharedDataPaths.contains(stdPath) || cliProtectedPaths.contains(stdPath)) {
                    continue
                }
                if handledQueuePaths.insert(stdPath).inserted {
                    uniqueTargets.append((comp.path, comp.sizeBytes))
                }
            }
            for aliasURL in Self.findAliasesPointingTo(bundleURL: app.bundleURL, fm: fm) {
                let aliasPath = aliasURL.standardizedFileURL.path
                if !protection.isProtected(path: aliasPath), handledQueuePaths.insert(aliasPath).inserted {
                    uniqueTargets.append((aliasURL, 0))
                }
            }
            let agentURLs = app.components
                .filter { $0.type == .launchAgents || $0.type == .launchDaemons }
                .map(\.path)
            let hasOtherCopy = unselectedApps.contains { other in
                other.bundleID.caseInsensitiveCompare(app.bundleID) == .orderedSame
                    || (app.caskMatch?.token != nil && other.caskMatch?.token == app.caskMatch?.token)
            }
            return (app.id, app.name, app.bundleID, app.bundleURL, app.caskMatch?.token, hasOtherCopy, agentURLs, uniqueTargets)
        }
        let residuePayloads: [(id: UUID, name: String, url: URL, sizeBytes: Int64)] = residuesToClean.compactMap { res in
            guard !protection.isProtected(path: res.path.path) else { return nil }
            let stdPath = res.path.standardizedFileURL.path
            guard handledQueuePaths.insert(stdPath).inserted else { return nil }
            return (res.id, res.originalAppName, res.path, res.sizeBytes)
        }
        let currentDeleteMode = self.deleteMode

        Task.detached(priority: .userInitiated) { [weak self] in
            let fm = FileManager.default
            var freedTotal: Int64 = 0
            var removedIDs: Set<UUID> = []
            var totalCount = 0

            // Wait up to 3s for terminating processes to exit before removing bundles
            if !runningBundleIDs.isEmpty {
                for _ in 0..<15 {
                    let anyStillRunning = await MainActor.run {
                        NSWorkspace.shared.runningApplications.contains {
                            guard let bid = $0.bundleIdentifier else { return false }
                            return runningBundleIDs.contains(bid) && !$0.isTerminated
                        }
                    }
                    if !anyStillRunning { break }
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
                await MainActor.run {
                    for bid in runningBundleIDs {
                        for app in NSWorkspace.shared.runningApplications where app.bundleIdentifier == bid && !app.isTerminated {
                            app.forceTerminate()
                        }
                    }
                }
            }

            var privilegedTargets: [(url: URL, sizeBytes: Int64, residueID: UUID?)] = []

            // 1. Process Apps off-main thread so multi-GB bundles never freeze the UI
            for (idx, app) in appPayloads.enumerated() {
                let progress = 0.1 + 0.55 * (Double(idx) / Double(max(1, appPayloads.count)))
                let appName = app.name
                await MainActor.run {
                    self?.status = .uninstalling(progress: progress, currentApp: "正在卸载 \(appName)…")
                }

                StartupItemManager.bootoutMatchingServices(labels: [app.bundleID], plistURLs: app.agentPlists)

                var preExistingTargets: Set<String> = []
                for target in app.targets where fm.fileExists(atPath: target.url.path) {
                    preExistingTargets.insert(target.url.path)
                }

                if zapWithBrew, !app.hasOtherCopy, currentDeleteMode == .permanent, let token = app.caskToken {
                    let brewBin = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/brew") ? "/opt/homebrew/bin/brew" : "/usr/local/bin/brew"
                    if FileManager.default.isExecutableFile(atPath: brewBin) {
                        _ = Self.runSimpleCommand(brewBin, args: ["uninstall", "--cask", "--zap", token])
                        for target in app.targets where preExistingTargets.contains(target.url.path) && !fm.fileExists(atPath: target.url.path) {
                            freedTotal += target.sizeBytes
                        }
                    }
                }

                if currentDeleteMode == .moveToTrash {
                    let bundleName = app.bundleURL.lastPathComponent
                    let bundleID = app.bundleID
                    await MainActor.run {
                        TrashRemnantWatcher.shared.recordSelfTrashedApp(bundleName: bundleName, bundleID: bundleID)
                    }
                }

                for target in app.targets {
                    if fm.fileExists(atPath: target.url.path) {
                        do {
                            if currentDeleteMode == .moveToTrash {
                                if target.url == app.bundleURL {
                                    try fm.trashItem(at: target.url, resultingItemURL: nil)
                                } else {
                                    try Self.moveResidueIntoTrashSubfolder(target.url, folderName: "\(app.name) 残留文件", fm: fm)
                                }
                            } else {
                                try fm.removeItem(at: target.url)
                            }
                            if !fm.fileExists(atPath: target.url.path) {
                                freedTotal += target.sizeBytes
                            }
                        } catch {
                            privilegedTargets.append((target.url, target.sizeBytes, nil))
                        }
                    }
                }
            }

            // 2. Process Residues
            for (idx, residue) in residuePayloads.enumerated() {
                let progress = 0.65 + 0.2 * (Double(idx) / Double(max(1, residuePayloads.count)))
                let resName = residue.name
                await MainActor.run {
                    self?.status = .uninstalling(progress: progress, currentApp: "正在清理残留 \(resName)…")
                }

                if fm.fileExists(atPath: residue.url.path) {
                    if residue.url.pathExtension == "plist" && residue.url.path.contains("/LaunchAgents/") {
                        StartupItemManager.bootoutMatchingServices(labels: [residue.url.deletingPathExtension().lastPathComponent], plistURLs: [residue.url])
                    }
                    do {
                        if currentDeleteMode == .moveToTrash {
                            try Self.moveResidueIntoTrashSubfolder(residue.url, folderName: "\(residue.name) 残留文件", fm: fm)
                        } else {
                            try fm.removeItem(at: residue.url)
                        }
                        if !fm.fileExists(atPath: residue.url.path) {
                            freedTotal += residue.sizeBytes
                            removedIDs.insert(residue.id)
                            totalCount += 1
                        }
                    } catch {
                        privilegedTargets.append((residue.url, residue.sizeBytes, residue.id))
                    }
                }
            }

            // 3. Single batch administrator authorization fallback for /Applications or protected targets
            //    Sort LaunchDaemons/LaunchAgents plists before helper binaries so Helper executes bootout before deletion.
            if !privilegedTargets.isEmpty {
                var seenPriv = Set<String>()
                let sortedPriv = privilegedTargets
                    .filter { seenPriv.insert($0.url.standardizedFileURL.path).inserted }
                    .sorted { lhs, rhs in
                        let lp = lhs.url.path.hasSuffix(".plist") && lhs.url.path.contains("/Launch")
                        let rp = rhs.url.path.hasSuffix(".plist") && rhs.url.path.contains("/Launch")
                        if lp != rp { return lp && !rp }
                        return lhs.url.path < rhs.url.path
                    }
                await MainActor.run {
                    self?.status = .uninstalling(progress: 0.88, currentApp: "正在请求应用管理权限以移除受保护应用组件…")
                }
                Self.runPrivilegedBatchRemove(urls: sortedPriv.map(\.url), mode: currentDeleteMode)

                for item in sortedPriv {
                    if !fm.fileExists(atPath: item.url.path) {
                        freedTotal += item.sizeBytes
                        if let resID = item.residueID {
                            removedIDs.insert(resID)
                            totalCount += 1
                        }
                    }
                }
            }

            // Verify app bundle removal before counting an app as uninstalled
            for app in appPayloads {
                if !fm.fileExists(atPath: app.bundleURL.path) {
                    removedIDs.insert(app.id)
                    totalCount += 1
                }
            }

            let finalFreed = freedTotal
            let finalCount = totalCount
            let finalRemovedIDs = removedIDs
            let remainingExts = Array(Set(reportedExtensions)).sorted()

            await MainActor.run {
                SoftwareAppLifecycleReservation.shared.uninstallingAppPaths.subtract(lockedPaths)
                guard let self else { return }
                if finalCount == 0 && finalFreed == 0 {
                    self.status = .completed
                    self.statusMessage = "卸载未完成：目标应用受系统权限保护，请授予管理员权限后重试。"
                    return
                }

                self.lastUninstalledBytes = finalFreed
                self.lastUninstallDate = Date()
                self.lastUninstalledCount = finalCount
                self.lastRemainingSystemExtensions = remainingExts
                UserDefaults.standard.set(finalFreed, forKey: "PG_Uninstaller_LastFreedBytes")
                UserDefaults.standard.set(Date(), forKey: "PG_Uninstaller_LastDate")

                self.installedApps.removeAll { finalRemovedIDs.contains($0.id) }
                self.orphanedResidues.removeAll { finalRemovedIDs.contains($0.id) }
                self.selectedItemIDs.subtract(finalRemovedIDs)
                self.selectedAppIDs.subtract(finalRemovedIDs)
                self.selectedResidueIDs.subtract(finalRemovedIDs)

                self.status = .finished(freedBytes: finalFreed, count: finalCount)

                // Trigger disk monitor refresh
                SystemResourceMonitor.shared.refreshNow()
            }
        }
    }

    public func uninstallSelectedApps() {
        executeUninstall()
    }

    public func cleanSelectedOrphanedResidues() {
        executeUninstall()
    }

    /// 仅清理应用关联数据（保留 .app 应用本体），适合重置异常配置或瘦身大体积沙盒。
    public func clearDataOnly(for app: InstalledAppInfo) {
        guard !isUninstalling && !isScanning && !app.isSystemApp else { return }
        let protection = CleanProtectionStore.shared
        if let readFailure = protection.readFailureReason() {
            statusMessage = readFailure
            return
        }
        if app.isRunning, let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == app.bundleID }) {
            running.terminate()
        }
        let excluded = self.excludedComponentIDs
        let dataTargets = app.components
            .filter { $0.type != .appBundle && $0.isSafeToTrash && !excluded.contains($0.id) && !protection.isProtected(path: $0.path.path) }
            .map { ($0.path, $0.sizeBytes) }
        guard !dataTargets.isEmpty else {
            statusMessage = "\(app.name) 暂无可安全清理的数据目录"
            return
        }
        let currentMode = self.deleteMode
        let bundleID = app.bundleID
        let agentURLs = app.components.filter { $0.type == .launchAgents }.map(\.path)
        status = .uninstalling(progress: 0.25, currentApp: "正在清理 \(app.name) 数据并保留应用本体…")

        Task.detached(priority: .userInitiated) { [weak self] in
            let fm = FileManager.default
            var freed: Int64 = 0
            StartupItemManager.bootoutMatchingServices(labels: [bundleID], plistURLs: agentURLs)
            for target in dataTargets where fm.fileExists(atPath: target.0.path) {
                do {
                    if currentMode == .moveToTrash {
                        try fm.trashItem(at: target.0, resultingItemURL: nil)
                    } else {
                        try fm.removeItem(at: target.0)
                    }
                    freed += target.1
                } catch {}
            }
            let totalFreed = freed
            await MainActor.run {
                guard let self else { return }
                self.statusMessage = "已清理 \(app.name) 数据 \(self.formatBytes(totalFreed))，应用本体已保留"
                self.startScan()
            }
        }
    }

    public func uninstallCommandLineTool(_ tool: CommandLineToolItem) {
        guard !isUninstalling else { return }
        if tool.dependentFormulaCount > 0 {
            statusMessage = "\(tool.name) 正被 \(tool.dependentFormulaCount) 个已安装包依赖，已阻止卸载"
            return
        }
        if tool.isPinnedOrProtected || CleanProtectionStore.shared.isProtected(path: tool.installURL.path) {
            statusMessage = "\(tool.name) 受 Pin 或白名单保护，已阻止卸载"
            return
        }
        let mode = self.deleteMode
        statusMessage = "正在卸载命令行工具 \(tool.name)…"

        Task.detached(priority: .userInitiated) { [weak self] in
            var errorMsg: String? = nil
            if CleanProtectionStore.shared.isProtected(path: tool.installURL.path)
                || (tool.binaryURL.map { CleanProtectionStore.shared.isProtected(path: $0.path) } ?? false) {
                errorMsg = "命中清理保护白名单，禁止删除"
            } else if tool.source == .homebrewFormula, let formula = tool.formulaName {
                if Self.isHomebrewFormulaPinned(formula) {
                    errorMsg = "该 Homebrew 包处于 brew pin 锁定状态"
                } else {
                    let brewBin = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/brew") ? "/opt/homebrew/bin/brew" : "/usr/local/bin/brew"
                    let out = Self.runSimpleCommand(brewBin, args: ["uninstall", "--formula", formula])
                    if FileManager.default.fileExists(atPath: tool.installURL.path) {
                        errorMsg = out.isEmpty ? "Homebrew 卸载未移除（可能存在依赖此公式的软件或处于只读锁定）" : String(out.prefix(120))
                    }
                }
            } else {
                do {
                    if mode == .moveToTrash {
                        try FileManager.default.trashItem(at: tool.installURL, resultingItemURL: nil)
                    } else {
                        try FileManager.default.removeItem(at: tool.installURL)
                    }
                } catch {
                    errorMsg = error.localizedDescription
                }
            }

            await MainActor.run {
                guard let self else { return }
                if let errorMsg {
                    self.statusMessage = "CLI 卸载受阻：\(errorMsg)"
                } else {
                    self.commandLineTools.removeAll { $0.id == tool.id }
                    self.statusMessage = "已卸载 \(tool.name)，释放 \(tool.formattedSize)"
                }
            }
        }
    }

    // MARK: - Utilities

    nonisolated private static func findAliasesPointingTo(bundleURL: URL, fm: FileManager) -> [URL] {
        let targetStd = bundleURL.standardizedFileURL.path
        let home = fm.homeDirectoryForCurrentUser
        let searchRoots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true)
        ]
        var matches: [URL] = []
        for root in searchRoots where fm.fileExists(atPath: root.path) {
            guard let items = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isAliasFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for item in items {
                guard let vals = try? item.resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey]) else { continue }
                if vals.isAliasFile == true {
                    if let resolved = try? URL(resolvingAliasFileAt: item, options: [.withoutUI, .withoutMounting]),
                       resolved.standardizedFileURL.path == targetStd {
                        matches.append(item)
                    }
                } else if vals.isSymbolicLink == true {
                    let resolvedPath = item.resolvingSymlinksInPath().standardizedFileURL.path
                    if resolvedPath == targetStd || item.pathExtension.lowercased() == "app" && (try? fm.destinationOfSymbolicLink(atPath: item.path)) == targetStd {
                        matches.append(item)
                    }
                }
            }
        }
        return matches
    }

    nonisolated private static func sharedCLIProtectedPaths(for app: InstalledAppInfo, home: URL, fm: FileManager) -> Set<String> {
        var protected = Set<String>()
        let binSearchDirs = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            home.appendingPathComponent(".local/bin").path,
            "/usr/bin"
        ]
        func cliExists(_ binName: String) -> Bool {
            binSearchDirs.contains { fm.isExecutableFile(atPath: "\($0)/\(binName)") }
        }

        // 1. Kiro IDE 卸载保护：若 Kiro CLI 或 Kiro Crew 仍存在，保留共享数据
        let bidLower = app.bundleID.lowercased()
        let nameLower = app.name.lowercased()
        if bidLower.contains("kiro") || nameLower.contains("kiro") {
            let kiroCrewInstalled = fm.fileExists(atPath: "/Applications/Kiro Crew.app")
                || fm.fileExists(atPath: home.appendingPathComponent("Applications/Kiro Crew.app").path)
            if cliExists("kiro-cli") || cliExists("kiro") || kiroCrewInstalled {
                protected.insert(home.appendingPathComponent(".kiro").standardizedFileURL.path)
                protected.insert(home.appendingPathComponent("Library/Application Support/kiro-cli").standardizedFileURL.path)
            }
        }

        // 2. 应用自带 appfiles.json shared_with 声明保护
        let appfilesURL = app.bundleURL.appendingPathComponent("Contents/Resources/appfiles.json")
        if let data = try? Data(contentsOf: appfilesURL),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let macos = root["macos"] as? [String: Any],
           let paths = macos["paths"] as? [[String: Any]] {
            for entry in paths {
                guard let rawPath = entry["path"] as? String,
                      let sharedWith = entry["shared_with"] as? [String],
                      !sharedWith.isEmpty else { continue }
                let hasActivePeer = sharedWith.contains { cliExists($0) }
                if hasActivePeer {
                    let expanded = rawPath
                        .replacingOccurrences(of: "~", with: home.path)
                        .replacingOccurrences(of: "$HOME", with: home.path)
                    protected.insert(URL(fileURLWithPath: expanded).standardizedFileURL.path)
                }
            }
        }
        return protected
    }

    nonisolated private static func calculateDirectorySize(url: URL) -> Int64 {
        let fm = FileManager.default
        var total: Int64 = 0
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileAllocatedSizeKey, .fileSizeKey, .isRegularFileKey],
            options: []
        ) else {
            return 0
        }
        while let fileURL = enumerator.nextObject() as? URL {
            if let values = try? fileURL.resourceValues(forKeys: [.fileAllocatedSizeKey, .fileSizeKey, .isRegularFileKey]),
               values.isRegularFile == true,
               let sz = values.fileAllocatedSize ?? values.fileSize {
                total += Int64(sz)
            }
        }
        return total
    }

    nonisolated private static func queryLastUsedDate(url: URL) -> Date? {
        if let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) {
            if let date = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date {
                return date
            }
        }
        return nil
    }

    nonisolated private static func humanReadableResidueName(identifier: String) -> String {
        let lower = identifier.lowercased()
        if lower.contains("xcode") { return "Xcode 开发套件" }
        if lower.contains("wechat") || lower.contains("xinwechat") { return "微信" }
        if lower.contains("chrome") { return "Google Chrome" }
        if lower.contains("slack") { return "Slack" }
        if lower.contains("vscode") || lower.contains("code") { return "Visual Studio Code" }
        if lower.contains("neteasemusic") || lower.contains("cloudmusic") { return "网易云音乐" }
        if lower.contains("telegram") { return "Telegram" }
        if lower.contains("dingtalk") { return "钉钉" }
        if lower.contains("feishu") || lower.contains("lark") { return "飞书" }
        if lower.contains("qq") { return "QQ" }
        if lower.contains("raycast") { return "Raycast" }

        let components = identifier.split(separator: ".")
        if let last = components.last, last.count > 2 {
            return String(last).capitalized
        }
        return identifier
    }

    nonisolated private static func runPrivilegedBatchRemove(urls: [URL], mode: UninstallerDeleteMode) {
        guard !urls.isEmpty else { return }
        let modeArg = (mode == .moveToTrash) ? "trash" : "delete"
        let userTrash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path
        var helperArgs = ["--uninstall-batch", modeArg, userTrash, "\(getuid())", "\(getgid())"]
        helperArgs.append(contentsOf: urls.map(\.path))
        _ = SystemPermissionManager.executePrivilegedHelper(
            args: helperArgs,
            touchIDReason: "使用应用管理权限卸载受保护应用与残留",
            allowBootstrapPrompt: true
        )
    }

    public func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 {
            return "0 B"
        }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
