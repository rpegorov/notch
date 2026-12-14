import SwiftUI

struct NotificationsColumn: View {
    @Environment(Hub.self) private var hub
    let skin: Skin

    @State private var filter: Filter = .all

    private enum Filter: String, CaseIterable, Identifiable {
        case all = "Все"
        case agents = "Агенты"
        case system = "Система"
        var id: String { rawValue }
    }

    private var visibleItems: [Activity] {
        let hideHUD = hub.dashboard.hideTransientHUDInNotifications
        return hub.surface.history.history.filter { item in
            if hideHUD && item.hud != nil { return false }
            switch filter {
            case .all: return true
            case .agents: return item.channel == .agents
            case .system: return item.channel != .agents
            }
        }
    }

    var body: some View {
        let items = visibleItems
        VStack(alignment: .leading, spacing: 6) {
            header(count: items.count)
            filterBar

            if items.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(items) { item in
                            notificationRow(item)
                        }
                    }
                    .padding(.vertical, 1)
                }
                .scrollIndicators(.never)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func header(count: Int) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "bell.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(skin.accent)
            Text("Уведомления")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(skin.accent)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(skin.accent.opacity(0.15), in: Capsule())
            }
            Spacer(minLength: 2)
            if !hub.surface.history.history.isEmpty {
                Button("Очистить") {
                    hub.surface.clearHistory()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(skin.mutedText)
                .fixedSize(horizontal: true, vertical: false)
                .help("Очистить все уведомления")
            }
        }
        .frame(height: 20)
    }

    private var filterBar: some View {
        HStack(spacing: 4) {
            ForEach(Filter.allCases) { option in
                let selected = filter == option
                Button {
                    filter = option
                } label: {
                    Text(option.rawValue)
                        .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(
                            selected ? skin.accent.opacity(0.18) : skin.subtleFill,
                            in: Capsule()
                        )
                        .foregroundStyle(selected ? skin.accent : skin.mutedText)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "bell.slash")
                .font(.system(size: 20))
                .foregroundStyle(skin.mutedText.opacity(0.75))
            Text("Событий нет")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(skin.mutedText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func notificationRow(_ item: Activity) -> some View {
        HStack(spacing: 7) {
            Button {
                hub.surface.open(item.section)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: item.symbol)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(item.channel == .agents ? Color.orange : skin.accent)
                        .frame(width: 21, height: 21)
                        .background(
                            (item.channel == .agents ? Color.orange : skin.accent).opacity(0.14),
                            in: Circle()
                        )

                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(skin.text)
                            .lineLimit(1)

                        HStack(spacing: 3) {
                            if !item.detail.isEmpty {
                                Text(item.detail)
                                    .lineLimit(1)
                                Text("·")
                            }
                            Text(AgendaFormat.relativeAge(from: item.date, to: hub.agenda.now))
                                .monospacedDigit()
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .font(.system(size: 10))
                        .foregroundStyle(skin.mutedText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                hub.surface.history.remove(item)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(skin.mutedText)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Убрать уведомление")
            .accessibilityLabel("Убрать \(item.title)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(skin.subtleFill.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
