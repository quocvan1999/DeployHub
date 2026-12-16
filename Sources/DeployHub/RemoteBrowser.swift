import AppKit
import Observation
import SwiftUI

/// Thư mục từ xa (trong wwwroot) làm đích cho tạo thư mục hoặc tải lên.
struct RemoteFolder: Identifiable, Equatable {
    let connectionId: String
    let host: String
    let path: String
    var id: String { connectionId + "|" + path }
}

/// Một tệp hoặc thư mục từ xa, dùng cho xoá và tải xuống.
struct RemoteEntry: Identifiable, Equatable {
    let connectionId: String
    let host: String
    let path: String
    let name: String
    let isDirectory: Bool
    var size: Int = 0
    var mtime: String?
    var id: String { connectionId + "|" + path }
}

/// Thao tác ghi lên App Service qua Kudu VFS, dùng chung cho sidebar.
@MainActor
@Observable
final class RemoteBrowser {
    /// Tăng sau mỗi thao tác để các cây đang mở tải lại.
    var revision = 0
    var newFolderTarget: RemoteFolder?
    var uploadTarget: RemoteFolder?
    var deleteRequest: RemoteEntry?
    var errorMessage: String?
    /// Thay đổi chưa đồng bộ, khoá là "mã-kết-nối|đường-dẫn".
    var pending: [String: PendingChange] = [:]

    func pendingCount(for connectionId: String) -> Int {
        pending.values.filter { $0.connectionId == connectionId }.count
    }

    func makeFolder(_ folder: RemoteFolder, name: String, store: ConnectionStore) {
        stage(PendingChange(
            connectionId: folder.connectionId,
            host: folder.host,
            path: Self.join(folder.path, name),
            kind: .folder,
            existsRemotely: false
        ))
    }

    func upload(_ folder: RemoteFolder, urls: [URL], store: ConnectionStore, exists: (String) -> Bool) {
        for url in urls {
            let path = Self.join(folder.path, url.lastPathComponent)
            do {
                let data = try Data(contentsOf: url)
                stage(PendingChange(
                    connectionId: folder.connectionId,
                    host: folder.host,
                    path: path,
                    kind: .upload(data),
                    existsRemotely: exists(path)
                ))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func delete(_ entry: RemoteEntry, store: ConnectionStore) {
        stage(PendingChange(
            connectionId: entry.connectionId,
            host: entry.host,
            path: entry.path,
            kind: .delete(isDirectory: entry.isDirectory),
            existsRemotely: true
        ))
    }

    /// Ghi nội dung sửa của tệp văn bản vào nháp.
    func stageText(_ entry: RemoteEntry, data: Data) {
        let existing = pending[entry.id]
        stage(PendingChange(
            connectionId: entry.connectionId,
            host: entry.host,
            path: entry.path,
            kind: .upload(data),
            existsRemotely: existing?.existsRemotely ?? true
        ))
    }

    /// Bỏ thay đổi nháp của một mục.
    func undo(_ entry: RemoteEntry) {
        pending[entry.id] = nil
    }

    /// Bỏ toàn bộ nháp của một kết nối.
    func discard(_ connectionId: String) {
        pending = pending.filter { $0.value.connectionId != connectionId }
    }

    /// Đẩy nháp lên server: thư mục trước, rồi tệp, cuối cùng là xoá.
    func sync(_ connectionId: String, store: ConnectionStore) {
        let items = pending.values.filter { $0.connectionId == connectionId }
        let ordered = items.sorted { a, b in
            let ra = Self.rank(a.kind), rb = Self.rank(b.kind)
            if ra != rb { return ra < rb }
            let da = Self.depth(a.path), db = Self.depth(b.path)
            return ra == 2 ? da > db : da < db
        }
        run(connectionId, store) { c in
            for change in ordered {
                switch change.kind {
                case .folder:
                    try await KuduVFS.makeDirectory(host: change.host, credentials: c, path: change.path)
                case .upload(let data):
                    try await KuduVFS.upload(host: change.host, credentials: c, path: change.path, data: data)
                case .delete(let isDirectory):
                    try await KuduVFS.delete(host: change.host, credentials: c, path: change.path, isDirectory: isDirectory)
                }
                self.pending[change.connectionId + "|" + change.path] = nil
            }
        }
    }

    private func stage(_ change: PendingChange) {
        let id = change.connectionId + "|" + change.path
        // Xoá một tệp mới tạo trong nháp thì chỉ cần bỏ nó đi.
        if case .delete = change.kind, let old = pending[id], !old.existsRemotely {
            pending[id] = nil
            return
        }
        pending[id] = change
    }

    private static func rank(_ kind: PendingKind) -> Int {
        switch kind {
        case .folder: return 0
        case .upload: return 1
        case .delete: return 2
        }
    }

    static func depth(_ path: String) -> Int {
        path.split(separator: "/").count
    }

    func download(_ entry: RemoteEntry, store: ConnectionStore) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = entry.name
        guard panel.runModal() == .OK, let target = panel.url else { return }
        run(entry.connectionId, store) { c in
            let data = try await KuduVFS.download(host: entry.host, credentials: c, path: entry.path)
            try data.write(to: target)
        }
    }

    static func join(_ parent: String, _ name: String) -> String {
        parent.isEmpty ? name : parent + "/" + name
    }

    private func run(
        _ connectionId: String,
        _ store: ConnectionStore,
        _ work: @escaping (Credentials) async throws -> Void
    ) {
        Task {
            do {
                try await work(try store.credentials(for: connectionId))
            } catch {
                errorMessage = error.localizedDescription
            }
            revision += 1
        }
    }
}
