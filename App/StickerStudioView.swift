import CoreImage
import CoreImage.CIFilterBuiltins
import KeyboardCore
import PhotosUI
import SwiftUI
import Vision

struct StickerStudioView: View {
    @State private var records: [CustomStickerRecord] = []
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var isProcessing = false
    @State private var errorMessage: String?

    private let store = StickerStore.shared()
    private let columns = [GridItem(.adaptive(minimum: 92), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 10) {
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        HStack {
                            if isProcessing {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: "plus.circle.fill")
                            }
                            Text(isProcessing ? "Creating Sticker..." : "Create Sticker from Photo")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isProcessing || !store.isAvailable)

                    Text("Lifts the subject out of your photo on-device with a white iOS-style die-cut outline. Tap any sticker in the keyboard's Stickers tab to copy and paste it into chats.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal)

                if records.isEmpty {
                    ContentUnavailableView(
                        "No Custom Stickers Yet",
                        systemImage: "sparkles.rectangle.stack",
                        description: Text("Pick a photo above to make your own die-cut sticker, or use the built-in Emoji stickers right away.")
                    )
                    .padding(.top, 24)
                } else {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(records) { record in
                            stickerCell(record)
                        }
                    }
                    .padding(.horizontal)
                }
            }
            .padding(.vertical)
        }
        .navigationTitle("Stickers")
        .onAppear { reload() }
        .onChange(of: selectedPhoto) { _, newItem in
            guard let newItem else { return }
            Task { await importSticker(from: newItem) }
        }
    }

    @ViewBuilder
    private func stickerCell(_ record: CustomStickerRecord) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let data = store.pngData(for: record), let uiImage = UIImage(data: data) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 96)
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            Button {
                deleteSticker(record)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.black.opacity(0.6))
            }
            .offset(x: 4, y: -4)
            .accessibilityLabel("Delete sticker")
        }
    }

    private func reload() {
        records = store.list()
    }

    private func deleteSticker(_ record: CustomStickerRecord) {
        store.delete(id: record.id)
        reload()
        notifySettingsChanged()
    }

    private func importSticker(from item: PhotosPickerItem) async {
        isProcessing = true
        errorMessage = nil
        defer {
            isProcessing = false
            selectedPhoto = nil
        }
        do {
            guard let rawData = try await item.loadTransferable(type: Data.self),
                  let sourceImage = UIImage(data: rawData)
            else {
                errorMessage = "Could not load the selected photo."
                return
            }
            let pngData = await Task.detached(priority: .userInitiated) {
                PhotoStickerCreator.createStickerPNG(from: sourceImage)
            }.value
            guard let pngData else {
                errorMessage = "Could not create a sticker from that photo."
                return
            }
            try store.save(pngData: pngData)
            reload()
            notifySettingsChanged()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func notifySettingsChanged() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(KeyboardSettings.didChangeNotificationName as CFString),
            nil,
            nil,
            true
        )
    }
}

private enum PhotoStickerCreator {
    /// Lifts the foreground subject with Vision (falling back to a rounded crop) and adds an iOS die-cut white border + shadow.
    static func createStickerPNG(from source: UIImage, maxDimension: CGFloat = 420) -> Data? {
        let normalized = normalizeOrientation(source, maxDimension: 1024)
        let subject = liftSubject(from: normalized) ?? roundedCropFallback(from: normalized)
        guard let sticker = addDieCutBorderAndShadow(to: subject, maxDimension: maxDimension) else {
            return subject.pngData()
        }
        return sticker.pngData()
    }

    private static func liftSubject(from image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            guard let observation = request.results?.first,
                  !observation.allInstances.isEmpty
            else { return nil }
            let maskedBuffer = try observation.generateMaskedImage(
                ofInstances: observation.allInstances,
                from: handler,
                croppedToInstancesExtent: true
            )
            let ciImage = CIImage(cvPixelBuffer: maskedBuffer)
            let context = CIContext()
            guard let outputCG = context.createCGImage(ciImage, from: ciImage.extent) else { return nil }
            return UIImage(cgImage: outputCG)
        } catch {
            return nil
        }
    }

    private static func roundedCropFallback(from image: UIImage) -> UIImage {
        let side = min(image.size.width, image.size.height)
        let target = CGSize(width: side, height: side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: target), cornerRadius: side * 0.22).addClip()
            let drawRect = CGRect(
                x: (side - image.size.width) / 2,
                y: (side - image.size.height) / 2,
                width: image.size.width,
                height: image.size.height
            )
            image.draw(in: drawRect)
        }
    }

    private static func addDieCutBorderAndShadow(to subject: UIImage, maxDimension: CGFloat) -> UIImage? {
        let insetRatio: CGFloat = 0.12
        let innerMax = maxDimension * (1 - insetRatio * 2)
        let scale = min(innerMax / max(1, subject.size.width), innerMax / max(1, subject.size.height))
        let scaledSize = CGSize(width: subject.size.width * scale, height: subject.size.height * scale)
        let canvasSize = CGSize(
            width: ceil(scaledSize.width + maxDimension * insetRatio * 2),
            height: ceil(scaledSize.height + maxDimension * insetRatio * 2)
        )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false

        let padded = UIGraphicsImageRenderer(size: canvasSize, format: format).image { _ in
            let rect = CGRect(
                x: (canvasSize.width - scaledSize.width) / 2,
                y: (canvasSize.height - scaledSize.height) / 2,
                width: scaledSize.width,
                height: scaledSize.height
            )
            subject.draw(in: rect)
        }
        guard let cgImage = padded.cgImage else { return nil }
        let input = CIImage(cgImage: cgImage)

        let whiteFill = CIFilter.colorMatrix()
        whiteFill.inputImage = input
        whiteFill.rVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        whiteFill.gVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        whiteFill.bVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        whiteFill.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        guard let whiteMask = whiteFill.outputImage else { return padded }

        let dilate = CIFilter.morphologyMaximum()
        dilate.inputImage = whiteMask
        dilate.radius = Float(max(8, maxDimension * 0.032))
        guard let outline = dilate.outputImage else { return padded }

        let composite = CIFilter.sourceOverCompositing()
        composite.inputImage = input
        composite.backgroundImage = outline
        let context = CIContext()
        guard let output = composite.outputImage,
              let outlinedCG = context.createCGImage(output, from: input.extent)
        else { return padded }

        let outlined = UIImage(cgImage: outlinedCG)
        return UIGraphicsImageRenderer(size: canvasSize, format: format).image { ctx in
            ctx.cgContext.setShadow(
                offset: CGSize(width: 0, height: maxDimension * 0.015),
                blur: maxDimension * 0.03,
                color: UIColor.black.withAlphaComponent(0.28).cgColor
            )
            outlined.draw(in: CGRect(origin: .zero, size: canvasSize))
        }
    }

    private static func normalizeOrientation(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        let scale = longest > maxDimension ? maxDimension / longest : 1
        let target = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
