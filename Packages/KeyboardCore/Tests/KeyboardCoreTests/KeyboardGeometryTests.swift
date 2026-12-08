import CoreGraphics
import Testing
@testable import KeyboardCore

private let size = CGSize(width: 400, height: 216)
private let spacing = CGSize(width: 6, height: 10)

private func frames(_ page: KeyboardPage, showsGlobe: Bool = false) -> [KeyFrame] {
    let rows = KeyboardLayout.english.rows(for: page, showsGlobe: showsGlobe)
    return KeyboardGeometry.frames(for: rows, in: size, keySpacing: spacing)
}

@Test(arguments: [KeyboardPage.letters, .numbers, .symbols], [false, true])
func touchFramesTileTheKeyboard(page: KeyboardPage, showsGlobe: Bool) {
    let frames = frames(page, showsGlobe: showsGlobe)
    let area = frames.reduce(0) { $0 + $1.touchFrame.width * $1.touchFrame.height }
    #expect(abs(area - size.width * size.height) < 0.001)
    for frame in frames {
        #expect(CGRect(origin: .zero, size: size).insetBy(dx: -0.001, dy: -0.001).contains(frame.touchFrame))
    }
}

@Test func shortRowIsCenteredAndReachesTheEdges() throws {
    let frames = frames(.letters)
    let a = try #require(frames.first { $0.key == .character("a") })
    let l = try #require(frames.first { $0.key == .character("l") })
    #expect(a.touchFrame.minX == 0)
    #expect(l.touchFrame.maxX == size.width)
    // Half a key of margin on each side, plus half the key spacing.
    #expect(a.visualFrame.minX == 23)
    #expect(l.visualFrame.maxX == size.width - 23)
}

@Test func spaceFillsTheBottomRow() throws {
    let withoutGlobe = try #require(frames(.letters).first { $0.key == .space })
    let withGlobe = try #require(frames(.letters, showsGlobe: true).first { $0.key == .space })
    #expect(withoutGlobe.touchFrame.width == 200)
    #expect(withGlobe.touchFrame == withoutGlobe.touchFrame)
}

// MARK: - Which key a touch presses

/// Roughly what follows "tha": mostly "t" for "that", sometimes "n" for "than".
private let weightsAfterTha: [Character: Double] = ["t": 0.75, "n": 0.23, "i": 0.02]

private func key(at point: CGPoint, weights: [Character: Double] = [:], in frames: [KeyFrame]) -> Key? {
    KeyboardGeometry.keyIndex(at: point, in: frames, characterWeights: weights).map { frames[$0].key }
}

private func touchFrame(of key: Key, in frames: [KeyFrame]) throws -> CGRect {
    try #require(frames.first { $0.key == key }).touchFrame
}

/// The area that presses each key, measured by trying a touch in the middle
/// of every two-point square. Key edges fall on even points, so an area that
/// follows them comes out exact.
private func touchAreas(weights: [Character: Double], in frames: [KeyFrame], size: CGSize = size) -> [Key: Int] {
    var areas: [Key: Int] = [:]
    for x in stride(from: 1, to: size.width, by: 2) {
        for y in stride(from: 1, to: size.height, by: 2) {
            if let key = key(at: CGPoint(x: x, y: y), weights: weights, in: frames) {
                areas[key, default: 0] += 4
            }
        }
    }
    return areas
}

@Test func touchPressesTheKeyItIsOnWithoutWeights() throws {
    let frames = frames(.letters)
    for frame in frames {
        let middle = CGPoint(x: frame.touchFrame.midX, y: frame.touchFrame.midY)
        #expect(key(at: middle, in: frames) == frame.key)
        let corner = CGPoint(x: frame.touchFrame.minX, y: frame.touchFrame.minY)
        #expect(key(at: corner, in: frames) == frame.key)
    }
    #expect(key(at: CGPoint(x: -1, y: 10), in: frames) == nil)
    #expect(key(at: CGPoint(x: 10, y: size.height + 1), in: frames) == nil)
    #expect(key(at: CGPoint(x: -1, y: 10), weights: weightsAfterTha, in: frames) == nil)
    #expect(KeyboardGeometry.keyIndex(at: .zero, in: [], characterWeights: weightsAfterTha) == nil)
}

@Test func likelyLetterTakesTouchesJustOutsideIt() throws {
    let frames = frames(.letters)
    let t = try touchFrame(of: .character("t"), in: frames)
    let y = try touchFrame(of: .character("y"), in: frames)
    let r = try touchFrame(of: .character("r"), in: frames)
    let g = try touchFrame(of: .character("g"), in: frames)

    // A fifth of a key into "y", "r" and the row below.
    let intoY = CGPoint(x: y.minX + y.width * 0.2, y: y.midY)
    let intoR = CGPoint(x: r.maxX - r.width * 0.2, y: r.midY)
    let intoG = CGPoint(x: t.midX, y: g.minY + g.height * 0.2)
    #expect(key(at: intoY, in: frames) == .character("y"))
    #expect(key(at: intoY, weights: weightsAfterTha, in: frames) == .character("t"))
    #expect(key(at: intoR, weights: weightsAfterTha, in: frames) == .character("t"))
    #expect(key(at: intoG, in: frames) == .character("g"))
    #expect(key(at: intoG, weights: weightsAfterTha, in: frames) == .character("t"))

    // Not as far as a third of a key.
    let furtherIntoY = CGPoint(x: y.minX + y.width / 3, y: y.midY)
    #expect(key(at: furtherIntoY, weights: weightsAfterTha, in: frames) == .character("y"))
}

