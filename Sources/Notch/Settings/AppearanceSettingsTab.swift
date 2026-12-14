import SwiftUI

struct AppearanceSettingsTab: View {
    @AppStorage("style.notch") private var notchSkin = Skin.obsidian
    @AppStorage("style.hub") private var hubSkin = Skin.obsidian
    @AppStorage("style.menu") private var menuSkin = Skin.obsidian
    @AppStorage("style.indicator") private var indicator = MusicIndicator.automatic
    @AppStorage(MediaModel.pausedHideMinutesKey) private var pausedHideMinutes = MediaModel.defaultPausedHideMinutes
    @State private var target: Target = .all

    private enum Target: String, CaseIterable, Identifiable {
        case all = "Всё вместе"
        case notch = "Чёлка"
        case hub = "Hub"
        case menu = "Меню"
        var id: Self { self }
    }

    private var activeSkin: Skin {
        switch target {
        case .all, .hub: hubSkin
        case .notch: notchSkin
        case .menu: menuSkin
        }
    }

    private func applySkin(_ skin: Skin) {
        switch target {
        case .all:
            notchSkin = skin
            hubSkin = skin
            menuSkin = skin
        case .notch:
            notchSkin = skin
        case .hub:
            hubSkin = skin
        case .menu:
            menuSkin = skin
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsSectionCard(
                "Область применения",
                subtitle: "Можно выбрать единую тему для всего интерфейса или настроить чёлку, Hub и меню отдельно."
            ) {
                Picker("Область", selection: $target) {
                    ForEach(Target.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            SettingsSectionCard("Основные темы") {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 150), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(Skin.featured) { skin in
                        ThemePreviewCard(skin: skin, selected: activeSkin == skin) {
                            applySkin(skin)
                        }
                    }
                }
            }

            SettingsSectionCard("Дополнительные темы") {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 140), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(Skin.additional) { skin in
                        ThemePreviewCard(skin: skin, selected: activeSkin == skin, compact: true) {
                            applySkin(skin)
                        }
                    }
                }
            }

            SettingsSectionCard(
                "Индикатор музыки в чёлке",
                subtitle: "Нажмите на обложку для мини-плеера или на волну для паузы. Центр открывает Hub."
            ) {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 120), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(MusicIndicator.allCases, id: \.self) { option in
                        MusicIndicatorPreviewCard(
                            indicator: option,
                            skin: notchSkin,
                            selected: indicator == option
                        ) {
                            indicator = option
                        }
                    }
                }

                Divider()

                HStack(spacing: 10) {
                    Text("Скрывать при паузе через")
                        .font(.callout)
                    Spacer()
                    Picker("Таймер паузы", selection: $pausedHideMinutes) {
                        Text("2 мин").tag(2)
                        Text("5 мин").tag(5)
                        Text("10 мин").tag(10)
                        Text("Не скрывать").tag(0)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 280)
                }
            }
        }
    }
}
