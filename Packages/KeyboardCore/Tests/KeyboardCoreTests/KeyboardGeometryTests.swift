import CoreGraphics
import Testing
@testable import KeyboardCore

private let size = CGSize(width: 400, height: 216)
private let spacing = CGSize(width: 6, height: 10)

private func frames(_ page: KeyboardPage, showsGlobe: Bool = false, in size: CGSize = size) -> [KeyFrame] {
    var method = LatinInputMethod(layout: .englishQWERTY)
    method.traits.showsGlobeKey = showsGlobe
    _ = method.press(.page(page), contextBefore: "", at: 0)
    return KeyboardGeometry.frames(for: method.state.layout, in: size, keySpacing: spacing)
}

private func isTiled(by frames: [KeyFrame]) -> Bool {
    let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -0.001, dy: -0.001)
    let area = frames.reduce(0) { $0 + $1.touchFrame.width * $1.touchFrame.height }
    let overlaps = frames.indices.contains { i in
        frames[(i + 1)...].contains { $0.touchFrame.insetBy(dx: 0.001, dy: 0.001).intersects(frames[i].touchFrame) }
    }
    return abs(area - size.width * size.height) < 0.001
        && frames.allSatisfy { bounds.contains($0.touchFrame) }
        && !overlaps
}

@Test(arguments: [KeyboardPage.letters, .numbers, .symbols], [false, true])
func touchFramesTileTheKeyboard(page: KeyboardPage, showsGlobe: Bool) {
    #expect(isTiled(by: frames(page, showsGlobe: showsGlobe)))
}

@Test func shortRowIsCenteredAndReachesTheEdges() throws {
    let frames = frames(.letters)
    let a = try #require(frames.first { $0.key.action == .character("a") })
    let l = try #require(frames.first { $0.key.action == .character("l") })
    #expect(a.touchFrame.minX == 0)
    #expect(l.touchFrame.maxX == size.width)
    // Half a key of margin on each side, plus half the key spacing.
    #expect(a.visualFrame.minX == 23)
    #expect(l.visualFrame.maxX == size.width - 23)
}

@Test func spaceFillsTheBottomRow() throws {
    let withoutGlobe = try #require(frames(.letters).first { $0.key.action == .space })
    let withGlobe = try #require(frames(.letters, showsGlobe: true).first { $0.key.action == .space })
    #expect(withoutGlobe.touchFrame.width == 200)
    #expect(withGlobe.touchFrame == withoutGlobe.touchFrame)
}

@Test func inputModeSwitchKeySharesTheLeadingCorner() throws {
    var method = LatinInputMethod(layout: .englishQWERTY)
    method.traits.inputModeSwitchLabel = "中"
    var frames = KeyboardGeometry.frames(for: method.state.layout, in: size, keySpacing: spacing)
    let switchKey = try #require(frames.first { $0.key.action == .nextInputMode })
    #expect(switchKey.key.label == .text("中"))
    #expect(switchKey.touchFrame == CGRect(x: 50, y: 162, width: 50, height: 54))
    #expect(isTiled(by: frames))

    method.traits.showsGlobeKey = true
    frames = KeyboardGeometry.frames(for: method.state.layout, in: size, keySpacing: spacing)
    #expect(frames.suffix(5).map(\.key.action) == [.page(.numbers), .nextInputMode, .globe, .space, .return])
    #expect(isTiled(by: frames))
}

