import Testing
@testable import KeyboardCore

@Test func offSoundHasNoSamples() {
    let bank = KeySoundBank(sound: .off)
    #expect(bank.variantCount(stroke: .down, keyClass: .regular) == 0)
    #expect(bank.samples(stroke: .down, keyClass: .regular, variant: 0).isEmpty)
}

@Test(arguments: KeySound.allCases.filter { $0 != .off })
func soundBankLoadsShortBoundedSamples(sound: KeySound) {
    let bank = KeySoundBank(sound: sound)
    #expect(bank.variantCount(stroke: .down, keyClass: .regular) == 5)
    for stroke in KeySoundStroke.allCases {
        for keyClass in KeySoundKeyClass.allCases {
            let count = bank.variantCount(stroke: stroke, keyClass: keyClass)
            if stroke == .up && !sound.hasReleaseSound {
                #expect(count == 0)
                continue
            }
            #expect(count >= 1)
            for variant in 0..<count {
                let samples = bank.samples(stroke: stroke, keyClass: keyClass, variant: variant)
                #expect(!samples.isEmpty)
                #expect(Double(samples.count) / KeySoundBank.sampleRate < 0.35)
                #expect(samples.allSatisfy { $0.isFinite && abs($0) <= 1 })
                #expect(samples.contains { abs($0) > 0.05 })
                #expect(abs(samples[samples.count - 1]) < 0.01)
            }
        }
    }
}

@Test func soundBankIsDeterministicWithDistinctRegularVariants() {
    let first = KeySoundBank(sound: .clicky)
    let second = KeySoundBank(sound: .clicky)
    let count = first.variantCount(stroke: .down, keyClass: .regular)
    let samples = first.samples(stroke: .down, keyClass: .regular, variant: 0)
    #expect(samples == second.samples(stroke: .down, keyClass: .regular, variant: 0))
    #expect(samples != first.samples(stroke: .down, keyClass: .regular, variant: 1))
    #expect(samples == first.samples(stroke: .down, keyClass: .regular, variant: count))
}

@Test func silentSwitchIsQuieterThanClicky() {
    func peak(_ sound: KeySound) -> Float {
        KeySoundBank(sound: sound).samples(stroke: .down, keyClass: .regular, variant: 0).reduce(0) { max($0, abs($1)) }
    }
    #expect(peak(.silent) < peak(.clicky) * 0.7)
}

@Test func keyClassMapsDedicatedSwitchSamples() {
    #expect(KeySoundKeyClass(.character("a")) == .regular)
    #expect(KeySoundKeyClass(.space) == .space)
    #expect(KeySoundKeyClass(.return) == .enter)
    #expect(KeySoundKeyClass(.backspace) == .backspace)
    #expect(KeySoundKeyClass(.shift) == .modifier)
}
