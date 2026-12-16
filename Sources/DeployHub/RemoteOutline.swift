import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Cây App Service bằng NSOutlineView: chọn, nhấp đúp, menu chuột phải, kéo đi (tải xuống) và kéo vào (tải lên)
/// đều theo cơ chế gốc của macOS.
struct RemoteOutline: NSViewRepresentable {
    let rows: [TreeRow]
    let connection: Node
    let tree: SidebarTree
    let store: ConnectionStore
    let browser: RemoteBrowser
    let drop: DropState
    /// Mở trình sửa cho tệp văn bản khi nhấp đúp.
    let onOpen: (TreeRow) -> Void

    func makeCoordinator() -> RemoteCoordinator {
        RemoteCoordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = DropOutlineView()
        let columns: [(String, String, CGFloat)] = [("name", "Tên", 300), ("size", "Kích thước", 90), ("modified", "Sửa đổi", 170)]
        for (id, title, width) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.minWidth = 70
            outline.addTableColumn(column)
        }
        outline.outlineTableColumn = outline.tableColumns.first
        outline.rowHeight = 22
        outline.allowsMultipleSelection = true
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        outline.target = context.coordinator
        outline.doubleAction = #selector(RemoteCoordinator.doubleClicked(_:))
        outline.registerForDraggedTypes([.fileURL])
        outline.setDraggingSourceOperationMask(.copy, forLocal: false)
        outline.setDraggingSourceOperationMask(.copy, forLocal: true)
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
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(self)
    }
}

/// Ủy quyền tải xuống khi kéo một tệp hoặc thư mục từ server ra máy.
final class RemotePromiseDelegate: NSObject, NSFilePromiseProviderDelegate {
    let entry: RemoteEntry
    let credentials: Credentials

    static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        return queue
    }()

    init(entry: RemoteEntry, credentials: Credentials) {
        self.entry = entry
        self.credentials = credentials
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        entry.name
    }

    func filePromiseProvider(
        _ provider: NSFilePromiseProvider,
        writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let entry = self.entry
        let credentials = self.credentials
        nonisolated(unsafe) let finish = completionHandler
        Task {
            do {
                try await RemotePromiseDelegate.write(entry, credentials: credentials, to: url)
                finish(nil)
            } catch {
                finish(error)
            }
        }
    }

    func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue {
        Self.queue
    }

    /// Ghi một tệp, hoặc cả thư mục đệ quy, từ server ra đường dẫn đích.
    static func write(_ entry: RemoteEntry, credentials: Credentials, to url: URL) async throws {
        if entry.isDirectory {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let items = try await KuduVFS.list(host: entry.host, credentials: credentials, path: entry.path)
            for item in items {
                let child = RemoteEntry(
                    connectionId: entry.connectionId,
                    host: entry.host,
                    path: entry.path.isEmpty ? item.name : entry.path + "/" + item.name,
                    name: item.name,
                    isDirectory: item.isDirectory,
                    size: item.size,
                    mtime: item.mtime
                )
                try await write(child, credentials: credentials, to: url.appendingPathComponent(item.name))
            }
        } else {
            let data = try await KuduVFS.download(host: entry.host, credentials: credentials, path: entry.path)
            try data.write(to: url)
        }
    }
}

/// Chạy một hành động từ menu chuột phải.
final class MenuAction: NSObject {
    let run: () -> Void

    init(_ run: @escaping () -> Void) {
        self.run = run
    }

    @objc func fire() {
        run()
    }
}

