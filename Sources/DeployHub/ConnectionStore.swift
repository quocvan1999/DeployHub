import Foundation
import Observation

enum StoreError: LocalizedError {
    case emptyName
    case notFound

    var errorDescription: String? {
        switch self {
        case .emptyName: return "Nhập tên."
        case .notFound: return "Không tìm thấy mục này."
        }
    }
}

/// Cây thư mục lưu trong ~/Library/Application Support/DeployHub/connections.json.
/// Credential của mỗi kết nối nằm trong Keychain, theo id của nút.
@Observable
final class ConnectionStore {
    private(set) var roots: [Node] = []
    private let fileURL: URL

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.fileURL = support.appendingPathComponent("DeployHub/connections.json")
        }
        load()
    }

    func node(id: String) -> Node? {
        Self.find(id, in: roots)
    }

    /// Chuỗi từ gốc tới nút, dùng cho breadcrumb.
    func path(to id: String) -> [Node] {
        func walk(_ nodes: [Node], _ trail: [Node]) -> [Node]? {
            for n in nodes {
                let next = trail + [n]
                if n.id == id { return next }
                if let found = walk(n.children ?? [], next) { return found }
            }
            return nil
        }
        return walk(roots, []) ?? []
    }

    @discardableResult
    func addFolder(name: String, parentId: String?) throws -> Node {
        try checkParent(parentId)
        let node = Node(id: UUID().uuidString, name: try validName(name), kind: .folder, children: [])
        insert(node, under: parentId)
        try persist()
        return node
    }

    @discardableResult
    func addConnection(name: String, profile: PublishProfile, parentId: String?) throws -> Node {
        try checkParent(parentId)
        let node = Node(
            id: UUID().uuidString,
            name: try validName(name),
            kind: .connection,
            appName: profile.appName
        )
        try Keychain.save(profile.credentials, account: node.id)
        insert(node, under: parentId)
        try persist()
        return node
    }

    func rename(id: String, to name: String) throws {
        let name = try validName(name)
        guard Self.mutate(id, in: &roots, { $0.name = name }) else { throw StoreError.notFound }
        try persist()
    }

    /// Xoá nút và toàn bộ nội dung bên trong, đồng thời xoá credential của các kết nối đó.
    func delete(id: String) throws {
        guard let removed = Self.remove(id, from: &roots) else { throw StoreError.notFound }
        for connectionId in Self.connectionIds(in: removed) {
            Keychain.delete(account: connectionId)
        }
        try persist()
    }

    func credentials(for id: String) throws -> Credentials {
        try Keychain.load(account: id)
    }

    // MARK: - Helpers

    private func checkParent(_ parentId: String?) throws {
        if let parentId, node(id: parentId)?.isFolder != true {
            throw StoreError.notFound
        }
    }

    private func insert(_ node: Node, under parentId: String?) {
        guard let parentId else {
            roots.append(node)
            return
        }
        _ = Self.mutate(parentId, in: &roots) { $0.children = ($0.children ?? []) + [node] }
    }

    private func validName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StoreError.emptyName }
        return trimmed
    }

    private static func find(_ id: String, in nodes: [Node]) -> Node? {
        for n in nodes {
            if n.id == id { return n }
            if let found = find(id, in: n.children ?? []) { return found }
        }
        return nil
    }

    @discardableResult
    private static func mutate(_ id: String, in nodes: inout [Node], _ body: (inout Node) -> Void) -> Bool {
        for i in nodes.indices {
            if nodes[i].id == id {
                body(&nodes[i])
                return true
            }
            if var kids = nodes[i].children {
                let done = mutate(id, in: &kids, body)
                nodes[i].children = kids
                if done { return true }
            }
        }
        return false
    }

    private static func remove(_ id: String, from nodes: inout [Node]) -> Node? {
        if let i = nodes.firstIndex(where: { $0.id == id }) {
            return nodes.remove(at: i)
        }
        for i in nodes.indices {
            guard var kids = nodes[i].children else { continue }
            if let removed = remove(id, from: &kids) {
                nodes[i].children = kids
                return removed
            }
        }
        return nil
    }

    static func connectionIds(in node: Node) -> [String] {
        var ids = node.kind == .connection ? [node.id] : []
        for child in node.children ?? [] {
            ids += connectionIds(in: child)
        }
        return ids
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        roots = (try? JSONDecoder().decode([Node].self, from: data)) ?? []
    }

    private func persist() throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(roots)
        try data.write(to: fileURL, options: .atomic)
    }
}
