import Foundation

/// Thay đổi trên App Service đang chờ đồng bộ.
enum PendingKind: Equatable {
    case upload(Data)            // tệp mới hoặc ghi đè (nội dung sửa trong app)
    case uploadFile(URL, size: Int) // tệp cục bộ, chỉ đọc nội dung lúc đồng bộ
    case folder                  // thư mục mới
    case delete(isDirectory: Bool)
}

struct PendingChange: Equatable {
    let connectionId: String
    let host: String
    let path: String
    let kind: PendingKind
    /// Mục này đã có trên server; false nghĩa là mới tạo trong nháp.
    let existsRemotely: Bool
}

/// Trạng thái hiển thị của một dòng trong cây từ xa.
enum ChangeStatus {
    case none, added, modified, deleted
}
