import CoreGraphics

/// Where a key sits in the keyboard, in points.
public struct KeyFrame: Equatable, Sendable {
    public var key: Key
    /// The area that counts as a press.
    public var touchFrame: CGRect
    /// The area the key is drawn in.
    public var visualFrame: CGRect
}

public enum KeyboardGeometry {
    /// Stretches a layout's grid over `size`. The result has one frame per
    /// key, in the layout's order.
    public static func frames(
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize
    ) -> [KeyFrame] {
        guard let scale = scale(for: layout, in: size) else { return [] }
        return layout.keys.map { placement in
            KeyFrame(
                key: placement.key,
                touchFrame: placement.touchFrame.applying(scale),
                visualFrame: placement.frame.applying(scale)
                    .insetBy(dx: keySpacing.width / 2, dy: keySpacing.height / 2)
            )
        }
    }

    /// Where the list of alternatives goes, drawn like a key in the room the
    /// layout leaves for it. `nil` if the layout leaves none.
    public static func alternativesFrame(
        for layout: KeyboardLayout,
        in size: CGSize,
        keySpacing: CGSize
    ) -> CGRect? {
        guard let frame = layout.alternativesFrame, let scale = scale(for: layout, in: size) else { return nil }
        return frame.applying(scale).insetBy(dx: keySpacing.width / 2, dy: keySpacing.height / 2)
    }

    private static func scale(for layout: KeyboardLayout, in size: CGSize) -> CGAffineTransform? {
        guard layout.columns > 0, layout.rows > 0, size.width > 0, size.height > 0 else { return nil }
        return CGAffineTransform(
            scaleX: size.width / CGFloat(layout.columns),
            y: size.height / CGFloat(layout.rows)
        )
    }
}
