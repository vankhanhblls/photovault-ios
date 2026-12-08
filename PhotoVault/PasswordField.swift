import SwiftUI

struct PasswordField: View {
    let title: String
    @Binding var text: String
    var styledBox: Bool = false
    @State private var isVisible: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if isVisible {
                    TextField(title, text: $text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField(title, text: $text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            Button {
                isVisible.toggle()
            } label: {
                Image(systemName: isVisible ? "eye.slash.fill" : "eye.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isVisible ? "Ẩn mật khẩu" : "Hiện mật khẩu")
        }
        .padding(styledBox ? 12 : 0)
        .background(styledBox ? Color(.secondarySystemBackground) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
    }
}
