import SwiftUI

struct PreferencesView: View {
    @Environment(Hub.self) private var hub
    @State private var navigation = SettingsNavigationState()

    var body: some View {
        SettingsWindowView(navigation: navigation, compact: true)
            .environment(hub)
            .frame(maxWidth: .infinity, minHeight: 368, maxHeight: 368)
    }
}
