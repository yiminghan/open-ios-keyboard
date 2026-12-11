import KeyboardCore
import UIKit

final class MachinedSurfaceView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    func shade(_ colors: [UIColor], at stops: [NSNumber], horizontal: Bool = false) {
        guard let gradient = layer as? CAGradientLayer else { return }
        gradient.colors = colors.map(\.cgColor)
        gradient.locations = stops
        gradient.startPoint = horizontal ? CGPoint(x: 0, y: 0.5) : CGPoint(x: 0.5, y: 0)
        gradient.endPoint = horizontal ? CGPoint(x: 1, y: 0.5) : CGPoint(x: 0.5, y: 1)
    }
}

extension ThemeColor {
    var uiColor: UIColor {
        UIColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    func darkened(by amount: Double) -> UIColor {
        UIColor(
            red: max(0, red * (1 - amount)),
            green: max(0, green * (1 - amount)),
            blue: max(0, blue * (1 - amount)),
            alpha: alpha
        )
    }

    func lightened(by amount: Double) -> UIColor {
        UIColor(
            red: min(1, red + (1 - red) * amount),
            green: min(1, green + (1 - green) * amount),
            blue: min(1, blue + (1 - blue) * amount),
            alpha: alpha
        )
    }
}