@Test func likelyLetterGetsMoreThanTwiceTheAreaOfItsNeighbor() throws {
    let frames = frames(.letters)
    let even = touchAreas(weights: [:], in: frames)
    #expect(even[.character("t")] == even[.character("y")])

    let areas = touchAreas(weights: weightsAfterTha, in: frames)
    let t = try #require(areas[.character("t")])
    let y = try #require(areas[.character("y")])
    #expect(t > 2 * y)
    #expect(Double(t) > 1.5 * Double(try #require(even[.character("t")])))
    // Every point still presses a key.
    #expect(areas.values.reduce(0, +) == Int(size.width * size.height))
}

@Test func englishWeightsGrowTheLikelyLetter() throws {
    let frames = frames(.letters)
    let areas = touchAreas(weights: Autocomplete.english.nextCharacterWeights(for: "tha"), in: frames)
    #expect(try #require(areas[.character("t")]) > 2 * (try #require(areas[.character("y")])))
}

@Test(arguments: [
    weightsAfterTha,
    ["t": 1],
    // A weight is at most 1, so one out of range reaches no further.
    ["t": 50],
    // NaN and negative weights behave as zero rather than corrupting hit-testing.
    ["t": .nan, "y": -5],
    Dictionary(uniqueKeysWithValues: "qwertyuiopasdfghjklzxcvbnm".map { ($0, 1.0) }),
])
func middleOfEveryKeyStillPressesIt(weights: [Character: Double]) {
    let frames = frames(.letters, showsGlobe: true)
    for frame in frames {
        // The middle of what is drawn, which for the outer keys of a row is
        // not the middle of what can be touched.
        let middle = CGPoint(x: frame.visualFrame.midX, y: frame.visualFrame.midY)
        #expect(key(at: middle, weights: weights, in: frames) == frame.key)
    }
}

@Test func weightsLeaveOtherKeysTheirWholeTouchFrame() throws {
    let frames = frames(.letters, showsGlobe: true)
    // Every letter as likely as can be, so each reaches as far as it ever does.
    let weights = Dictionary(uniqueKeysWithValues: "qwertyuiopasdfghjklzxcvbnm".map { ($0, 1.0) })
    let areas = touchAreas(weights: weights, in: frames)
    for frame in frames {
        if case .character = frame.key { continue }
        #expect(areas[frame.key] == Int(frame.touchFrame.width * frame.touchFrame.height))
    }
    // Right at the edge of shift, beside "z".
    let shift = try touchFrame(of: .shift, in: frames)
    #expect(key(at: CGPoint(x: shift.maxX - 0.5, y: shift.midY), weights: ["z": 1], in: frames) == .shift)
    let space = try touchFrame(of: .space, in: frames)
    #expect(key(at: CGPoint(x: space.midX, y: space.minY + 0.5), weights: ["b": 1, "n": 1], in: frames) == .space)
}

@Test func equallyLikelyLettersKeepTheirOwnTouches() throws {
    let frames = frames(.letters)
    let weights: [Character: Double] = ["t": 0.5, "y": 0.5]
    let areas = touchAreas(weights: weights, in: frames)
    #expect(areas[.character("t")] == areas[.character("y")])
    let y = try touchFrame(of: .character("y"), in: frames)
    #expect(key(at: CGPoint(x: y.minX, y: y.midY), weights: weights, in: frames) == .character("y"))
}

@Test func weightsDoNotMoveFrames() {
    let rows = KeyboardLayout.english.rows(for: .numbers, showsGlobe: false)
    let frames = KeyboardGeometry.frames(for: rows, in: size, keySpacing: spacing)
    // The numbers page has no letters, so letter weights change nothing.
    for frame in frames {
        let middle = CGPoint(x: frame.touchFrame.midX, y: frame.touchFrame.midY)
        #expect(key(at: middle, weights: weightsAfterTha, in: frames) == frame.key)
    }
    #expect(touchAreas(weights: weightsAfterTha, in: frames) == touchAreas(weights: [:], in: frames))
}

@Test func landscapeTouchTargetsFavorLikelyLetter() throws {
    let landscapeSize = CGSize(width: 800, height: 160)
    let rows = KeyboardLayout.english.rows(for: .letters, showsGlobe: false)
    let frames = KeyboardGeometry.frames(for: rows, in: landscapeSize, keySpacing: spacing)
    let areas = touchAreas(
        weights: Autocomplete.english.nextCharacterWeights(for: "tha"),
        in: frames,
        size: landscapeSize
    )
    #expect(try #require(areas[.character("t")]) > 2 * (try #require(areas[.character("y")])))
}
