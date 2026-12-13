import SwiftUI
import ServiceManagement

struct PreferencesView: View {
    @Environment(Hub.self) private var hub
    @AppStorage("expandOnHover") private var hover = false
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var failure = ""
    var body: some View {
        @Bindable var surface = hub.surface
        VStack(alignment: .leading, spacing: 12) {
            Text(hub.shortcutAvailable ? "Открыть панель   ⌥ ⌘ N" : "Горячая клавиша занята").font(.headline)
            HUDSettings()
            Toggle("Открывать при наведении", isOn: $hover)
            Toggle("Приглушить второстепенные события", isOn: $surface.quiet)
            Toggle("Скрыть новые события и очистить историю", isOn: $surface.privateMode)
                .onChange(of: surface.privateMode) { if surface.privateMode { surface.clearHistory() } }
            Toggle("Открывать при входе в систему", isOn: Binding(get: { atLogin }, set: { enabled in
                failure = ""
                do {
                    if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    atLogin = SMAppService.mainApp.status == .enabled
                    if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                } catch { failure = error.localizedDescription }
            }))
            Divider()
            DisclosureGroup("Показ событий") {
                ForEach(Channel.allCases) { channel in
                    Picker(channel.label, selection: Binding(get: { surface.rules[channel] },
                                                           set: { surface.rules[channel] = $0 })) {
                        ForEach(Delivery.allCases, id: \.self) { mode in Text(mode.label).tag(mode) }
                    }
                }
                if let problem = surface.rules.error { Text(problem).foregroundStyle(.orange) }
            }
            AccessReportView()
            IntegrationSettings()
            if !failure.isEmpty { Text(failure).foregroundStyle(.orange) }
            Divider()
            HStack {
                Link("Notch на GitHub", destination: URL(string: "https://github.com/rpegorov/notch")!)
                if hub.updates.available { Button("Обновления") { hub.updates.check() } }
                Spacer()
                Button("Завершить Notch") { NSApp.terminate(nil) }
            }
        }.toggleStyle(.switch).controlSize(.small)
    }
}
