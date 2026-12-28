import SwiftUI

/// The Wardrobe tab: the clothes themselves, or what to do with them.
struct ClosetView: View {
    private enum Segment { case clothes, style }

    @State private var segment = ClosetView.initialSegment

    private static var initialSegment: Segment {
        #if DEBUG
        if DemoMode.screen == "style" { return .style }
        #endif
        return .clothes
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Wardrobe", selection: $segment) {
                Text("Clothes").tag(Segment.clothes)
                Text("Style").tag(Segment.style)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.s)
            Group {
                switch segment {
                case .clothes: WardrobeView()
                case .style: StyleAssistantView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.screenBackground)
        .floatingTabBar()
        .navigationTitle("Wardrobe")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    NavigationStack { ClosetView() }
        .environment(AppContainer.preview())
        .modelContainer(AppContainer.preview().modelContainer)
}
