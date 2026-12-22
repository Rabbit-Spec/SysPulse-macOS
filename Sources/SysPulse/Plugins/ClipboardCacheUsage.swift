import Foundation

enum ClipboardCacheUsage {
    struct Entry: Identifiable, Sendable, Equatable {
        let id: String
        let tileID: UUID
        let url: URL
        let relativePath: String
        let bytes: Int64
        let modifiedAt: Date?

        init(id: String, tileID: UUID = UUID(), url: URL, relativePath: String, bytes: Int64, modifiedAt: Date?) {
            self.id = id
            self.tileID = tileID
            self.url = url
            self.relativePath = relativePath
            self.bytes = bytes
            self.modifiedAt = modifiedAt
        }
    }

    struct ScanResult: Sendable, Equatable {
        let bytes: Int64
        let directoryExists: Bool
        let fileCount: Int
        let topEntries: [Entry]
    }

    private struct FileInodeKey: Hashable {
        let device: dev_t
        let inode: ino_t
    }

    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Group Containers/group.com.apple.coreservices.useractivityd/shared-pasteboard",
            isDirectory: true
        )
    }

    // Use decimal bytes to match Finder. Jumping across both limits emits a single urgent alert.
    static func level(_ bytes: Int64) -> Int {
        if bytes >= 50_000_000_000 { return 50 }
        if bytes >= 10_000_000_000 { return 10 }
        return 0
    }

    static func formatted(_ bytes: Int64) -> String {
        if bytes == 0 { return "0 B" }
        if bytes >= 1_000_000_000 { return String(format: "%.2f GB", Double(bytes / 10_000_000) / 100) }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func allocatedBytes(at root: URL = directory) throws -> Int64 {
        try scan(at: root).bytes
    }

    // Read only filesystem metadata. Missing cache is normal after macOS purges it.
    static func scan(at root: URL = directory, topLimit: Int = 20) throws -> ScanResult {
        var rootInfo = stat()
        guard lstat(root.path, &rootInfo) == 0 else {
            let code = errno
            if code == ENOENT {
                return ScanResult(bytes: 0, directoryExists: false, fileCount: 0, topEntries: [])
            }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        guard (rootInfo.st_mode & S_IFMT) == S_IFDIR else { throw POSIXError(.ENOTDIR) }

        let rootPath = root.standardizedFileURL.path
        let resolvedRootPath = root.resolvingSymlinksInPath().path
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .linkCountKey,
            .contentModificationDateKey
        ]
        var rootFailure: Error?
        guard let files = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: { url, error in
                // useractivityd creates and removes temporary files concurrently;
                // only abort when the root directory itself cannot be traversed.
                let errPath = url.standardizedFileURL.path
                let resolvedErrPath = url.resolvingSymlinksInPath().path
                if errPath == rootPath || resolvedErrPath == resolvedRootPath {
                    rootFailure = error
                    return false
                }
                return true
            }
        ) else {
            throw POSIXError(.EACCES)
        }

        var bytes: Int64 = 0
        var fileCount = 0
        var seenHardLinks = Set<FileInodeKey>()
        var topEntries: [Entry] = []
        topEntries.reserveCapacity(max(topLimit, 0))

        for case let url as URL in files {
            try Task.checkCancellation()
            do {
                let attrs = try url.resourceValues(forKeys: keys)
                guard attrs.isSymbolicLink != true, attrs.isRegularFile == true else { continue }

                if let linkCount = attrs.linkCount, linkCount > 1 {
                    var fileStat = stat()
                    guard lstat(url.path, &fileStat) == 0 else { continue }
                    let key = FileInodeKey(device: fileStat.st_dev, inode: fileStat.st_ino)
                    if !seenHardLinks.insert(key).inserted { continue }
                }

                // Skip transient or metadata-less entries rather than failing the whole scan.
                guard let size = attrs.totalFileAllocatedSize ?? attrs.fileAllocatedSize else { continue }
                let fileBytes = Int64(size)
                bytes += fileBytes
                fileCount += 1

                if topLimit > 0 && (topEntries.count < topLimit || fileBytes > (topEntries.last?.bytes ?? 0)) {
                    let itemPath = url.standardizedFileURL.path
                    let resolvedItemPath = url.resolvingSymlinksInPath().path
                    let relPath: String
                    if itemPath.hasPrefix(rootPath + "/") {
                        relPath = String(itemPath.dropFirst(rootPath.count + 1))
                    } else if resolvedItemPath.hasPrefix(resolvedRootPath + "/") {
                        relPath = String(resolvedItemPath.dropFirst(resolvedRootPath.count + 1))
                    } else {
                        relPath = url.lastPathComponent
                    }
                    let entry = Entry(
                        id: itemPath,
                        url: url,
                        relativePath: relPath,
                        bytes: fileBytes,
                        modifiedAt: attrs.contentModificationDate
                    )
                    if let insertIndex = topEntries.firstIndex(where: { $0.bytes < fileBytes }) {
                        topEntries.insert(entry, at: insertIndex)
                    } else {
                        topEntries.append(entry)
                    }
                    if topEntries.count > topLimit {
                        topEntries.removeLast()
                    }
                }
            } catch CocoaError.fileReadNoSuchFile {
                continue
            } catch {
                continue
            }
        }
        if let rootFailure { throw rootFailure }
        return ScanResult(
            bytes: bytes,
            directoryExists: true,
            fileCount: fileCount,
            topEntries: topEntries
        )
    }
}
