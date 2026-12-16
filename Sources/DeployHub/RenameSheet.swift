import SwiftUI

struct RenameSheet: View {
    @Environment(ConnectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let node: Node
    let onError: (String) -> Void

    @State private var name: String

    init(node: Node, onError: @escaping (String) -> Void) {
        self.node = node
        self.onError = onError
        _name = State(initialValue: node.name)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Tên", text: $name)
            }
            .formStyle(.grouped)
            .navigationTitle("Đổi tên")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Huỷ") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lưu") {
                        do {
                            try store.rename(id: node.id, to: name)
                        } catch {
                            onError(error.localizedDescription)
                        }
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .frame(width: 400)
    }
}
