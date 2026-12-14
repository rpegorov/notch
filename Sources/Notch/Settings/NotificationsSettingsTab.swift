import SwiftUI
import ApplicationServices

struct NotificationsSettingsTab: View {
    @Environment(Hub.self) private var hub
    @AppStorage("style.notch") private var notchSkin = Skin.obsidian
    @AppStorage("mirror") private var mirror = false
    @State private var accessibilityTrusted = AXIsProcessTrusted()

    var body: some View {
        @Bindable var agenda = hub.agenda
        @Bindable var sounds = hub.sounds
        @Bindable var dashboard = hub.dashboard
        let surface = hub.surface

        VStack(alignment: .leading, spacing: 14) {
            SettingsSectionCard(
                "Системные уведомления в чёлке",
                subtitle: "Notch показывает копию видимых баннеров macOS в чёлке и в колонке «Уведомления»."
            ) {
                SettingsToggleRow("Зеркалировать видимые баннеры", isOn: $mirror)
                    .onChange(of: mirror) { _, enabled in
                        accessibilityTrusted = BannerMirror.isTrusted
                        hub.mirror.restart(promptForAccess: enabled)
                    }

                if mirror {
                    Divider()
                    if accessibilityTrusted {
                        Label("Универсальный доступ выдан — баннеры появятся автоматически.", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.mint)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Нужно разрешение «Универсальный доступ»", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Text("Включите Notch в списке системных настроек — доступ подхватится без перезапуска.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Открыть «Универсальный доступ»") {
                                BannerMirror.openAccessibilitySettings()
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
            .task(id: mirror) {
                guard mirror else { return }
                while !Task.isCancelled {
                    let trusted = BannerMirror.isTrusted
                    if trusted != accessibilityTrusted {
                        accessibilityTrusted = trusted
                        if trusted { hub.mirror.restart() }
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
            }

            SettingsSectionCard(
                "Таймер до встречи в чёлке",
                subtitle: "Когда подходит время события из Календаря, в чёлке появляется круговой таймер с обратным отсчётом."
            ) {
                countdownPreviewStage

                SettingsToggleRow("Показывать круг-таймер в чёлке", isOn: $agenda.meetingCountdownInNotch)
                    .disabled(!agenda.meetingAlerts || agenda.needsCalendarAccess)

                HStack {
                    Text("Начинать отсчёт за")
                        .font(.callout)
                    Spacer()
                    Picker("За сколько", selection: $agenda.meetingLeadMinutes) {
                        ForEach(MeetingLeadMinutes.allCases) { lead in
                            Text(lead.title).tag(lead)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 210)
                    .disabled(!agenda.meetingAlerts)
                }
            }

            SettingsSectionCard(
                "Календари и напоминания",
                subtitle: "Подключение источников и системных уведомлений до начала."
            ) {
                AgendaConnections(model: agenda)
            }

            SettingsSectionCard(
                "Звуковые уведомления",
                subtitle: "Звуковой сигнал проигрывается при приближении встречи, сроке напоминания и запросах агентов."
            ) {
                ForEach(AlertSoundCategory.allCases) { category in
                    HStack(spacing: 10) {
                        Label(category.title, systemImage: category.symbol)
                            .font(.callout)

                        Spacer(minLength: 8)

                        Toggle("", isOn: Binding(
                            get: { sounds.isEnabled(category) },
                            set: { sounds.setEnabled(category, $0) }
                        ))
                        .labelsHidden()

                        Picker(category.title, selection: Binding(
                            get: { sounds.preset(for: category) },
                            set: { sounds.setPreset($0, for: category) }
                        )) {
                            ForEach(AlertSoundPreset.allCases) { preset in
                                Text(preset.title).tag(preset)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 112)
                        .disabled(!sounds.isEnabled(category))

                        Button {
                            sounds.preview(sounds.preset(for: category))
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.caption2)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Прослушать звук")
                        .accessibilityLabel("Прослушать \(category.title)")
                    }
                }
            }

            SettingsSectionCard(
                "Фильтр уведомлений в Hub",
                subtitle: "Отключите лишние каналы, чтобы колонка «Уведомления» не засорялась."
            ) {
                SettingsToggleRow("Скрывать тики громкости, яркости и кнопок плеера", isOn: $dashboard.hideTransientHUDInNotifications)

                Divider()

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)], alignment: .leading, spacing: 8) {
                    ForEach(Channel.allCases) { channel in
                        SettingsToggleRow(channel.label, isOn: Binding(
                            get: { dashboard.isNotificationChannelEnabled(channel) },
                            set: { dashboard.setNotificationChannel(channel, enabled: $0) }
                        ))
                    }
                }
            }

            SettingsSectionCard("Показ всплывающих карточек") {
                ForEach(Channel.allCases) { channel in
                    Picker(channel.label, selection: Binding(
                        get: { surface.rules[channel] },
                        set: { surface.rules[channel] = $0 }
                    )) {
                        ForEach(Delivery.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                }
                if let problem = surface.rules.error {
                    Text(problem).font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }

    private var countdownPreviewStage: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [.indigo.opacity(0.45), .cyan.opacity(0.24)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            HStack(spacing: 0) {
                CountdownRingBadge(progress: 0.72, color: notchSkin.accent, symbol: "video.fill")
                    .frame(width: 44)
                Color.black.frame(width: 112)
                    .overlay {
                        Circle().fill(Color.white.opacity(0.14)).frame(width: 5, height: 5)
                    }
                Text("\(agendaMinutesPreview):00")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 44)
            }
            .frame(height: 32)
            .padding(.horizontal, NotchShape.closedEarFillet)
            .background(.black, in: NotchShape(topCornerRadius: NotchShape.closedEarFillet, bottomCornerRadius: 14))
        }
        .frame(maxWidth: .infinity)
        .frame(height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var agendaMinutesPreview: Int {
        max(1, hub.agenda.meetingLeadMinutes.rawValue - 1)
    }
}
