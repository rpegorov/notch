import SwiftUI

struct IntegrationSettings: View {
    @Environment(Hub.self) private var hub
    @AppStorage("localHooks") private var local = false
    @AppStorage("remoteHooks") private var remote = false
    @AppStorage("openCodePermissions") private var opencode = false
    @AppStorage("sshAlias") private var alias = ""
    @AppStorage("externalMedia") private var external = false
    @AppStorage("showVolumes") private var volumes = false
    @AppStorage("dayAlerts") private var dayAlerts = false
    @AppStorage("mirror") private var mirror = false
    var body: some View {
        Group {
            Toggle("За 5 минут до встречи и в срок напоминания", isOn: $dayAlerts)
            Toggle("Показывать подключение дисков", isOn: $volumes)
            Toggle("Spotify и Apple Music", isOn: Binding(get: { hub.media.isOptedIn }, set: {
                if $0 { hub.media.enableAppleEvents() } else { hub.media.disableAppleEvents() }
            }))
            Toggle("Медиаплееры браузеров и IINA", isOn: $external)
                .onChange(of: external) { hub.bridge.restart() }
            Toggle("Зеркалировать видимые баннеры", isOn: $mirror)
                .onChange(of: mirror) { hub.mirror.restart() }
            Text("Для баннеров нужен доступ к универсальному доступу. Содержимое хранится только до выхода.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Локальные запросы агентов", isOn: $local)
                .onChange(of: local) { hub.hooks.restart() }
            HStack {
                Toggle("Запросы по SSH", isOn: $remote)
                    .onChange(of: remote) { hub.hooks.restart() }
                    .disabled(!HookEndpoint.validAlias(alias) && !remote)
                TextField("Имя хоста SSH", text: $alias).disabled(remote)
            }
            if !alias.isEmpty && !HookEndpoint.validAlias(alias) {
                Text("Укажите имя из SSH config без пробелов и параметров").foregroundStyle(.orange)
            }
            Toggle("Включить запросы OpenCode на этих хостах", isOn: $opencode)
                .onChange(of: opencode) { hub.hooks.restart() }
            Text("Для разрешений установите notch-requests на выбранном хосте. Для чатов достаточно подключения Orca.")
                .font(.caption).foregroundStyle(.secondary)
            Link("Настройка интеграций", destination: URL(string: "https://github.com/rpegorov/notch/blob/main/Integrations/README.md")!)
        }
    }
}
