import Foundation
import Darwin

enum Category: String, CaseIterable, Sendable {
    case apps, chrome, npm, uv, installers

    var title: String {
        switch self {
        case .apps: "应用缓存"
        case .chrome: "Chrome 缓存"
        case .npm: "npm / npx 缓存"
        case .uv: "uv 缓存"
        case .installers: "下载安装包"
        }
    }

    var icon: String {
        switch self {
        case .apps: "square.stack.3d.up"
        case .chrome: "globe"
        case .npm: "shippingbox"
        case .uv: "bolt"
        case .installers: "arrow.down.to.line"
        }
    }
}

struct Identity: Equatable, Sendable {
    let device: Int32
    let inode: UInt64
    let mode: UInt16
    let touchedSeconds: Int
    let touchedNanos: Int

    var isDirectory: Bool { mode & UInt16(S_IFMT) == UInt16(S_IFDIR) }

    func matches(_ current: Identity, includeTime: Bool) -> Bool {
        device == current.device && inode == current.inode && mode == current.mode
            && (!includeTime || (touchedSeconds == current.touchedSeconds && touchedNanos == current.touchedNanos))
    }
}

struct CacheRoot: Sendable {
    let url: URL
    let title: String
    let identity: Identity
}

struct Item: Identifiable, Sendable {
    let kind: Category
    let url: URL
    let title: String
    let bytes: Int64
    let identity: Identity
    var cacheRoot: CacheRoot? = nil
    var id: String { url.path }
    var canBrowse: Bool { identity.isDirectory && kind != .installers }
}

struct FolderContents: Sendable {
    let items: [Item]
    let bytes: Int64
    let unreadable: Int
}

struct FolderNavigation {
    struct Page {
        var item: Item
        var contents: FolderContents?
        var unavailable = false
    }

    struct Request {
        let id: UUID
        let folder: Item
    }

    private(set) var pages: [Page] = []
    private var pending: UUID?
    var current: Page? { pages.last }

    mutating func open(_ item: Item) {
        pages.append(Page(item: item))
        pending = nil
    }

    mutating func back() {
        _ = pages.popLast()
        pending = nil
    }

    mutating func reset() {
        pages.removeAll()
        pending = nil
    }

    mutating func beginLoading() -> Request? {
        guard let current, current.contents == nil, !current.unavailable, pending == nil else { return nil }
        let id = UUID()
        pending = id
        return Request(id: id, folder: current.item)
    }

    mutating func finish(_ request: Request, contents: FolderContents?) -> Bool {
        guard pending == request.id, let last = pages.indices.last else { return false }
        pages[last].contents = contents
        pages[last].unavailable = contents == nil
        pending = nil
        return true
    }

    mutating func refreshRoots(_ items: [Item]) {
        guard let root = pages.first?.item,
              let latest = items.first(where: { $0.id == root.id && root.identity.matches($0.identity, includeTime: false) }) else {
            reset()
            return
        }
        pages[0].item = latest
        invalidateListings()
    }

    mutating func removeDeleted(_ paths: Set<String>) {
        guard !paths.isEmpty else { return }
        if let firstDeleted = pages.firstIndex(where: { paths.contains($0.item.id) }) {
            pages.removeSubrange(firstDeleted...)
        }
        invalidateListings()
    }

    private mutating func invalidateListings() {
        pending = nil
        for index in pages.indices {
            pages[index].contents = nil
            pages[index].unavailable = false
        }
    }
}

struct DeletionSelection {
    private var items: [String: Item] = [:]

    var isEmpty: Bool { items.isEmpty }
    var ordered: [Item] { items.values.sorted { $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes } }

    func contains(_ id: String) -> Bool { items[id] != nil }

    mutating func insert(_ item: Item) {
        insert(contentsOf: [item])
    }

    mutating func insert(contentsOf siblings: [Item]) {
        let paths = Set(siblings.map(\.id))
        var ancestors = Set<String>()
        for item in siblings {
            var parent = item.url.deletingLastPathComponent()
            while parent.path != "/" {
                ancestors.insert(parent.path)
                parent.deleteLastPathComponent()
            }
        }
        items = items.filter { path, existing in
            if ancestors.contains(path) { return false }
            var parent = existing.url.deletingLastPathComponent()
            while parent.path != "/" {
                if paths.contains(parent.path) { return false }
                parent.deleteLastPathComponent()
            }
            return true
        }
        for item in siblings { items[item.id] = item }
    }

