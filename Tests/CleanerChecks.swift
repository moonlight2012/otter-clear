import Foundation

@main struct Checks {
    static func main() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: home) }
        func file(_ path: String) throws -> URL {
            let url = home.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 31, count: 8_192).write(to: url)
            return url
        }

        let installer = try file("Downloads/example.dmg")
        let changed = try file("Downloads/PKG/changed.pkg")
        let locked = try file("Downloads/PKG/locked.pkg")
        let missing = try file("Downloads/PKG/missing.pkg")
        let document = try file("Downloads/notes.zip")
        let project = try file("Downloads/project/keep.dmg")
        let cookies = try file("Library/Application Support/Google/Chrome/Default/Cookies")
        let chrome = try file("Library/Caches/Google/Chrome/Profile 1/Cache/content")
        let trae = try file("Library/Caches/Trae/temp")
        let granule = try file("Library/Caches/Trae/Code Cache/nested/large.bin")
        let sibling = try file("Library/Caches/Trae/Code Cache/nested/keep.bin")
        let hiddenCache = try file("Library/Caches/Trae/.cache-index")
        let kimiPending = try file("Library/Caches/kimi-desktop-updater/pending/Kimi-3.1.5-arm64-mac.zip")
        let kimiArchive = try file("Library/Caches/kimi-desktop-updater/update.zip")
        let kimiData = try file("Library/Application Support/kimi-desktop/settings.json")
        let updateFixtures = [
            ("@zcodedesktop-updater", "ZCode", "dev.zcode.app", "ZCode-3.1.3-mac-arm64.zip"),
            ("antigravity-updater", "Antigravity", "com.google.antigravity", "temp-Antigravity.zip")
        ]
        for (folder, _, _, download) in updateFixtures {
            _ = try file("Library/Caches/\(folder)/update.zip")
            _ = try file("Library/Caches/\(folder)/pending/\(download)")
        }
        let genericCacheFile = try file("Library/Caches/com.example.updater/pending/update.zip")
        let genericCacheSibling = try file("Library/Caches/com.example.updater/pending/keep.zip")
        let otherCache = try file("Library/Caches/com.example.other/cache")
        let npmChild = try file(".npm/_cacache/content/selected")
        let npmSibling = try file(".npm/_cacache/content/keep")
        let uvChild = try file(".cache/uv/packages/selected")
        let uvSibling = try file(".cache/uv/packages/keep")
        let npm = try file(".npm/_cacache/index")
        let hidden = try file("private/keep")
        try fm.createSymbolicLink(at: home.appendingPathComponent("Downloads/link.dmg"), withDestinationURL: hidden)

        let engine = Cleaner(home: home)
        let scan = engine.scan()
        let installerGroup = scan.groups.first { $0.kind == .installers }!
        let chromeGroup = scan.groups.first { $0.kind == .chrome }!

        precondition(installerGroup.items.count == 4 && installerGroup.bytes > 0)
        precondition(chromeGroup.items.count == 1 && chromeGroup.bytes > 0)
        precondition(fm.fileExists(atPath: installer.path) && fm.fileExists(atPath: chrome.path), "scan must be read-only")
        try fm.removeItem(at: changed)
        try fm.createSymbolicLink(at: changed, withDestinationURL: hidden)
        try fm.removeItem(at: missing)
        try fm.setAttributes([.immutable: true], ofItemAtPath: locked.path)
        defer { try? fm.setAttributes([.immutable: false], ofItemAtPath: locked.path) }
        let traeItem = scan.groups.first { $0.kind == .apps }!.items.first { $0.title == "TRAE" }!
        let traeContents = try engine.folderContents(traeItem)
        precondition(Set(traeContents.items.map(\.title)) == ["temp", "Code Cache", ".cache-index"])
        precondition(traeContents.bytes > 0 && traeContents.unreadable == 0)
        let codeCache = traeContents.items.first { $0.title == "Code Cache" }!
        let nested = try engine.folderContents(codeCache).items.first!
        var navigation = FolderNavigation()
        navigation.open(traeItem)
        let parentRequest = navigation.beginLoading()!
        precondition(navigation.finish(parentRequest, contents: traeContents))
        navigation.open(codeCache)
        let childRequest = navigation.beginLoading()!
        navigation.back()
        precondition(navigation.current?.item.id == traeItem.id)
        precondition(navigation.current?.contents?.bytes == traeContents.bytes)
        precondition(navigation.beginLoading() == nil, "Back must show the already-loaded parent without rescanning")
        navigation.open(codeCache)
        let newChildRequest = navigation.beginLoading()!
        precondition(!navigation.finish(childRequest, contents: nil), "An old scan must not update a newly opened page")
        navigation.removeDeleted([codeCache.id])
        precondition(navigation.current?.item.id == traeItem.id && navigation.current?.contents == nil)
        precondition(!navigation.finish(newChildRequest, contents: nil))
        navigation.back()
        precondition(navigation.current == nil, "One more back action should show the category")
        let granularContents = try engine.folderContents(nested)
        let granularItem = granularContents.items.first { $0.title == "large.bin" }!
        precondition(granularContents.items.count == 2)
        let ownerRunning = engine.checkDeletion([granularItem], runningApps: RunningApps(names: ["trae"]))
        precondition(ownerRunning.ready.isEmpty && ownerRunning.blocked.first?.reason == "请先退出应用")
        let genericRoot = scan.groups.first { $0.kind == .apps }!.items.first { $0.title == "com.example.updater" }!
        let pending = try engine.folderContents(genericRoot).items.first!
        let genericItem = try engine.folderContents(pending).items.first { $0.title == "update.zip" }!
        let ownerBusy = engine.checkDeletion([genericItem], runningApps: RunningApps(names: ["com.example"]))
        precondition(ownerBusy.ready.isEmpty, "descendants should respect the owner process")
        for item in [genericRoot, pending, genericItem] {
            let check = engine.checkDeletion([item], runningApps: RunningApps())
            precondition(check.ready.count == 1, "unrecognized app caches must support deletion at every depth")
        }
        let genericResult = engine.clean([genericItem], runningApps: RunningApps())
        precondition(genericResult.removed == 1 && !fm.fileExists(atPath: genericCacheFile.path))
        precondition(fm.fileExists(atPath: genericCacheSibling.path))
        let rootReview = engine.checkDeletion([genericRoot], runningApps: RunningApps())
        var directoryProgress: [(Int, Int, String)] = []
        let rootResult = engine.clean(rootReview.ready, runningApps: RunningApps(), workCounts: rootReview.workCounts) {
            directoryProgress.append(($0, $1, $2))
        }
        precondition(rootResult.removed == 1 && !fm.fileExists(atPath: genericRoot.id))
        precondition(fm.fileExists(atPath: otherCache.path))
        precondition(directoryProgress.map { $0.0 } == [0, 1, 2])
        precondition(directoryProgress.allSatisfy { $0.1 == 3 })
        precondition(directoryProgress.last?.2 == pending.url.appendingPathComponent("keep.zip").path)

        for (category, folderName, sample, sameFolderSibling) in [
            (Category.npm, "content", npmChild, npmSibling),
            (Category.uv, "packages", uvChild, uvSibling)
        ] {
            let cache = scan.groups.first { $0.kind == category }!.items.first!
            let childFolder = try engine.folderContents(cache).items.first { $0.title == folderName }!
            let childFile = try engine.folderContents(childFolder).items.first { $0.title == "selected" }!
            for item in [cache, childFolder, childFile] {
                precondition(engine.checkDeletion([item], runningApps: RunningApps()).ready.count == 1)
            }
            let result = engine.clean([childFile], runningApps: RunningApps())
            precondition(result.removed == 1 && !fm.fileExists(atPath: sample.path))
            precondition(fm.fileExists(atPath: sameFolderSibling.path))
        }

        let kimiRoot = scan.groups.first { $0.kind == .apps }!.items.first { $0.url.lastPathComponent == "kimi-desktop-updater" }!
        let kimiItems = try engine.folderContents(kimiRoot).items
        let kimiPackage = kimiItems.first { $0.title == "update.zip" }!
        let kimiBusy = RunningApps(names: ["com.moonshot.kimichat"])
        let kimiBlocked = engine.checkDeletion([kimiRoot, kimiPackage], runningApps: kimiBusy)
        precondition(kimiBlocked.ready.isEmpty && kimiBlocked.blocked.count == 2)
        precondition(kimiBlocked.blocked.allSatisfy { $0.reason == "请先退出 Kimi" })
        let kimiReady = engine.checkDeletion([kimiPackage], runningApps: RunningApps())
        precondition(kimiReady.ready.count == 1)
        let kimiResult = engine.clean(kimiReady.ready, runningApps: RunningApps())
        precondition(kimiResult.removed == 1 && !fm.fileExists(atPath: kimiArchive.path))
        precondition(fm.fileExists(atPath: kimiPending.path) && fm.fileExists(atPath: kimiData.path))

        for (folder, app, bundleIdentifier, download) in updateFixtures {
            let root = scan.groups.first { $0.kind == .apps }!.items.first { $0.url.lastPathComponent == folder }!
            let pending = try engine.folderContents(root).items.first { $0.title == "pending" }!
            let archive = try engine.folderContents(pending).items.first { $0.title == download }!
            for selection in [[root], [pending], [archive]] {
                let busy = engine.checkDeletion(selection, runningApps: RunningApps(names: [bundleIdentifier]))
                precondition(busy.ready.isEmpty && busy.blocked.first?.reason == "请先退出 \(app)")
                let ready = engine.checkDeletion(selection, runningApps: RunningApps())
                precondition(ready.ready.count == 1 && ready.blocked.isEmpty)
            }
            let result = engine.clean([archive], runningApps: RunningApps())
            precondition(result.removed == 1 && !fm.fileExists(atPath: archive.id))
            precondition(fm.fileExists(atPath: pending.id))
            precondition(fm.fileExists(atPath: root.url.appendingPathComponent("update.zip").path))
        }

        var selection = DeletionSelection()
        selection.insert(traeItem)
        selection.insert(granularItem)
        precondition(selection.ordered.map(\.id) == [granularItem.id])
        selection.insert(traeItem)
        precondition(selection.ordered.map(\.id) == [traeItem.id])
        selection.insert(contentsOf: granularContents.items)
        precondition(Set(selection.ordered.map(\.id)) == Set(granularContents.items.map(\.id)))
        let granularResult = engine.clean([granularItem], runningApps: RunningApps())
        precondition(granularResult.removed == 1 && !fm.fileExists(atPath: granule.path))
        for url in [sibling, hiddenCache, otherCache, trae] {
            precondition(fm.fileExists(atPath: url.path), "granular deletion must leave neighbouring files and the parent")
        }
        let refreshedFolder = try engine.folderContents(nested)
        precondition(refreshedFolder.items.map(\.title) == ["keep.bin"])
        selection.refresh(children: refreshedFolder.items, in: nested)
        precondition(selection.ordered.map(\.title) == ["keep.bin"])
        let items = installerGroup.items + chromeGroup.items + [traeItem]
        let busyApps = RunningApps(chrome: true, names: ["trae"])
        let review = engine.checkDeletion(items, runningApps: busyApps)
        precondition(review.ready.map(\.title) == ["example.dmg"])
        let reasons = Dictionary(uniqueKeysWithValues: review.blocked.map { ($0.item.title, $0.reason) })
        precondition(reasons["changed.pkg"]?.contains("扫描后已变化") == true)
        precondition(reasons["locked.pkg"]?.contains("已锁定") == true)
        precondition(reasons["missing.pkg"]?.contains("已移走") == true)
        precondition(reasons[chromeGroup.items[0].title] == "请先退出 Chrome")
        precondition(reasons[traeItem.title] == "请先退出应用")
        for url in [installer, changed, locked, chrome, trae] {
            precondition(fm.fileExists(atPath: url.path), "the deletion check must be read-only")
        }
        try fm.setAttributes([.immutable: true], ofItemAtPath: chrome.path)
        defer { try? fm.setAttributes([.immutable: false], ofItemAtPath: chrome.path) }
        let nestedLock = engine.checkDeletion(chromeGroup.items, runningApps: RunningApps())
        precondition(nestedLock.ready.isEmpty && nestedLock.blocked.first?.reason.contains("已锁定") == true)
        try fm.setAttributes([.immutable: false], ofItemAtPath: chrome.path)
        let retry = engine.checkDeletion(chromeGroup.items, runningApps: RunningApps())
        precondition(retry.ready.count == 1 && retry.blocked.isEmpty)
        var progress: [(Int, Int, String)] = []
        let result = engine.clean(review.ready, runningApps: RunningApps()) { completed, total, title in
            progress.append((completed, total, title))
        }
        precondition(progress.map { $0.0 } == [0], "progress counts items already processed")
        precondition(progress.allSatisfy { $0.1 == 1 }, "progress total matches selection")
        precondition(progress.map { $0.2 } == review.ready.map(\.id), "progress reports absolute paths")
        precondition(result.removed == 1 && result.messages.isEmpty)
        precondition(!fm.fileExists(atPath: installer.path))
        precondition(fm.fileExists(atPath: changed.path) && fm.fileExists(atPath: hidden.path))
        let blocked = engine.clean(retry.ready, runningApps: busyApps)
        precondition(blocked.removed == 0 && blocked.messages.count == 1)
        precondition(fm.fileExists(atPath: chrome.path))
        let cleared = engine.clean(retry.ready, runningApps: RunningApps())
        precondition(cleared.removed == 1 && !fm.fileExists(atPath: chrome.path))
        try fm.setAttributes([.immutable: false], ofItemAtPath: locked.path)
        try fm.removeItem(at: locked)
        let rescan = engine.scan()
        precondition(rescan.groups.first { $0.kind == .installers }!.items.isEmpty)
        precondition(rescan.groups.first { $0.kind == .chrome }!.items.isEmpty)
        for url in [document, project, cookies, npm, hidden] {
            precondition(fm.fileExists(atPath: url.path), "unselected data was removed")
        }
        let npmGroup = rescan.groups.first { $0.kind == .npm }!
        try fm.removeItem(at: home.appendingPathComponent(".npm"))
        try fm.createSymbolicLink(at: home.appendingPathComponent(".npm"), withDestinationURL: home.appendingPathComponent("private"))
        let redirected = engine.clean(npmGroup.items, runningApps: RunningApps())
        precondition(redirected.removed == 0 && redirected.messages.count == 1)
        print("Passed: nested sizes and listings, protected children, owner checks, non-overlapping selection, granular deletion, refresh, and existing deletion checks.")
    }
}
