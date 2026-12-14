import SwiftUI
import UIKit

/// A password field with an eye button on the right to show or hide what you typed.
/// Switching keeps the text and the keyboard up. It starts hidden each time the screen appears.
struct PasswordField: View {
    let title: String
    @Binding var text: String
    var prompt: Text? = nil
    /// .password to sign in, .newPassword when creating one (so iOS can suggest a strong one).
    var contentType: UITextContentType = .password
    /// The eye's color: white on the welcome screen, secondary in forms.
    var iconColor: Color = .secondary
    /// Mirrors the screen's own focus state, so Next/Go and the underline keep working.
    var isFocused: Binding<Bool>? = nil

    @State private var revealed = false
    @FocusState private var secureFocused: Bool
    @FocusState private var plainFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                SecureField(title, text: $text, prompt: prompt)
                    .focused($secureFocused)
                    .opacity(revealed ? 0 : 1)
                    .allowsHitTesting(!revealed)
                    .accessibilityHidden(revealed)
                TextField(title, text: $text, prompt: prompt)
                    .focused($plainFocused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .opacity(revealed ? 1 : 0)
                    .allowsHitTesting(revealed)
                    .accessibilityHidden(!revealed)
            }
            .textContentType(contentType)

            Button {
                let wasFocused = secureFocused || plainFocused
                revealed.toggle()
                if wasFocused {
                    // Move the keyboard to the field that's now visible.
                    secureFocused = !revealed
                    plainFocused = revealed
                }
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(iconColor)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(revealed ? "Hide password" : "Show password")
        }
        .onChange(of: secureFocused || plainFocused) { _, focused in
            if isFocused?.wrappedValue != focused { isFocused?.wrappedValue = focused }
        }
        .onChange(of: isFocused?.wrappedValue ?? false) { _, wantsFocus in
            if wantsFocus && !(secureFocused || plainFocused) {
                if revealed { plainFocused = true } else { secureFocused = true }
            }
        }
        .onDisappear { revealed = false }
    }
}
