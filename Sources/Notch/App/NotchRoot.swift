import SwiftUI
import UniformTypeIdentifiers

struct NotchRoot: View {
    @Environment(Hub.self) private var hub
    @Environment(\.accessibilityReduceMotion) private var reduce
    @AppStorage("hud.motion") private var hudMotion = HUDMotion.smooth
    @AppStorage("hud.style") private var hudStyleRaw = HUDStyle.inline.rawValue
    @AppStorage("hud.tint") private var hudTint = HUDTint.auto
    @AppStorage("style.notch") private var notchSkin = Skin.obsidian
    @AppStorage("style.hub") private var hubSkin = Skin.obsidian
    @AppStorage("style.menu") private var menuSkin = Skin.obsidian
    @AppStorage("style.indicator") private var choice = MusicIndicator.automatic
    @AppStorage(MediaModel.pausedHideMinutesKey) private var pausedHideMinutes = MediaModel.defaultPausedHideMinutes
    @State private var dragTarget = false
    @State private var pausedCheckNow = Date()

    private struct PausedHideSchedule: Equatable {
        let playerID: String
        let anchor: Date
        let minutes: Int
    }

    private var hudStyle: HUDStyle {
        HUDStyle.resolve(rawValue: hudStyleRaw)
    }

    var body: some View {
        let _ = hudTint
        let active = hub.media.resolveActive(externalPlayers: hub.external.players)
        let playing = active.flatMap { $0.isPlaying && $0.hasTrack ? TrackIdentity($0) : nil }
        let now = max(Date(), pausedCheckNow)
        let pausedTimeout = TimeInterval(max(0, pausedHideMinutes) * 60)
        let musicVisibleInNotch = active?.isVisibleInNotch(now: now, pausedTimeout: pausedTimeout) == true
        let pausedSchedule: PausedHideSchedule? = {
            guard let active, active.hasTrack, !active.isPlaying, pausedHideMinutes > 0 else { return nil }
            let anchor = active.pausedSince ?? active.updated
            guard now.timeIntervalSince(anchor) < pausedTimeout else { return nil }
            return PausedHideSchedule(playerID: active.id, anchor: anchor, minutes: pausedHideMinutes)
        }()
        let surface = hub.surface
        let isLevel: Bool = if case .card(let item) = surface.mode { item.hud != nil } else { false }
        let effectiveHUDStyle: HUDStyle = (hudStyle == .inline && surface.screenInset < 24) ? .pill : hudStyle
        let indicator = choice.resolved(for: notchSkin)
        let showMusic = musicVisibleInNotch && indicator != .hidden && !surface.privateMode
            && !surface.suspended && surface.rules[.media] == .card
        let activeCountdown = (!surface.privateMode && !surface.suspended)
            ? hub.agenda.activeMeetingCountdown()
            : nil
        let activeShoulder: CGFloat = activeCountdown != nil
            ? MeetingCountdownNotch.shoulder
            : (showMusic ? indicator.shoulder : 0)
        let skin = surface.mode == .hub
            ? hubSkin
            : surface.mode == .quick
            ? menuSkin
            : (isLevel && effectiveHUDStyle == .pill) ? .obsidian : notchSkin
        let musicHeight = max(30, surface.screenInset)

        ZStack(alignment: .top) {
            switch surface.mode {
            case .idle:
                idleView(
                    active: active,
                    activeCountdown: activeCountdown,
                    showMusic: showMusic,
                    indicator: indicator,
                    musicHeight: musicHeight
                )
            case .quick:
                QuickMenu(skin: menuSkin)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .panelSkin(menuSkin, attached: false)
                    .transition(.scale(scale: 0.84, anchor: .top).combined(with: .opacity))
            case .mini:
                if showMusic, let active {
                    let shape = NotchShape(
                        topCornerRadius: NotchShape.closedEarFillet,
                        bottomCornerRadius: min(22, notchSkin.radius)
                    )
                    VStack(spacing: 0) {
                        MusicNotch(player: active, skin: notchSkin, indicator: indicator, gap: surface.cameraWidth)
                            .frame(height: musicHeight)
                        MiniPlayer(player: active, skin: notchSkin)
                            .id(TrackIdentity(active))
                            .frame(height: 124)
                    }
                    .padding(.horizontal, NotchShape.closedEarFillet)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .notchShell(notchSkin, shape: shape)
                    .transition(.scale(scale: 0.84, anchor: .top).combined(with: .opacity))
                }
            case .card(let event):
                cardView(event: event, active: active, effectiveHUDStyle: effectiveHUDStyle)
                    .transition(isLevel ? hudMotion.transition : .scale(scale: 0.84, anchor: .top).combined(with: .opacity))
            case .hub:
                let hubShape = NotchShape(
                    topCornerRadius: NotchShape.expandedEarFillet,
                    bottomCornerRadius: hubSkin.radius
                )
                WorkspaceView()
                    .padding(.horizontal, NotchShape.expandedEarFillet)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .notchShell(hubSkin, shape: hubShape)
                    .transition(.scale(scale: 0.88, anchor: .top).combined(with: .opacity))
            case .drop:
                let dropShape = NotchShape(
                    topCornerRadius: NotchShape.expandedEarFillet,
                    bottomCornerRadius: min(24, notchSkin.radius)
                )
                VStack(spacing: 0) {
                    Color.clear.frame(height: surface.screenInset)
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 30))
                        .foregroundStyle(.mint)
                        .padding(.vertical, 14)
                    Text("Добавить на полку")
                        .font(.headline)
                    Text("Файлы, изображения, ссылки или текст")
                        .foregroundStyle(.secondary)
                        .padding(.top, 3)
                }
                .padding(.horizontal, NotchShape.expandedEarFillet)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .notchShell(notchSkin, shape: dropShape)
                .overlay {
                    if dragTarget {
                        dropShape.stroke(.mint, lineWidth: 2).allowsHitTesting(false)
                    }
                }
                .transition(.scale(scale: 0.84, anchor: .top).combined(with: .opacity))
            }
        }
        .overlay {
            if dragTarget && surface.mode != .drop {
                RoundedRectangle(cornerRadius: 23)
                    .strokeBorder(.mint, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .animation(reduce ? nil : (isLevel ? hudMotion.animation : .snappy(duration: 0.18)), value: surface.mode)
        .onChange(of: activeShoulder, initial: true) { _, width in
            surface.musicShoulder = width
            if !showMusic && surface.mode == .mini { surface.dismiss() }
        }
        .onChange(of: playing, initial: true) {
            guard let playing, let active else { return }
            surface.receive(.init(
                symbol: "play.rectangle",
                title: active.title,
                detail: active.displayArtist,
                section: .now,
                priority: 4,
                source: "media.track",
                track: playing,
                includeInNotifications: false
            ))
        }
        .task(id: pausedSchedule) {
            guard let schedule = pausedSchedule else { return }
            let deadline = schedule.anchor.addingTimeInterval(TimeInterval(schedule.minutes * 60))
            let remaining = deadline.timeIntervalSinceNow
            if remaining > 0 {
                try? await Task.sleep(for: .seconds(remaining + 0.1))
            }
            guard !Task.isCancelled else { return }
            pausedCheckNow = Date()
        }
        .preferredColorScheme(skin.scheme)
        .onDrop(of: [.fileURL, .url, .image, .text], isTargeted: $dragTarget) { providers in
            guard hub.shelf.accept(providers) else { return false }
            surface.open(.files)
            return true
        }
    }

    @ViewBuilder
    private func idleView(
        active: UnifiedPlayer?,
        activeCountdown: ActiveMeetingCountdown?,
        showMusic: Bool,
        indicator: MusicIndicator,
        musicHeight: CGFloat
    ) -> some View {
        let surface = hub.surface
        let idleShape = NotchShape(
            topCornerRadius: NotchShape.closedEarFillet,
            bottomCornerRadius: min(14, notchSkin.radius)
        )
        Group {
            if let activeCountdown {
                MeetingCountdownNotch(countdown: activeCountdown, skin: notchSkin, gap: surface.cameraWidth)
                    .frame(height: musicHeight)
                    .padding(.horizontal, NotchShape.closedEarFillet)
                    .background { notchShellFill(notchSkin, shape: idleShape) }
                    .overlay { notchShellBorder(notchSkin, shape: idleShape) }
                    .clipShape(idleShape)
            } else if let active, showMusic {
                MusicNotch(player: active, skin: notchSkin, indicator: indicator, gap: surface.cameraWidth)
                    .frame(height: musicHeight)
                    .padding(.horizontal, NotchShape.closedEarFillet)
                    .background {
                        if indicator != .islands {
                            notchShellFill(notchSkin, shape: idleShape)
                        }
                    }
                    .overlay {
                        if indicator != .islands {
                            notchShellBorder(notchSkin, shape: idleShape)
                        }
                    }
                    .clipShape(indicator == .islands ? AnyShape(Rectangle()) : AnyShape(idleShape))
            } else {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture { surface.open(.now) }
                    .accessibilityLabel("Открыть Notch")
            }
        }
    }

    @ViewBuilder
    private func cardView(
        event: Activity,
        active: UnifiedPlayer?,
        effectiveHUDStyle: HUDStyle
    ) -> some View {
        let surface = hub.surface
        if let hud = event.hud {
            let hudSkin = notchSkin.isLight ? Skin.obsidian : notchSkin
            let hudShape = NotchShape(
                topCornerRadius: NotchShape.closedEarFillet,
                bottomCornerRadius: min(14, hudSkin.radius)
            )
            switch effectiveHUDStyle {
            case .inline:
                Button { surface.open(event.section) } label: {
                    LevelRow(
                        hud: hud,
                        example: .inline,
                        cameraWidth: surface.cameraWidth,
                        inset: surface.screenInset
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, NotchShape.closedEarFillet)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .notchShell(hudSkin, shape: hudShape)

            case .pill:
                Button { surface.open(event.section) } label: {
                    LevelRow(hud: hud, example: .pill)
                        .frame(width: 216, height: 34)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .styled(.obsidian)
                .background {
                    ZStack {
                        Capsule().fill(.ultraThinMaterial)
                        Capsule().fill(Color(red: 10.0 / 255, green: 12.0 / 255, blue: 18.0 / 255).opacity(0.84))
                    }
                }
                .overlay {
                    Capsule()
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(0.32), radius: 10, y: 4)

            case .bottomBar:
                VStack(spacing: 0) {
                    Color.clear.frame(height: max(surface.screenInset, 28))
                    Button { surface.open(event.section) } label: {
                        LevelRow(hud: hud, example: .bottomBar)
                            .frame(maxWidth: .infinity)
                            .frame(height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, NotchShape.closedEarFillet)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .notchShell(hudSkin, shape: hudShape)
            }
        } else {
            let cardShape = NotchShape(
                topCornerRadius: NotchShape.closedEarFillet,
                bottomCornerRadius: min(20, notchSkin.radius)
            )
            VStack(spacing: 0) {
                Color.clear.frame(height: surface.screenInset)
                Group {
                    if let active, event.track == TrackIdentity(active) {
                        PlaybackCard(player: active).padding(.horizontal, 18)
                    } else {
                        Button { surface.open(event.section) } label: {
                            ActivityRow(event: event).padding(.horizontal, 18)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(height: 64)
            }
            .padding(.horizontal, NotchShape.closedEarFillet)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .notchShell(notchSkin, shape: cardShape)
        }
    }
}

private extension View {
    func notchShell(_ skin: Skin, shape: NotchShape) -> some View {
        styled(skin)
            .background { notchShellFill(skin, shape: shape) }
            .overlay { notchShellBorder(skin, shape: shape) }
            .clipShape(shape)
    }
}

@ViewBuilder
private func notchShellFill(_ skin: Skin, shape: NotchShape) -> some View {
    ZStack {
        if skin.isGlass || skin.isLightModern {
            shape.fill(.ultraThinMaterial)
        }
        shape.fill(skin.fill)
    }
}

@ViewBuilder
private func notchShellBorder(_ skin: Skin, shape: NotchShape) -> some View {
    if skin.usesNotchShell {
        shape.stroke(skin.cardBorder, lineWidth: 1.5).allowsHitTesting(false)
    } else if [.neon, .pop, .paper, .contour].contains(skin) {
        shape.stroke(
            skin == .pop ? skin.text : skin.accent.opacity(0.8),
            lineWidth: skin == .pop ? 2 : 1.5
        ).allowsHitTesting(false)
    }
}

struct ActivityRow: View {
    let event: Activity
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: event.symbol)
                .font(.title3)
                .foregroundStyle(.mint)
                .frame(width: 34, height: 34)
                .background(.mint.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(event.title).fontWeight(.semibold).lineLimit(1)
                if !event.detail.isEmpty {
                    Text(event.detail).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}

struct WorkspaceView: View {
    @Environment(Hub.self) private var hub
    @AppStorage("style.hub") private var skin = Skin.obsidian
    @State private var showCustomizer = false

    private static let primaryTabs: [SectionID] = [.now, .files, .agents, .day, .capture]

    private var surface: Surface { hub.surface }

    private var agentNeedsAttention: Bool {
        hub.agents.sessions.values.contains { $0.contains { $0.chat.needsInput } }
            || hub.hooks.items.contains { $0.request.current }
    }

    var body: some View {
        let topBarHeight = max(surface.screenInset, 34)
        VStack(spacing: 0) {
            topBar(height: topBarHeight)
            if surface.section == .now {
                DashboardView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    pageContent
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                        .padding(.bottom, 16)
                }
                .scrollIndicators(.never)
                .id(surface.section)
            }
        }
        .overlay(alignment: .bottom) {
            statusOverlay
        }
    }

    private func topBar(height: CGFloat) -> some View {
        HStack(spacing: 0) {
            leftTabs
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 14)

            cameraSlot(height: height)
                .frame(width: surface.cameraWidth, height: height)

            rightActions
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 14)
        }
        .frame(height: height)
        .buttonStyle(.plain)
    }

    private var leftTabs: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                ForEach(Self.primaryTabs) { page in
                    tabPill(page, showTitle: true)
                }
            }

            HStack(spacing: 4) {
                ForEach(Self.primaryTabs) { page in
                    tabPill(page, showTitle: page == surface.section)
                }
            }

            HStack(spacing: 3) {
                ForEach(Self.primaryTabs) { page in
                    tabPill(page, showTitle: false)
                }
            }

            Menu {
                ForEach(Self.primaryTabs) { page in
                    Button {
                        surface.open(page)
                    } label: {
                        Label(page.tabTitle, systemImage: page.symbol)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: surface.section.symbol)
                        .font(.system(size: 11, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                }
                .foregroundStyle(skin.text)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(skin.subtleFill, in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private func tabPill(_ page: SectionID, showTitle: Bool) -> some View {
        let selected = page == surface.section
        let showBadge = page == .agents && agentNeedsAttention
        return Button {
            surface.open(page)
        } label: {
            HStack(spacing: 4) {
                if !showTitle {
                    Image(systemName: page.symbol)
                        .font(.system(size: 11, weight: .medium))
                } else {
                    Text(page.tabTitle)
                        .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                }
                if showBadge {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                }
            }
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, showTitle ? 9 : 7)
            .frame(height: 24)
            .background {
                ZStack {
                    Capsule().fill(selected ? skin.accent.opacity(0.18) : skin.subtleFill.opacity(0.6))
                    if selected {
                        Capsule().strokeBorder(skin.accent.opacity(0.5), lineWidth: 1)
                    }
                }
            }
            .clipShape(Capsule())
            .foregroundStyle(selected ? skin.accent : skin.text.opacity(0.76))
            .contentShape(Capsule())
        }
        .help(page.tabTitle)
        .accessibilityLabel(page.tabTitle)
    }

    @ViewBuilder
    private func cameraSlot(height: CGFloat) -> some View {
        ZStack(alignment: .top) {
            Color.clear
            if skin.isLight && surface.screenInset > 0 {
                UnevenRoundedRectangle(
                    bottomLeadingRadius: 12,
                    bottomTrailingRadius: 12
                )
                .fill(Color.black)
                .frame(width: surface.cameraWidth, height: max(surface.screenInset, 30))
            }
        }
        .frame(width: surface.cameraWidth, height: height)
        .contentShape(Rectangle())
    }

    private var rightActions: some View {
        HStack(spacing: 4) {
            Button {
                showCustomizer.toggle()
            } label: {
                let gridColor = showCustomizer ? skin.accent : skin.text.opacity(0.8)
                VStack(spacing: 1.75) {
                    ForEach(0..<2, id: \.self) { _ in
                        HStack(spacing: 1.75) {
                            ForEach(0..<2, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 1.3, style: .continuous)
                                    .stroke(gridColor, lineWidth: 1.25)
                                    .frame(width: 4.5, height: 4.5)
                            }
                        }
                    }
                }
                .frame(width: 26, height: 24)
                .background(showCustomizer ? skin.accent.opacity(0.18) : skin.subtleFill.opacity(0.6), in: Capsule())
                .clipShape(Capsule())
                .contentShape(Capsule())
            }
            .help("Настроить колонки")
            .accessibilityLabel("Настроить колонки")

            Button {
                hub.openSettings()
            } label: {
                let isSettings = surface.section == .settings
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSettings ? skin.accent : skin.text.opacity(0.8))
                    .frame(width: 26, height: 24)
                    .background(isSettings ? skin.accent.opacity(0.18) : skin.subtleFill.opacity(0.6), in: Capsule())
                    .clipShape(Capsule())
                    .contentShape(Capsule())
            }
            .help("Настройки (⌘,)")
            .accessibilityLabel("Настройки")

            Button {
                surface.dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(skin.text.opacity(0.75))
                    .frame(width: 26, height: 24)
                    .background(skin.subtleFill.opacity(0.6), in: Capsule())
                    .clipShape(Capsule())
                    .contentShape(Capsule())
            }
            .help("Закрыть")
            .accessibilityLabel("Закрыть")
        }
        .background {
            CustomizerPopoverBridge(
                isPresented: $showCustomizer,
                anchorRect: CGRect(x: 0, y: 0, width: 26, height: 24),
                skin: skin,
                hub: hub
            )
        }
    }

    @ViewBuilder
    private var statusOverlay: some View {
        if let hud = surface.inlineHUD {
            LevelRow(hud: hud, example: .pill)
                .frame(width: 216, height: 34)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(skin.cardBorder, lineWidth: 1))
                .padding(.bottom, 8)
                .allowsHitTesting(false)
        } else if let banner = surface.banner {
            Text(banner)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .foregroundStyle(skin.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(skin.backgroundColor.opacity(0.92), in: Capsule())
                .overlay(Capsule().strokeBorder(skin.cardBorder, lineWidth: 1))
                .padding(.bottom, 8)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch hub.surface.section {
        case .now: DashboardView()
        case .files: ShelfView()
        case .agents: AgentsView()
        case .day: DayView()
        case .capture: CaptureView()
        case .inbox: InboxView()
        case .settings: PreferencesView()
        }
    }
}

private final class FlippedAnchorView: NSView {
    override var isFlipped: Bool { true }
}

private struct CustomizerPopoverBridge: NSViewRepresentable {
    @Binding var isPresented: Bool
    let anchorRect: CGRect
    let skin: Skin
    let hub: Hub

    func makeCoordinator() -> Coordinator {
        Coordinator(isPresented: $isPresented)
    }

    func makeNSView(context: Context) -> FlippedAnchorView {
        FlippedAnchorView(frame: .zero)
    }

    func updateNSView(_ nsView: FlippedAnchorView, context: Context) {
        context.coordinator.isPresented = $isPresented
        if isPresented {
            context.coordinator.present(from: nsView, rect: anchorRect, skin: skin, hub: hub)
        } else {
            context.coordinator.dismiss()
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSPopoverDelegate {
        var isPresented: Binding<Bool>
        private var popover: NSPopover?

        init(isPresented: Binding<Bool>) {
            self.isPresented = isPresented
        }

        func present(from view: NSView, rect: CGRect, skin: Skin, hub: Hub) {
            guard popover?.isShown != true, view.window != nil else { return }
            let controller = NSHostingController(
                rootView: DashboardCustomizerPopover()
                    .environment(hub)
                    .preferredColorScheme(skin.scheme)
            )
            let popover = NSPopover()
            popover.behavior = .transient
            popover.appearance = NSAppearance(named: skin.isLight ? .aqua : .darkAqua)
            popover.delegate = self
            popover.contentViewController = controller
            self.popover = popover
            let targetRect = rect.isEmpty ? view.bounds : rect
            popover.show(relativeTo: targetRect, of: view, preferredEdge: .maxY)
        }

        func dismiss() {
            if let popover, popover.isShown {
                popover.performClose(nil)
            }
        }

        func popoverDidClose(_ notification: Notification) {
            popover = nil
            if isPresented.wrappedValue {
                isPresented.wrappedValue = false
            }
        }
    }
}

struct InboxView: View {
    @State private var filter: Channel?
    @Environment(Hub.self) private var hub
    var body: some View {
        let surface = hub.surface
        let filteredHistory = surface.history.history.filter { item in
            hub.dashboard.showsInNotifications(item) && (filter == nil || item.channel == filter)
        }
        VStack(spacing: 12) {
            if filteredHistory.isEmpty {
                ContentUnavailableView("Новых событий нет", systemImage: "bell")
            } else {
                HStack {
                    Picker("Источник", selection: $filter) {
                        Text("Все события").tag(Channel?.none)
                        ForEach(Channel.allCases) { Text($0.label).tag(Optional($0)) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 210)
                    Spacer()
                    Button("Очистить") { surface.clearHistory() }
                }
                ForEach(filteredHistory) { item in
                    HStack {
                        Button {
                            if item.section == .inbox { surface.history.remove(item) }
                            else { surface.open(item.section) }
                        } label: { ActivityRow(event: item) }
                            .buttonStyle(.plain)
                        Menu {
                            Button("Добавить в черновик") { hub.captureText(item.title + "\n" + item.detail) }
                            Button("Напомнить через 10 минут") { surface.snooze(item) }
                            Button("Убрать") { surface.history.remove(item) }
                        } label: { Image(systemName: "ellipsis") }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                    }
                }
            }
        }
    }
}
