import SwiftUI
import UniformTypeIdentifiers

/// Yêu cầu mở trình sửa tệp văn bản.
struct EditRequest: Identifiable {
    let entry: RemoteEntry
    let text: String
    var id: String { entry.id }
}

/// Phần mở rộng được coi là văn bản và sửa trực tiếp được.
private let textExtensions: Set<String> = [
    "txt", "md", "json", "html", "htm", "css", "js", "ts", "xml", "config", "yml", "yaml",
    "ini", "csv", "cs", "csproj", "sln", "log", "svg", "sql", "razor", "cshtml", "ps1", "sh",
]

/// Trình sửa tệp văn bản: Lưu chỉ ghi vào nháp, chưa lên server.
struct TextEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let onSave: (String) -> Void
    @State private var text: String

    init(title: String, text: String, onSave: @escaping (String) -> Void) {
        self.title = title
        self.onSave = onSave
        _text = State(initialValue: text)
    }

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .navigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Huỷ") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Lưu") {
                            onSave(text)
                            dismiss()
                        }
                    }
                }
        }
        .frame(width: 640, height: 480)
    }
}

/// Khi kết nối thành công: cây wwwroot của App Service, có thanh trạng thái bên dưới.
struct ConnectionDetailView: View {
    @Environment(ConnectionStore.self) private var store
    @Environment(RemoteBrowser.self) private var browser
    let connection: Node
    let tree: SidebarTree
    let breadcrumb: String
    let onRename: () -> Void
    let onDelete: () -> Void
    let onDisconnect: () -> Void
    let showingLocal: Bool
    let onToggleLocal: () -> Void

    @State private var scm: SCMStatus?
    @State private var checking = false
    @State private var siteText: String?
    /// Trạng thái rê tệp: đích đang tô sáng và việc rê vào vùng trống (thư mục gốc).
    @State private var drop = DropState()
    @State private var editing: EditRequest?
    @State private var confirmSync = false

    private var rows: [TreeRow] {
        tree.remoteRows(for: connection, pending: browser.pending)
    }

