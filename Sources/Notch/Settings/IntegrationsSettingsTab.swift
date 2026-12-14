import SwiftUI

struct IntegrationsSettingsTab: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsSectionCard(
                "Источники и агенты",
                subtitle: "Управление плеерами, системными баннерами и запросами Orca / Claude / Codex."
            ) {
                IntegrationSettings()
            }

            SettingsSectionCard("Системные разрешения") {
                AccessReportView()
            }
        }
    }
}
