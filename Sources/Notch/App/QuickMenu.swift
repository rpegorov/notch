import SwiftUI

struct QuickMenu: View {
    @Environment(Hub.self) private var hub
    let skin: Skin
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Notch").font(.title2.bold())
                Spacer()
                Button("Закрыть", systemImage: "xmark") { hub.surface.dismiss() }
                    .labelStyle(.iconOnly)
            }
            let layout = skin.tiled ? AnyLayout(HStackLayout()) : AnyLayout(VStackLayout())
            layout {
                entry(.now, "Открыть Hub")
                entry(.files, "Полка файлов")
            }
            let model = hub.controls
            HStack {
                Image(systemName: model.volume.isMuted ? "speaker.slash" : "speaker.wave.2")
                if model.isVolumeFixed {
                    Text("Внешний регулятор").font(.caption)
                    Spacer()
                } else {
                    Slider(value: Binding(get: { model.volume.level }, set: { model.previewVolume($0) }),
                           in: 0...1) { if !$0 { model.commitVolume() } }.accessibilityLabel("Громкость")
                }
                Text("\(model.volume.percent)%").monospacedDigit()
            }
            Divider()
            Button { hub.openSettings() } label: {
                HStack {
                    Image(systemName: SectionID.settings.symbol).foregroundStyle(skin.accent)
                    Text("Настройки").lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                    Text("⌘,").foregroundStyle(.secondary)
                }
                .padding(9)
                .background(
                    skin.usesNotchShell
                        ? AnyShapeStyle(skin.cardFill)
                        : AnyShapeStyle(skin == .pop ? skin.highlight : skin.text.opacity(skin.tiled ? 0.09 : 0.035)),
                    in: RoundedRectangle(cornerRadius: min(12, skin.radius))
                )
                .contentShape(Rectangle())
            }
        }.padding(16).buttonStyle(.plain)
    }

    private func entry(_ page: SectionID, _ title: String) -> some View {
        Button { hub.surface.open(page) } label: {
            HStack {
                Image(systemName: page.symbol).foregroundStyle(skin.accent)
                Text(title).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                if !skin.tiled || page == .settings {
                    Text(page == .now ? "⌥⌘N" : "›").foregroundStyle(.secondary)
                }
            }
            .padding(9)
            .background(
                skin.usesNotchShell
                    ? AnyShapeStyle(skin.cardFill)
                    : AnyShapeStyle(skin == .pop ? skin.highlight : skin.text.opacity(skin.tiled ? 0.09 : 0.035)),
                in: RoundedRectangle(cornerRadius: min(12, skin.radius))
            )
            .contentShape(Rectangle())
        }
    }
}
