import SwiftUI

struct HUDSettings: View {
    @Environment(Hub.self) private var hub
    @Environment(\.accessibilityReduceMotion) private var reduce
    @AppStorage("hud.position") private var position = HUDPosition.notch
    @AppStorage("hud.style") private var style = HUDStyle.contour
    @AppStorage("hud.motion") private var motion = HUDMotion.smooth
    @AppStorage("hud.tint") private var tint = HUDTint.mint
    @AppStorage("hud.percent") private var percent = true
    @AppStorage("hud.duration") private var duration = 1.2
    @State private var preview = LevelHUD(.volume, 0.65)
    @State private var replay = 0

    @State private var expanded = false

    init(expanded: Bool = false) {
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        @Bindable var keys = hub.controls.keys
        let topRadius: CGFloat = position == .notch ? 0 : 21
        DisclosureGroup("HUD · звук и яркость", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    replay += 1
                    preview = preview.kind == .volume ? LevelHUD(.brightness, 0.32) : LevelHUD(.volume, 0.82)
                } label: {
                    LevelRow(hud: preview)
                        .padding(.horizontal, 18)
                        .frame(width: style.size.width, height: style.size.height)
                        .background(.black, in: UnevenRoundedRectangle(topLeadingRadius: topRadius, bottomLeadingRadius: 21, bottomTrailingRadius: 21, topTrailingRadius: topRadius))
                        .id(replay).id(style).id(motion)
                        .frame(maxWidth: .infinity, minHeight: 88, alignment: position == .notch ? .top : .center)
                        .background(LinearGradient(colors: [.indigo.opacity(0.48), .mint.opacity(0.26)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: RoundedRectangle(cornerRadius: 12))
                        .clipped()
                }.buttonStyle(.plain).accessibilityHint("Повторить анимацию без изменения настроек устройства")
                Text("Нажмите на пример, чтобы проверить эффект без изменения громкости и яркости.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Вид", selection: $style) {
                    ForEach(HUDStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented)
                Picker("Положение", selection: $position) {
                    ForEach(HUDPosition.allCases, id: \.self) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented)
                Picker("Анимация", selection: $motion) {
                    ForEach(HUDMotion.allCases, id: \.self) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented).disabled(reduce)
                if reduce { Text("macOS уменьшает движение. Эффекты отключены.").font(.caption) }
                Picker("Цвет", selection: $tint) {
                    ForEach(HUDTint.allCases, id: \.self) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented)
                Toggle("Показывать проценты", isOn: $percent)
                HStack {
                    Text("Время показа")
                    Slider(value: $duration, in: 0.6...3, step: 0.2).accessibilityLabel("Время показа")
                    Text("\(duration, specifier: "%.1f") с").monospacedDigit()
                }
                Divider()
                Text("Заменить системный HUD").font(.headline)
                Toggle("Громкость и выключение звука", isOn: $keys.audio)
                Toggle("Яркость встроенного экрана", isOn: $keys.display)
                if keys.audio || keys.display {
                    if keys.active {
                        Label("Перехват клавиш включён", systemImage: "checkmark.circle").foregroundStyle(.mint)
                    } else {
                        Text("Разрешите Notch управлять Mac в разделе «Универсальный доступ», затем повторите проверку.")
                        HStack {
                            Button("Открыть доступ") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            Button("Проверить") { keys.refresh() }
                        }
                    }
                    if hub.surface.privateMode || hub.surface.rules[.controls] != .card {
                        Text("Клавиши остаются у macOS, пока включено скрытие событий или для звука и яркости не выбрана «Карточка».")
                            .foregroundStyle(.orange)
                    }
                }
                Text("Для точной регулировки удерживайте ⌥⇧. Если клавиши уже обрабатывает BetterDisplay, отключите их перехват там.")
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
                provider
            }.padding(.vertical, 10)
        }
    }

    private var provider: some View {
        DisclosureGroup("Дополнительно · BetterDisplay") {
            @Bindable var controls = hub.controls
            let session = controls.hudSession
            Toggle("Заменить HUD BetterDisplay", isOn: Binding(
                get: { session.enabled }, set: { session.configure($0) }
            )).disabled(session.busy)
            if session.busy { ProgressView().controlSize(.small) }
            if let message = session.message {
                Text(message).font(.caption).fixedSize(horizontal: false, vertical: true)
                if session.failed && !session.busy {
                    Button("Повторить") { session.resume() }
                }
            }
            Text("Notch включит передачу событий и скроет стандартную шкалу BetterDisplay до выхода. В BetterDisplay → Keyboard → Native (Apple) Keyboard Control включите обработку нужных клавиш. Клавиши под управлением macOS сохраняют системный HUD.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if hub.surface.rules[.controls] != .card || hub.surface.privateMode {
                Text("Для показа HUD выберите «Звук и яркость → Карточка» и разрешите новые события.")
                    .font(.caption).foregroundStyle(.orange)
            }
            if !session.enabled {
                Toggle("Принимать события при ручной настройке", isOn: $controls.externalHUD)
            }
        }
    }
}
