import Testing
@testable import Notch

@Suite struct PanelPolicyTests {
    @Test func autoHideClosesHubAndMiniWhenPointerLeavesFreeSurface() {
        #expect(
            PanelController.autoHideDecision(
                offscreen: false,
                enabled: true,
                mode: .hub,
                pointerInsidePanel: false,
                isEditingText: false,
                hasTransientOverlay: false,
                mouseButtonsPressed: false
            ) == .close
        )
        #expect(
            PanelController.autoHideDecision(
                offscreen: false,
                enabled: true,
                mode: .mini,
                pointerInsidePanel: false,
                isEditingText: false,
                hasTransientOverlay: false,
                mouseButtonsPressed: false
            ) == .close
        )
    }

    @Test func autoHideIgnoresOtherModesDisabledOffscreenInsideAndTextInput() {
        let ignoredModes: [Surface.Mode] = [
            .idle,
            .quick,
            .drop,
            .card(Activity(symbol: "bell", title: "Banner", detail: "", section: .inbox))
        ]
        for mode in ignoredModes {
            #expect(
                PanelController.autoHideDecision(
                    offscreen: false,
                    enabled: true,
                    mode: mode,
                    pointerInsidePanel: false,
                    isEditingText: false,
                    hasTransientOverlay: false,
                    mouseButtonsPressed: false
                ) == .ignore
            )
        }

        #expect(
            PanelController.autoHideDecision(
                offscreen: true,
                enabled: true,
                mode: .hub,
                pointerInsidePanel: false,
                isEditingText: false,
                hasTransientOverlay: false,
                mouseButtonsPressed: false
            ) == .ignore
        )
        #expect(
            PanelController.autoHideDecision(
                offscreen: false,
                enabled: false,
                mode: .hub,
                pointerInsidePanel: false,
                isEditingText: false,
                hasTransientOverlay: false,
                mouseButtonsPressed: false
            ) == .ignore
        )
        #expect(
            PanelController.autoHideDecision(
                offscreen: false,
                enabled: true,
                mode: .hub,
                pointerInsidePanel: true,
                isEditingText: false,
                hasTransientOverlay: false,
                mouseButtonsPressed: false
            ) == .ignore
        )
        #expect(
            PanelController.autoHideDecision(
                offscreen: false,
                enabled: true,
                mode: .hub,
                pointerInsidePanel: false,
                isEditingText: true,
                hasTransientOverlay: false,
                mouseButtonsPressed: false
            ) == .ignore
        )
    }

    @Test func autoHideDefersWhilePopupOrDragIsActive() {
        #expect(
            PanelController.autoHideDecision(
                offscreen: false,
                enabled: true,
                mode: .hub,
                pointerInsidePanel: false,
                isEditingText: false,
                hasTransientOverlay: true,
                mouseButtonsPressed: false
            ) == .deferWhileBusy
        )
        #expect(
            PanelController.autoHideDecision(
                offscreen: false,
                enabled: true,
                mode: .hub,
                pointerInsidePanel: false,
                isEditingText: false,
                hasTransientOverlay: false,
                mouseButtonsPressed: true
            ) == .deferWhileBusy
        )
    }
}
