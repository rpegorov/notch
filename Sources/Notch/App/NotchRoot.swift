import SwiftUI
import UniformTypeIdentifiers

struct NotchRoot: View {
    @Environment(Hub.self) private var hub
    @Environment(\.accessibilityReduceMotion) private var reduce
    @AppStorage("expandOnHover") private var expandOnHover = false
    @AppStorage("hud.position") private var position = HUDPosition.notch
    @AppStorage("hud.motion") private var hudMotion = HUDMotion.smooth
    @AppStorage("hud.style") private var hudStyle = HUDStyle.contour
    @State private var hovering = false
    @State private var dragTarget = false

    var body: some View {
        let active = hub.media.resolveActive(externalPlayers: hub.external.players)
        let playing = active.flatMap { $0.isPlaying && $0.hasTrack ? TrackIdentity($0) : nil }
        let surface = hub.surface
        let isLevel: Bool = if case .card(let item) = surface.mode { item.hud != nil } else { false }
        let topRadius: CGFloat = isLevel && position != .notch ? 26 : 0
        ZStack(alignment: .top) {
            if surface.mode == .idle {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture { surface.open(.now) }
                    .onHover { hovering = $0 }
                    .task(id: hovering) {
                        guard expandOnHover && hovering else { return }
                        try? await Task.sleep(for: .milliseconds(450))
                        if !Task.isCancelled && hovering { surface.open(.now) }
                    }
                    .accessibilityLabel("Открыть Notch")
            } else {
                VStack(spacing: 0) {
                    Color.clear.frame(height: surface.screenInset)
                    switch surface.mode {
                    case .idle: EmptyView()
                    case .card(let event):
                        Group {
                            if let active, event.track == TrackIdentity(active) {
                                PlaybackCard(player: active).padding(.horizontal, 18)
                            } else {
                                Button { surface.open(event.section) } label: {
                                    if let hud = event.hud {
                                        LevelRow(hud: hud)
                                            .padding(.horizontal, 18)
                                            .frame(maxWidth: .infinity, minHeight: hudStyle.size.height)
                                            .contentShape(Rectangle())
                                    } else {
                                        ActivityRow(event: event).padding(.horizontal, 18)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }.frame(height: event.hud == nil ? 60 : hudStyle.size.height)
                    case .hub: WorkspaceView()
                    case .drop:
                        Image(systemName: "tray.and.arrow.down").font(.system(size: 30)).foregroundStyle(.mint)
                            .padding(.vertical, 14)
                        Text("Добавить на полку").font(.headline)
                        Text("Файлы, изображения, ссылки или текст").foregroundStyle(.secondary).padding(.top, 3)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(.black, in: UnevenRoundedRectangle(topLeadingRadius: topRadius, bottomLeadingRadius: 26, bottomTrailingRadius: 26, topTrailingRadius: topRadius))
                .overlay(alignment: .top) {
                    if dragTarget { RoundedRectangle(cornerRadius: 23).strokeBorder(.mint, lineWidth: 2).allowsHitTesting(false) }
                }
                .transition(isLevel ? hudMotion.transition : .scale(scale: 0.84, anchor: .top).combined(with: .opacity))
            }
        }
        .animation(reduce ? nil : (isLevel ? hudMotion.animation : .snappy(duration: 0.18)), value: surface.mode)
        .onChange(of: playing, initial: true) {
            guard let playing, let active else { return }
            surface.receive(.init(symbol: "play.rectangle", title: active.title, detail: active.displayArtist,
                                  section: .now, priority: 4, source: "media.track", track: playing))
        }
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .tint(.mint)
        .onDrop(of: [.fileURL, .url, .image, .text], isTargeted: $dragTarget) { providers in
            guard hub.shelf.accept(providers) else { return false }
            surface.open(.files)
            return true
        }
    }
}

struct ActivityRow: View {
    let event: Activity
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: event.symbol).font(.title3).foregroundStyle(.mint)
                .frame(width: 34, height: 34).background(.mint.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(event.title).fontWeight(.semibold).lineLimit(1)
                if !event.detail.isEmpty { Text(event.detail).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }.contentShape(Rectangle())
    }
}

struct WorkspaceView: View {
    @Environment(Hub.self) private var hub
    var body: some View {
        let surface = hub.surface
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                ForEach(SectionID.allCases) { page in
                    let selected = page == surface.section
                    Button { surface.open(page) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: page.symbol)
                            if selected { Text(page.rawValue).fontWeight(.medium) }
                        }
                        .lineLimit(1)
                        .frame(minWidth: 24, minHeight: 27)
                        .padding(.horizontal, 6)
                        .background(selected ? Color.mint.opacity(0.16) : .clear, in: Capsule())
                        .foregroundStyle(selected ? Color.mint : Color.white.opacity(0.7))
                    }.help(page.rawValue).accessibilityLabel(page.rawValue)
                }
                Spacer(minLength: 0)
                Button { surface.dismiss() } label: { Image(systemName: "xmark").frame(width: 24, height: 26) }
                    .help("Закрыть").accessibilityLabel("Закрыть")
            }.buttonStyle(.plain).padding(.vertical, 10)
            Divider()
            ScrollView {
                pageContent.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 12).padding(.bottom, 16)
            }.scrollIndicators(.never).id(surface.section)
            if let hud = surface.inlineHUD {
                LevelRow(hud: hud).padding(.vertical, 10)
            } else if let banner = surface.banner {
                Text(banner).font(.caption).lineLimit(2).foregroundStyle(.mint).padding(.bottom, 8)
            }
        }.padding(.horizontal, 20)
    }

    @ViewBuilder private var pageContent: some View {
        switch hub.surface.section {
        case .now:
            VStack(spacing: 12) {
                MediaView()
                Divider()
                ControlsView()
                Button { hub.surface.open(.files) } label: {
                    Label("Перетащите файлы на полку", systemImage: "tray.and.arrow.down")
                        .font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(.plain)
            }
        case .files: ShelfView()
        case .agents: AgentsView()
        case .day: DayView()
        case .capture: CaptureView()
        case .inbox: InboxView()
        case .settings: PreferencesView()
        }
    }
}

struct InboxView: View {
    @State private var filter: Channel?
    @Environment(Hub.self) private var hub
    var body: some View {
        let surface = hub.surface
        VStack(spacing: 12) {
            if surface.history.history.isEmpty {
                ContentUnavailableView("Новых событий нет", systemImage: "bell")
            } else {
                HStack {
                    Picker("Источник", selection: $filter) {
                        Text("Все события").tag(Channel?.none)
                        ForEach(Channel.allCases) { Text($0.label).tag(Optional($0)) }
                    }.labelsHidden().frame(maxWidth: 210)
                    Spacer()
                    Button("Очистить") { surface.clearHistory() }
                }
                ForEach(surface.history.history.filter { filter == nil || $0.channel == filter }) { item in
                    HStack {
                        Button {
                            if item.section == .inbox { surface.history.remove(item) }
                            else { surface.open(item.section) }
                        } label: { ActivityRow(event: item) }.buttonStyle(.plain)
                        Menu {
                            Button("Добавить в черновик") { hub.captureText(item.title + "\n" + item.detail) }
                            Button("Напомнить через 10 минут") { surface.snooze(item) }
                            Button("Убрать") { surface.history.remove(item) }
                        } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).fixedSize()
                    }
                }
            }
        }
    }
}
