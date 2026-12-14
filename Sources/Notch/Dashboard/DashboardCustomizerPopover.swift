import SwiftUI

struct DashboardCustomizerPopover: View {
    @Environment(Hub.self) private var hub
    var embedded: Bool = false

    var body: some View {
        @Bindable var dashboard = hub.dashboard
        let activeCount = dashboard.activeWidgets.count

        VStack(alignment: .leading, spacing: 10) {
            if !embedded {
                Text("Колонки главного окна")
                    .font(.headline)
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(dashboard.order) { widget in
                    let isOn = dashboard.isEnabled(widget)
                    let isLastActive = isOn && activeCount <= 1

                    HStack(spacing: 6) {
                        Toggle(isOn: Binding(
                            get: { dashboard.isEnabled(widget) },
                            set: { dashboard.setEnabled(widget, $0) }
                        )) {
                            Label(widget.title, systemImage: widget.symbol)
                                .font(.callout)
                        }
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .disabled(isLastActive)

                        Spacer(minLength: 4)

                        Button {
                            dashboard.move(widget, by: -1)
                        } label: {
                            Image(systemName: "arrow.left")
                                .font(.caption2.weight(.semibold))
                                .frame(width: 22, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(!dashboard.canMove(widget, by: -1))
                        .help("Сдвинуть влево")
                        .accessibilityLabel("Сдвинуть \(widget.title) влево")

                        Button {
                            dashboard.move(widget, by: 1)
                        } label: {
                            Image(systemName: "arrow.right")
                                .font(.caption2.weight(.semibold))
                                .frame(width: 22, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(!dashboard.canMove(widget, by: 1))
                        .help("Сдвинуть вправо")
                        .accessibilityLabel("Сдвинуть \(widget.title) вправо")
                    }
                }
            }

            Divider()

            Picker("Календарь", selection: $dashboard.calendarMode) {
                ForEach(CalendarDisplayMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Скрывать тики громкости/яркости", isOn: $dashboard.hideTransientHUDInNotifications)
                Toggle("Напоминания в колонке дня", isOn: $dashboard.showRemindersInAgenda)
                Toggle("Прошедшие встречи", isOn: $dashboard.showPastEvents)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            Divider()

            HStack {
                Spacer()
                Button("Сбросить по умолчанию") {
                    dashboard.resetDefaults()
                }
                .controlSize(.small)
            }
        }
        .padding(embedded ? 0 : 14)
        .frame(width: embedded ? nil : 300, alignment: .leading)
    }
}
