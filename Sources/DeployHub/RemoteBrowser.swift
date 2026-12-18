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
    /// Kết nối đang đồng bộ, để không chạy hai lần cùng lúc.
    var syncing: Set<String> = []

    private static let uploadConcurrency = 6

    func pendingCount(for connectionId: String) -> Int {
        pending.values.filter { $0.connectionId == connectionId }.count
    }

    func makeFolder(_ folder: RemoteFolder, name: String, store: ConnectionStore) {
        guard !blockedByPendingDelete(folder) else { return }
        stage(PendingChange(
            connectionId: folder.connectionId,
            host: folder.host,
            path: Self.join(folder.path, name),
            kind: .folder,
            existsRemotely: false
        ))
    }

    /// exists trả về nil khi chưa biết (thư mục cha chưa tải); khi đó coi như mục đã có trên server.
    func upload(_ folder: RemoteFolder, urls: [URL], store: ConnectionStore, exists: (String) -> Bool?) {
        guard !blockedByPendingDelete(folder) else { return }
        upload(folder, urls: urls, parentIsNew: false, exists: exists)
    }

    private func upload(_ folder: RemoteFolder, urls: [URL], parentIsNew: Bool, exists: (String) -> Bool?) {
        for url in urls {
            let path = Self.join(folder.path, url.lastPathComponent)
            if url.lastPathComponent == ".DS_Store" { continue }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            // Bỏ qua liên kết tượng trưng để tránh vòng lặp vô hạn.
            if values?.isSymbolicLink == true { continue }
            // Trong thư mục mới tạo thì chắc chắn chưa có; ngoài ra chưa biết thì coi như đã có.
            let existsRemotely = parentIsNew ? false : (exists(path) ?? true)
            // Thư mục: tạo thư mục từ xa (409 nếu đã có thì bỏ qua) rồi tải lên đệ quy nội dung bên trong.
            if values?.isDirectory == true {
                let isNew = parentIsNew || exists(path) == false
                if isNew || exists(path) == nil {
                    stage(PendingChange(
                        connectionId: folder.connectionId,
                        host: folder.host,
                        path: path,
                        kind: .folder,
                        existsRemotely: existsRemotely
                    ))
                }
                do {
                    let children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    let sub = RemoteFolder(connectionId: folder.connectionId, host: folder.host, path: path)
                    upload(sub, urls: children, parentIsNew: isNew, exists: exists)
                } catch {
                    errorMessage = error.localizedDescription
                }
                continue
            }
            // Chỉ ghi lại đường dẫn; nội dung đọc lúc đồng bộ để không giữ cả thư mục trong RAM.
            do {
                let values = try url.resourceValues(forKeys: [.isReadableKey, .fileSizeKey])
                guard values.isReadable == true else { throw CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: url.path]) }
                stage(PendingChange(
                    connectionId: folder.connectionId,
                    host: folder.host,
                    path: path,
                    kind: .uploadFile(url, size: values.fileSize ?? 0),
                    existsRemotely: existsRemotely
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
        guard !blockedBySync(entry.connectionId) else { return }
        pending[entry.id] = nil
        // Thư mục mới trong nháp: bỏ luôn nháp bên trong để không còn mục mồ côi.
        if entry.isDirectory { removeDraftDescendants(entry.connectionId, entry.path) }
    }

    /// Bỏ toàn bộ nháp của một kết nối.
    func discard(_ connectionId: String) {
        guard !blockedBySync(connectionId) else { return }
        pending = pending.filter { $0.value.connectionId != connectionId }
    }

    /// Đẩy nháp lên server: thư mục trước, rồi tệp, cuối cùng là xoá.
    func sync(_ connectionId: String, store: ConnectionStore) {
        guard !syncing.contains(connectionId) else { return }
        syncing.insert(connectionId)
        let items = pending.values.filter { $0.connectionId == connectionId }
        let folders = items.filter { $0.kind == .folder }
            .sorted { Self.depth($0.path) < Self.depth($1.path) }
        let uploads = items.filter {
            switch $0.kind {
            case .upload, .uploadFile: return true
            default: return false
            }
        }
        let deletes = items.filter { if case .delete = $0.kind { return true }; return false }
            .sorted { Self.depth($0.path) > Self.depth($1.path) }
        run(connectionId, store, finally: { self.syncing.remove(connectionId) }) { c in
            for change in folders {
                do {
                    try await KuduVFS.makeDirectory(host: change.host, credentials: c, path: change.path)
                } catch KuduError.http(409) {
                    // Thư mục đã có trên server (thư mục con chưa mở nên không biết trước).
                }
                self.clear(change)
            }
            // Tải tệp song song, tối đa uploadConcurrency yêu cầu cùng lúc.
            // Tệp cục bộ không đọc được thì bỏ qua (giữ trong nháp) và báo sau, không dừng cả đợt.
            var unreadable: [String] = []
            try await withThrowingTaskGroup(of: (PendingChange, Bool).self) { group in
                for (index, change) in uploads.enumerated() {
                    if index >= Self.uploadConcurrency, let (done, ok) = try await group.next() {
                        if ok { self.clear(done) } else { unreadable.append(done.path) }
                    }
                    group.addTask {
                        let data: Data
                        switch change.kind {
                        case .upload(let staged): data = staged
                        case .uploadFile(let url, _):
                            guard let read = try? Data(contentsOf: url) else { return (change, false) }
                            data = read
                        default: return (change, true)
                        }
                        try await KuduVFS.upload(host: change.host, credentials: c, path: change.path, data: data)
                        return (change, true)
                    }
                }
                for try await (done, ok) in group {
                    if ok { self.clear(done) } else { unreadable.append(done.path) }
                }
            }
            for change in deletes {
                if case .delete(let isDirectory) = change.kind {
                    do {
                        try await KuduVFS.delete(host: change.host, credentials: c, path: change.path, isDirectory: isDirectory)
                    } catch KuduError.http(404) {
                        // Đã không còn trên server.
                    }
                }
                self.clear(change)
            }
            if !unreadable.isEmpty {
                self.errorMessage = "Không đọc được \(unreadable.count) tệp trên máy nên chưa tải lên (vẫn nằm trong nháp, hãy hoàn tác hoặc kéo thả lại):\n"
                    + unreadable.sorted().prefix(10).joined(separator: "\n")
            }
        }
    }

    private func blockedByPendingDelete(_ folder: RemoteFolder) -> Bool {
        // Thư mục đích (hoặc thư mục cha) đang chờ xoá: thêm vào sẽ bị lệnh xoá đệ quy xoá mất.
        guard hasPendingDelete(folder.connectionId, folder.path) else { return false }
        errorMessage = "“/\(folder.path)” đang chờ xoá. Hãy đồng bộ hoặc hoàn tác lệnh xoá trước."
        return true
    }

    private func blockedBySync(_ connectionId: String) -> Bool {
        guard syncing.contains(connectionId) else { return false }
        errorMessage = "Đang đồng bộ, hãy chờ xong rồi thử lại."
        return true
    }

    /// Bỏ khỏi nháp sau khi đã đồng bộ, trừ khi mục đã bị sửa tiếp trong lúc đồng bộ.
    private func clear(_ change: PendingChange) {
        let id = change.connectionId + "|" + change.path
        if pending[id] == change { pending[id] = nil }
    }

    private func hasPendingDelete(_ connectionId: String, _ path: String) -> Bool {
        var parts = path.split(separator: "/")
        while !parts.isEmpty {
            if case .delete? = pending[connectionId + "|" + parts.joined(separator: "/")]?.kind { return true }
            parts.removeLast()
        }
        return false
    }

    /// Bỏ các nháp bên trong một thư mục: tải lên và thư mục mới không còn ý nghĩa khi thư mục bị xoá/hoàn tác.
    private func removeDraftDescendants(_ connectionId: String, _ path: String) {
        let prefix = connectionId + "|" + path + "/"
        pending = pending.filter { key, change in
            guard key.hasPrefix(prefix) else { return true }
            if case .delete = change.kind { return true }
            return false
        }
    }

    private func stage(_ change: PendingChange) {
        let id = change.connectionId + "|" + change.path
        // Xoá một tệp mới tạo trong nháp thì chỉ cần bỏ nó đi.
        if case .delete(let isDirectory) = change.kind, isDirectory {
            removeDraftDescendants(change.connectionId, change.path)
        }
        if case .delete = change.kind, let old = pending[id], !old.existsRemotely {
            pending[id] = nil
            return
        }
        pending[id] = change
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
        finally: @escaping () -> Void = {},
        _ work: @escaping (Credentials) async throws -> Void
    ) {
        Task {
            do {
                try await work(try store.credentials(for: connectionId))
            } catch {
                errorMessage = error.localizedDescription
            }
            finally()
            revision += 1
        }
    }
}