    mutating func remove(_ id: String) { items.removeValue(forKey: id) }
    mutating func removeAll() { items.removeAll() }

    mutating func removeDeleted(_ paths: Set<String>) {
        items = items.filter { id, _ in !paths.contains { id == $0 || id.hasPrefix($0 + "/") } }
    }

    mutating func refresh(roots: [Item]) {
        let byPath = Dictionary(roots.map { ($0.id, $0) }, uniquingKeysWith: { current, _ in current })
        items = items.compactMapValues { item in
            if let root = item.cacheRoot {
                guard let latest = byPath[root.url.path],
                      root.identity.matches(latest.identity, includeTime: false) else { return nil }
                return item
            }
            guard let latest = byPath[item.id],
                  item.identity.matches(latest.identity, includeTime: item.kind == .installers) else { return nil }
            return latest
        }
    }

    mutating func refresh(children: [Item], in folder: Item) {
        let byPath = Dictionary(children.map { ($0.id, $0) }, uniquingKeysWith: { current, _ in current })
        items = items.compactMapValues { item in
            guard item.url.deletingLastPathComponent().path == folder.id else { return item }
            guard let latest = byPath[item.id],
                  item.identity.matches(latest.identity, includeTime: !item.identity.isDirectory) else { return nil }
            return latest
        }
    }
}

struct Group: Identifiable, Sendable {
    let kind: Category
    let items: [Item]
    var id: Category { kind }
    var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
}

struct Scan: Sendable {
    let groups: [Group]
    let free: Int64
    let capacity: Int64
    let unreadable: Int
    var total: Int64 { groups.reduce(0) { $0 + $1.bytes } }
}

struct RunningApps: Sendable {
    var chrome = false
    var names: Set<String> = []
}

struct BlockedItem: Identifiable, Sendable {
    let item: Item
    let reason: String
    var id: String { item.id }
}

struct DeletionCheck: Sendable {
    var ready: [Item] = []
    var blocked: [BlockedItem] = []
    var workCounts: [String: Int] = [:]
    var bytes: Int64 { ready.reduce(0) { $0 + $1.bytes } }
}

struct CleaningResult: Sendable {
    var removedPaths: Set<String> = []
    var removed: Int { removedPaths.count }
    var messages: [String] = []
}

private final class RemovalObserver: NSObject, FileManagerDelegate {
    var onRemoval: ((URL) -> Void)?

    func fileManager(_ fileManager: FileManager, shouldRemoveItemAt url: URL) -> Bool {
        onRemoval?(url)
        return true
    }
}

