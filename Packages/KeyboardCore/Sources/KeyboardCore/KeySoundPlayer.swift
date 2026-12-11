#if canImport(AVFAudio)
import AVFAudio
import AudioToolbox
import Foundation

/// Plays recorded mechanical key sounds with low latency. Safe to call from any thread; audio work runs on a private queue.
public final class KeySoundPlayer: @unchecked Sendable {
    private struct Slot: Hashable {
        var stroke: KeySoundStroke
        var keyClass: KeySoundKeyClass
    }

    private static let voiceCount = 8

    private let queue = DispatchQueue(label: "org.openkeyboard.KeySoundPlayer", qos: .userInteractive)
    private let format = AVAudioFormat(standardFormatWithSampleRate: KeySoundBank.sampleRate, channels: 1)!
    private var engine: AVAudioEngine?
    private var voices: [AVAudioPlayerNode] = []
    private var nextVoice = 0
    private var sound = KeySound.off
    private var volume = Float(KeyboardSettings.defaultKeySoundVolume)
    private var buffers: [Slot: [AVAudioPCMBuffer]] = [:]
    private var lastVariant: [Slot: Int] = [:]
    private var isActive = false
    /// Set when the engine cannot run, as in some extension hosts; system sounds take over until the next activation.
    private var usesSystemSounds = false
    private var systemSounds: [Slot: [SystemSoundID]] = [:]

    public init() {}

    deinit {
        systemSounds.values.joined().forEach { AudioServicesDisposeSystemSoundID($0) }
    }

    public func configure(sound: KeySound, volume: Double) {
        queue.async { [self] in
            let volume = Float(min(max(volume, 0), 1))
            let volumeChanged = volume != self.volume
            self.volume = volume
            engine?.mainMixerNode.outputVolume = volume
            if volumeChanged || sound != self.sound {
                disposeSystemSounds()
            }
            guard sound != self.sound else { return }
            self.sound = sound
            buffers = makeBuffers(for: sound)
            lastVariant = [:]
            if sound == .off {
                engine?.stop()
            } else if isActive {
                startIfNeeded()
            }
        }
    }

    /// Starts the audio engine ahead of the first key press so it plays without delay.
    public func activate() {
        queue.async { [self] in
            isActive = true
            usesSystemSounds = false
            if sound != .off {
                startIfNeeded()
            }
        }
    }

    /// Releases the audio hardware while the keyboard is off screen.
    public func deactivate() {
        queue.async { [self] in
            isActive = false
            engine?.stop()
        }
    }

    public func play(_ stroke: KeySoundStroke, keyClass: KeySoundKeyClass = .regular) {
        queue.async { [self] in
            let slot = Slot(stroke: stroke, keyClass: keyClass)
            guard isActive, let variants = buffers[slot], !variants.isEmpty else { return }
            var variant = Int.random(in: 0..<variants.count)
            if variants.count > 1, variant == lastVariant[slot] {
                variant = (variant + 1) % variants.count
            }
            lastVariant[slot] = variant

            guard startIfNeeded() else {
                if let sounds = systemSounds(for: slot), sounds.indices.contains(variant) {
                    AudioServicesPlaySystemSound(sounds[variant])
                }
                return
            }
            let voice = voices[nextVoice]
            nextVoice = (nextVoice + 1) % voices.count
            voice.volume = Float.random(in: 0.90...1.0)
            voice.scheduleBuffer(variants[variant], at: nil, options: .interrupts)
            if !voice.isPlaying {
                voice.play()
            }
        }
    }

    private func makeBuffers(for sound: KeySound) -> [Slot: [AVAudioPCMBuffer]] {
        guard sound != .off else { return [:] }
        let bank = KeySoundBank(sound: sound)
        var buffers: [Slot: [AVAudioPCMBuffer]] = [:]
        for stroke in KeySoundStroke.allCases {
            for keyClass in KeySoundKeyClass.allCases {
                let count = bank.variantCount(stroke: stroke, keyClass: keyClass)
                buffers[Slot(stroke: stroke, keyClass: keyClass)] = (0..<count).compactMap { variant in
                    let samples = bank.samples(stroke: stroke, keyClass: keyClass, variant: variant)
                    guard !samples.isEmpty,
                          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
                          let channel = buffer.floatChannelData?[0] else { return nil }
                    samples.withUnsafeBufferPointer { source in
                        channel.update(from: source.baseAddress!, count: samples.count)
                    }
                    buffer.frameLength = AVAudioFrameCount(samples.count)
                    return buffer
                }
            }
        }
        return buffers
    }

    /// The engine stops by itself on route changes and interruptions, so every play re-checks it.
    @discardableResult
    private func startIfNeeded() -> Bool {
        guard !usesSystemSounds else { return false }
        let engine = self.engine ?? makeEngine()
        if engine.isRunning { return true }
        do {
            #if os(iOS)
            // Ambient audio mixes with the host app's playback and follows the silent switch, like system key clicks.
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient, options: [.mixWithOthers])
            try? session.setPreferredIOBufferDuration(0.005)
            try session.setActive(true)
            #endif
            engine.prepare()
            try engine.start()
        } catch {
            engine.stop()
            usesSystemSounds = true
            return false
        }
        return true
    }

    // MARK: - System sound fallback

    /// System sounds have no volume control, so the volume is baked into the files.
    private func systemSounds(for slot: Slot) -> [SystemSoundID]? {
        if systemSounds.isEmpty {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("KeySounds", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for (slot, variants) in buffers {
                systemSounds[slot] = variants.enumerated().compactMap { index, buffer in
                    let url = directory.appendingPathComponent("\(slot.stroke.rawValue)-\(slot.keyClass.rawValue)-\(index).wav")
                    guard (try? Self.waveFile(from: buffer, gain: volume).write(to: url)) != nil else { return nil }
                    var identifier = SystemSoundID(0)
                    guard AudioServicesCreateSystemSoundID(url as CFURL, &identifier) == noErr else { return nil }
                    return identifier
                }
            }
        }
        return systemSounds[slot]
    }

    private func disposeSystemSounds() {
        systemSounds.values.joined().forEach { AudioServicesDisposeSystemSoundID($0) }
        systemSounds = [:]
    }

    private static func waveFile(from buffer: AVAudioPCMBuffer, gain: Float) -> Data {
        let count = Int(buffer.frameLength)
        let sampleRate = UInt32(buffer.format.sampleRate)
        var data = Data(capacity: 44 + count * 2)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + count * 2))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(sampleRate)
        append(sampleRate * 2)
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(count * 2))
        if let samples = buffer.floatChannelData?[0] {
            for index in 0..<count {
                append(Int16(max(-1, min(1, samples[index] * gain)) * 32767))
            }
        }
        return data
    }

    private func makeEngine() -> AVAudioEngine {
        let engine = AVAudioEngine()
        voices = (0..<Self.voiceCount).map { _ in
            let voice = AVAudioPlayerNode()
            engine.attach(voice)
            engine.connect(voice, to: engine.mainMixerNode, format: format)
            return voice
        }
        engine.mainMixerNode.outputVolume = volume
        self.engine = engine
        return engine
    }
}
#endif
