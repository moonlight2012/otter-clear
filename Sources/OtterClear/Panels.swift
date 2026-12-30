import SwiftUI
import AppKit
import Combine

private let paper = Color(red: 0.953, green: 0.967, blue: 0.958)
private let ink = Color(red: 0.078, green: 0.149, blue: 0.118)
private let muted = Color(red: 0.286, green: 0.361, blue: 0.321)
private let line = Color(red: 0.866, green: 0.902, blue: 0.874)
private let accent = Color(red: 0.107, green: 0.369, blue: 0.269)
private let mint = Color(red: 0.737, green: 0.891, blue: 0.767)
private let appDisplayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "水懒空间清理"

private func sizeText(_ value: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: value, countStyle: .decimal)
}

private extension Category {
    var tint: Color {
        switch self {
        case .apps: accent
        case .chrome: Color(red: 0.30, green: 0.53, blue: 0.70)
        case .npm: Color(red: 0.68, green: 0.39, blue: 0.23)
        case .uv: Color(red: 0.48, green: 0.40, blue: 0.67)
        case .installers: Color(red: 0.54, green: 0.56, blue: 0.21)
        }
    }
}

@main struct CleanSpaceApp: App {
    @NSApplicationDelegateAdaptor(CleanSpaceDelegate.self) private var appDelegate

    var body: some Scene {
        Window(appDisplayName, id: "main") {
            MainWindow(appDelegate: appDelegate)
                .preferredColorScheme(.light)
        }
        .defaultSize(width: 960, height: 670)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)

    }
}

private final class CleanSpaceDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    var openMainWindow: (() -> Void)?
    @Published private(set) var quickScanRequest = UUID()
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: 28)
        if let button = item.button {
            let image = Bundle.main.url(forResource: "StatusIcon", withExtension: "png")
                .flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage
            image?.size = NSSize(width: 18, height: 18)
            image?.isTemplate = false
            button.image = image
            button.imageScaling = .scaleNone
            button.toolTip = appDisplayName
            button.setAccessibilityLabel(appDisplayName)
        }

        let menu = NSMenu()
        let show = menu.addItem(withTitle: "显示主界面", action: #selector(showMainWindow), keyEquivalent: "")
        show.target = self
        let scan = menu.addItem(withTitle: "快速扫描", action: #selector(quickScan), keyEquivalent: "")
        scan.target = self
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        item.menu = menu
        statusItem = item
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    @objc private func showMainWindow() {
        NSApp.activate()
        openMainWindow?()
    }

    @objc private func quickScan() {
        showMainWindow()
        quickScanRequest = UUID()
    }
}

private struct MainWindow: View {
    @ObservedObject var appDelegate: CleanSpaceDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Dashboard(quickScanRequest: appDelegate.quickScanRequest).onAppear {
            appDelegate.openMainWindow = { [openWindow] in openWindow(id: "main") }
        }
    }
}

// Geometry adapted from Lucide's Panel Left icon. See Lucide-LICENSE.txt.
private struct PanelLeft: Shape {
    let collapsed: Bool

    func path(in rect: CGRect) -> Path {
        let outline = rect.insetBy(dx: rect.width / 8, dy: rect.height / 8)
        var path = Path(roundedRect: outline, cornerRadius: rect.height / 12)
        let dividerX = outline.minX + outline.width * (collapsed ? 0.23 : 1.0 / 3.0)
        let dividerInset = collapsed ? outline.height * 0.21 : 0
        path.move(to: CGPoint(x: dividerX, y: outline.minY + dividerInset))
        path.addLine(to: CGPoint(x: dividerX, y: outline.maxY - dividerInset))
        return path
    }
}

private struct DiskOverview: View {
    let free: Int64?
    let capacity: Int64

    private var used: Int64? {
        guard let free, capacity > 0 else { return nil }
        return min(capacity, max(0, capacity - free))
    }

    var body: some View {
        HStack(spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("可用空间")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(muted)
                Text(free.map(sizeText) ?? "—")
                    .font(.system(size: 20, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                    .contentTransition(.numericText())
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 6)

            HStack(spacing: 8) {
                Text("磁盘已用")
                    .foregroundStyle(muted)
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(line)
                        if let used {
                            Capsule().fill(accent.opacity(0.75))
                                .frame(width: geometry.size.width * Double(used) / Double(capacity))
                        }
                    }
                }
                .frame(minWidth: 60, idealWidth: 132, maxWidth: 160)
                .frame(height: 4)
                .accessibilityHidden(true)

                Text(used.map { "\(sizeText($0)) / \(sizeText(capacity))" } ?? "—")
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .fixedSize()
            }
            .font(.system(size: 11))
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 13)
        .frame(height: 46)
        .background(.white, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(line))
    }
}

