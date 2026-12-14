import SwiftUI

struct DashboardView: View {
    @Environment(Hub.self) private var hub
    @AppStorage("style.hub") private var skin = Skin.obsidian

    var body: some View {
        HStack(spacing: 10) {
            ForEach(hub.dashboard.activeWidgets) { widget in
                columnCard(for: widget)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            hub.agenda.advance(to: Date())
            hub.agenda.refreshConnections()
        }
        .task {
            while !Task.isCancelled {
                hub.agenda.advance(to: Date())
                do { try await Task.sleep(for: .seconds(30)) }
                catch { return }
            }
        }
    }

    @ViewBuilder
    private func columnCard(for widget: DashboardWidget) -> some View {
        Group {
            switch widget {
            case .notifications:
                NotificationsColumn(skin: skin)
            case .music:
                MusicColumn(skin: skin)
            case .calendar:
                CalendarColumn(skin: skin)
            case .agenda:
                AgendaColumn(skin: skin)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(skin.cardFill)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(skin.cardBorder, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
