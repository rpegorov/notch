import SwiftUI

struct DashboardSettingsTab: View {
    @Environment(Hub.self) private var hub
    @AppStorage("style.hub") private var skin = Skin.obsidian

    var body: some View {
        let dashboard = hub.dashboard
        let size = dashboard.contentSize(for: .now)

        VStack(alignment: .leading, spacing: 14) {
            SettingsSectionCard(
                "Предпросмотр активных колонок",
                subtitle: "Текущий размер главного окна: \(Int(size.width)) × \(Int(size.height)) pt"
            ) {
                HStack(spacing: 8) {
                    ForEach(dashboard.activeWidgets) { widget in
                        VStack(alignment: .leading, spacing: 5) {
                            Label(widget.title, systemImage: widget.symbol)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(skin.accent)
                                .lineLimit(1)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color.primary.opacity(0.1))
                                .frame(height: 6)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color.primary.opacity(0.06))
                                .frame(width: 54, height: 6)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }

            SettingsSectionCard("Порядок, состав колонок и отображение") {
                DashboardCustomizerPopover(embedded: true)
            }
        }
    }
}
