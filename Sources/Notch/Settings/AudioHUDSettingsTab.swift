import SwiftUI

struct AudioHUDSettingsTab: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsSectionCard("Всплывающий HUD громкости и яркости") {
                HUDSettings(expanded: true, embedded: true)
            }

            SettingsSectionCard(
                "Устройства звука и яркость экранов",
                subtitle: "Управление горячими клавишами и системные устройства вывода/ввода."
            ) {
                ControlsView()
            }
        }
    }
}
