import AppKit

/// The only private API exception. Never bind these functions for external panels.
@MainActor final class BuiltInBrightness {
    private typealias Read = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Write = @convention(c) (UInt32, Float) -> Int32
    private let get: Read
    private let set: Write

    static let shared = BuiltInBrightness()

    private init?() {
        // Keep the library loaded for the lifetime of the process.
        guard let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
                                   RTLD_LAZY | RTLD_LOCAL),
              let reader = dlsym(library, "DisplayServicesGetBrightness"),
              let writer = dlsym(library, "DisplayServicesSetBrightness") else { return nil }
        get = unsafeBitCast(reader, to: Read.self)
        set = unsafeBitCast(writer, to: Write.self)
    }

    func read(_ id: CGDirectDisplayID) -> Double? {
        guard CGDisplayIsBuiltin(id) != 0, CGDisplayIsActive(id) != 0 else { return nil }
        var level: Float = 0
        guard get(id, &level) == 0, (0...1).contains(level) else { return nil }
        return Double(level)
    }

    func write(_ value: Double, to id: CGDirectDisplayID) -> Bool {
        guard value.isFinite, read(id) != nil else { return false }
        return set(id, Float(min(1, max(0, value)))) == 0
    }
}
