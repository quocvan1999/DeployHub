import SwiftUI

/// Icon theo loại nút. Dùng accent color của hệ thống, không đặt màu cố định.
struct NodeIcon: View {
    let node: Node

    var body: some View {
        Image(systemName: node.isFolder ? "folder" : "cloud")
    }
}
