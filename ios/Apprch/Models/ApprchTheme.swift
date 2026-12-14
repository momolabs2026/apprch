import SwiftUI
import UIKit

/// Semantic colors for the paper product UI (Setup, Home, Task, Group).
/// Light values come from the Brainstorm frames in the Apprch Public Figma file.
enum ApprchTheme {
    static let paper = Color(light: 0xF4F6F9, dark: 0x0E1116)
    static let surface = Color(light: 0xFFFFFF, dark: 0x1B1F26)
    static let ink = Color(light: 0x1A1A1A, dark: 0xF4F6F9)
    static let inkSecondary = Color(light: 0x757575, dark: 0x9EA3AB)
    static let placeholder = Color(light: 0x7F7F7F, dark: 0x8A8F97)
    static let hairline = Color(light: 0xE0E0E0, dark: 0x30353D)
    static let track = Color(light: 0xEEEEEE, dark: 0x22262D)
    static let accent = ApprchColor.Primary.c500
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(Color(hex: traits.userInterfaceStyle == .dark ? dark : light))
        })
    }
}

/// Open Sans type scale from the Apprch design system. Sizes track Dynamic Type.
enum ApprchFont {
    enum Weight: String {
        case regular = "OpenSans-Regular"
        case semibold = "OpenSans-SemiBold"
        case bold = "OpenSans-Bold"
    }

    static func largeTitle(_ weight: Weight = .bold) -> Font { .custom(weight.rawValue, size: 34, relativeTo: .largeTitle) }
    static func title(_ weight: Weight = .bold) -> Font { .custom(weight.rawValue, size: 28, relativeTo: .title) }
    static func title2(_ weight: Weight = .bold) -> Font { .custom(weight.rawValue, size: 22, relativeTo: .title2) }
    static func headline(_ weight: Weight = .semibold) -> Font { .custom(weight.rawValue, size: 17, relativeTo: .headline) }
    static func body(_ weight: Weight = .regular) -> Font { .custom(weight.rawValue, size: 17, relativeTo: .body) }
    static func callout(_ weight: Weight = .regular) -> Font { .custom(weight.rawValue, size: 16, relativeTo: .callout) }
    static func subhead(_ weight: Weight = .regular) -> Font { .custom(weight.rawValue, size: 15, relativeTo: .subheadline) }
    static func footnote(_ weight: Weight = .regular) -> Font { .custom(weight.rawValue, size: 13, relativeTo: .footnote) }
    static func caption(_ weight: Weight = .regular) -> Font { .custom(weight.rawValue, size: 12, relativeTo: .caption) }
}

/// 48pt blue pill with a white label.
struct ApprchPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(ApprchFont.callout(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
            .frame(minHeight: 48)
            .background(ApprchTheme.accent, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.5)
            .contentShape(Capsule())
    }
}

/// 48pt white pill with a blue outline and label.
struct ApprchSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(ApprchFont.callout(.semibold))
            .foregroundStyle(ApprchTheme.accent)
            .padding(.horizontal, 24)
            .frame(minHeight: 48)
            .background(ApprchTheme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(ApprchTheme.accent, lineWidth: 1.5))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
            .contentShape(Capsule())
    }
}

/// Blue text links such as Back and Sign out.
struct ApprchLinkButtonStyle: ButtonStyle {
    var font: Font = ApprchFont.subhead(.semibold)

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font)
            .foregroundStyle(ApprchTheme.accent)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.rect)
    }
}

extension ButtonStyle where Self == ApprchPrimaryButtonStyle {
    static var apprchPrimary: ApprchPrimaryButtonStyle { .init() }
}

extension ButtonStyle where Self == ApprchSecondaryButtonStyle {
    static var apprchSecondary: ApprchSecondaryButtonStyle { .init() }
}

extension ButtonStyle where Self == ApprchLinkButtonStyle {
    static var apprchLink: ApprchLinkButtonStyle { .init() }
    static func apprchLink(font: Font) -> ApprchLinkButtonStyle { .init(font: font) }
}