/// A 9-key pad: a column of function keys on each side of a 3 by 3 block of
/// keys with two labels, a return key two rows tall, and a wide space bar.
@Test func gridLayoutPlacesAPadWithSideColumnsAndTallKeys() throws {
    func pad(_ digit: String, _ letters: String, column: Double, row: Double) -> KeyPlacement {
        KeyPlacement(
            Key(action: .character(digit), label: .text(letters), labelSize: .medium, secondaryLabel: digit, style: .character),
            column: column, row: row, width: 2
        )
    }
    let layout = KeyboardLayout(columns: 8, rows: 4, keys: [
        KeyPlacement(Key(.custom("，")), column: 0, row: 0),
        KeyPlacement(Key(.custom("。")), column: 0, row: 1),
        KeyPlacement(Key(.custom("？")), column: 0, row: 2),
        KeyPlacement(Key(.page(.numbers)), column: 0, row: 3),
        pad("1", "@/.", column: 1, row: 0), pad("2", "ABC", column: 3, row: 0), pad("3", "DEF", column: 5, row: 0),
        pad("4", "GHI", column: 1, row: 1), pad("5", "JKL", column: 3, row: 1), pad("6", "MNO", column: 5, row: 1),
        pad("7", "PQRS", column: 1, row: 2), pad("8", "TUV", column: 3, row: 2), pad("9", "WXYZ", column: 5, row: 2),
        KeyPlacement(Key(.space), column: 1, row: 3, width: 6),
        KeyPlacement(Key(.backspace), column: 7, row: 0),
        KeyPlacement(Key(.custom("重输")), column: 7, row: 1),
        KeyPlacement(Key(.return), column: 7, row: 2, height: 2),
    ])
    let frames = KeyboardGeometry.frames(for: layout, in: size, keySpacing: spacing)
    #expect(isTiled(by: frames))

    let five = try #require(frames.first { $0.key.action == .character("5") })
    #expect(five.key.label == .text("JKL"))
    #expect(five.key.secondaryLabel == "5")
    #expect(five.touchFrame == CGRect(x: 150, y: 54, width: 100, height: 54))
    #expect(five.visualFrame == CGRect(x: 153, y: 59, width: 94, height: 44))

    let returnKey = try #require(frames.first { $0.key.action == .return })
    #expect(returnKey.touchFrame == CGRect(x: 350, y: 108, width: 50, height: 108))
}

// MARK: - Which key a touch presses

/// Roughly what follows "tha": mostly "t" for "that", sometimes "n" for "than".
private let weightsAfterTha: [Character: Double] = ["t": 0.75, "n": 0.23, "i": 0.02]

private func key(at point: CGPoint, weights: [Character: Double] = [:], in frames: [KeyFrame]) -> KeyAction? {
    KeyboardGeometry.keyIndex(at: point, in: frames, characterWeights: weights).map { frames[$0].key.action }
}

private func touchFrame(of key: KeyAction, in frames: [KeyFrame]) throws -> CGRect {
    try #require(frames.first { $0.key.action == key }).touchFrame
}

/// The area that presses each key, measured by trying a touch in the middle
/// of every two-point square. Key edges fall on even points, so an area that
/// follows them comes out exact.
private func touchAreas(weights: [Character: Double], in frames: [KeyFrame], size: CGSize = size) -> [KeyAction: Int] {
    var areas: [KeyAction: Int] = [:]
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
        #expect(key(at: middle, in: frames) == frame.key.action)
        let corner = CGPoint(x: frame.touchFrame.minX, y: frame.touchFrame.minY)
        #expect(key(at: corner, in: frames) == frame.key.action)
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
        #expect(key(at: middle, weights: weights, in: frames) == frame.key.action)
    }
}

@Test func weightsLeaveOtherKeysTheirWholeTouchFrame() throws {
    let frames = frames(.letters, showsGlobe: true)
    // Every letter as likely as can be, so each reaches as far as it ever does.
    let weights = Dictionary(uniqueKeysWithValues: "qwertyuiopasdfghjklzxcvbnm".map { ($0, 1.0) })
    let areas = touchAreas(weights: weights, in: frames)
    for frame in frames {
        if case .character = frame.key.action { continue }
        #expect(areas[frame.key.action] == Int(frame.touchFrame.width * frame.touchFrame.height))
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
    let frames = frames(.numbers)
    // The numbers page has no letters, so letter weights change nothing.
    for frame in frames {
        let middle = CGPoint(x: frame.touchFrame.midX, y: frame.touchFrame.midY)
        #expect(key(at: middle, weights: weightsAfterTha, in: frames) == frame.key.action)
    }
    #expect(touchAreas(weights: weightsAfterTha, in: frames) == touchAreas(weights: [:], in: frames))
}

@Test func landscapeTouchTargetsFavorLikelyLetter() throws {
    let landscapeSize = CGSize(width: 800, height: 160)
    let frames = frames(.letters, in: landscapeSize)
    let areas = touchAreas(
        weights: Autocomplete.english.nextCharacterWeights(for: "tha"),
        in: frames,
        size: landscapeSize
    )
    #expect(try #require(areas[.character("t")]) > 2 * (try #require(areas[.character("y")])))
}
