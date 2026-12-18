import SwiftUI
import Observation

/// Hành động trên mục tổ chức, do ContentView xử lý.
struct SidebarActions {
    let create: (CreateRequest) -> Void
    let rename: (Node) -> Void
    let delete: (Node) -> Void
}

/// Một dòng đã làm phẳng của cây thanh bên.
struct TreeRow: Identifiable {
    let id: String
    let depth: Int
    let title: String
    let icon: String
    let expandable: Bool
    let isOpen: Bool
    let node: Node?          // thư mục tổ chức hoặc kết nối
    let entry: RemoteEntry?  // tệp hoặc thư mục trong wwwroot
    var status: ChangeStatus = .none
}

/// Một mục từ xa kèm trạng thái chờ đồng bộ.
private struct RemoteItem {
    let item: VFSItem
    let status: ChangeStatus
}

/// Cây thanh bên: tổ chức, kết nối và cây wwwroot từ xa. Bấm vào dòng để mở/đóng, không dùng mũi tên.
@MainActor
@Observable
final class SidebarTree {
    /// Nội dung đã tải, khoá dạng "mã-kết-nối|đường-dẫn".
    private var cache: [String: [VFSItem]] = [:]
    /// Kết nối và thư mục từ xa đang mở.
    private var expanded = Set<String>()
    /// Thư mục tổ chức đang mở. Mặc định đóng hết khi mở app.
    private var openFolders = Set<String>()

    func rows(roots: [Node]) -> [TreeRow] {
        var out: [TreeRow] = []
        for node in roots {
            appendOrg(node, depth: 0, into: &out)
        }
        return out
    }

    func toggle(_ row: TreeRow, store: ConnectionStore, browser: RemoteBrowser) {
        if let node = row.node, node.isFolder {
            if row.isOpen { openFolders.remove(node.id) } else { openFolders.insert(node.id) }
            return
        }
        let connectionId: String
        let path: String
        if let node = row.node {
            connectionId = node.id
            path = ""
        } else if let entry = row.entry {
            connectionId = entry.connectionId
            path = entry.path
        } else {
            return
        }
        if row.isOpen {
            expanded.remove(row.id)
        } else {
            expanded.insert(row.id)
            // Thư mục mới trong nháp chưa có trên server, không cần tải.
            if case .folder? = browser.pending[row.id]?.kind { return }
            Task { await load(connectionId, path, store: store, browser: browser) }
        }
    }

    /// Mục đã có trên server (để biết là tạo mới hay ghi đè khi tải lên).
    /// Mục có trên server không; nil nếu thư mục cha chưa được tải nên chưa biết.
    func contains(_ connectionId: String, _ path: String) -> Bool? {
        let parts = path.split(separator: "/")
        let name = parts.last.map(String.init) ?? ""
        let parent = parts.dropLast().joined(separator: "/")
        return cache[key(connectionId, parent)]?.contains { $0.name == name }
    }

    /// Mở các thư mục tổ chức cha để kết nối đang chọn hiện trong cây.
    func reveal(_ folderIds: [String]) {
        for id in folderIds { openFolders.insert(id) }
    }

    /// Tải lại mọi thư mục từ xa đã nạp, sau mỗi thao tác ghi.
    func reloadAll(store: ConnectionStore, browser: RemoteBrowser) async {
        for k in Array(cache.keys) {
            let parts = k.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            await load(String(parts[0]), String(parts[1]), store: store, browser: browser)
        }
    }

    /// Cây wwwroot của một kết nối, dùng cho khu chi tiết.
    func remoteRows(for connection: Node, pending: [String: PendingChange]) -> [TreeRow] {
        var out: [TreeRow] = []
        var byParent: [String: [PendingChange]] = [:]
        for change in pending.values where change.connectionId == connection.id {
            let parent = change.path.split(separator: "/").dropLast().joined(separator: "/")
            byParent[parent, default: []].append(change)
        }
        appendRemote(connection, path: "", depth: 0, pending: pending, byParent: byParent, into: &out)
        return out
    }

    /// Tải lại thư mục gốc wwwroot của một kết nối.
    func refreshRoot(_ connection: Node, store: ConnectionStore, browser: RemoteBrowser) async {
        await load(connection.id, "", store: store, browser: browser)
    }

    private func appendOrg(_ node: Node, depth: Int, into out: inout [TreeRow]) {
        // Sidebar chỉ hiện cây tổ chức. Kết nối là mục lá, nội dung hiện ở khu chi tiết.
        let open = node.isFolder && openFolders.contains(node.id)
        out.append(TreeRow(
            id: node.id,
            depth: depth,
            title: node.name,
            icon: node.isFolder ? "folder" : "cloud",
            expandable: node.isFolder,
            isOpen: open,
            node: node,
            entry: nil
        ))
        guard open else { return }
        for child in node.children ?? [] {
            appendOrg(child, depth: depth + 1, into: &out)
        }
    }

