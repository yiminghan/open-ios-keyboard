import CoreImage
import CoreImage.CIFilterBuiltins
import KeyboardCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import Vision

struct StickerStudioView: View {
    private struct PendingSticker: Identifiable {
        let id = UUID()
        let pngData: Data
        let usedSubjectCutout: Bool
    }

    @State private var records: [CustomStickerRecord] = []
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var pendingSticker: PendingSticker?
    @State private var previewRecord: CustomStickerRecord?
    @State private var isEditing = false
    @State private var isProcessing = false
    @State private var statusBanner: String?
    @State private var errorMessage: String?

    private let store = StickerStore.shared()
    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerControls

                if let statusBanner {
                    Label(statusBanner, systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.green)
                        .padding(.horizontal)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal)
                }

                if !store.isAvailable {
                    ContentUnavailableView(
                        "Storage Unavailable",
                        systemImage: "exclamationmark.triangle",
                        description: Text("Shared sticker storage could not be opened right now.")
                    )
                    .padding(.top, 20)
                } else if records.isEmpty {
                    ContentUnavailableView(
                        "No Photo Stickers Yet",
                        systemImage: "sparkles.rectangle.stack",
                        description: Text("Pick a photo above to make your first sticker. Built-in emoji stickers are already ready on your keyboard.")
                    )
                    .padding(.top, 20)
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
        .toolbar {
            if !records.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isEditing ? "Done" : "Edit") {
                        withAnimation(.snappy(duration: 0.2)) {
                            isEditing.toggle()
                        }
                    }
                }
            }
        }
        .onAppear { reload() }
        .onChange(of: selectedPhoto) { _, newItem in
            guard let newItem else { return }
            Task { await prepareSticker(from: newItem) }
        }
        .sheet(item: $pendingSticker) { pending in
            PendingStickerSheet(
                pngData: pending.pngData,
                usedSubjectCutout: pending.usedSubjectCutout,
                onSave: { savePendingSticker(pending) },
                onCancel: { pendingSticker = nil }
            )
            .presentationDetents([.medium])
        }
        .sheet(item: $previewRecord) { record in
            StickerDetailSheet(
                pngData: store.pngData(for: record),
                onCopy: {
                    copySticker(record)
                },
                onDelete: {
                    previewRecord = nil
                    deleteSticker(record)
                }
            )
            .presentationDetents([.medium])
        }
    }

    private var headerControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            PhotosPicker(selection: $selectedPhoto, matching: .images) {
                HStack {
                    if isProcessing {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "plus.circle.fill")
                    }
                    Text(isProcessing ? "Preparing Sticker…" : "Create Sticker from Photo")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isProcessing || !store.isAvailable)

            Text("Open Emoji → Stickers on your keyboard and tap any sticker to copy and paste it into a chat.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private func stickerCell(_ record: CustomStickerRecord) -> some View {
        ZStack(alignment: .topTrailing) {
            Button {
                if isEditing {
                    deleteSticker(record)
                } else {
                    previewRecord = record
                }
            } label: {
                Group {
                    if let data = store.pngData(for: record), let uiImage = UIImage(data: data) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFit()
                            .padding(8)
                    } else {
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(height: 100)
                .frame(maxWidth: .infinity)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isEditing ? "Delete sticker" : "Sticker preview")
            .contextMenu {
                Button {
                    copySticker(record)
                } label: {
                    Label("Copy Sticker", systemImage: "doc.on.doc")
                }
                Button(role: .destructive) {
                    deleteSticker(record)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }

            if isEditing {
                Button {
                    deleteSticker(record)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 24))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .red)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .offset(x: 8, y: -8)
                .accessibilityLabel("Delete sticker")
            }
        }
    }

    private func reload() {
        records = store.list()
        if records.isEmpty {
            isEditing = false
        }
    }

    private func deleteSticker(_ record: CustomStickerRecord) {
        store.delete(id: record.id)
        reload()
        notifySettingsChanged()
    }

    private func copySticker(_ record: CustomStickerRecord) {
        guard let data = store.pngData(for: record) else { return }
        UIPasteboard.general.setData(data, forPasteboardType: UTType.png.identifier)
        showStatus("Copied! Paste into any chat.")
    }

    private func prepareSticker(from item: PhotosPickerItem) async {
        isProcessing = true
        errorMessage = nil
        statusBanner = nil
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
            let result = await Task.detached(priority: .userInitiated) {
                PhotoStickerCreator.createSticker(from: sourceImage)
            }.value
            guard let result else {
                errorMessage = "Could not create a sticker from that photo."
                return
            }
            pendingSticker = PendingSticker(
                pngData: result.pngData,
                usedSubjectCutout: result.usedSubjectCutout
            )
        } catch {
            errorMessage = "Could not load the selected photo."
        }
    }

    private func savePendingSticker(_ pending: PendingSticker) {
        do {
            try store.save(pngData: pending.pngData)
            pendingSticker = nil
            reload()
            notifySettingsChanged()
            showStatus("Saved! Find it under Emoji → Stickers on your keyboard.")
        } catch {
            pendingSticker = nil
            errorMessage = "Could not save your sticker. Please try again."
        }
    }

    private func showStatus(_ message: String) {
        statusBanner = message
        Task {
            try? await Task.sleep(for: .seconds(3.5))
            if statusBanner == message {
                statusBanner = nil
            }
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

private struct PendingStickerSheet: View {
    let pngData: Data
    let usedSubjectCutout: Bool
    let onSave: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Spacer(minLength: 4)

                if let uiImage = UIImage(data: pngData) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 210, maxHeight: 210)
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                }

                if !usedSubjectCutout {
                    Text("Couldn't separate a single subject, so a rounded sticker was created instead.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }

                Spacer(minLength: 4)

                Button {
                    onSave()
                } label: {
                    Text("Save Sticker")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(20)
            .navigationTitle("Preview Sticker")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
        }
    }
}

private struct StickerDetailSheet: View {
    let pngData: Data?
    let onCopy: () -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    @State private var showingDeleteConfirmation = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Spacer(minLength: 4)

                if let pngData, let uiImage = UIImage(data: pngData) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 210, maxHeight: 210)
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                }

                Spacer(minLength: 4)

                VStack(spacing: 10) {
                    Button {
                        onCopy()
                        copied = true
                    } label: {
                        Label(copied ? "Copied!" : "Copy Sticker", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    Button(role: .destructive) {
                        showingDeleteConfirmation = true
                    } label: {
                        Text("Delete Sticker")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(20)
            .navigationTitle("Sticker")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog(
                "Delete this sticker?",
                isPresented: $showingDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete Sticker", role: .destructive, action: onDelete)
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}

private enum PhotoStickerCreator {
    struct Result: Sendable {
        let pngData: Data
        let usedSubjectCutout: Bool
    }

    static func createSticker(from source: UIImage, maxDimension: CGFloat = 420) -> Result? {
        let normalized = normalizeOrientation(source, maxDimension: 1024)
        let lifted = liftSubject(from: normalized)
        let subject = lifted ?? roundedCropFallback(from: normalized)
        let usedSubjectCutout = lifted != nil
        guard let sticker = addDieCutBorderAndShadow(to: subject, maxDimension: maxDimension),
              let data = sticker.pngData() ?? subject.pngData()
        else {
            return nil
        }
        return Result(pngData: data, usedSubjectCutout: usedSubjectCutout)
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
