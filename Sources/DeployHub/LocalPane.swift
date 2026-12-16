import AppKit
import Observation
import SwiftUI

/// Một tệp hoặc thư mục trên máy.
struct LocalEntry: Identifiable {
    let url: URL
    let isDirectory: Bool
    let size: Int
    var id: URL { url }
    var name: String { url.lastPathComponent }
}

/// Cây thư mục trên máy, gốc là thư mục nhà. Dữ liệu khoá theo đường dẫn chuẩn hoá.
@MainActor
@Observable
final class LocalBrowser {
    let root: URL = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
    /// Mục con của từng thư mục. Không theo dõi, khung AppKit tự đọc khi cần.
    @ObservationIgnored private var cache: [String: [LocalEntry]] = [:]
    /// Chỉ mục theo đường dẫn để tra một mục trong O(1), không quét lại cả thư mục.
    @ObservationIgnored private var byPath: [String: LocalEntry] = [:]
    /// Thư mục vừa đổi, khung cần nạp lại.
    @ObservationIgnored private var dirty: Set<String> = []
    /// Đường dẫn vừa gõ: các thư mục cha cần mở và mục cần chọn.
    @ObservationIgnored private var pending: Reveal?
    /// Mục vừa được sao chép vào từ server, hiện màu xanh cho tới khi đóng app.
    private(set) var added = Set<URL>()
    /// Tăng khi cây đổi, để khung AppKit biết mà cập nhật.
    private(set) var revision = 0
    var errorMessage: String?
    var conflict: PlaceConflict?

    struct Reveal {
        let ancestors: [String]
        let target: String
    }

    /// Tệp đang chờ quyết định khi đích đã có tệp cùng tên.
    struct PlaceConflict {
        let urls: [URL]
        let dir: URL
    }

    enum ConflictChoice {
        case replace, keepBoth, skip
    }

    /// Mục con của một thư mục, đọc từ đĩa khi chưa có trong bộ nhớ.
    func children(of path: String) -> [LocalEntry] {
        if cache[path] == nil { load(path) }
        return cache[path] ?? []
    }

    func entry(at path: String) -> LocalEntry? {
        let parent = (path as NSString).deletingLastPathComponent
        _ = children(of: parent)
        return byPath[path]
    }

    /// Thả tệp vào thư mục đích, như Finder: thả lại đúng chỗ cũ thì không làm gì,
    /// tệp trùng tên thì hỏi, tệp trong máy thì di chuyển, tệp từ server thì sao chép.
    func place(_ urls: [URL], into dir: URL) {
        var clashes: [URL] = []
        for url in urls {
            let target = dir.appendingPathComponent(url.lastPathComponent)
            if url.standardizedFileURL == target.standardizedFileURL { continue }
            if FileManager.default.fileExists(atPath: target.path) {
                clashes.append(url)
            } else {
                transfer(url, to: target)
            }
        }
        if !clashes.isEmpty {
            conflict = PlaceConflict(urls: clashes, dir: dir)
        }
        invalidate(dir.standardizedFileURL.path)
        revision += 1
    }

    func resolve(_ choice: ConflictChoice) {
        guard let pending = conflict else { return }
        conflict = nil
        for url in pending.urls {
            let target = pending.dir.appendingPathComponent(url.lastPathComponent)
            switch choice {
            case .skip:
                continue
            case .replace:
                do {
                    try FileManager.default.trashItem(at: target, resultingItemURL: nil)
                } catch {
                    errorMessage = error.localizedDescription
                    continue
                }
                transfer(url, to: target)
            case .keepBoth:
                transfer(url, to: uniqueURL(target))
            }
        }
        invalidate(pending.dir.standardizedFileURL.path)
        revision += 1
    }

    /// Mở sẵn các thư mục cha tới đường dẫn gõ vào (hỗ trợ ~). Trả về false nếu không mở được.
    func reveal(path: String) -> Bool {
        let full = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.path
        let rootPath = root.path
        guard FileManager.default.fileExists(atPath: full) else {
            errorMessage = "Không tìm thấy: \(path)"
            return false
        }
        guard full == rootPath || full.hasPrefix(rootPath + "/") else {
            errorMessage = "Đường dẫn nằm ngoài thư mục nhà."
            return false
        }
        var ancestors: [String] = []
        var parent = (full as NSString).deletingLastPathComponent
        while parent.count > rootPath.count {
            ancestors.insert(parent, at: 0)
            parent = (parent as NSString).deletingLastPathComponent
        }
        pending = Reveal(ancestors: ancestors, target: full)
        revision += 1
        return true
    }

