import SwiftUI

struct SettingsSectionCard<Content: View>: View {
    let title: String?
    let subtitle: String?
    @ViewBuilder let content: () -> Content

    init(
        _ title: String? = nil,
        subtitle: String? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

struct SettingsToggleRow<LabelContent: View>: View {
    @Binding var isOn: Bool
    @ViewBuilder let label: () -> LabelContent

    init(_ title: String, isOn: Binding<Bool>) where LabelContent == Text {
        _isOn = isOn
        self.label = { Text(title) }
    }

    init(isOn: Binding<Bool>, @ViewBuilder label: @escaping () -> LabelContent) {
        _isOn = isOn
        self.label = label
    }

    var body: some View {
        HStack(spacing: 12) {
            label()
                .font(.callout)
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn)
                .labelsHidden()
        }
    }
}

struct SettingsWindowView: View {
    @Environment(Hub.self) private var hub
    @Bindable var navigation: SettingsNavigationState
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detailPane
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(compact ? AnyShapeStyle(Color.clear) : AnyShapeStyle(.background))
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !compact {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.22, green: 0.74, blue: 0.97), Color(red: 0.23, green: 0.51, blue: 0.96)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        Image(systemName: "rectangle.topthird.inset.filled")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 28, height: 28)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Notch")
                            .font(.system(size: 13.5, weight: .bold))
                        Text("Версия \(hub.updates.version)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 16)
                .padding(.bottom, 10)
            }

            ForEach(SettingsTab.allCases) { tab in
                let selected = navigation.selectedTab == tab
                Button {
                    navigation.selectedTab = tab
                } label: {
                    HStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(tab.badgeColor.opacity(selected ? 1 : 0.18))
                            Image(systemName: tab.symbol)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(selected ? .white : tab.badgeColor)
                        }
                        .frame(width: 22, height: 22)

                        Text(tab.rawValue)
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? .primary : .secondary)
                            .lineLimit(1)

                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        selected ? Color.primary.opacity(0.08) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, compact ? 4 : 12)
        .frame(width: compact ? 182 : 206, alignment: .topLeading)
        .background(compact ? Color.primary.opacity(0.025) : Color.primary.opacity(0.02))
    }

    private var detailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(navigation.selectedTab.rawValue)
                        .font(.system(size: 18, weight: .bold))
                    Spacer()
                }

                switch navigation.selectedTab {
                case .general:
                    GeneralSettingsTab()
                case .appearance:
                    AppearanceSettingsTab()
                case .dashboard:
                    DashboardSettingsTab()
                case .audioHUD:
                    AudioHUDSettingsTab()
                case .notifications:
                    NotificationsSettingsTab()
                case .integrations:
                    IntegrationsSettingsTab()
                }
            }
            .padding(compact ? 14 : 22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .id(navigation.selectedTab)
    }
}