@MainActor
final class RemoteCoordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    weak var outline: NSOutlineView?
    private var config: RemoteOutline?
    /// Dữ liệu đã đánh chỉ mục từ danh sách dòng hiện tại.
    private var byId: [String: TreeRow] = [:]
    private var kids: [String: [TreeRow]] = [:]
    /// Đang khôi phục trạng thái mở, bỏ qua các sự kiện mở/đóng do chính mình gây ra.
    private var restoring = false
    private var menuActions: [MenuAction] = []
    /// Ảnh chụp dữ liệu đã vẽ lần cuối, để bỏ qua việc tải lại khi không có gì đổi.
    private var lastSignature: [String] = []

    private let nameId = NSUserInterfaceItemIdentifier("name")
    private let sizeId = NSUserInterfaceItemIdentifier("size")
    private let modifiedId = NSUserInterfaceItemIdentifier("modified")

    /// Nạp lại cây theo dữ liệu mới, giữ lại vùng chọn và các thư mục đang mở.
    func update(_ new: RemoteOutline) {
        config = new
        guard let outline else { return }
        index(new.rows)
        let signature = new.rows.map {
            "\($0.id)|\($0.status)|\($0.isOpen)|\($0.title)|\($0.entry?.size ?? 0)|\($0.entry?.mtime ?? "")"
        }
        if signature == lastSignature { return }
        lastSignature = signature
        let selected = selectedIds()
        restoring = true
        outline.reloadData()
        for row in new.rows where row.isOpen {
            outline.expandItem(row.id as NSString)
        }
        restoring = false
        let rows = selected.compactMap { outline.row(forItem: $0 as NSString) }.filter { $0 >= 0 }
        outline.selectRowIndexes(IndexSet(rows), byExtendingSelection: false)
    }

    private func index(_ rows: [TreeRow]) {
        byId = [:]
        kids = [:]
        for row in rows {
            byId[row.id] = row
            kids[parentPath(of: row.entry?.path ?? ""), default: []].append(row)
        }
    }

    private func parentPath(of path: String) -> String {
        path.split(separator: "/").dropLast().joined(separator: "/")
    }

    private func row(_ item: Any?) -> TreeRow? {
        guard let id = (item as? NSString).map({ $0 as String }) else { return nil }
        return byId[id]
    }

    private func childrenOf(_ item: Any?) -> [TreeRow] {
        if item == nil { return kids[""] ?? [] }
        guard let path = row(item)?.entry?.path else { return [] }
        return kids[path] ?? []
    }

    private func selectedIds() -> [String] {
        guard let outline else { return [] }
        return outline.selectedRowIndexes.compactMap { (outline.item(atRow: $0) as? NSString).map { $0 as String } }
    }

    private func selectedRows() -> [TreeRow] {
        selectedIds().compactMap { byId[$0] }
    }

    // MARK: Dữ liệu

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        childrenOf(item).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        childrenOf(item)[index].id as NSString
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        row(item)?.expandable ?? false
    }

    // MARK: Mở và đóng thư mục qua cây thanh bên

    func outlineViewItemWillExpand(_ notification: Notification) {
        toggleFromOutline(notification)
    }

    func outlineViewItemWillCollapse(_ notification: Notification) {
        toggleFromOutline(notification)
    }

    private func toggleFromOutline(_ notification: Notification) {
        guard !restoring, let config, let row = row(notification.userInfo?["NSObject"]) else { return }
        config.tree.toggle(row, store: config.store, browser: config.browser)
    }

    @objc func doubleClicked(_ sender: Any?) {
        guard let outline, outline.clickedRow >= 0, let row = row(outline.item(atRow: outline.clickedRow)) else { return }
        if row.expandable {
            let item = row.id as NSString
            if outline.isItemExpanded(item) {
                outline.collapseItem(item)
            } else {
                outline.expandItem(item)
            }
        } else {
            config?.onOpen(row)
        }
    }

    // MARK: Hiển thị

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let row = row(item) else { return nil }
        if tableColumn?.identifier == sizeId {
            let field = textField(sizeId, outlineView)
            field.stringValue = sizeText(row)
            field.textColor = .secondaryLabelColor
            return field
        }
        if tableColumn?.identifier == modifiedId {
            let field = textField(modifiedId, outlineView)
            field.stringValue = statusLabel(row) ?? row.entry?.mtime ?? ""
            field.textColor = .secondaryLabelColor
            return field
        }
        let cell = (outlineView.makeView(withIdentifier: nameId, owner: self) as? NSTableCellView) ?? makeNameCell()
        cell.imageView?.image = NSImage(systemSymbolName: row.icon, accessibilityDescription: nil)
        let color = statusColor(row)
        let title = row.title
        cell.textField?.attributedStringValue = NSAttributedString(
            string: title,
            attributes: row.status == .deleted
                ? [.foregroundColor: color, .strikethroughStyle: NSUnderlineStyle.single.rawValue]
                : [.foregroundColor: color]
        )
        return cell
    }

    private func textField(_ id: NSUserInterfaceItemIdentifier, _ outlineView: NSOutlineView) -> NSTextField {
        if let field = outlineView.makeView(withIdentifier: id, owner: self) as? NSTextField {
            return field
        }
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

    private func statusLabel(_ row: TreeRow) -> String? {
        switch row.status {
        case .none: return nil
        case .added: return "Mới"
        case .modified: return "Đã sửa"
        case .deleted: return "Sẽ xoá"
        }
    }

    private func statusColor(_ row: TreeRow) -> NSColor {
        switch row.status {
        case .none: return .labelColor
        case .added: return .systemGreen
        case .modified: return .systemOrange
        case .deleted: return .systemRed
        }
    }

    private func sizeText(_ row: TreeRow) -> String {
        guard let entry = row.entry, !entry.isDirectory else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(entry.size), countStyle: .file)
    }

    // MARK: Kéo đi (tải xuống)

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let config, let row = row(item), let entry = row.entry else { return nil }
        // Mục mới hoặc đã xoá trong nháp chưa có nội dung trên server, không kéo đi được.
        guard row.status != .added, row.status != .deleted else { return nil }
        guard let credentials = try? config.store.credentials(for: entry.connectionId) else { return nil }
        let delegate = RemotePromiseDelegate(entry: entry, credentials: credentials)
        let provider = NSFilePromiseProvider(fileType: UTType.data.identifier, delegate: delegate)
        provider.userInfo = delegate
        return provider
    }

    // MARK: Kéo vào (tải lên)

    /// Thư mục server nhận tệp khi thả vào `item`, và mục để tô sáng. Nil là thư mục gốc.
    private func dropTarget(_ item: Any?) -> (folder: String, highlight: Any?) {
        guard let config else { return ("", nil) }
        guard let row = row(item) else { return ("", nil) }
        if row.expandable, let path = row.entry?.path {
            return (path, row.id as NSString)
        }
        let parent = parentPath(of: row.entry?.path ?? "")
        let highlight: Any? = parent.isEmpty ? nil : (config.connection.id + "|" + parent) as NSString
        return (parent, highlight)
    }

    private func droppedFiles(_ info: NSDraggingInfo) -> [URL] {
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
        guard let config else { return [] }
        // Không nhận lại chính mục đang kéo từ server, tránh tải lên trùng.
        if let source = info.draggingSource as? NSView, source === outlineView { return [] }
        guard !droppedFiles(info).isEmpty else { return [] }
        let target = dropTarget(item)
        outlineView.setDropItem(target.highlight, dropChildIndex: -1)
        if target.folder.isEmpty {
            config.drop.target = nil
            config.drop.tableHover = true
        } else {
            config.drop.target = DropTarget(key: target.folder, label: "/" + target.folder, isRoot: false)
            config.drop.tableHover = false
        }
        return .copy
    }

    func outlineView(
        _ outlineView: NSOutlineView,
        acceptDrop info: NSDraggingInfo,
        item: Any?,
        childIndex index: Int
    ) -> Bool {
        guard let config else { return false }
        let files = droppedFiles(info)
        guard !files.isEmpty else { return false }
        let folderPath = dropTarget(item).folder
        let folder = RemoteFolder(connectionId: config.connection.id, host: config.connection.scmHost, path: folderPath)
        config.drop.reset()
        config.browser.upload(folder, urls: files, store: config.store, exists: { config.tree.contains(folder.connectionId, $0) })
        return true
    }

    // MARK: Menu chuột phải

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menuActions = []
        guard let outline, let config else { return }
        let clicked = outline.clickedRow
        if clicked >= 0, !outline.isRowSelected(clicked) {
            outline.selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false)
        }
        let entries = selectedRows().compactMap(\.entry)
        guard !entries.isEmpty else { return }
        let browser = config.browser
        let store = config.store

        if entries.count == 1, let entry = entries.first {
            if entry.isDirectory {
                add(menu, "Thư mục mới…") {
                    browser.newFolderTarget = RemoteFolder(connectionId: entry.connectionId, host: entry.host, path: entry.path)
                }
                add(menu, "Tải lên…") {
                    browser.uploadTarget = RemoteFolder(connectionId: entry.connectionId, host: entry.host, path: entry.path)
                }
            } else {
                add(menu, "Tải xuống…") { browser.download(entry, store: store) }
            }
        }
        if entries.contains(where: { browser.pending[$0.id] != nil }) {
            add(menu, "Hoàn tác thay đổi") {
                for entry in entries { browser.undo(entry) }
            }
        }
        menu.addItem(.separator())
        add(menu, "Xoá…") {
            if entries.count == 1, let entry = entries.first {
                browser.deleteRequest = entry
            } else {
                for entry in entries { browser.delete(entry, store: store) }
            }
        }
    }

    private func add(_ menu: NSMenu, _ title: String, _ run: @escaping () -> Void) {
        let action = MenuAction(run)
        menuActions.append(action)
        let item = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: "")
        item.target = action
        menu.addItem(item)
    }
}