    /// Chuyển các mục vào Thùng rác (có thể khôi phục từ Finder).
    func trash(_ urls: Set<URL>) {
        for url in urls {
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                added.remove(url)
                invalidate(url.deletingLastPathComponent().standardizedFileURL.path)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        revision += 1
    }

    /// Nén các mục đã chọn thành một tệp .zip cạnh mục đầu tiên, dùng ditto như Finder.
    func compress(_ urls: [URL]) {
        guard let first = urls.first else { return }
        let dir = first.deletingLastPathComponent()
        let base = urls.count == 1 ? first.lastPathComponent : "Archive"
        let target = uniqueURL(dir.appendingPathComponent("\(base).zip"))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent"] + urls.map(\.path) + [target.path]
        do {
            try process.run()
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        process.terminationHandler = { [weak self] proc in
            Task { @MainActor in
                guard let self else { return }
                if proc.terminationStatus != 0 {
                    self.errorMessage = "Nén không thành công."
                }
                self.added.insert(target)
                self.invalidate(dir.standardizedFileURL.path)
                self.revision += 1
            }
        }
    }

    /// Khung AppKit gọi để lấy các thư mục cần nạp lại.
    func takeDirty() -> [String] {
        let out = Array(dirty)
        dirty = []
        return out
    }

    /// Khung AppKit gọi để lấy yêu cầu mở tới một đường dẫn.
    func takeReveal() -> Reveal? {
        let out = pending
        pending = nil
        return out
    }

    /// Chuyển một mục tới đích: di chuyển nếu nằm trong máy, sao chép nếu từ server.
    private func transfer(_ url: URL, to target: URL) {
        do {
            if url.path.hasPrefix(root.path + "/") {
                try FileManager.default.moveItem(at: url, to: target)
                invalidate(url.deletingLastPathComponent().standardizedFileURL.path)
            } else {
                try FileManager.default.copyItem(at: url, to: target)
            }
            invalidate(target.deletingLastPathComponent().standardizedFileURL.path)
            added.insert(target)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Tên không trùng: "tên 2.ext", "tên 3.ext"...
    private func uniqueURL(_ target: URL) -> URL {
        let base = target.deletingPathExtension().lastPathComponent
        let ext = target.pathExtension
        var n = 2
        var candidate = target
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            candidate = target.deletingLastPathComponent().appendingPathComponent(name)
            n += 1
        }
        return candidate
    }

    private func invalidate(_ path: String) {
        for entry in cache[path] ?? [] {
            byPath[entry.url.path] = nil
        }
        cache[path] = nil
        dirty.insert(path)
    }

    private func load(_ path: String) {
        do {
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey]
            let urls = try FileManager.default.contentsOfDirectory(
                at: URL(fileURLWithPath: path),
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles]
            )
            let list = try urls.map { url in
                let values = try url.resourceValues(forKeys: keys)
                return LocalEntry(
                    url: url.standardizedFileURL,
                    isDirectory: values.isDirectory ?? false,
                    size: values.fileSize ?? 0
                )
            }
            .sorted { ($0.isDirectory ? 0 : 1, $0.name.lowercased()) < ($1.isDirectory ? 0 : 1, $1.name.lowercased()) }
            cache[path] = list
            for entry in list {
                byPath[entry.url.path] = entry
            }
        } catch {
            cache[path] = []
            errorMessage = error.localizedDescription
        }
    }
}

/// Khung máy cục bộ bên trái. Bảng là NSOutlineView để chọn, nhấp đúp, menu và kéo thả theo cơ chế của macOS.
struct LocalPane: View {
    let local: LocalBrowser
    @State private var drop = DropState()
    @State private var pathQuery = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Nhập đường dẫn, ví dụ ~/Documents/abc", text: $pathQuery)
                    .textFieldStyle(.plain)
                    .onSubmit { _ = local.reveal(path: pathQuery) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            Divider()
            LocalOutline(local: local, drop: drop, revision: local.revision)
                .overlay(alignment: .bottom) {
                    DropHint(drop: drop, rootLabel: displayPath(local.root))
                }
                .overlay {
                    DropBorder(drop: drop)
                }
            Divider()
            HStack {
                Text(local.root.path)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .confirmationDialog(
            "Đã có “\(local.conflict?.urls.first?.lastPathComponent ?? "")” ở thư mục đích",
            isPresented: Binding(get: { local.conflict != nil }, set: { if !$0 { local.conflict = nil } }),
            titleVisibility: .visible
        ) {
            Button("Thay thế", role: .destructive) { local.resolve(.replace) }
            Button("Giữ cả hai") { local.resolve(.keepBoth) }
            Button("Bỏ qua", role: .cancel) { local.resolve(.skip) }
        } message: {
            Text("Thay thế sẽ chuyển tệp cũ vào Thùng rác.")
        }
        .alert(
            "Có lỗi",
            isPresented: Binding(get: { local.errorMessage != nil }, set: { if !$0 { local.errorMessage = nil } })
        ) {
            Button("OK") { local.errorMessage = nil }
        } message: {
            Text(local.errorMessage ?? "")
        }
    }
}

/// NSOutlineView bọc trong SwiftUI. Báo lại khi rê ra ngoài bảng để xoá nhãn đích.
struct LocalOutline: NSViewRepresentable {
    let local: LocalBrowser
    let drop: DropState
    /// Đổi giá trị này để SwiftUI gọi updateNSView và nạp lại các thư mục đã đổi.
    let revision: Int

