import SwiftUI
import Observation

/// Đích đang được rê tệp tới. `key` dùng để tô sáng dòng, `label` hiện trên nhãn.
struct DropTarget: Equatable {
    let key: String
    let label: String
    let isRoot: Bool
}

/// Trạng thái rê tệp của một khung. Chỉ các view con đọc nó, nên đổi đích không dựng lại cả bảng.
@MainActor
@Observable
final class DropState {
    var target: DropTarget?
    /// Đang rê vào vùng trống của bảng (thư mục gốc).
    var tableHover = false

    /// Xoá mọi trạng thái rê còn sót, gọi khi thả hoặc khi rê xong.
    func reset() {
        target = nil
        tableHover = false
    }
}

/// Nhãn nổi phía dưới bảng: cho biết tệp sẽ vào đâu. Thư mục gốc màu cam, thư mục con màu xanh.
struct DropHint: View {
    let drop: DropState
    let rootLabel: String

    var body: some View {
        if let target = drop.target {
            DropPill(text: target.isRoot ? rootText(target.label) : "Thả vào: \(target.label)",
                     tint: target.isRoot ? .orange : .accentColor)
        } else if drop.tableHover {
            DropPill(text: rootText(rootLabel), tint: .orange)
        }
    }

    private func rootText(_ label: String) -> String {
        label.isEmpty ? "Thả vào thư mục gốc" : "Thả vào thư mục gốc: \(label)"
    }
}

/// Viền cam quanh bảng khi rê vào thư mục gốc.
struct DropBorder: View {
    let drop: DropState

    var body: some View {
        if drop.tableHover && drop.target == nil {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.orange, lineWidth: 3)
                .padding(2)
                .allowsHitTesting(false)
        }
    }
}

private struct DropPill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(tint, in: Capsule())
            .padding(.bottom, 12)
            .allowsHitTesting(false)
    }
}

/// Đường dẫn rút gọn kiểu "~/Documents" để hiện trên nhãn.
func displayPath(_ url: URL) -> String {
    (url.path as NSString).abbreviatingWithTildeInPath
}
