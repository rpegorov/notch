import ServiceManagement
import SwiftUI

struct GeneralSettingsTab: View {
    @Environment(Hub.self) private var hub
    @AppStorage("expandOnHover") private var expandOnHover = true
    @AppStorage("hoverOpenDelay") private var hoverDelay = 0.6
    @AppStorage("autoHideOnMouseExit") private var autoHideOnMouseExit = true
    @AppStorage("style.quickMenu") private var quickMenu = true
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var failure = ""

    var body: some View {
        @Bindable var menuBar = hub.menuBar
        @Bindable var surface = hub.surface

        VStack(alignment: .leading, spacing: 14) {
            SettingsSectionCard(
                "Открытие и скрытие главного окна",
                subtitle: "Наведите курсор на чёлку для открытия — Hub закроется сам, когда вы уведёте курсор."
            ) {
                HStack {
                    Label("Быстрый вызов с клавиатуры", systemImage: "command")
                    Spacer()
                    Text(hub.shortcutAvailable ? "⌥ ⌘ N" : "Сочетание занято")
                        .font(.caption.monospaced())
                        .foregroundStyle(hub.shortcutAvailable ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }

                Divider()

                SettingsToggleRow("Открывать Hub при удержании курсора на чёлке", isOn: $expandOnHover)

                if expandOnHover {
                    HStack(spacing: 10) {
                        Text("Задержка открытия")
                            .font(.callout)
                        Slider(value: $hoverDelay, in: 0.3...1.2, step: 0.1)
                            .accessibilityLabel("Задержка открытия при наведении")
                        Text("\(hoverDelay, specifier: "%.1f") с")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }
                }

                Divider()

                SettingsToggleRow("Автоматически скрывать Hub при уводе курсора", isOn: $autoHideOnMouseExit)
            }

            SettingsSectionCard("Строка меню и запуск") {
                SettingsToggleRow("Показывать значок в строке меню", isOn: $menuBar.visible)
                if !menuBar.visible {
                    Text("Чтобы вернуть значок, откройте настройки через чёлку или по ⌘,.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                SettingsToggleRow("Быстрое меню по значку в строке меню", isOn: $quickMenu)
                SettingsToggleRow("Запускать Notch при входе в систему", isOn: Binding(
                    get: { atLogin },
                    set: { enabled in
                        failure = ""
                        do {
                            if enabled { try SMAppService.mainApp.register() }
                            else { try SMAppService.mainApp.unregister() }
                            atLogin = SMAppService.mainApp.status == .enabled
                            if SMAppService.mainApp.status == .requiresApproval {
                                SMAppService.openSystemSettingsLoginItems()
                            }
                        } catch {
                            failure = error.localizedDescription
                        }
                    }
                ))
                if !failure.isEmpty {
                    Text(failure).font(.caption).foregroundStyle(.orange)
                }
            }

            SettingsSectionCard("Тишина и приватность") {
                SettingsToggleRow("Приглушить второстепенные события и звуки", isOn: $surface.quiet)
                SettingsToggleRow("Скрыть новые события и очистить историю", isOn: $surface.privateMode)
                    .onChange(of: surface.privateMode) {
                        if surface.privateMode { surface.clearHistory() }
                    }
            }

            SettingsSectionCard {
                UpdateSettings(updates: hub.updates)
            }

            HStack {
                Link("Notch на GitHub", destination: URL(string: "https://github.com/rpegorov/notch")!)
                    .font(.callout)
                Spacer()
                Button("Завершить Notch", role: .destructive) {
                    NSApp.terminate(nil)
                }
                .controlSize(.regular)
            }
            .padding(.horizontal, 4)
        }
    }
}
