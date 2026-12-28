import SwiftUI
import UIKit

extension View {
    /// The app's tab bar, floating over a root screen. Apply after any other bottom inset,
    /// so that it sits below it. Draws nothing outside the tabs.
    func floatingTabBar() -> some View { modifier(FloatingTabBarModifier()) }
}

private struct FloatingTabBarModifier: ViewModifier {
    @Environment(\.appTab) private var selection
    /// Like the system tab bar, out of the way while typing.
    @State private var typing = false

    func body(content: Content) -> some View {
        content
            .toolbar(.hidden, for: .tabBar)
            .safeAreaInset(edge: .bottom) {
                if let selection, !typing { FloatingTabBar(selection: selection) }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                typing = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                typing = false
            }
    }
}

private struct FloatingTabBar: View {
    @Binding var selection: AppTab

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            button(.check, title: String(localized: "Check"), symbol: "viewfinder", id: "tab.check")
            button(.wardrobe, title: String(localized: "Wardrobe"), symbol: "tshirt", id: "tab.wardrobe")
            button(.me, title: String(localized: "Me"), symbol: "person", id: "tab.me")
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .glass(28)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.vertical, Theme.Spacing.s)
    }

    /// The current tab is filled and named; the others are icons.
    private func button(_ tab: AppTab, title: String, symbol: String, id: String) -> some View {
        let selected = selection == tab
        return Button {
            selection = tab
        } label: {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: symbol).font(.body)
                if selected { Text(title).font(.footnote.weight(.semibold)).lineLimit(1) }
            }
            .padding(.horizontal, selected ? 18 : 0)
            .frame(minWidth: 52, minHeight: 44)
            .foregroundStyle(selected ? Theme.onAccent : Color.secondary)
            .background(selected ? Theme.accentFill : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
