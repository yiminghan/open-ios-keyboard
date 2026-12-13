import CoreImage
import CoreImage.CIFilterBuiltins
import KeyboardCore
import UIKit

@MainActor
final class StickerRenderer {
    static let shared = StickerRenderer()

    private let thumbnailCache = NSCache<NSString, UIImage>()
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let store: StickerStore

    init(store: StickerStore = .shared()) {
        self.store = store
        thumbnailCache.countLimit = 96
    }

    func thumbnail(for item: StickerItem, pointSize: CGFloat = 72) -> UIImage? {
        let key = "\(item.id)@\(Int(pointSize))" as NSString
        if let cached = thumbnailCache.object(forKey: key) {
            return cached
        }
        let image: UIImage? = switch item {
        case .custom(let record):
            store.pngData(for: record).flatMap { UIImage(data: $0) }
        case .emojiDieCut(_, let emoji, _):
            renderEmojiDieCut(emoji: emoji, canvasPoints: pointSize, scale: 2)
        }
        if let image {
            thumbnailCache.setObject(image, forKey: key)
        }
        return image
    }

    func pasteboardPNGData(for item: StickerItem) -> Data? {
        switch item {
        case .custom(let record):
            return store.pngData(for: record)
        case .emojiDieCut(_, let emoji, _):
            return renderEmojiDieCut(emoji: emoji, canvasPoints: 180, scale: 2)?.pngData()
        }
    }

    func invalidateCustomCache() {
        thumbnailCache.removeAllObjects()
    }

    private func renderEmojiDieCut(emoji: String, canvasPoints: CGFloat, scale: CGFloat) -> UIImage? {
        let size = CGSize(width: canvasPoints, height: canvasPoints)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false

        // 1. Render raw Apple Color Emoji centered with padding for die-cut border + shadow.
        let rawEmoji = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let fontSize = canvasPoints * 0.64
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: fontSize)]
            let glyphSize = (emoji as NSString).size(withAttributes: attrs)
            let origin = CGPoint(
                x: (size.width - glyphSize.width) / 2,
                y: (size.height - glyphSize.height) / 2
            )
            (emoji as NSString).draw(at: origin, withAttributes: attrs)
        }

        // 2. Dilate the alpha silhouette into a pure-white iOS die-cut sticker outline.
        let borderPixels = max(3, Float(canvasPoints * scale * 0.055))
        guard let outlined = applyDieCutOutline(to: rawEmoji, radiusPixels: borderPixels) else {
            return rawEmoji
        }

        // 3. Composite with a subtle soft drop shadow like iOS Messages stickers.
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            cg.setShadow(
                offset: CGSize(width: 0, height: canvasPoints * 0.025),
                blur: canvasPoints * 0.055,
                color: UIColor.black.withAlphaComponent(0.32).cgColor
            )
            outlined.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private func applyDieCutOutline(to image: UIImage, radiusPixels: Float) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let input = CIImage(cgImage: cgImage)

        // Convert any opaque pixel into pure white while preserving alpha, then dilate alpha with CIMorphologyMaximum.
        let whiteFill = CIFilter.colorMatrix()
        whiteFill.inputImage = input
        whiteFill.rVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        whiteFill.gVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        whiteFill.bVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        whiteFill.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        guard let whiteMask = whiteFill.outputImage else { return nil }

        let dilate = CIFilter.morphologyMaximum()
        dilate.inputImage = whiteMask
        dilate.radius = radiusPixels
        guard let outline = dilate.outputImage else { return nil }

        let composite = CIFilter.sourceOverCompositing()
        composite.inputImage = input
        composite.backgroundImage = outline
        guard let output = composite.outputImage,
              let rendered = ciContext.createCGImage(output, from: input.extent)
        else { return nil }

        return UIImage(cgImage: rendered, scale: image.scale, orientation: .up)
    }
}
