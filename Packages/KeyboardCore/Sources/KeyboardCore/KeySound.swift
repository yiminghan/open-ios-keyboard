import Foundation

/// Mechanical switch sound played while typing.
public enum KeySound: String, CaseIterable, Hashable, Sendable {
    public enum Category: Hashable, Sendable {
        case subtle
        case creamy
        case classic
    }

    case off
    case softFoam
    case softPebble
    case softThock
    case softPillow
    case creamy
    case nkCream
    case oreo
    case alpaca
    case crystalPurple
    case linear
    case tactile
    case clicky
    case silent

    public var displayName: String {
        switch self {
        case .off: "Off"
        case .softFoam: "Soft Foam Cream"
        case .softPebble: "Soft Pebble"
        case .softThock: "Muted Thock"
        case .softPillow: "Pillow Silent"
        case .creamy: "Holy Panda"
        case .nkCream: "NovelKeys Cream"
        case .oreo: "Everglide Oreo"
        case .alpaca: "JWK Alpaca"
        case .crystalPurple: "EG Crystal Purple"
        case .linear: "Gateron Black Ink"
        case .tactile: "Cherry MX Brown"
        case .clicky: "Kailh Box Navy"
        case .silent: "Topre Silent"
        }
    }

    public var summary: String {
        switch self {
        case .off: "No key sounds"
        case .softFoam: "Warm, foam-damped buttery thock"
        case .softPebble: "Gentle, muted raindrop pebble tap"
        case .softThock: "Rounded, soft dampened wood thock"
        case .softPillow: "Whisper-quiet cushioned thump"
        case .creamy: "Nutty, marbly tactile thock"
        case .nkCream: "Deep, buttery POM marble pop"
        case .oreo: "Pebbly, nutty creamy thock"
        case .alpaca: "Silky, buttery lubed linear"
        case .crystalPurple: "Glassy, crisp nutty pop"
        case .linear: "Smooth, deep lubed linear"
        case .tactile: "Classic tactile brown clack"
        case .clicky: "Crisp, heavy clickbar click"
        case .silent: "Soft, dampened silent thock"
        }
    }

    public var category: Category? {
        switch self {
        case .off: nil
        case .softFoam, .softPebble, .softThock, .softPillow: .subtle
        case .nkCream, .oreo, .creamy, .alpaca, .crystalPurple: .creamy
        case .linear, .tactile, .clicky, .silent: .classic
        }
    }

    /// Subtle single-tap packs omit key-up releases to avoid double-click chatter on a touchscreen.
    public var hasReleaseSound: Bool {
        switch self {
        case .off, .softFoam, .softPebble, .softThock, .softPillow: false
        case .creamy, .nkCream, .oreo, .alpaca, .crystalPurple, .linear, .tactile, .clicky, .silent: true
        }
    }
}

public enum KeySoundStroke: String, Hashable, Sendable, CaseIterable {
    case down
    case up
}

/// Key type mapped to dedicated switch recordings (letters, space bar, return, backspace, and other modifiers).
public enum KeySoundKeyClass: String, Hashable, Sendable, CaseIterable {
    case regular
    case space
    case enter
    case backspace
    case modifier

    public init(_ action: KeyAction) {
        switch action {
        case .character: self = .regular
        case .space: self = .space
        case .return: self = .enter
        case .backspace: self = .backspace
        case .shift, .page, .globe, .emoji, .custom: self = .modifier
        }
    }

    var samplePrefix: String {
        switch self {
        case .regular: "regular"
        case .space: "space"
        case .enter: "enter"
        case .backspace, .modifier: "backspace"
        }
    }
}

/// Loaded PCM samples for one recorded mechanical switch pack.
public struct KeySoundBank: Sendable {
    public static let sampleRate = 44_100.0

    public let sound: KeySound
    private var storage: [Slot: [[Float]]] = [:]

    private struct Slot: Hashable {
        var stroke: KeySoundStroke
        var keyClass: KeySoundKeyClass
    }

    public init(sound: KeySound, bundle: Bundle? = nil) {
        self.sound = sound
        guard sound != .off else { return }

        let resourceBundle = bundle ?? Bundle.module
        let subdirectory = "KeySounds/\(sound.rawValue)"

        var cache: [String: [[Float]]] = [:]
        for stroke in KeySoundStroke.allCases {
            for keyClass in KeySoundKeyClass.allCases {
                let prefix = "\(keyClass.samplePrefix)-\(stroke.rawValue)"
                if let cached = cache[prefix] {
                    storage[Slot(stroke: stroke, keyClass: keyClass)] = cached
                    continue
                }
                let variants = Self.loadVariants(prefix: prefix, subdirectory: subdirectory, bundle: resourceBundle)
                cache[prefix] = variants
                storage[Slot(stroke: stroke, keyClass: keyClass)] = variants
            }
        }
    }

    public func variantCount(stroke: KeySoundStroke, keyClass: KeySoundKeyClass) -> Int {
        storage[Slot(stroke: stroke, keyClass: keyClass)]?.count ?? 0
    }

    public func samples(stroke: KeySoundStroke, keyClass: KeySoundKeyClass, variant: Int) -> [Float] {
        guard let variants = storage[Slot(stroke: stroke, keyClass: keyClass)], !variants.isEmpty else { return [] }
        return variants[((variant % variants.count) + variants.count) % variants.count]
    }

    private static func loadVariants(prefix: String, subdirectory: String, bundle: Bundle) -> [[Float]] {
        var loaded: [[Float]] = []
        var index = 0
        while let url = bundle.url(forResource: "\(prefix)-\(index)", withExtension: "wav", subdirectory: subdirectory),
              let samples = decodePCM16Wave(at: url) {
            loaded.append(samples)
            index += 1
        }
        return loaded
    }

    /// Decodes a mono 16-bit little-endian PCM WAV file into normalized Float samples in -1...1.
    private static func decodePCM16Wave(at url: URL) -> [Float]? {
        guard let data = try? Data(contentsOf: url), data.count >= 44 else { return nil }
        guard String(decoding: data[0..<4], as: UTF8.self) == "RIFF",
              String(decoding: data[8..<12], as: UTF8.self) == "WAVE" else { return nil }

        var offset = 12
        while offset + 8 <= data.count {
            let chunkID = String(decoding: data[offset..<(offset + 4)], as: UTF8.self)
            let chunkSize = Int(readUInt32LE(data, at: offset + 4))
            let bodyStart = offset + 8
            let bodyEnd = min(bodyStart + chunkSize, data.count)
            if chunkID == "data" {
                let sampleCount = (bodyEnd - bodyStart) / 2
                guard sampleCount > 0 else { return nil }
                var samples = [Float](repeating: 0, count: sampleCount)
                data.withUnsafeBytes { raw in
                    let bytes = raw.bindMemory(to: UInt8.self)
                    for i in 0..<sampleCount {
                        let byteOffset = bodyStart + i * 2
                        let lo = UInt16(bytes[byteOffset])
                        let hi = UInt16(bytes[byteOffset + 1])
                        let signed = Int16(bitPattern: lo | (hi << 8))
                        samples[i] = Float(signed) / 32768.0
                    }
                }
                return samples
            }
            offset = bodyStart + chunkSize + (chunkSize & 1)
        }
        return nil
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}
