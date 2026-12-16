import SwiftUI

/// A small tinted capsule (V-Nr, counter, review state, archive badge): the text in the normal text colour, the
/// meaning's colour only in the background and the symbol – readable in light and dark mode (at least 4.5:1). The
/// symbol only decorates: VoiceOver reads the text alone (not the symbol's English system name).
struct TintedPill: View {
    let text: String
    let color: Color
    var systemImage: String?
    var font: Font = .caption2.weight(.semibold)

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).foregroundStyle(color)
                    .accessibilityHidden(true)
            }
            Text(text).foregroundStyle(.primary)
        }
        .font(font)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.20)))
    }
}
