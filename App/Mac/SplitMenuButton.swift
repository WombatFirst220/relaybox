import SwiftUI

/// A button with a small menu right next to it: the button does the usual thing („KI starten“ with the preferred AI),
/// the arrow offers the others (a plain bordered arrow also next to a prominent button: macOS draws menus that way).
/// Built from two controls instead of `Menu(primaryAction:)`, whose arrow part reaches
/// VoiceOver without a name – here it is called `menuName` (and shows it as tooltip).
struct SplitMenuButton<Label: View, MenuItems: View>: View {
    let menuName: String
    var prominent = false
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @ViewBuilder let menu: () -> MenuItems

    var body: some View {
        HStack(spacing: 2) {
            styled(Button(action: action, label: label))
            styled(Menu(content: menu) {
                NamedSymbol(systemName: "chevron.down", name: menuName)
            })
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(menuName)
            .help(menuName)
        }
    }

    @ViewBuilder private func styled(_ view: some View) -> some View {
        if prominent {
            view.buttonStyle(.borderedProminent)
        } else {
            view.buttonStyle(.bordered)
        }
    }
}