    func makeCoordinator() -> LocalCoordinator {
        LocalCoordinator(local: local, drop: drop)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = DropOutlineView()
        let name = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        name.title = "Tên"
        name.width = 260
        name.minWidth = 120
        let size = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("size"))
        size.title = "Kích thước"
        size.width = 90
        size.minWidth = 60
        outline.addTableColumn(name)
        outline.addTableColumn(size)
        outline.outlineTableColumn = name
        outline.rowHeight = 22
        outline.allowsMultipleSelection = true
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        outline.target = context.coordinator
        outline.doubleAction = #selector(LocalCoordinator.doubleClicked(_:))
        outline.registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        outline.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        outline.setDraggingSourceOperationMask(.copy, forLocal: false)
        let menu = NSMenu()
        menu.delegate = context.coordinator
        outline.menu = menu
        let dropState = drop
        outline.onExit = { dropState.reset() }

        context.coordinator.outline = outline
        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        outline.reloadData()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.sync()
    }
}

/// Bảng có báo khi con trỏ rời khỏi, để nhãn đích không bị sót.
final class DropOutlineView: NSOutlineView {
    var onExit: (() -> Void)?

    override func draggingExited(_ sender: NSDraggingInfo?) {
        super.draggingExited(sender)
        onExit?()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        super.draggingEnded(sender)
        onExit?()
    }
}

@MainActor
final class LocalCoordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    let local: LocalBrowser
    let drop: DropState
    weak var outline: NSOutlineView?
    private let nameId = NSUserInterfaceItemIdentifier("name")
    private let sizeId = NSUserInterfaceItemIdentifier("size")

    init(local: LocalBrowser, drop: DropState) {
        self.local = local
        self.drop = drop
    }

    /// Nạp lại các thư mục đã đổi và mở tới đường dẫn vừa gõ.
    func sync() {
        guard let outline else { return }
        for path in local.takeDirty() {
            if path == local.root.path {
                outline.reloadItem(nil, reloadChildren: true)
            } else if outline.row(forItem: path as NSString) >= 0 {
                outline.reloadItem(path as NSString, reloadChildren: true)
            }
        }
        if let reveal = local.takeReveal() {
            for ancestor in reveal.ancestors {
                outline.expandItem(ancestor as NSString)
            }
            let row = outline.row(forItem: reveal.target as NSString)
            if row >= 0 {
                outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                outline.scrollRowToVisible(row)
            }
        }
    }

    // MARK: Dữ liệu

