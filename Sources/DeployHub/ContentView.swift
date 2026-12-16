import SwiftUI

/// Yêu cầu tạo mục tổ chức, mở sheet AddNodeSheet.
struct CreateRequest: Identifiable {
    let id = UUID()
    let kind: NodeKind
    let parentId: String?
}

struct ContentView: View {
    @Environment(ConnectionStore.self) private var store
    @Environment(RemoteBrowser.self) private var browser
    @State private var selection: String?
    @State private var query = ""
    @State private var create: CreateRequest?
    @State private var renaming: Node?
    @State private var deleting: Node?
    @State private var errorMessage: String?
    @State private var tree = SidebarTree()
    /// Kết nối đang kết nối: chỉ một cái tại một thời điểm, đổi khi bấm kết nối khác hoặc ngắt.
    @State private var activeId: String?
    @State private var local = LocalBrowser()
    @State private var showLocal = false
    @State private var split = SplitState()

    private var activeConnection: Node? {
        guard let activeId, let node = store.node(id: activeId), node.kind == .connection else { return nil }
        return node
    }

    /// Bấm một kết nối trong thanh bên thì kết nối vào nó; thao tác thư mục không đụng tới kết nối đang mở.
    private func connect(to id: String?) {
        guard let id, let node = store.node(id: id), node.kind == .connection else { return }
        activeId = node.id
        showLocal = true
        tree.reveal(store.path(to: node.id).dropLast().map(\.id))
    }

    private func disconnect() {
        activeId = nil
        selection = nil
    }

    private var visibleRoots: [Node] {
        guard !query.isEmpty else { return store.roots }
        func filter(_ nodes: [Node]) -> [Node] {
            nodes.compactMap { node in
                var copy = node
                copy.children = node.children.map(filter)
                let childMatch = !(copy.children ?? []).isEmpty
                let selfMatch = node.name.localizedCaseInsensitiveContains(query)
                return (selfMatch || childMatch) ? copy : nil
            }
        }
        return filter(store.roots)
    }

    /// Thư mục tổ chức đích khi bấm +: thư mục đang chọn, hoặc thư mục cha của mục đang chọn.
    private func targetParentId() -> String? {
        guard let selection, let node = store.node(id: selection) else { return nil }
        if node.isFolder { return node.id }
        return store.path(to: node.id).dropLast().last?.id
    }

    private var actions: SidebarActions {
        SidebarActions(
            create: { create = $0 },
            rename: { renaming = $0 },
            delete: { deleting = $0 }
        )
    }

    var body: some View {
        @Bindable var remote = browser

        NavigationSplitView {
            List(selection: $selection) {
                ForEach(tree.rows(roots: visibleRoots)) { row in
                    SidebarRowView(row: row, tree: tree, actions: actions)
                        .tag(row.id)
                }
            }
            .listStyle(.sidebar)
            .searchable(text: $query, placement: .sidebar, prompt: "Tìm thư mục hoặc kết nối")
            .navigationTitle("Thư mục")
            .navigationSplitViewColumnWidth(min: 240, ideal: 270)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        create = CreateRequest(kind: .folder, parentId: targetParentId())
                    } label: {
                        Label("Thư mục mới", systemImage: "plus")
                    }
                    .help("Tạo thư mục mới")
                }
            }
        } detail: {
            if let conn = activeConnection {
                GeometryReader { geo in
                ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    if showLocal {
                        let width = split.width ?? geo.size.width / 2
                        LocalPane(local: local)
                            .frame(width: width)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        SplitHandle(split: split, current: width, total: geo.size.width)
                            .transition(.opacity)
                    }
                    ConnectionDetailView(
                        connection: conn,
                        tree: tree,
                        breadcrumb: store.path(to: conn.id).dropLast().map(\.name).joined(separator: " › "),
                        onRename: { renaming = conn },
                        onDelete: { deleting = conn },
                        onDisconnect: disconnect,
                        showingLocal: showLocal,
                        onToggleLocal: { showLocal.toggle() }
                    )
                    .id(conn.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(0)
                }
                .animation(.easeInOut(duration: 0.25), value: showLocal)
                GhostLine(split: split)
                }
                }
            } else {
                ContentUnavailableView(
                    "Chưa kết nối",
                    systemImage: "cloud",
                    description: Text("Chọn một kết nối App Service ở thanh bên để kết nối.")
                )
            }
        }
        .onChange(of: selection) { _, new in
            connect(to: new)
        }
        .onChange(of: browser.revision) { _, _ in
            Task { await tree.reloadAll(store: store, browser: browser) }
        }
        .sheet(item: $create) { req in
            AddNodeSheet(kind: req.kind, parentId: req.parentId) { node in
                selection = node.id
            } onError: { errorMessage = $0 }
        }
        .sheet(item: $renaming) { node in
            RenameSheet(node: node) { errorMessage = $0 }
        }
        .sheet(item: $remote.newFolderTarget) { folder in
            NewFolderSheet { name in
                browser.makeFolder(folder, name: name, store: store)
            }
        }
        .fileImporter(
            isPresented: Binding(get: { remote.uploadTarget != nil }, set: { if !$0 { remote.uploadTarget = nil } }),
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result, let folder = browser.uploadTarget {
                browser.upload(folder, urls: urls, store: store, exists: { tree.contains(folder.connectionId, $0) })
            }
            browser.uploadTarget = nil
        }
        .confirmationDialog(
            "Xoá “\(remote.deleteRequest?.name ?? "")”?",
            isPresented: Binding(get: { remote.deleteRequest != nil }, set: { if !$0 { remote.deleteRequest = nil } }),
            titleVisibility: .visible
        ) {
            Button("Xoá", role: .destructive) {
                if let entry = browser.deleteRequest { browser.delete(entry, store: store) }
                browser.deleteRequest = nil
            }
            Button("Huỷ", role: .cancel) { browser.deleteRequest = nil }
        } message: {
            Text("Không hoàn tác được. Mục này sẽ bị xoá khỏi App Service.")
        }
        .confirmationDialog(
            "Xoá “\(deleting?.name ?? "")”?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button("Xoá", role: .destructive) {
                guard let node = deleting else { return }
                do {
                    try store.delete(id: node.id)
                    if selection == node.id { selection = nil }
                    if activeConnection == nil { activeId = nil }
                } catch {
                    errorMessage = error.localizedDescription
                }
                deleting = nil
            }
            Button("Huỷ", role: .cancel) { deleting = nil }
        } message: {
            Text(deleting?.isFolder == true
                 ? "Xoá thư mục tổ chức và toàn bộ nội dung bên trong. App Service trên Azure không bị ảnh hưởng."
                 : "Credential trong Keychain sẽ bị xoá. App Service trên Azure không bị ảnh hưởng.")
        }
        .alert(
            "Có lỗi",
            isPresented: Binding(
                get: { errorMessage != nil || remote.errorMessage != nil },
                set: { if !$0 { errorMessage = nil; browser.errorMessage = nil } }
            )
        ) {
            Button("OK") { errorMessage = nil; browser.errorMessage = nil }
        } message: {
            Text(errorMessage ?? browser.errorMessage ?? "")
        }
    }
}
