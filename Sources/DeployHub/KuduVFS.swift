import Foundation

/// Một mục trong cây thư mục App Service (/api/vfs/).
struct VFSItem: Decodable, Identifiable, Equatable {
    let name: String
    let mime: String
    let size: Int
    let mtime: String?

    var id: String { name }
    var isDirectory: Bool { mime == "inode/directory" }
}

enum KuduError: LocalizedError {
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .http(let code):
            return "Kudu trả về HTTP \(code). Kiểm tra SCM Basic Auth và credential."
        }
    }
}

/// Thao tác tệp qua Kudu VFS, gốc là /api/vfs/. Đường dẫn là tương đối: "" là gốc, "site/wwwroot/x.js" là tệp con.
enum KuduVFS {
    private static func url(host: String, path: String, directory: Bool) -> URL? {
        let encoded = path
            .split(separator: "/")
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "" }
        var string = "https://\(host)/api/vfs/" + encoded.joined(separator: "/")
        if directory && !string.hasSuffix("/") { string += "/" }
        return URL(string: string)
    }

    private static func send(
        _ method: String,
        _ url: URL,
        credentials: Credentials,
        body: Data? = nil,
        headers: [String: String] = [:]
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 120
        request.httpBody = body
        let token = Data("\(credentials.user):\(credentials.password)".utf8).base64EncodedString()
        request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else { throw KuduError.http(code) }
        return data
    }

    static func list(host: String, credentials: Credentials, path: String) async throws -> [VFSItem] {
        guard let url = url(host: host, path: path, directory: true) else { throw KuduError.http(0) }
        let data = try await send("GET", url, credentials: credentials)
        return try JSONDecoder().decode([VFSItem].self, from: data)
    }

    static func download(host: String, credentials: Credentials, path: String) async throws -> Data {
        guard let url = url(host: host, path: path, directory: false) else { throw KuduError.http(0) }
        return try await send("GET", url, credentials: credentials)
    }

    static func upload(host: String, credentials: Credentials, path: String, data: Data) async throws {
        guard let url = url(host: host, path: path, directory: false) else { throw KuduError.http(0) }
        _ = try await send("PUT", url, credentials: credentials, body: data, headers: ["If-Match": "*"])
    }

    static func makeDirectory(host: String, credentials: Credentials, path: String) async throws {
        guard let url = url(host: host, path: path, directory: true) else { throw KuduError.http(0) }
        _ = try await send("PUT", url, credentials: credentials, body: Data())
    }

    static func delete(host: String, credentials: Credentials, path: String, isDirectory: Bool) async throws {
        guard var url = url(host: host, path: path, directory: isDirectory) else { throw KuduError.http(0) }
        // Kudu chỉ xoá thư mục không rỗng khi có recursive=true.
        if isDirectory { url.append(queryItems: [URLQueryItem(name: "recursive", value: "true")]) }
        _ = try await send("DELETE", url, credentials: credentials)
    }
}
