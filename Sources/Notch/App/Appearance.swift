import SwiftUI

enum Skin: String, CaseIterable, Identifiable {
    case mist, ink, neon, pop, vinyl, paper, orbit, sun, contour, tiles, player
    var id: String { rawValue }
    var title: String {
        switch self {
        case .mist: "Дымка"
        case .ink: "Тушь"
        case .neon: "Импульс"
        case .pop: "Конфетти"
        case .vinyl: "Винил"
        case .paper: "Оттиск"
        case .orbit: "Орбита"
        case .sun: "Сорбет"
        case .contour: "Контур"
        case .tiles: "Плитки"
        case .player: "Плеер"
        }
    }

    var light: Bool { [.mist, .pop, .paper, .sun].contains(self) }
    var scheme: ColorScheme { light ? .light : .dark }
    var text: Color { light ? Color(rgb: 0x201932) : .white }
    var onAccent: Color { light ? .white : .black }
    var accent: Color { Color(rgb: colors.1) }
    var highlight: Color { Color(rgb: colors.2) }
    var radius: CGFloat { colors.3 }
    var tiled: Bool { [.tiles, .mist, .pop, .orbit].contains(self) }
    var bottom: Bool { [.vinyl, .sun, .pop, .player].contains(self) }
    var type: Font.Design {
        switch self {
        case .neon: .monospaced
        case .paper, .vinyl: .serif
        case .mist, .pop, .sun, .tiles: .rounded
        default: .default
        }
    }
    private var colors: (Int, Int, Int, CGFloat) {
        switch self {
        case .mist: (0xe4f0ff, 0x4542bc, 0xbfd9ff, 28)
        case .ink: (0, 0xffffff, 0xaaaaaa, 22)
        case .neon: (0x100d23, 0x42ffef, 0xff64df, 9)
        case .pop: (0xfff8e6, 0x4921bb, 0xffda55, 12)
        case .vinyl: (0x251c24, 0xffbf73, 0xee7754, 26)
        case .paper: (0xfffef5, 0xb51c14, 0x302621, 3)
        case .orbit: (0x10272d, 0x92f7be, 0x69a9ff, 18)
        case .sun: (0xffefc7, 0x681451, 0xe4acff, 30)
        case .contour: (0x090b0c, 0x69ead1, 0x87a7bf, 24)
        case .tiles: (0x16191f, 0x97baff, 0x8ad2ea, 16)
        case .player: (0x191422, 0xff99c7, 0xa579ff, 20)
        }
    }
    var fill: LinearGradient {
        let base = Color(rgb: colors.0)
        let end = self == .sun ? highlight : self == .mist ? highlight.opacity(0.9) : base
        return LinearGradient(colors: [base, end], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

private extension Color {
    init(rgb: Int) {
        self.init(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

extension View {
    func styled(_ skin: Skin) -> some View {
        self.environment(\.colorScheme, skin.scheme).foregroundStyle(skin.text)
            .fontDesign(skin.type).accentColor(skin.accent).tint(skin.accent)
    }

    func panelSkin(_ skin: Skin, attached: Bool = false) -> some View {
        let top = attached ? 0 : skin.radius
        let shape = UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: skin.radius,
                                           bottomTrailingRadius: skin.radius, topTrailingRadius: top)
        return styled(skin)
            .background(skin.fill, in: shape)
            .overlay {
                if [.neon, .pop, .paper, .contour].contains(skin) {
                    shape.strokeBorder(skin == .pop ? skin.text : skin.accent.opacity(0.8),
                                       lineWidth: skin == .pop ? 2 : 1).allowsHitTesting(false)
                }
            }
    }
}

enum MusicIndicator: String, CaseIterable {
    case automatic, line, ring, spectrum, islands, hidden
    var title: String {
        switch self {
        case .automatic: "По теме"
        case .line: "Обложка и волна"
        case .ring: "Кольцо"
        case .spectrum: "Спектр"
        case .islands: "Островки"
        case .hidden: "Скрыть"
        }
    }
    func resolved(for skin: Skin) -> Self {
        guard self == .automatic else { return self }
        switch skin {
        case .mist, .pop, .tiles: return .islands
        case .vinyl, .orbit: return .ring
        case .neon, .sun, .player: return .spectrum
        default: return .line
        }
    }
    var shoulder: CGFloat { self == .spectrum ? 82 : self == .islands ? 62 : 48 }
}

struct AppearanceSettings: View {
    @AppStorage("style.notch") private var notch = Skin.ink
    @AppStorage("style.hub") private var hub = Skin.ink
    @AppStorage("style.menu") private var menu = Skin.ink
    @AppStorage("style.indicator") private var indicator = MusicIndicator.automatic
    @AppStorage("style.quickMenu") private var quickMenu = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Оформление").font(.headline)
            skinPicker("Чёлка", $notch)
            Picker("Музыка", selection: $indicator) {
                ForEach(MusicIndicator.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            skinPicker("Hub", $hub)
            skinPicker("Меню", $menu)
            Toggle("Быстрое меню по значку в строке меню", isOn: $quickMenu)
            Text("Нажмите на обложку для мини-плеера или на волну для паузы. Центр открывает Hub.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.pickerStyle(.menu)
    }

    private func skinPicker(_ label: String, _ selection: Binding<Skin>) -> some View {
        HStack {
            Circle().fill(selection.wrappedValue.fill).overlay(Circle().stroke(selection.wrappedValue.accent, lineWidth: 2))
                .frame(width: 13, height: 13)
            Picker(label, selection: selection) {
                ForEach(Skin.allCases) { Text($0.title).tag($0) }
            }
        }
    }
}
