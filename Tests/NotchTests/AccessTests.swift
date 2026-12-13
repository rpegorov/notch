import Testing
@testable import Notch

@Test func permissionCheckDistinguishesConsentFromDenial() {
    #expect(AccessReport.automationStatus(-1744) == .needsConsent)
    #expect(AccessReport.automationStatus(-1743) == .denied)
    #expect(AccessReport.automationStatus(0) == .granted)
    #expect(AccessReport.automationStatus(-600) == .notRunning)
    #expect(AccessReport.automationStatus(-1712) == .unknown)
}
