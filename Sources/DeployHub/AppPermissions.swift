import Foundation

/// Xin trước các quyền cần dùng ngay khi mở app: thư mục Desktop/Documents/Downloads và Keychain.
@MainActor
enum AppPermissions {
    static func requestAll(store: ConnectionStore) {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        for folder in ["Desktop", "Documents", "Downloads"] {
            // Chỉ cần thao tác đọc để macOS hiện hộp hỏi quyền.
            _ = try? fm.contentsOfDirectory(at: home.appendingPathComponent(folder), includingPropertiesForKeys: nil)
        }
        for id in connectionIds(store.roots) {
            _ = try? store.credentials(for: id)
        }
    }

    private static func connectionIds(_ nodes: [Node]) -> [String] {
        nodes.flatMap { node in
            (node.kind == .connection ? [node.id] : []) + connectionIds(node.children ?? [])
        }
    }
}