    private func appendRemote(
        _ connection: Node,
        path: String,
        depth: Int,
        pending: [String: PendingChange],
        byParent: [String: [PendingChange]],
        into out: inout [TreeRow]
    ) {
        let serverItems = cache[key(connection.id, path)] ?? []
        var items: [RemoteItem] = serverItems.map { item in
            let childPath = RemoteBrowser.join(path, item.name)
            return RemoteItem(item: item, status: Self.status(pending[key(connection.id, childPath)]))
        }
        // Mục mới trong nháp, chưa có trên server.
        for change in byParent[path] ?? [] {
            let name = change.path.split(separator: "/").last.map(String.init) ?? ""
            guard !serverItems.contains(where: { $0.name == name }) else { continue }
            if case .delete = change.kind { continue }
            let isFolder: Bool
            let size: Int
            switch change.kind {
            case .folder:
                isFolder = true
                size = 0
            case .upload(let data):
                isFolder = false
                size = data.count
            case .uploadFile(_, let fileSize):
                isFolder = false
                size = fileSize
            case .delete:
                continue
            }
            let item = VFSItem(name: name, mime: isFolder ? "inode/directory" : "application/octet-stream", size: size, mtime: nil)
            items.append(RemoteItem(item: item, status: .added))
        }
        items.sort {
            ($0.item.isDirectory ? 0 : 1, $0.item.name.lowercased()) < ($1.item.isDirectory ? 0 : 1, $1.item.name.lowercased())
        }
        for remote in items {
            let item = remote.item
            let childPath = RemoteBrowser.join(path, item.name)
            let id = key(connection.id, childPath)
            let open = item.isDirectory && expanded.contains(id)
            let entry = RemoteEntry(
                connectionId: connection.id,
                host: connection.scmHost,
                path: childPath,
                name: item.name,
                isDirectory: item.isDirectory,
                size: item.size,
                mtime: item.mtime
            )
            out.append(TreeRow(
                id: id,
                depth: depth,
                title: item.name,
                icon: item.isDirectory ? "folder" : "doc",
                expandable: item.isDirectory,
                isOpen: open,
                node: nil,
                entry: entry,
                status: remote.status
            ))
            if open {
                appendRemote(connection, path: childPath, depth: depth + 1, pending: pending, byParent: byParent, into: &out)
            }
        }
    }

    private static func status(_ change: PendingChange?) -> ChangeStatus {
        guard let change else { return .none }
        switch change.kind {
        case .delete: return .deleted
        case .folder: return .added
        case .upload, .uploadFile: return change.existsRemotely ? .modified : .added
        }
    }

    private func load(_ connectionId: String, _ path: String, store: ConnectionStore, browser: RemoteBrowser) async {
        guard let connection = store.node(id: connectionId) else { return }
        do {
            let c = try store.credentials(for: connectionId)
            let list = try await KuduVFS.list(host: connection.scmHost, credentials: c, path: path)
            cache[key(connectionId, path)] = list.sorted {
                ($0.isDirectory ? 0 : 1, $0.name.lowercased()) < ($1.isDirectory ? 0 : 1, $1.name.lowercased())
            }
        } catch {
            browser.errorMessage = error.localizedDescription
        }
    }

    private func key(_ connectionId: String, _ path: String) -> String {
        connectionId + "|" + path
    }
}

/// Một dòng của cây tổ chức trong thanh bên.
struct SidebarRowView: View {
    @Environment(ConnectionStore.self) private var store
    @Environment(RemoteBrowser.self) private var browser
    let row: TreeRow
    let tree: SidebarTree
    let actions: SidebarActions

    var body: some View {
        HStack(spacing: 6) {
            Color.clear
                .frame(width: CGFloat(row.depth) * 16, height: 1)
            Label(row.title, systemImage: row.icon)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
            TapGesture().onEnded {
                if row.expandable {
                    tree.toggle(row, store: store, browser: browser)
                }
            }
        )
        .contextMenu { menu }
    }

    @ViewBuilder
    private var menu: some View {
        if let node = row.node, node.isFolder {
            Button("Thư mục con…") { actions.create(CreateRequest(kind: .folder, parentId: node.id)) }
            Button("Kết nối App Service…") { actions.create(CreateRequest(kind: .connection, parentId: node.id)) }
            Divider()
            Button("Đổi tên…") { actions.rename(node) }
            Button("Xoá…", role: .destructive) { actions.delete(node) }
        } else if let node = row.node {
            Button("Đổi tên…") { actions.rename(node) }
            Button("Xoá…", role: .destructive) { actions.delete(node) }
        }
    }
}

/// Menu chuột phải cho một tệp hoặc thư mục trong wwwroot.
struct RemoteEntryMenu: View {
    @Environment(ConnectionStore.self) private var store
    @Environment(RemoteBrowser.self) private var browser
    let entry: RemoteEntry

    var body: some View {
        if browser.pending[entry.id] != nil {
            Button("Hoàn tác thay đổi") { browser.undo(entry) }
            Divider()
        }
        if entry.isDirectory {
            Button("Thư mục mới…") {
                browser.newFolderTarget = RemoteFolder(connectionId: entry.connectionId, host: entry.host, path: entry.path)
            }
            Button("Tải lên…") {
                browser.uploadTarget = RemoteFolder(connectionId: entry.connectionId, host: entry.host, path: entry.path)
            }
        } else {
            Button("Tải xuống…") { browser.download(entry, store: store) }
        }
        Divider()
        Button("Xoá…", role: .destructive) { browser.deleteRequest = entry }
    }
}
