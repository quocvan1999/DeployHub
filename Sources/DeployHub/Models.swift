import Foundation

enum NodeKind: String, Codable {
    case folder
    case connection
}

/// Thư mục (công ty, dự án, môi trường…) hoặc một kết nối App Service. Không chứa secret.
struct Node: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var kind: NodeKind
    var appName: String?
    var children: [Node]?

    init(id: String, name: String, kind: NodeKind, appName: String? = nil, children: [Node]? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.appName = appName
        self.children = children
    }

    // Dữ liệu cũ (danh sách phẳng, không có "kind") được đọc như kết nối.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decodeIfPresent(NodeKind.self, forKey: .kind) ?? .connection
        appName = try c.decodeIfPresent(String.self, forKey: .appName)
        children = try c.decodeIfPresent([Node].self, forKey: .children)
    }

    var isFolder: Bool { kind == .folder }
    var siteHost: String { "\(appName ?? "").azurewebsites.net" }
    var scmHost: String { "\(appName ?? "").scm.azurewebsites.net" }
}

/// Credential Kudu, chỉ lưu trong Keychain.
struct Credentials: Codable {
    var user: String
    var password: String
}

struct SCMStatus: Equatable {
    var ok: Bool
    var message: String
}
