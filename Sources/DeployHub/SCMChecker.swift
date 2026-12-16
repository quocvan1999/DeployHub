import Foundation

/// Gọi Kudu /api/settings để kiểm tra SCM Basic Auth và credential.
enum SCMChecker {
    static func check(_ connection: Node, credentials: Credentials) async -> SCMStatus {
        guard let url = URL(string: "https://\(connection.scmHost)/api/settings") else {
            return SCMStatus(ok: false, message: "Địa chỉ SCM không hợp lệ.")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let token = Data("\(credentials.user):\(credentials.password)".utf8).base64EncodedString()
        request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch code {
            case 200:
                return SCMStatus(ok: true, message: "Kết nối OK, SCM đang bật")
            case 401, 403:
                return SCMStatus(ok: false, message: "SCM Basic Auth đang tắt hoặc credential không đúng (HTTP \(code))")
            default:
                return SCMStatus(ok: false, message: "Lỗi HTTP \(code)")
            }
        } catch {
            return SCMStatus(ok: false, message: "Không kết nối được: \(error.localizedDescription)")
        }
    }
}
