import os

enum Signposts {
    private static let signposter = OSSignposter(subsystem: "com.ryanahmed.Regalia", category: "perf")
    static func mark(_ name: StaticString) { signposter.emitEvent(name) }
}