    private func childrenOf(_ item: Any?) -> [LocalEntry] {
        guard let item else { return local.children(of: local.root.path) }
        guard let path = (item as? NSString).map({ $0 as String }),
              local.entry(at: path)?.isDirectory == true
        else { return [] }
        return local.children(of: path)
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        childrenOf(item).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        childrenOf(item)[index].url.path as NSString
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let path = (item as? NSString).map({ $0 as String }) else { return false }
        return local.entry(at: path)?.isDirectory ?? false
    }

    // MARK: Hiển thị

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let path = (item as? NSString).map({ $0 as String }), let entry = local.entry(at: path) else { return nil }
        if tableColumn?.identifier == sizeId {
            let field = (outlineView.makeView(withIdentifier: sizeId, owner: self) as? NSTextField) ?? makeLabel(sizeId)
            field.stringValue = entry.isDirectory ? "—" : ByteCountFormatter.string(fromByteCount: Int64(entry.size), countStyle: .file)
            field.textColor = .secondaryLabelColor
            return field
        }
        let cell = (outlineView.makeView(withIdentifier: nameId, owner: self) as? NSTableCellView) ?? makeNameCell()
        cell.imageView?.image = NSImage(systemSymbolName: entry.isDirectory ? "folder" : "doc", accessibilityDescription: nil)
        cell.textField?.stringValue = entry.name
        cell.textField?.textColor = local.added.contains(entry.url) ? .systemGreen : .labelColor
        return cell
    }

    private func makeLabel(_ id: NSUserInterfaceItemIdentifier) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.identifier = id
        return field
    }

    private func makeNameCell() -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = nameId
        let icon = NSImageView()
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingTail
        icon.translatesAutoresizingMaskIntoConstraints = false
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(icon)
        cell.addSubview(text)
        cell.imageView = icon
        cell.textField = text
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            text.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    // MARK: Kéo đi

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let path = (item as? NSString).map({ $0 as String }) else { return nil }
        return NSURL(fileURLWithPath: path)
    }

    // MARK: Kéo vào

    /// Thư mục nhận tệp khi thả vào `item`: chính nó nếu là thư mục, còn là tệp thì thư mục cha, nil là thư mục gốc.
    private func dropDir(_ item: Any?) -> String {
        guard let path = (item as? NSString).map({ $0 as String }) else { return local.root.path }
        if local.entry(at: path)?.isDirectory == true { return path }
        return (path as NSString).deletingLastPathComponent
    }

    private func droppedURLs(_ info: NSDraggingInfo) -> [URL] {
        let objects = info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        )
        return (objects as? [URL]) ?? []
    }

    func outlineView(
        _ outlineView: NSOutlineView,
        validateDrop info: NSDraggingInfo,
        proposedItem item: Any?,
        proposedChildIndex index: Int
    ) -> NSDragOperation {
        let files = droppedURLs(info)
        let receivers = promiseReceivers(info)
        guard !files.isEmpty || !receivers.isEmpty else { return [] }
        let dir = dropDir(item)
        // Không thả thư mục vào chính nó hoặc vào thư mục con của nó.
        for file in files where dir == file.path || dir.hasPrefix(file.path + "/") {
            return []
        }
        if dir == local.root.path {
            outlineView.setDropItem(nil, dropChildIndex: -1)
            drop.target = nil
            drop.tableHover = true
        } else {
            outlineView.setDropItem(dir as NSString, dropChildIndex: -1)
            drop.target = DropTarget(key: dir, label: displayPath(URL(fileURLWithPath: dir)), isRoot: false)
            drop.tableHover = false
        }
        let inside = !files.isEmpty && files.allSatisfy { $0.path.hasPrefix(local.root.path + "/") }
        return inside ? .move : .copy
    }

    func outlineView(
        _ outlineView: NSOutlineView,
        acceptDrop info: NSDraggingInfo,
        item: Any?,
        childIndex index: Int
    ) -> Bool {
        let files = droppedURLs(info)
        let receivers = promiseReceivers(info)
        guard !files.isEmpty || !receivers.isEmpty else { return false }
        drop.reset()
        let dest = URL(fileURLWithPath: dropDir(item))
        if !receivers.isEmpty {
            receivePromises(receivers, into: dest)
        }
        if !files.isEmpty {
            local.place(files, into: dest)
        }
        return true
    }

    /// Tệp kéo từ server: macOS giao dưới dạng "lời hứa", phải ghi ra thư mục tạm rồi mới đưa vào máy.
    private func promiseReceivers(_ info: NSDraggingInfo) -> [NSFilePromiseReceiver] {
        (info.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver]) ?? []
    }

    private func receivePromises(_ receivers: [NSFilePromiseReceiver], into dest: URL) {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeployHubPromise-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        let queue = OperationQueue()
        let browser = local
        for receiver in receivers {
            receiver.receivePromisedFiles(atDestination: temp, options: [:], operationQueue: queue) { url, error in
                Task { @MainActor in
                    if let error {
                        browser.errorMessage = error.localizedDescription
                        return
                    }
                    browser.place([url], into: dest)
                }
            }
        }
    }

    // MARK: Nhấp đúp và menu

    @objc func doubleClicked(_ sender: Any?) {
        guard let outline, outline.clickedRow >= 0 else { return }
        guard let path = (outline.item(atRow: outline.clickedRow) as? NSString).map({ $0 as String }) else { return }
        open(path)
    }

    private func open(_ path: String) {
        guard let entry = local.entry(at: path) else { return }
        if entry.isDirectory {
            guard let outline else { return }
            let item = path as NSString
            if outline.isItemExpanded(item) {
                outline.collapseItem(item)
            } else {
                outline.expandItem(item)
            }
        } else {
            NSWorkspace.shared.open(entry.url)
        }
    }

    private func selectedPaths() -> [String] {
        guard let outline else { return [] }
        return outline.selectedRowIndexes.compactMap { row in
            (outline.item(atRow: row) as? NSString).map { $0 as String }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let outline else { return }
        let clicked = outline.clickedRow
        if clicked >= 0, !outline.isRowSelected(clicked) {
            outline.selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false)
        }
        guard !selectedPaths().isEmpty else { return }
        menu.addItem(menuItem("Mở", #selector(openSelected)))
        menu.addItem(menuItem("Hiện trong Finder", #selector(revealSelected)))
        menu.addItem(menuItem("Nén thành .zip", #selector(compressSelected)))
        menu.addItem(.separator())
        menu.addItem(menuItem("Chuyển vào Thùng rác", #selector(trashSelected)))
    }

    private func menuItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func openSelected() {
        for path in selectedPaths() { open(path) }
    }

    @objc private func revealSelected() {
        NSWorkspace.shared.activateFileViewerSelecting(selectedPaths().map { URL(fileURLWithPath: $0) })
    }

    @objc private func compressSelected() {
        local.compress(selectedPaths().map { URL(fileURLWithPath: $0) })
    }

    @objc private func trashSelected() {
        local.trash(Set(selectedPaths().map { URL(fileURLWithPath: $0) }))
    }
}

/// Trạng thái chia đôi: chiều rộng đã chốt và vị trí vạch đang kéo.
@MainActor
@Observable
final class SplitState {
    var width: CGFloat?
    var ghost: CGFloat?
}

/// Vạch chỉ vị trí hiện khi đang kéo. Chỉ view này vẽ lại mỗi lần kéo, nên không giật.
struct GhostLine: View {
    let split: SplitState

    var body: some View {
        if let x = split.ghost {
            Rectangle()
                .fill(Color.accentColor)
                .frame(width: 2)
                .frame(maxHeight: .infinity)
                .offset(x: x - 1)
        }
    }
}

/// Thanh kéo giữa hai khung. Kéo thì chỉ cập nhật vạch; thả chuột mới đổi chiều rộng thật.
struct SplitHandle: View {
    let split: SplitState
    let current: CGFloat
    let total: CGFloat
    @State private var start: CGFloat?

    var body: some View {
        Color.clear
            .frame(width: 8)
            .overlay(Divider())
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture()
                    .onChanged { value in
                        let base = start ?? current
                        start = base
                        split.ghost = min(max(base + value.translation.width, 200), total - 300)
                    }
                    .onEnded { _ in
                        split.width = split.ghost
                        split.ghost = nil
                        start = nil
                    }
            )
    }
}
