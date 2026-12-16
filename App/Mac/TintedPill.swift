import SwiftUI

/// A small tinted capsule (V-Nr, counter, review state, archive badge): the text in the normal text colour, the
/// meaning's colour only in the background and the symbol – readable in light and dark mode (at least 4.5:1).
struct TintedPill: View {
    let text: String
    let color: Color
    var systemImage: String?
    var font: Font = .caption2.weight(.semibold)

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).foregroundStyle(color)
            }
            Text(text).foregroundStyle(.primary)
        }
        .font(font)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.20)))
    }
}