struct Cleaner: Sendable {
    let home: URL
    private var fm: FileManager { .default }

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        if let canonicalPath = realpath(home.path, nil) {
            self.home = URL(fileURLWithPath: String(cString: canonicalPath), isDirectory: true)
            free(canonicalPath)
        } else {
            self.home = home.standardizedFileURL
        }
    }

    var freeSpace: Int64 {
        ((try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity).map(Int64.init) ?? 0
    }

    private var uvCommand: URL? {
        [
            home.appendingPathComponent(".local/bin/uv"), home.appendingPathComponent(".cargo/bin/uv"),
            URL(fileURLWithPath: "/opt/homebrew/bin/uv"), URL(fileURLWithPath: "/usr/local/bin/uv")
        ].first { fm.isExecutableFile(atPath: $0.path) }
    }

    private func metadata(_ url: URL) throws -> stat {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return info
    }

    private func identity(_ info: stat) -> Identity {
        Identity(device: info.st_dev, inode: info.st_ino, mode: info.st_mode,
                 touchedSeconds: info.st_mtimespec.tv_sec, touchedNanos: info.st_mtimespec.tv_nsec)
    }

    private func checkedMetadata(_ url: URL) throws -> stat? {
        let base = home.path
        guard url.path.hasPrefix(base + "/") else { return nil }
        let device = try metadata(home).st_dev
        var parent = url.deletingLastPathComponent()
        while parent.path != base {
            let info = try metadata(parent)
            guard identity(info).isDirectory, info.st_dev == device else { return nil }
            parent.deleteLastPathComponent()
        }
        let info = try metadata(url)
        let type = info.st_mode & UInt16(S_IFMT)
        guard info.st_dev == device, type == UInt16(S_IFREG) || type == UInt16(S_IFDIR) else { return nil }
        return info
    }

    private func command(_ url: URL, _ arguments: [String]) throws -> Data {
        let task = Process()
        task.executableURL = url
        task.arguments = arguments
        let output = Pipe()
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        try task.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw POSIXError(.EIO) }
        return data
    }

    private func directoryBytes(_ url: URL) throws -> Int64 {
        let output = try command(URL(fileURLWithPath: "/usr/bin/du"), ["-skx", url.path])
        guard let tab = output.firstIndex(of: 9),
              let kilobytes = Int64(String(decoding: output.prefix(upTo: tab), as: UTF8.self)) else {
            throw POSIXError(.EIO)
        }
        return kilobytes * 1024
    }

    private var appCacheNames: [String: String] {
        [
            "Trae": "TRAE", "DoubaoWork": "豆包 Work", "JetBrains": "JetBrains",
            "微信开发者工具": "微信开发者工具", "pip": "pip", "Homebrew": "Homebrew",
            "com.openai.codex": "Codex", "Codex": "Codex", "node-gyp": "node-gyp",
            "pnpm": "pnpm", "virtualenv": "virtualenv", "typescript": "TypeScript"
        ]
    }

    private static let updaterCaches: [String: (app: String, bundleIdentifier: String)] = [
        "kimi-desktop-updater": ("Kimi", "com.moonshot.kimichat"),
        "@zcodedesktop-updater": ("ZCode", "dev.zcode.app"),
        "antigravity-updater": ("Antigravity", "com.google.antigravity")
    ]

    func scan() -> Scan {
        var unreadable = 0
        func children(_ path: String) -> [URL] {
            let url = home.appendingPathComponent(path)
            do {
                guard let meta = try checkedMetadata(url), identity(meta).isDirectory else { return [] }
                return try fm.contentsOfDirectory(atPath: url.path)
                    .filter { !$0.hasPrefix(".") }
                    .map { url.appendingPathComponent($0) }
            } catch let error as POSIXError where error.code == .ENOENT {
                return []
            } catch {
                unreadable += 1
                return []
            }
        }

        func item(_ kind: Category, _ url: URL, _ title: String) -> Item? {
            do {
                guard let info = try checkedMetadata(url) else { return nil }
                let snapshot = identity(info)
                let bytes = try snapshot.isDirectory ? directoryBytes(url) : Int64(info.st_blocks) * 512
                guard bytes > 0 else { return nil }
                return Item(kind: kind, url: url, title: title, bytes: bytes,
                            identity: snapshot)
            } catch let error as POSIXError where error.code == .ENOENT {
                return nil
            } catch {
                unreadable += 1
                return nil
            }
        }

        let installerTypes = Set(["dmg", "pkg", "xip"])
        let installerApps = Set(["DoubaoImeInstaller_v0.9.0.app", "WeTypeInstaller_1001.app"])
        let installers = ["Downloads", "Downloads/Dmg", "Downloads/PKG", "Downloads/Zip"].flatMap(children).compactMap { url -> Item? in
            let name = url.lastPathComponent
            guard installerTypes.contains(url.pathExtension.lowercased()) || installerApps.contains(name) else { return nil }
            return item(.installers, url, name)
        }
        let chromePath = "Library/Caches/Google/Chrome"
        var chrome: [Item] = []
        for profile in children(chromePath) {
            let name = profile.lastPathComponent
            guard name == "Default" || name == "Guest Profile"
                    || (name.hasPrefix("Profile ") && Int(name.dropFirst(8)) != nil) else { continue }
            let label = name == "Default" ? "默认资料" : name
            for (name, detail) in [("Cache", "网页缓存"), ("Code Cache", "代码缓存")] {
                if let cache = item(.chrome, profile.appendingPathComponent(name), "\(label) · \(detail)") {
                    chrome.append(cache)
                }
            }
        }
        // Chrome has its own row. Measure other Google caches individually to avoid counting it twice.
        let appPaths = children("Library/Caches").flatMap {
            $0.lastPathComponent == "Google"
                ? children("Library/Caches/Google").filter { $0.lastPathComponent != "Chrome" }
                : [$0]
        }
        let appCaches = appPaths.compactMap { url -> Item? in
            let name = url.lastPathComponent
            if let updater = Self.updaterCaches[name] {
                return item(.apps, url, "\(updater.app) 更新缓存")
            }
            return item(.apps, url, appCacheNames[name] ?? name)
        }
        let npm = [(".npm/_cacache", "npm 下载缓存"), (".npm/_npx", "npx 下载缓存")].compactMap { path, label in
            item(.npm, home.appendingPathComponent(path), label)
        }
        let uv = [item(.uv, home.appendingPathComponent(".cache/uv"), "uv 下载缓存")].compactMap { $0 }
        let grouped: [(Category, [Item])] = [(.apps, appCaches), (.chrome, chrome), (.npm, npm), (.uv, uv), (.installers, installers)]
        let groups = grouped.map { kind, items in Group(kind: kind, items: items.sorted { $0.bytes > $1.bytes }) }
            .sorted { $0.bytes > $1.bytes }
        let capacity = (try? home.resourceValues(forKeys: [.volumeTotalCapacityKey]))?.volumeTotalCapacity ?? 0
        return Scan(groups: groups, free: freeSpace, capacity: Int64(capacity), unreadable: unreadable)
    }

    func folderContents(_ folder: Item) throws -> FolderContents {
        try Task.checkCancellation()
        guard folder.canBrowse, let info = try checkedMetadata(folder.url),
              folder.identity.matches(identity(info), includeTime: false) else { throw POSIXError(.ESTALE) }
        let root = folder.cacheRoot ?? CacheRoot(url: folder.url, title: folder.title, identity: folder.identity)
        guard let rootInfo = try checkedMetadata(root.url),
              root.identity.matches(identity(rootInfo), includeTime: false) else { throw POSIXError(.ESTALE) }

        var unreadable = 0
        var items: [Item] = []
        for name in try fm.contentsOfDirectory(atPath: folder.url.path) {
            try Task.checkCancellation()
            let url = folder.url.appendingPathComponent(name)
            do {
                let child = try metadata(url)
                let type = child.st_mode & UInt16(S_IFMT)
                guard child.st_dev == info.st_dev, type == UInt16(S_IFDIR) || type == UInt16(S_IFREG) else {
                    unreadable += 1
                    continue
                }
                let snapshot = identity(child)
                let bytes = try snapshot.isDirectory ? directoryBytes(url) : Int64(child.st_blocks) * 512
                items.append(Item(kind: folder.kind, url: url, title: name, bytes: bytes, identity: snapshot,
                                  cacheRoot: root))
            } catch {
                unreadable += 1
            }
        }
        items.sort {
            $0.bytes == $1.bytes ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : $0.bytes > $1.bytes
        }
        return FolderContents(items: items, bytes: items.reduce(0) { $0 + $1.bytes }, unreadable: unreadable)
    }

    private func mountedImages() throws -> Set<String> {
        let data = try command(URL(fileURLWithPath: "/usr/bin/hdiutil"), ["info", "-plist"])
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        guard let images = (plist as? [String: Any])?["images"] as? [[String: Any]] else { throw POSIXError(.EIO) }
        return Set(images.compactMap { ($0["image-path"] as? String).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } })
    }

    private func mountedImages(for items: [Item]) -> Set<String>? {
        let hasDiskImage = items.contains { $0.kind == .installers && $0.url.pathExtension.lowercased() == "dmg" }
        return hasDiskImage ? try? mountedImages() : []
    }

    private func blockingReason(for item: Item, runningApps: RunningApps, mounted: Set<String>?,
                                workCount: inout Int?) -> String? {
        if item.kind == .chrome && runningApps.chrome { return "请先退出 Chrome" }
        if item.kind == .apps {
            let title = item.cacheRoot?.title ?? item.title
            let url = item.cacheRoot?.url ?? item.url
            let cacheName = url.lastPathComponent.lowercased()
            if let updater = Self.updaterCaches[url.lastPathComponent] {
                let appName = updater.app.lowercased()
                let names = [updater.bundleIdentifier, appName, appName + " desktop"]
                if !runningApps.names.isDisjoint(with: names) {
                    return "请先退出 \(updater.app)"
                }
            }
            if runningApps.names.contains(title.lowercased()) || runningApps.names.contains(cacheName)
                || runningApps.names.contains(where: { $0.contains(".") && cacheName.hasPrefix($0 + ".") }) {
                return "请先退出应用"
            }
        }
        if item.kind == .installers, item.url.pathExtension.lowercased() == "dmg" {
            guard let mounted else { return "无法确认镜像是否已推出" }
            if mounted.contains(item.url.path) { return "镜像正在使用，请在访达中推出" }
        }
        do {
            if let root = item.cacheRoot {
                guard item.id.hasPrefix(root.url.path + "/"),
                      let rootInfo = try checkedMetadata(root.url),
                      root.identity.matches(identity(rootInfo), includeTime: false) else {
                    return "缓存文件夹已变化，请重新扫描"
                }
            }
            guard let info = try checkedMetadata(item.url),
                  item.identity.matches(identity(info), includeTime: item.kind == .installers || (item.cacheRoot != nil && !item.identity.isDirectory)) else {
                return "扫描后已变化，请重新扫描"
            }
            let lockedFlags = UInt32(UF_IMMUTABLE | UF_APPEND | SF_IMMUTABLE | SF_APPEND | SF_NOUNLINK)
            let parent = try metadata(item.url.deletingLastPathComponent())
            if (info.st_flags | parent.st_flags) & lockedFlags != 0 {
                return "文件或所在文件夹已锁定"
            }
            guard fm.isDeletableFile(atPath: item.url.path) else { return "没有删除权限" }
            if workCount != nil && identity(info).isDirectory {
                var descendants = 0
                let reason = directoryBlockingReason(item.url, device: info.st_dev, lockedFlags: lockedFlags,
                                                     descendants: &descendants)
                if !(item.kind == .uv && item.cacheRoot == nil && uvCommand != nil) {
                    workCount = 1 + descendants
                }
                return reason
            }
            return nil
        } catch let error as POSIXError where error.code == .ENOENT {
            return "文件已移走，请重新扫描"
        } catch {
            return "无法读取文件状态，请检查访问权限"
        }
    }

    private func directoryBlockingReason(_ url: URL, device: Int32, lockedFlags: UInt32,
                                         descendants: inout Int) -> String? {
        var readFailed = false
        guard let entries = fm.enumerator(at: url, includingPropertiesForKeys: nil, errorHandler: { _, _ in
            readFailed = true
            return false
        }) else { return "无法检查文件夹内容" }

        if access(url.path, W_OK | X_OK) != 0 { return "文件夹缺少清理权限" }
        for case let child as URL in entries {
            do {
                let info = try metadata(child)
                descendants += 1
                if info.st_dev != device { return "文件夹中有挂载卷，请先推出" }
                if info.st_flags & lockedFlags != 0 { return "文件夹中有已锁定的文件或子文件夹" }
                if identity(info).isDirectory && access(child.path, W_OK | X_OK) != 0 {
                    return "文件夹中有缺少清理权限的子文件夹"
                }
            } catch let error as POSIXError where error.code == .ENOENT {
                continue
            } catch {
                return "无法检查文件夹中的部分内容"
            }
        }
        return readFailed ? "无法读取文件夹中的部分内容" : nil
    }

    func checkDeletion(_ items: [Item], runningApps: RunningApps) -> DeletionCheck {
        let mounted = mountedImages(for: items)
        var check = DeletionCheck()
        for item in items {
            var workCount: Int? = 1
            if let reason = blockingReason(for: item, runningApps: runningApps, mounted: mounted, workCount: &workCount) {
                check.blocked.append(BlockedItem(item: item, reason: reason))
            } else {
                check.ready.append(item)
                check.workCounts[item.id] = workCount ?? 1
            }
        }
        return check
    }

    func clean(_ items: [Item], runningApps: RunningApps, workCounts: [String: Int] = [:],
               progress: @escaping (Int, Int, String) -> Void = { _, _, _ in }) -> CleaningResult {
        var result = CleaningResult()
        let mounted = mountedImages(for: items)
        let total = items.reduce(0) { $0 + (workCounts[$1.id] ?? 1) }
        var completed = 0
        let observer = RemovalObserver()
        let remover = FileManager()
        remover.delegate = observer
        for item in items {
            let start = completed
            let count = workCounts[item.id] ?? 1
            defer {
                completed += count
                observer.onRemoval = nil
            }
            var workCount: Int?
            if let reason = blockingReason(for: item, runningApps: runningApps, mounted: mounted, workCount: &workCount) {
                result.messages.append("\(item.title) · \(reason)")
                continue
            }
            do {
                if item.kind == .uv, item.cacheRoot == nil, let uvCommand {
                    progress(start, total, item.url.path)
                    _ = try command(uvCommand, ["cache", "clean", "--cache-dir", item.url.path])
                } else {
                    var visited = 0
                    observer.onRemoval = { url in
                        progress(start + min(visited, count - 1), total, url.path)
                        visited += 1
                    }
                    try remover.removeItem(at: item.url)
                }
                result.removedPaths.insert(item.id)
            } catch {
                result.messages.append("\(item.title) · 删除未完成，文件可能已变化或权限不足")
            }
        }
        return result
    }
}