private final class Confirmation: ObservableObject, Identifiable {
    let items: [Item]
    @Published var check: DeletionCheck?
    @Published var isChecking = false

    init(items: [Item]) {
        self.items = items
    }
}

private enum CleanupUpdate: Sendable {
    case deleting(completed: Int, total: Int, path: String?)
    case refreshing(CleaningResult, before: Int64, after: Int64)
    case scanned(Scan)
}

struct Dashboard: View {
    private static let titleMark = Bundle.main.url(forResource: "AppMark", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }

    private let cleaner = Cleaner()
    let quickScanRequest: UUID
    @State private var scan: Scan?
    @State private var active: Category?
    @State private var selected = DeletionSelection()
    @State private var folders = FolderNavigation()
    @State private var folderLoad: Task<FolderContents?, Never>?
    @AppStorage("distributionCollapsed") private var distributionCollapsed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmation: Confirmation?
    @State private var running = false
    @State private var finished: String?
    @State private var issues: [String] = []
    @State private var showingIssues = false
    @State private var cleanupPhase: CleanupUpdate?
    @State private var updatedFree: Int64?
    @State private var completionNotice: String?
    @State private var showingCompletion = false

    private var current: Group? { scan?.groups.first { $0.kind == active } }
    private var queued: [Item] { selected.ordered }
    private var queuedBytes: Int64 { queued.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        VStack(spacing: 12) {
            titlebar
            DiskOverview(free: updatedFree ?? scan?.free, capacity: scan?.capacity ?? 0)
            HStack(alignment: .top, spacing: 12) {
                chart.frame(width: distributionCollapsed ? 52 : 260)
                details.frame(maxWidth: .infinity)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: distributionCollapsed)
            .frame(maxHeight: .infinity)
            footer
        }
        .padding(.horizontal, 20)
        .padding(.top, 28)
        .padding(.bottom, 12)
        .frame(minWidth: 810, minHeight: 580)
        .background(paper)
        .foregroundStyle(ink)
        .tint(accent)
        .task(id: quickScanRequest) {
            refresh()
        }
        .sheet(item: $confirmation) { pending in
            ConfirmationPanel(pending: pending, cancel: { confirmation = nil },
                              retry: { checkDeletion(pending) },
                              confirm: { checkDeletion(pending, confirming: true) })
        }
        .alert("清理结果", isPresented: $showingCompletion) {
            Button("好", role: .cancel) {}
        } message: {
            Text(completionNotice ?? "")
        }
        .sheet(isPresented: $showingIssues) {
            VStack(alignment: .leading, spacing: 16) {
                Text("未清理的项目").font(.title2.bold())
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(issues.indices, id: \.self) { index in
                            Text(issues[index]).textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button("关闭") { showingIssues = false }.keyboardShortcut(.cancelAction)
            }
            .padding(24)
            .frame(width: 470, height: 250)
        }
    }

    private var titlebar: some View {
        HStack(spacing: 8) {
            SwiftUI.Group {
                if let logo = Self.titleMark {
                    Image(nsImage: logo)
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(systemName: "internaldrive.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(mint)
                }
            }
            .frame(width: 26, height: 26)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityHidden(true)
            Text(appDisplayName).font(.system(size: 19, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: refresh) {
                Label("重新扫描", systemImage: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.vertical, 5).padding(.horizontal, 9)
            }
            .buttonStyle(.plain)
            .background(.white, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(line))
            .disabled(running)
            .keyboardShortcut("r")
        }
    }

    private var chart: some View {
        SwiftUI.Group {
            if distributionCollapsed {
                VStack(spacing: 7) {
                    distributionToggle
                    if let scan {
                        Divider().padding(.horizontal, 3)
                        ForEach(scan.groups) { group in collapsedChartRow(group, total: scan.total) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Text("占用分布").font(.system(size: 17, weight: .bold))
                        Spacer(minLength: 3)
                        Text(scan.map { sizeText($0.total) } ?? "—")
                            .font(.system(size: 12, weight: .semibold)).monospacedDigit().fixedSize()
                        distributionToggle
                    }
                    Text("占本次扫描范围的比例").font(.system(size: 11)).foregroundStyle(muted)
                        .padding(.bottom, 4)
                    if let scan {
                        ForEach(scan.groups) { group in chartRow(group, total: scan.total) }
                    } else {
                        ProgressView("正在统计磁盘占用").controlSize(.small)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(.white, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(line).allowsHitTesting(false))
    }

    private var distributionToggle: some View {
        let title = distributionCollapsed ? "展开占用分布" : "折叠占用分布"
        let iconColor = distributionCollapsed ? Color(red: 0.11, green: 0.12, blue: 0.14) : .secondary
        return Button {
            distributionCollapsed.toggle()
        } label: {
            PanelLeft(collapsed: distributionCollapsed)
                .stroke(iconColor, style: StrokeStyle(lineWidth: 1.45, lineCap: .round, lineJoin: .round))
                .frame(width: 21, height: 18)
                .frame(width: 32, height: 32)
                .background(distributionCollapsed ? Color.black.opacity(0.055) : .clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    private func collapsedChartRow(_ group: Group, total: Int64) -> some View {
        let highlighted = active == group.kind
        let ratio = total > 0 ? Double(group.bytes) / Double(total) : 0
        let percentage = ratio.formatted(.percent.precision(.fractionLength(0...1)))
        return Button {
            selectCategory(group.kind)
        } label: {
            Image(systemName: group.kind.icon)
                .font(.system(size: 14, weight: highlighted ? .semibold : .regular))
                .foregroundStyle(group.kind.tint)
                .frame(width: 34, height: 30)
                .background(highlighted ? paper : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(group.kind.title) · \(percentage)")
        .accessibilityLabel(group.kind.title)
        .accessibilityValue("\(percentage)，\(sizeText(group.bytes))")
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }

    private func selectCategory(_ category: Category) {
        active = category
        folders.reset()
        loadFolder()
    }

    private func chartRow(_ group: Group, total: Int64) -> some View {
        let ratio = total > 0 ? min(1, Double(group.bytes) / Double(total)) : 0
        let highlighted = active == group.kind
        return Button {
            selectCategory(group.kind)
        } label: {
            VStack(spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: group.kind.icon).frame(width: 15).foregroundStyle(group.kind.tint)
                    Text(group.kind.title).font(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 3)
                    Text(ratio.formatted(.percent.precision(.fractionLength(0...1))))
                        .font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(muted)
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(muted)
                }
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(line.opacity(0.75))
                        Capsule().fill(group.kind.tint).frame(width: geometry.size.width * ratio)
                    }
                }.frame(height: 5)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(highlighted ? paper : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(group.kind.title)
        .accessibilityValue("\(ratio.formatted(.percent.precision(.fractionLength(0...1))))，\(sizeText(group.bytes))")
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let group = current {
                if let page = folders.current {
                    folderHeader(page, category: group.kind)
                    Divider().overlay(line)
                    if let contents = page.contents {
                        itemList(contents.items, total: contents.bytes).id(page.item.id)
                    } else if page.unavailable {
                        ContentUnavailableView("无法读取这个文件夹", systemImage: "folder.badge.questionmark")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ProgressView("正在统计这一层的占用…").controlSize(.small)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.kind.title).font(.system(size: 17, weight: .bold))
                            Text("\(group.items.count) 项 · \(sizeText(group.bytes))")
                                .font(.system(size: 11)).foregroundStyle(muted).monospacedDigit()
                        }
                        Spacer()
                        selectionButton(group.items)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 14)
                    Divider().overlay(line)
                    itemList(group.items).id(group.kind)
                }
            } else {
                ContentUnavailableView("正在扫描", systemImage: "internaldrive")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(.white, in: RoundedRectangle(cornerRadius: 15))
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(line).allowsHitTesting(false))
    }

    private func folderHeader(_ page: FolderNavigation.Page, category: Category) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Button {
                    folders.back()
                    loadFolder()
                } label: {
                    Label("返回", systemImage: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(paper, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(accent)
                .help("返回上一级").accessibilityLabel("返回上一级")
                Button {
                    selectCategory(category)
                } label: {
                    Text(category.title)
                        .padding(.horizontal, 4)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(accent)
                .help("返回\(category.title)")
                Text(([""] + folders.pages.map { $0.item.title }).joined(separator: "  ›  "))
                    .foregroundStyle(muted)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .font(.system(size: 10))
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(page.item.title).font(.system(size: 17, weight: .bold)).lineLimit(1)
                    if let contents = page.contents {
                        let skipped = contents.unreadable > 0 ? " · \(contents.unreadable) 项未统计" : ""
                        Text("\(contents.items.count) 项 · \(sizeText(contents.bytes)) · 占本层比例\(skipped)")
                            .font(.system(size: 11)).foregroundStyle(muted).monospacedDigit().lineLimit(1)
                    }
                }
                Spacer()
                if let contents = page.contents {
                    selectionButton(contents.items)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    @ViewBuilder private func selectionButton(_ items: [Item]) -> some View {
        if !items.isEmpty {
            let allSelected = items.allSatisfy { selected.contains($0.id) }
            Button(allSelected ? "取消全选" : "全选本层") {
                if allSelected {
                    for item in items { selected.remove(item.id) }
                } else {
                    selected.insert(contentsOf: items)
                }
            }
            .buttonStyle(.borderless).controlSize(.small).disabled(running)
            .fixedSize()
        }
    }

    @ViewBuilder private func itemList(_ items: [Item], total: Int64? = nil) -> some View {
        if items.isEmpty {
            ContentUnavailableView("当前无项目", systemImage: "folder")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        detailRow(item, total: total)
                        if item.id != items.last?.id { Divider().padding(.leading, 41) }
                    }
                }
                .padding(.horizontal, 14)
            }
        }
    }

    private func openFolder(_ item: Item) {
        guard folders.current?.item.id != item.id else { return }
        folders.open(item)
        loadFolder()
    }

    private func loadFolder() {
        folderLoad?.cancel()
        folderLoad = nil
        guard let request = folders.beginLoading() else { return }
        let load = Task.detached(priority: .userInitiated) { [cleaner] in
            try? cleaner.folderContents(request.folder)
        }
        folderLoad = load
        Task {
            let contents = await load.value
            guard folders.finish(request, contents: contents) else { return }
            folderLoad = nil
            if let contents {
                selected.refresh(children: contents.items, in: request.folder)
            }
        }
    }

    private func detailRow(_ item: Item, total: Int64?) -> some View {
        let share = total.map { $0 > 0 ? min(1, Double(item.bytes) / Double($0)) : 0 }
        return HStack(spacing: 9) {
            Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { flag in
                if flag { selected.insert(item) } else { selected.remove(item.id) }
            })) { Text(item.title) }
                .labelsHidden().toggleStyle(.checkbox)
                .disabled(running)
                .frame(width: 19)
            if item.canBrowse {
                Button {
                    openFolder(item)
                } label: {
                    rowDescription(item, share: share)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("查看文件夹内容")
                .accessibilityLabel("查看 \(item.title) 的内容")
            } else {
                rowDescription(item, share: share)
            }
            VStack(alignment: .trailing, spacing: 4) {
                Text(sizeText(item.bytes)).font(.system(size: 11, weight: .medium)).monospacedDigit()
                if let share {
                    Text(share.formatted(.percent.precision(.fractionLength(0...1))))
                        .font(.system(size: 10)).foregroundStyle(muted).monospacedDigit()
                }
            }
            .fixedSize()
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                Image(systemName: "folder").frame(width: 24, height: 22)
            }
            .buttonStyle(.borderless).help("在访达中查看").accessibilityLabel("在访达中查看 \(item.title)")
            Button {
                reviewDeletion([item])
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13))
                    .foregroundStyle(running ? muted.opacity(0.55) : Color(red: 0.66, green: 0.20, blue: 0.20))
                    .frame(width: 26, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(running)
            .help("删除此项").accessibilityLabel("删除 \(item.title)")
            Menu {
                if item.canBrowse {
                    Button("查看文件夹内容") { openFolder(item) }
                }
                Button("在访达中查看") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                Button("复制路径") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.url.path, forType: .string) }
            } label: {
                Image(systemName: "ellipsis").frame(width: 14, height: 22)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("管理 \(item.title)").accessibilityLabel("管理 \(item.title)")
        }
        .padding(.vertical, 8)
    }

    private func rowDescription(_ item: Item, share: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(item.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                if item.canBrowse {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold)).foregroundStyle(accent)
                }
            }
            if let share {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(line)
                        Capsule().fill(item.kind.tint).frame(width: geometry.size.width * share)
                    }
                }
                .frame(height: 3)
                .accessibilityHidden(true)
            } else {
                Text((item.url.path as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 10)).foregroundStyle(muted)
                    .lineLimit(1).truncationMode(.middle)
                    .help(item.url.path)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var footer: some View {
        if let cleanupPhase {
            switch cleanupPhase {
            case let .deleting(completed, total, path):
                activeFooter("正在删除", path: path, fraction: Double(completed) / Double(max(1, total)))
            case .refreshing:
                activeFooter("正在刷新统计", path: nil, fraction: 1)
            case .scanned:
                EmptyView()
            }
        } else {
            idleFooter
        }
    }

    private func activeFooter(_ title: String, path: String?, fraction: Double) -> some View {
        HStack(spacing: 12) {
            CleanupProgressPanel(title: title, path: path, fraction: fraction)
                .frame(maxWidth: .infinity)
            cleanupButton
        }
        .frame(minHeight: 34)
    }

    private var idleFooter: some View {
        HStack(spacing: 9) {
            if running {
                ProgressView().controlSize(.small)
            } else if finished != nil {
                Image(systemName: "checkmark.circle").foregroundStyle(accent)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(queued.isEmpty ? (finished ?? (running ? "正在处理" : "未选择项目")) : "已选 \(queued.count) 项 · \(sizeText(queuedBytes))")
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                if let scan, scan.unreadable > 0 {
                    Text("\(scan.unreadable) 处未能读取").font(.system(size: 10)).foregroundStyle(muted)
                }
            }
            if !issues.isEmpty {
                Button("\(issues.count) 项待处理") { showingIssues = true }.buttonStyle(.link)
            }
            Spacer()
            if !queued.isEmpty {
                Button("取消选择") { selected.removeAll() }.buttonStyle(.borderless).disabled(running)
            }
            cleanupButton
        }
        .frame(minHeight: 34)
    }

    private var cleanupButton: some View {
        Button {
            reviewDeletion(queued)
        } label: {
            Label("清理所选…", systemImage: "trash")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(queued.isEmpty || running ? muted : .white)
                .padding(.horizontal, 13).padding(.vertical, 8)
                .background(queued.isEmpty || running ? line : accent, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain).disabled(queued.isEmpty || running)
    }

    private func reviewDeletion(_ items: [Item]) {
        guard !running, confirmation == nil, !items.isEmpty else { return }
        let pending = Confirmation(items: items)
        confirmation = pending
        checkDeletion(pending)
    }

    private func runningApplications() -> RunningApps {
        let apps = NSWorkspace.shared.runningApplications
        let chrome = apps.contains { $0.bundleIdentifier == "com.google.Chrome" }
        let names = Set(apps.flatMap { [$0.localizedName, $0.bundleIdentifier, $0.bundleURL?.deletingPathExtension().lastPathComponent] }
            .compactMap { $0?.lowercased() })
        return RunningApps(chrome: chrome, names: names)
    }

    private func checkDeletion(_ pending: Confirmation, confirming: Bool = false) {
        guard !pending.isChecking else { return }
        let previous = pending.check
        let items = confirming ? (previous?.ready ?? []) : pending.items
        let apps = runningApplications()
        pending.isChecking = true
        Task {
            let check = await Task.detached(priority: .userInitiated) { [cleaner] in
                cleaner.checkDeletion(items, runningApps: apps)
            }.value
            guard confirmation === pending else { return }
            pending.isChecking = false

            if confirming && !check.ready.isEmpty && check.blocked.isEmpty {
                confirmation = nil
                clean(check)
            } else if confirming {
                pending.check = DeletionCheck(ready: check.ready, blocked: (previous?.blocked ?? []) + check.blocked,
                                              workCounts: check.workCounts)
            } else {
                pending.check = check
            }
        }
    }

    private func refresh() {
        guard !running, confirmation == nil else { return }
        running = true
        finished = nil
        issues = []
        Task {
            let newScan = await Task.detached(priority: .userInitiated) { [cleaner] in cleaner.scan() }.value
            apply(newScan)
        }
    }

    private func apply(_ newScan: Scan) {
        scan = newScan
        updatedFree = nil
        if active == nil { active = newScan.groups.first?.kind }
        let roots = newScan.groups.flatMap(\.items)
        selected.refresh(roots: roots)
        folders.refreshRoots(roots)
        loadFolder()
        running = false
    }

    private func clean(_ check: DeletionCheck) {
        running = true
        finished = nil
        issues = []
        let apps = runningApplications()
        cleanupPhase = .deleting(completed: 0, total: 1, path: nil)
        let (updates, sender) = AsyncStream.makeStream(of: CleanupUpdate.self)
        Task.detached(priority: .userInitiated) { [cleaner] in
            defer { sender.finish() }
            let before = cleaner.freeSpace
            var lastUpdate = -Double.infinity
            let result = cleaner.clean(check.ready, runningApps: apps, workCounts: check.workCounts) { completed, total, path in
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastUpdate >= 0.12 {
                    sender.yield(.deleting(completed: completed, total: total, path: path))
                    lastUpdate = now
                }
            }
            sender.yield(.refreshing(result, before: before, after: cleaner.freeSpace))
            sender.yield(.scanned(cleaner.scan()))
        }
        Task {
            for await update in updates {
                switch update {
                case .deleting:
                    cleanupPhase = update
                case let .refreshing(result, before, after):
                    updatedFree = after
                    cleanupPhase = update
                    issues = result.messages
                    selected.removeDeleted(result.removedPaths)
                    folders.removeDeleted(result.removedPaths)
                    if !result.removedPaths.isEmpty { loadFolder() }
                    let delta = after - before
                    let summary = result.removed > 0 ? "已清理 \(result.removed) 项" : "本次未清理任何项目"
                    finished = result.removed > 0 && delta > 0
                        ? "\(summary) · 可用空间增加 \(sizeText(delta))" : summary
                    if let reason = issues.first {
                        let remainder = issues.count > 1 ? "。另有 \(issues.count - 1) 项待处理，详见窗口底部。" : ""
                        completionNotice = "\(finished ?? summary)\n\n\(reason)\(remainder)"
                    } else {
                        completionNotice = finished
                    }
                case let .scanned(latestScan):
                    cleanupPhase = nil
                    apply(latestScan)
                    showingCompletion = true
                }
            }
        }
    }
}

private struct CleanupProgressPanel: View {
    let title: String
    let path: String?
    let fraction: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var percentage: String { "\(Int((fraction * 100).rounded(.down)))%" }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                ZStack(alignment: .leading) {
                    if let path {
                        Text(path)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .help(path)
                            .id(path)
                            .transition(.asymmetric(
                                insertion: .offset(y: 15).combined(with: .opacity),
                                removal: .offset(y: -15).combined(with: .opacity)
                            ))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 15)
                .clipped()
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: path)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(line)
                    Capsule().fill(accent)
                        .frame(width: geometry.size.width * fraction)
                }
            }
                .frame(width: 132, height: 5)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityValue(percentage)
            Text(percentage)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(accent)
                .frame(width: 36, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 40)
        .background(.white, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(line).allowsHitTesting(false))
    }
}

private struct ConfirmationPanel: View {
    @ObservedObject var pending: Confirmation
    let cancel: () -> Void
    let retry: () -> Void
    let confirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(pending.check?.ready.isEmpty == true ? "暂时无法清理" : "删除前检查",
                  systemImage: pending.check?.ready.isEmpty == true ? "exclamationmark.circle" : "trash.circle.fill")
                .font(.title2.bold())

            if pending.isChecking {
                ProgressView("正在检查应用占用、文件状态和删除权限…")
                    .controlSize(.small)
            } else if let check = pending.check {
                if !check.ready.isEmpty {
                    Text("确认后将永久删除 \(check.ready.count) 项，共约 \(sizeText(check.bytes))。")
                        .foregroundStyle(.secondary)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !check.blocked.isEmpty {
                            Text("暂不可删除 · \(check.blocked.count) 项")
                                .font(.subheadline.weight(.semibold))
                            ForEach(check.blocked) { blocked in
                                reviewRow(blocked.item, reason: blocked.reason)
                            }
                        }
                        if !check.ready.isEmpty {
                            Text("可删除 · \(check.ready.count) 项")
                                .font(.subheadline.weight(.semibold))
                            ForEach(check.ready) { item in
                                reviewRow(item)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 70, maxHeight: 240)
            }

            HStack {
                if pending.check?.blocked.isEmpty == false {
                    Button("重新检查", action: retry)
                        .disabled(pending.isChecking)
                }
                Spacer()
                Button("取消", action: cancel).keyboardShortcut(.cancelAction)
                if pending.check?.ready.isEmpty == false {
                    Button("永久删除", role: .destructive, action: confirm)
                    .disabled(pending.isChecking)
                }
            }
        }
        .padding(24)
        .frame(width: 500)
    }

    private func reviewRow(_ item: Item, reason: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(item.title).fontWeight(.semibold).lineLimit(1)
                Spacer()
                Text(sizeText(item.bytes)).monospacedDigit()
            }
            if let reason {
                Label(reason, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(Color(red: 0.51, green: 0.29, blue: 0.08))
            }
            Text(item.url.path).font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle).help(item.url.path)
        }
    }
}
