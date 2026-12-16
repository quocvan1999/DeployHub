import SwiftUI

struct NewFolderSheet: View {
    @Environment(\.dismiss) private var dismiss

    let onCreate: (String) -> Void

    @State private var name = ""

    private var isValid: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && !trimmed.contains("/")
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Tên thư mục", text: $name)
            }
            .formStyle(.grouped)
            .navigationTitle("Thư mục mới")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Huỷ") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tạo") {
                        onCreate(name.trimmingCharacters(in: .whitespaces))
                        dismiss()
                    }
                    .disabled(!isValid)
                }
            }
        }
        .frame(width: 400)
    }
}
