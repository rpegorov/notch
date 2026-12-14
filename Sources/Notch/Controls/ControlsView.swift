import CoreAudio
import SwiftUI

/// Compact audio and display controls for the "Сейчас" page. The host
/// WorkspaceView supplies the width, height limit and scroll container.
struct ControlsView: View {
    @Environment(Hub.self) private var hub

    @AppStorage("style.hub") private var skin = Skin.obsidian
    private var model: ControlsModel { hub.controls }

    var body: some View {
        let layout = skin.tiled ? AnyLayout(HStackLayout(alignment: .top, spacing: 8))
                                : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        layout {
            audioSection
                .padding(skin.tiled ? 10 : 0)
                .background(tile, in: RoundedRectangle(cornerRadius: 14))
            if !skin.tiled { Divider() }
            brightnessSection
                .padding(skin.tiled ? 10 : 0)
                .background(skin == .pop ? Color.pink.opacity(0.22) : tile, in: RoundedRectangle(cornerRadius: 14))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(skin.accent)
        .onAppear { model.readBrightness() }
    }

    private var tile: Color {
        skin == .pop ? skin.highlight : skin.text.opacity(skin.tiled ? 0.07 : 0)
    }

    // MARK: Audio

    @ViewBuilder private var audioSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: model.volume.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundStyle(skin.accent)
                    .frame(width: 20)
                Text("Звук").font(.callout).fontWeight(.semibold)
                Spacer(minLength: 4)
                if model.volume.canMute {
                    Toggle("Без звука", isOn: Binding(get: { model.volume.isMuted },
                                                      set: { model.setMuted($0) }))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .help(model.volume.isMuted ? "Включить звук" : "Выключить звук")
                }
            }
            if model.isVolumeFixed {
                fixedVolume
            } else {
                volumeSlider
            }
            devicePicker(title: "Вывод", devices: model.outputs,
                         selection: Binding(get: { model.outputID }, set: { model.selectOutput($0) }))
            devicePicker(title: "Ввод", devices: model.inputs,
                         selection: Binding(get: { model.inputID }, set: { model.selectInput($0) }))
        }
    }

    @ViewBuilder private var volumeSlider: some View {
        HStack(spacing: 10) {
            Slider(value: Binding(get: { model.volume.level },
                                  set: { model.previewVolume($0) }),
                   in: 0...1) { editing in
                if !editing { model.commitVolume() }
            }
            .tint(skin.accent)
            .accessibilityLabel("Громкость")
            Text("\(model.volume.percent)%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .trailing)
        }
    }

    @ViewBuilder private var fixedVolume: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.fill")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text("Фиксированный уровень")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if model.volume.isAvailable {
                Text("\(model.volume.percent)%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .help("Уровень задаётся устройством вывода")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Фиксированный уровень громкости")
    }

    @ViewBuilder
    private func devicePicker(title: String, devices: [AudioDevice],
                              selection: Binding<AudioDeviceID>) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .leading)
            if devices.isEmpty {
                Text("Нет устройств")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                Picker(title, selection: selection) {
                    ForEach(devices) { device in
                        Text(device.name).tag(device.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help("\(title) звука")
            }
        }
    }

    // MARK: Brightness

    @ViewBuilder private var brightnessSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "sun.max.fill")
                    .foregroundStyle(skin.accent)
                    .frame(width: 20)
                Text("Яркость").font(.callout).fontWeight(.semibold)
                Spacer(minLength: 4)
                if model.betterDisplay.isAvailable, model.displays.count > 1 {
                    Toggle("Все экраны", isOn: Binding(get: { model.allDisplays },
                                                       set: { model.setAllDisplays($0) }))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .help("Яркость сразу на всех экранах")
                }
            }
            if model.brightnessAvailable || model.builtInID != nil && model.displays.count > 1 {
                availableBrightness
            } else {
                brightnessFallback
            }
        }
    }

    @ViewBuilder private var brightnessFallback: some View {
        switch model.betterDisplay {
        case .available:
            availableBrightness
        case .unknown:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(model.betterDisplay.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .unavailable(let text):
            HStack(spacing: 8) {
                Image(systemName: "display")
                    .foregroundStyle(.secondary)
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                Button("Проверить") { model.refreshBetterDisplay() }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Повторить подключение к BetterDisplay")
            }
        }
    }

    @ViewBuilder private var availableBrightness: some View {
        if model.displays.count > 1, !model.allDisplays, let selected = model.selectedDisplayID {
            HStack(spacing: 10) {
                Text("Экран")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 42, alignment: .leading)
                Picker("Экран", selection: Binding(get: { selected },
                                                   set: { model.selectScreen($0) })) {
                    ForEach(model.displays) { display in
                        Text(display.name).tag(display.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        if model.brightnessAvailable {
            HStack(spacing: 10) {
                Slider(value: Binding(get: { model.brightness },
                                      set: { model.previewBrightness($0) }),
                       in: 0...1) { editing in
                    if !editing { model.commitBrightness() }
                }
                .tint(skin.accent)
                .accessibilityLabel("Яркость")
                Text("\(model.brightnessPercent)%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)
            }
        } else {
            HStack(spacing: 8) {
                Text("Яркость недоступна")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button("Повторить") { model.retryBrightness() }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
        }
    }
}