    var body: some View {
        let rows = self.rows
        RemoteOutline(
            rows: rows,
            connection: connection,
            tree: tree,
            store: store,
            browser: browser,
            drop: drop
        ) { row in
            openEditor(row)
        }
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView(
                    "Chưa có nội dung",
                    systemImage: "folder",
                    description: Text("Bấm Tải lên hoặc Thư mục mới để thêm vào thư mục gốc.")
                )
            }
        }
        .overlay(alignment: .bottom) {
            DropHint(drop: drop, rootLabel: "")
        }
        .overlay {
            DropBorder(drop: drop)
        }
        .navigationTitle(connection.name)
        .navigationSubtitle(breadcrumb)
        .task(id: connection.id) {
            await tree.refreshRoot(connection, store: store, browser: browser)
            await check()
            await checkSite()
        }
        .toolbar {
            ToolbarItemGroup {
                Button { Task { await tree.refreshRoot(connection, store: store, browser: browser) } } label: {
                    Label("Làm mới", systemImage: "arrow.clockwise")
                }
                .help("Làm mới thư mục gốc")
                Toggle(isOn: Binding(get: { showingLocal }, set: { _ in onToggleLocal() })) {
                    Label("Máy cục bộ", systemImage: "laptopcomputer")
                }
                .toggleStyle(.button)
                .help(showingLocal ? "Đang hiện khung máy cục bộ. Bấm để ẩn" : "Hiện khung máy cục bộ bên trái")
            }
            ToolbarItem {
                Button { Task { await check() } } label: {
                    Label("Kiểm tra", systemImage: "checkmark.shield")
                }
                .disabled(checking)
                .help("Kiểm tra kết nối SCM")
            }
            if browser.pendingCount(for: connection.id) > 0 {
                ToolbarItemGroup {
                    Button { browser.discard(connection.id) } label: {
                        Label("Huỷ thay đổi", systemImage: "arrow.uturn.backward")
                    }
                    .help("Bỏ toàn bộ thay đổi chưa đồng bộ")
                    .disabled(browser.syncing.contains(connection.id))
                    Button { confirmSync = true } label: {
                        Label("Đồng bộ (\(browser.pendingCount(for: connection.id)))", systemImage: "arrow.up.circle")
                    }
                    .help("Đưa thay đổi lên App Service")
                    .disabled(browser.syncing.contains(connection.id))
                }
            }
            ToolbarItem {
                Button(action: onDisconnect) {
                    Label("Ngắt kết nối", systemImage: "bolt.slash")
                }
                .help("Ngắt kết nối App Service")
            }
            ToolbarItemGroup {
                Button(action: onRename) {
                    Label("Đổi tên", systemImage: "square.and.pencil")
                }
                .help("Đổi tên kết nối")
                Button(role: .destructive, action: onDelete) {
                    Label("Xoá kết nối", systemImage: "trash")
                }
                .help("Xoá kết nối")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            statusBar(count: rows.count)
        }
        .sheet(item: $editing) { req in
            TextEditorSheet(title: req.entry.name, text: req.text) { newText in
                browser.stageText(req.entry, data: Data(newText.utf8))
            }
        }
        .confirmationDialog(
            "Đồng bộ \(browser.pendingCount(for: connection.id)) thay đổi lên App Service?",
            isPresented: $confirmSync,
            titleVisibility: .visible
        ) {
            Button("Đồng bộ") { browser.sync(connection.id, store: store) }
            Button("Huỷ", role: .cancel) {}
        } message: {
            Text(deleteCount > 0
                 ? "Có \(deleteCount) mục sẽ bị xoá khỏi App Service và không hoàn tác được."
                 : "Các thay đổi sẽ được ghi lên App Service.")
        }
    }

    private var deleteCount: Int {
        browser.pending.values.filter { change in
            if case .delete = change.kind { return change.connectionId == connection.id }
            return false
        }.count
    }

    /// Mở trình sửa cho tệp văn bản: lấy bản đang nháp nếu có, không thì tải từ server.
    private func openEditor(_ row: TreeRow) {
        guard let entry = row.entry, !entry.isDirectory, row.status != .deleted,
              textExtensions.contains(URL(fileURLWithPath: entry.name).pathExtension.lowercased())
        else { return }
        Task {
            do {
                let data: Data
                switch browser.pending[entry.id]?.kind {
                case .upload(let staged)?:
                    data = staged
                case .uploadFile(let url, _)?:
                    data = try Data(contentsOf: url)
                default:
                    let credentials = try store.credentials(for: entry.connectionId)
                    data = try await KuduVFS.download(host: entry.host, credentials: credentials, path: entry.path)
                }
                editing = EditRequest(entry: entry, text: String(decoding: data, as: UTF8.self))
            } catch {
                browser.errorMessage = error.localizedDescription
            }
        }
    }

    private func statusBar(count: Int) -> some View {
        HStack(spacing: 10) {
            if checking {
                ProgressView().controlSize(.small)
                Text("Đang kiểm tra SCM…").foregroundStyle(.secondary)
            } else if let scm {
                Image(systemName: scm.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(scm.ok ? .green : .red)
                Text(scm.message)
                    .foregroundStyle(scm.ok ? Color.primary : Color.red)
            } else {
                Image(systemName: "questionmark.circle")
                    .foregroundStyle(.secondary)
                Text("Chưa kiểm tra SCM").foregroundStyle(.secondary)
            }
            Divider().frame(height: 14)
            Text(siteText ?? "Trang web: chưa kiểm tra")
                .foregroundStyle(.secondary)
            Spacer()
            Text("\(count) mục")
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }

    private func check() async {
        checking = true
        defer { checking = false }
        do {
            let c = try store.credentials(for: connection.id)
            scm = await SCMChecker.check(connection, credentials: c)
        } catch {
            scm = SCMStatus(ok: false, message: error.localizedDescription)
        }
    }

    private func checkSite() async {
        guard let url = URL(string: "https://\(connection.siteHost)/") else { return }
        siteText = "Đang kiểm tra trang web…"
        let start = Date()
        do {
            let (_, response) = try await URLSession.shared.data(from: url)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            siteText = "HTTP \(code) · \(ms) ms"
        } catch {
            siteText = "Trang web không truy cập được"
        }
    }
}