/// Single-line field with a hairline underneath.
struct ApprchUnderlineField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        VStack(spacing: 14) {
            TextField(
                "",
                text: $text,
                prompt: Text(placeholder).foregroundStyle(ApprchTheme.placeholder)
            )
            .font(ApprchFont.body())
            .foregroundStyle(ApprchTheme.ink)
            Rectangle()
                .fill(ApprchTheme.hairline)
                .frame(height: 1)
        }
    }
}

/// Pill-shaped two-option switcher used for Solo / Groups.
struct ApprchSegmentedSwitcher<Value: Hashable>: View {
    let options: [(label: String, value: Value)]
    @Binding var selection: Value
    /// Height of the selected pill; the track adds 4pt on every side.
    var height: CGFloat = 36
    /// When set, each segment shows this SF Symbol instead of its label (the label stays for VoiceOver).
    var systemImage: ((Value) -> String)? = nil
    /// Fixed segment width for icon segments, so the pills match.
    var segmentWidth: CGFloat? = nil
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let isSelected = option.value == selection
                Button {
                    withAnimation(.snappy(duration: 0.25)) { selection = option.value }
                } label: {
                    Group {
                        if let symbol = systemImage?(option.value) {
                            Image(systemName: symbol)
                                .font(.system(size: 19, weight: .semibold))
                                .accessibilityLabel(option.label)
                        } else {
                            Text(option.label)
                                .font(ApprchFont.footnote(isSelected ? .semibold : .regular))
                        }
                    }
                        .foregroundStyle(isSelected ? Color.white : ApprchTheme.ink)
                        .frame(maxWidth: segmentWidth ?? .infinity, minHeight: 30)
                        .frame(width: segmentWidth)
                        .frame(minHeight: height)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(ApprchColor.Primary.c500)
                                    .shadow(color: ApprchColor.Primary.c500.opacity(0.25), radius: 6, y: 2)
                                    .matchedGeometryEffect(id: "thumb", in: thumb)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        // iOS Liquid Glass track; it lenses whatever sits behind the header.
        .glassEffect(.regular.interactive(), in: Capsule())
    }
}

/// The signed-in person's initial or photo in a 36pt circle.
struct ProfileBadge: View {
    let name: String
    let photoBase64: String?
    var size: CGFloat = 36

    var body: some View {
        ZStack {
            if let photo = SpaceMember.image(from: photoBase64) {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
            } else {
                Circle().fill(ApprchColor.Tertiary.c200)
                Group {
                    if let initial = name.first {
                        Text(String(initial).uppercased())
                            .font(.custom(ApprchFont.Weight.bold.rawValue, size: size * 0.61))
                    } else {
                        Image(systemName: "person.fill")
                            .font(.system(size: size * 0.45))
                    }
                }
                .foregroundStyle(ApprchColor.Secondary.c800)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

/// Blue floating “+” for creating a Task.
struct ApprchFAB: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(ApprchTheme.accent, in: Circle())
                .shadow(color: ApprchTheme.accent.opacity(0.35), radius: 12, y: 6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Full-width blue "Create task" button that ends the Solo and Groups lists.
/// On iPhones that read tags it opens New task / Scan a tag; elsewhere it creates straight away.
struct CreateTaskButton: View {
    let onCreate: () -> Void
    var onReadTag: (() -> Void)? = nil
    /// Floating just above the bottom bar: a pill instead of a card-width button.
    var sticky = false

    var body: some View {
        if let onReadTag, NFCTagController.isAvailable {
            Menu {
                Button("New task", systemImage: "plus") { onCreate() }
                Button("Scan a tag", systemImage: "wave.3.right.circle") { onReadTag() }
            } label: {
                label
            }
        } else {
            Button(action: onCreate) { label }
                .buttonStyle(.plain)
        }
    }

    private var label: some View {
        Label("Create task", systemImage: "plus")
            .font(ApprchFont.body(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(ApprchTheme.accent, in: RoundedRectangle(cornerRadius: sticky ? 26 : 16, style: .continuous))
            .shadow(color: ApprchTheme.accent.opacity(0.25), radius: 10, y: 4)
            .contentShape(Rectangle())
    }
}
