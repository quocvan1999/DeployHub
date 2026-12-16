import SwiftUI
import UniformTypeIdentifiers

/// Tạo thư mục hoặc kết nối App Service. Bố cục sheet chuẩn: Form, nút Huỷ/Lưu trên thanh công cụ của sheet.
struct AddNodeSheet: View {
    @Environment(ConnectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let kind: NodeKind
    let parentId: String?
    let onCreated: (Node) -> Void
    let onError: (String) -> Void

    @State private var name = ""
    @State private var profileURL: URL?
    @State private var showingImporter = false
    @State private var problem: String?

    private var isFolder: Bool { kind == .folder }

    var body: some View {
        NavigationStack {
            Form {
                TextField(
                    "Tên",
                    text: $name,
                    prompt: Text(isFolder ? "Ví dụ: Viags, Center, Dev" : "viags-center-dev")
                )
                if !isFolder {
                    LabeledContent("Publish profile") {
                        HStack {
                            Text(profileURL?.lastPathComponent ?? "Chưa chọn file")
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Button("Chọn file…") { showingImporter = true }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isFolder ? "Thư mục mới" : "Kết nối mới")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Huỷ") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lưu") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || (!isFolder && profileURL == nil))
                }
            }
            .alert("Không tạo được", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") { problem = nil }
            } message: {
                Text(problem ?? "")
            }
            .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.item]) { result in
                if case let .success(url) = result { profileURL = url }
            }
        }
        .frame(width: 460)
    }

    private func save() {
        do {
            let node: Node
            if isFolder {
                node = try store.addFolder(name: name, parentId: parentId)
            } else {
                guard let url = profileURL else { return }
                let profile = try ProfileParser.parse(try Data(contentsOf: url))
                node = try store.addConnection(name: name, profile: profile, parentId: parentId)
            }
            onCreated(node)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}
