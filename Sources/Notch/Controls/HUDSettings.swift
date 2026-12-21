import SwiftUI

struct HUDSettings: View {
    @Environment(Hub.self) private var hub
    @Environment(\.accessibilityReduceMotion) private var reduce
    @AppStorage("hud.position") private var position = HUDPosition.notch
    @AppStorage("hud.style") private var style = HUDStyle.inline
    @AppStorage("hud.motion") private var motion = HUDMotion.smooth
    @AppStorage("hud.tint") private var tint = HUDTint.auto
    @AppStorage("hud.percent") private var percent = true
    @AppStorage("hud.duration") private var duration = 1.2
    @State private var preview = LevelHUD(.volume, 0.65)
    @State private var replay = 0

    @State private var expanded = false
    private let embedded: Bool

    init(expanded: Bool = false, embedded: Bool = false) {
        _expanded = State(initialValue: expanded)
        self.embedded = embedded
    }

    var body: some View {
        if embedded {
            controlsBody
        } else {
            DisclosureGroup("HUD · звук и яркость", isExpanded: $expanded) {
                controlsBody
                    .padding(.vertical, 10)
            }
        }
    }

    @ViewBuilder
    private var controlsBody: some View {
            @Bindable var keys = hub.controls.keys
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    replay += 1
                    preview = preview.kind == .volume ? LevelHUD(.brightness, 0.32) : LevelHUD(.volume, 0.82)
                } label: {
                    previewStage
                }
                .buttonStyle(.plain)
                .accessibilityHint("Повторить анимацию без изменения настроек устройства")

                Text("Нажмите на пример, чтобы проверить эффект без изменения громкости и яркости.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker("Вид", selection: $style) {
                    ForEach(HUDStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented)

                if style == .pill {
                    Picker("Положение", selection: $position) {
                        ForEach(HUDPosition.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.pickerStyle(.segmented)
                } else if style == .inline {
                    Text("На внешнем экране без выреза автоматически используется плавающая капсула.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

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
                        if hub.controls.hudSession.active {
                            Label("Перехват клавиш включён · яркость через BetterDisplay", systemImage: "checkmark.circle")
                                .foregroundStyle(.mint)
                        } else if let competing = keys.competingApp {
                            Text("Клавиши яркости или звука может перехватывать \(competing) раньше Notch.")
                                .foregroundStyle(.orange)
                            Button("Перехватить снова") { keys.refresh() }
                        } else {
                            Label("Перехват клавиш включён", systemImage: "checkmark.circle").foregroundStyle(.mint)
                        }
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
            }
    }

    private var previewStage: some View {
        let previewCamera: CGFloat = 112
        let earFillet = NotchShape.closedEarFillet

        return ZStack {
            switch style {
            case .inline:
                ZStack(alignment: .top) {
                    LevelRow(hud: preview, example: .inline, cameraWidth: previewCamera, inset: 32)
                        .padding(.horizontal, earFillet)
                        .background(
                            .black,
                            in: NotchShape(topCornerRadius: earFillet, bottomCornerRadius: 14)
                        )
                        .overlay {
                            Circle()
                                .fill(Color.white.opacity(0.14))
                                .frame(width: 5, height: 5)
                                .offset(y: -1)
                        }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            case .pill:
                ZStack {
                    if position != .notch {
                        Color.black
                            .frame(width: previewCamera + 2 * earFillet, height: 22)
                            .clipShape(NotchShape(topCornerRadius: earFillet, bottomCornerRadius: 10))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }

                    LevelRow(hud: preview, example: .pill)
                        .frame(width: style.size.width, height: style.size.height)
                        .padding(.horizontal, position == .notch ? earFillet : 0)
                        .background(
                            .black,
                            in: position == .notch
                                ? AnyShape(NotchShape(topCornerRadius: earFillet, bottomCornerRadius: 16))
                                : AnyShape(Capsule())
                        )
                        .padding(.bottom, position == .bottom ? 8 : 0)
                        .frame(
                            maxWidth: .infinity,
                            maxHeight: .infinity,
                            alignment: position == .notch ? .top : (position == .bottom ? .bottom : .center)
                        )
                }

            case .bottomBar:
                VStack(spacing: 0) {
                    Color.clear.frame(height: 24)
                    LevelRow(hud: preview, example: .bottomBar)
                        .frame(width: 224, height: 20)
                }
                .padding(.horizontal, earFillet)
                .padding(.bottom, 4)
                .background(
                    .black,
                    in: NotchShape(topCornerRadius: earFillet, bottomCornerRadius: 14)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .id(replay)
        .id(style)
        .id(position)
        .id(motion)
        .frame(maxWidth: .infinity)
        .frame(height: 92)
        .background(
            LinearGradient(
                colors: [.indigo.opacity(0.48), .mint.opacity(0.26)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .clipped()
    }

    private var provider: some View {
        DisclosureGroup("Дополнительно · BetterDisplay") {
            @Bindable var controls = hub.controls
            let session = controls.hudSession
            Toggle("Заменить HUD BetterDisplay", isOn: Binding(
                get: { session.shouldManage }, set: { session.configure($0) }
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
            if !session.shouldManage {
                Toggle("Принимать события при ручной настройке", isOn: $controls.externalHUD)
            }
        }
    }
}
