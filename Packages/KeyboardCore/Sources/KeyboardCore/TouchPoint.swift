import Foundation

/// A touch coordinate normalized into layout key-grid units, independent of screen size and orientation.
public struct TouchPoint: Equatable, Hashable, Sendable {
    /// Horizontal position in layout key-grid units (e.g. `0.5` is the center of `q` on English QWERTY).
    public var x: Double
    /// Vertical position in layout key-grid units (e.g. `0.5` is row 0 center, `1.5` is row 1 center).
    public var y: Double
    /// Vertical-to-horizontal key pitch ratio (`unitHeight / unitWidth`).
    /// Portrait keys are taller than wide (~1.35); landscape keys are wider than tall (~0.52).
    /// Defaults to `1.0` when layout aspect ratio is unknown.
    public var keyAspectRatio: Double

    public init(x: Double, y: Double, keyAspectRatio: Double = 1.0) {
        self.x = x
        self.y = y
        self.keyAspectRatio = keyAspectRatio
    }
}
