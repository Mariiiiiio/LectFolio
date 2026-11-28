import Foundation

/// How far the loud microphone buffers sit above the quiet ones over the last half minute.
/// Speech into a nearby microphone towers over the room noise between words. Across a room it does not.
public struct InputContrast {
    public enum Pickup { case close, far }

    /// Seconds of audio judged at a time.
    public static let span = 30.0
    /// Below this the half minute held no speech worth judging.
    public static let speechAbove = 8.0
    /// On AMI dev windows 96% of headset audio and 1% of table-microphone audio read at or above this.
    /// Recalibrate against a recording from the real room and microphone.
    public static let closeAbove = 20.0

    private var buffers: [(seconds: Double, decibels: Double)] = []
    private var held = 0.0

    public init() {}

    public mutating func add(meanSquare: Double, seconds: Double) {
        guard seconds > 0 else { return }
        buffers.append((seconds, 10 * log10(max(meanSquare, 1e-12))))
        held += seconds
        while let oldest = buffers.first, held - oldest.seconds >= Self.span {
            held -= oldest.seconds
            buffers.removeFirst()
        }
    }

    /// The 95th percentile buffer level minus the 10th, once a full span has been heard.
    public var decibels: Double? {
        guard held >= Self.span else { return nil }
        let levels = buffers.map(\.decibels).sorted()
        return levels[levels.count * 95 / 100] - levels[levels.count / 10]
    }

    public var pickup: Pickup? {
        guard let decibels, decibels >= Self.speechAbove else { return nil }
        return decibels >= Self.closeAbove ? .close : .far
    }
}
