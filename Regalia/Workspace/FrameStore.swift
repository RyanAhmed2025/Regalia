import AppKit

@MainActor
final class FrameStore {
    static let maxFrames = 2
    static let maxBytes = 150 * 1_048_576
    static let ttl: TimeInterval = 600
    private struct Entry { var frame: CapturedFrame; var lastUsed: Date; let bytes: Int }
    private var frames: [UUID: Entry] = [:]

    @discardableResult
    func put(_ frame: CapturedFrame) -> UUID {
        let id = UUID()
        frames[id] = Entry(frame: frame, lastUsed: Date(), bytes: frame.image.bytesPerRow * frame.image.height)
        trim(keeping: [])
        return id
    }

    func frame(_ id: UUID) -> CapturedFrame? {
        guard var entry = frames[id] else { return nil }
        guard Date().timeIntervalSince(entry.lastUsed) <= Self.ttl else {
            frames[id] = nil
            return nil
        }
        entry.lastUsed = Date(); frames[id] = entry
        return entry.frame
    }

    func remove(_ id: UUID) { frames[id] = nil }

    func trim(keeping protected: Set<UUID>) {
        let now = Date()
        for (id, entry) in frames where !protected.contains(id) && now.timeIntervalSince(entry.lastUsed) > Self.ttl {
            frames[id] = nil
        }
        while frames.count > Self.maxFrames || frames.values.reduce(0, { $0 + $1.bytes }) > Self.maxBytes {
            guard let victim = frames.filter({ !protected.contains($0.key) }).min(by: { $0.value.lastUsed < $1.value.lastUsed })?.key else { break }
            frames[victim] = nil
        }
    }
}
