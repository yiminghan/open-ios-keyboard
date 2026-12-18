import CoreGraphics
import Testing
@testable import KeyboardCore

// Chosen so unitWidth = (396 + 4) / 10 = 40 and unitHeight = (208 + 8) / 4 = 54,
// placing every key touch boundary on an even integer for exact 2x2 area sampling.
private let size = CGSize(width: 396, height: 208)
private let spacing = CGSize(width: 4, height: 8)

private func frames(
    _ page: KeyboardPage,
    showsGlobe: Bool = false,
    in size: CGSize = size,
    edgeInsets: CGSize = .zero
) -> [KeyFrame] {
    var method = LatinInputMethod(layout: .englishQWERTY)
    method.traits.needsGlobeKey = showsGlobe
    _ = method.press(.page(page), contextBefore: "", at: 0)
    return KeyboardGeometry.frames(for: method.state.layout, in: size, keySpacing: spacing, edgeInsets: edgeInsets)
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
    let unitWidth = (size.width + spacing.width) / 10
    let expectedVisualInset = unitWidth / 2
    #expect(a.touchFrame.minX == 0)
    #expect(l.touchFrame.maxX == size.width)
    #expect(a.visualFrame.minX == expectedVisualInset)
    #expect(l.visualFrame.maxX == size.width - expectedVisualInset)
}

@Test func keysFillOuterEdgesWithUniformSizeAndExactSpacing() throws {
    let flushFrames = frames(.letters)
    let q = try #require(flushFrames.first { $0.key.action == .character("q") })
    let w = try #require(flushFrames.first { $0.key.action == .character("w") })
    let p = try #require(flushFrames.first { $0.key.action == .character("p") })
    let space = try #require(flushFrames.first { $0.key.action == .space })
    let a = try #require(flushFrames.first { $0.key.action == .character("a") })

    #expect(q.visualFrame.minX == 0)
    #expect(q.visualFrame.minY == 0)
    #expect(p.visualFrame.maxX == size.width)
    #expect(space.visualFrame.maxY == size.height)
    #expect(q.visualFrame.size == w.visualFrame.size)
    #expect(q.visualFrame.size == p.visualFrame.size)
    #expect(w.visualFrame.minX - q.visualFrame.maxX == spacing.width)
    #expect(a.visualFrame.minY - q.visualFrame.maxY == spacing.height)
    #expect(q.touchFrame.maxX == (q.visualFrame.maxX + w.visualFrame.minX) / 2)
    #expect(w.touchFrame.midX == w.visualFrame.midX)

    let inset = CGSize(width: 3, height: 2)
    let insetFrames = frames(.letters, edgeInsets: inset)
    let insetQ = try #require(insetFrames.first { $0.key.action == .character("q") })
    let insetP = try #require(insetFrames.first { $0.key.action == .character("p") })
    let insetSpace = try #require(insetFrames.first { $0.key.action == .space })
    #expect(insetQ.visualFrame.minX == inset.width)
    #expect(insetQ.visualFrame.minY == inset.height)
    #expect(abs(insetP.visualFrame.maxX - (size.width - inset.width)) < 0.001)
    #expect(abs(insetSpace.visualFrame.maxY - (size.height - inset.height)) < 0.001)
    #expect(isTiled(by: insetFrames))
}

@Test func spaceFillsTheBottomRow() throws {
    let withoutGlobe = frames(.letters)
    let withoutGlobeSpace = try #require(withoutGlobe.first { $0.key.action == .space })
    let withoutGlobeEmoji = try #require(withoutGlobe.first { $0.key.action == .emoji })
    #expect(withoutGlobeSpace.touchFrame.width == 200)
    #expect(withoutGlobeEmoji.touchFrame.width == 50)
    #expect(withoutGlobe.suffix(4).map(\.key.action) == [.page(.numbers), .emoji, .space, .return])

    let withGlobe = frames(.letters, showsGlobe: true)
    let withGlobeSpace = try #require(withGlobe.first { $0.key.action == .space })
    #expect(withGlobeSpace.touchFrame.width == 168)
    #expect(withGlobe.suffix(5).map(\.key.action) == [.page(.numbers), .globe, .emoji, .space, .return])
}

@Test func oneGlobeKeySwitchesInputModesAndKeyboards() throws {
    var method = LatinInputMethod(layout: .englishQWERTY)
    method.traits.inputModeSwitchLabel = "中"
    var frames = KeyboardGeometry.frames(for: method.state.layout, in: size, keySpacing: spacing)
    let globe = try #require(frames.first { $0.key.action == .globe })
    let emoji = try #require(frames.first { $0.key.action == .emoji })
    #expect(globe.key.label == .symbol("globe"))
    #expect(emoji.key.label == .symbol("face.smiling"))
    #expect(globe.touchFrame == CGRect(x: 48, y: 158, width: 46, height: 50))
    #expect(emoji.touchFrame == CGRect(x: 94, y: 158, width: 46, height: 50))
    #expect(isTiled(by: frames))

    method.traits.needsGlobeKey = true
    frames = KeyboardGeometry.frames(for: method.state.layout, in: size, keySpacing: spacing)
    #expect(frames.suffix(5).map(\.key.action) == [.page(.numbers), .globe, .emoji, .space, .return])
    #expect(try #require(frames.first { $0.key.action == .globe }).touchFrame == globe.touchFrame)
    #expect(try #require(frames.first { $0.key.action == .emoji }).touchFrame == emoji.touchFrame)
    #expect(isTiled(by: frames))
}

@Test func thirdRowSeparatesShiftAndBackspaceWithoutDeadZones() throws {
    let frames = frames(.letters)
    let shift = try #require(frames.first { $0.key.action == .shift })
    let z = try #require(frames.first { $0.key.action == .character("z") })
    let m = try #require(frames.first { $0.key.action == .character("m") })
    let backspace = try #require(frames.first { $0.key.action == .backspace })

    // 0.2u gutter plus inter-key spacing separates modifiers from Z and M visually.
    #expect(z.visualFrame.minX - shift.visualFrame.maxX > spacing.width)
    #expect(backspace.visualFrame.minX - m.visualFrame.maxX > spacing.width)
    // Touch frames meet cleanly at the midpoint of each gutter.
    #expect(abs(shift.touchFrame.maxX - z.touchFrame.minX) < 0.001)
    #expect(abs(m.touchFrame.maxX - backspace.touchFrame.minX) < 0.001)
    #expect(isTiled(by: frames))
}

@Test func asymmetricEdgeInsetsPositionKeysAndKeepTouchTiling() throws {
    let method = LatinInputMethod(layout: .englishQWERTY)
    let insets = KeyboardEdgeInsets(top: 5.5, left: 6.5, bottom: 0, right: 6.5)
    let frames = KeyboardGeometry.frames(
        for: method.state.layout,
        in: CGSize(width: 402, height: 210.5),
        keySpacing: CGSize(width: 6, height: 11),
        edgeInsets: insets
    )
    let q = try #require(frames.first { $0.key.action == .character("q") })
    let p = try #require(frames.first { $0.key.action == .character("p") })
    let space = try #require(frames.first { $0.key.action == .space })
    #expect(abs(q.visualFrame.minX - 6.5) < 0.001)
    #expect(abs(q.visualFrame.minY - 5.5) < 0.001)
    #expect(abs(q.visualFrame.height - 43.0) < 0.001)
    #expect(abs(p.visualFrame.maxX - (402 - 6.5)) < 0.001)
    #expect(abs(space.visualFrame.maxY - 210.5) < 0.001)
}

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
    let gridSize = CGSize(width: 400, height: 216)
    let gridSpacing = CGSize(width: 6, height: 10)
    let frames = KeyboardGeometry.frames(
        for: layout,
        in: gridSize,
        keySpacing: gridSpacing,
        edgeInsets: CGSize(width: gridSpacing.width / 2, height: gridSpacing.height / 2)
    )
    #expect(abs(frames.reduce(0) { $0 + $1.touchFrame.width * $1.touchFrame.height } - gridSize.width * gridSize.height) < 0.001)

    let five = try #require(frames.first { $0.key.action == .character("5") })
    #expect(five.key.label == .text("JKL"))
    #expect(five.key.secondaryLabel == "5")
    #expect(five.touchFrame == CGRect(x: 150, y: 54, width: 100, height: 54))
    #expect(five.visualFrame == CGRect(x: 153, y: 59, width: 94, height: 44))

    let returnKey = try #require(frames.first { $0.key.action == .return })
    #expect(returnKey.touchFrame == CGRect(x: 350, y: 108, width: 50, height: 108))
}

private let weightsAfterTha: [Character: Double] = ["t": 0.75, "n": 0.23, "i": 0.02]
private let outOfRangeWeight: [Character: Double] = ["t": 50]
private let invalidWeights: [Character: Double] = ["t": .nan, "y": -5]
private let maxWeightForAllLetters = Dictionary(uniqueKeysWithValues: "qwertyuiopasdfghjklzxcvbnm".map { ($0, 1.0) })

private func key(at point: CGPoint, weights: [Character: Double] = [:], in frames: [KeyFrame]) -> KeyAction? {
    KeyboardGeometry.keyIndex(at: point, in: frames, characterWeights: weights).map { frames[$0].key.action }
}

private func touchFrame(of key: KeyAction, in frames: [KeyFrame]) throws -> CGRect {
    try #require(frames.first { $0.key.action == key }).touchFrame
}

// Key edges fall on even coordinates, so sampling 2x2 odd-coordinate centers measures areas exactly.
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

    let oneFifthIntoY = CGPoint(x: y.minX + y.width * 0.2, y: y.midY)
    let oneFifthIntoR = CGPoint(x: r.maxX - r.width * 0.2, y: r.midY)
    let oneFifthIntoG = CGPoint(x: t.midX, y: g.minY + g.height * 0.2)
    #expect(key(at: oneFifthIntoY, in: frames) == .character("y"))
    #expect(key(at: oneFifthIntoY, weights: weightsAfterTha, in: frames) == .character("t"))
    #expect(key(at: oneFifthIntoR, weights: weightsAfterTha, in: frames) == .character("t"))
    #expect(key(at: oneFifthIntoG, in: frames) == .character("g"))
    #expect(key(at: oneFifthIntoG, weights: weightsAfterTha, in: frames) == .character("t"))

    let oneThirdIntoY = CGPoint(x: y.minX + y.width / 3, y: y.midY)
    #expect(key(at: oneThirdIntoY, weights: weightsAfterTha, in: frames) == .character("y"))
}

@Test func likelyLetterGetsMoreThanTwiceTheAreaOfItsNeighbor() throws {
    let frames = frames(.letters)
    let even = touchAreas(weights: [:], in: frames)
    #expect(even[.character("t")] == even[.character("y")])

    let areas = touchAreas(weights: weightsAfterTha, in: frames)
    let t = try #require(areas[.character("t")])
    let y = try #require(areas[.character("y")])
    let totalCoveredArea = areas.values.reduce(0, +)
    #expect(t > 2 * y)
    #expect(Double(t) > 1.5 * Double(try #require(even[.character("t")])))
    #expect(totalCoveredArea == Int(size.width * size.height))
}

@Test func englishWeightsGrowTheLikelyLetter() throws {
    let frames = frames(.letters)
    let areas = touchAreas(weights: Autocomplete.english.nextCharacterWeights(for: "tha"), in: frames)
    #expect(try #require(areas[.character("t")]) > 2 * (try #require(areas[.character("y")])))
}

@Test(arguments: [
    weightsAfterTha,
    ["t": 1],
    outOfRangeWeight,
    invalidWeights,
    maxWeightForAllLetters,
])
func visualCenterOfEveryKeyStillPressesIt(weights: [Character: Double]) {
    let frames = frames(.letters, showsGlobe: true)
    for frame in frames {
        let visualCenter = CGPoint(x: frame.visualFrame.midX, y: frame.visualFrame.midY)
        #expect(key(at: visualCenter, weights: weights, in: frames) == frame.key.action)
    }
}

@Test func weightsLeaveOtherKeysTheirWholeTouchFrame() throws {
    let frames = frames(.letters, showsGlobe: true)
    let areas = touchAreas(weights: maxWeightForAllLetters, in: frames)
    for frame in frames {
        if case .character = frame.key.action { continue }
        #expect(areas[frame.key.action] == Int(frame.touchFrame.width * frame.touchFrame.height))
    }
    let shift = try touchFrame(of: .shift, in: frames)
    let shiftEdgeBesideZ = CGPoint(x: shift.maxX - 0.5, y: shift.midY)
    #expect(key(at: shiftEdgeBesideZ, weights: ["z": 1], in: frames) == .shift)
    let space = try touchFrame(of: .space, in: frames)
    let spaceTopEdge = CGPoint(x: space.midX, y: space.minY + 0.5)
    #expect(key(at: spaceTopEdge, weights: ["b": 1, "n": 1], in: frames) == .space)
}

@Test func equallyLikelyLettersKeepTheirOwnTouches() throws {
    let frames = frames(.letters)
    let weights: [Character: Double] = ["t": 0.5, "y": 0.5]
    let areas = touchAreas(weights: weights, in: frames)
    #expect(areas[.character("t")] == areas[.character("y")])
    let y = try touchFrame(of: .character("y"), in: frames)
    #expect(key(at: CGPoint(x: y.minX, y: y.midY), weights: weights, in: frames) == .character("y"))
}

@Test func letterWeightsDoNotAffectNumbersPage() {
    let frames = frames(.numbers)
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

@Test func oneHandedLayoutAppliesOnlyOnWideScreens() {
    // Narrow portrait screen stays full width even if left/right alignment is preferred.
    let portrait = KeyboardGeometry.oneHandedLayout(alignment: .right, inWidth: 393)
    #expect(!portrait.supportsAlignment)
    #expect(portrait.activeAlignment == .full)
    #expect(portrait.contentMinX == 0)
    #expect(portrait.contentWidth == 393)
    #expect(portrait.gutterMinX == nil)
    #expect(portrait.gutterWidth == nil)

    // Wide screen supports alignment and stays full width when set to .full.
    let wideFull = KeyboardGeometry.oneHandedLayout(alignment: .full, inWidth: 800)
    #expect(wideFull.supportsAlignment)
    #expect(wideFull.activeAlignment == .full)
    #expect(wideFull.contentMinX == 0)
    #expect(wideFull.contentWidth == 800)
    #expect(wideFull.gutterWidth == nil)
}

@Test func oneHandedLayoutDocksLeftOrRightOnWideScreens() {
    // Before a folded width is observed, uses the default cover-screen width (450pt).
    let left = KeyboardGeometry.oneHandedLayout(alignment: .left, inWidth: 800)
    #expect(left.supportsAlignment)
    #expect(left.activeAlignment == .left)
    #expect(left.contentMinX == 0)
    #expect(left.contentWidth == 450)
    #expect(left.gutterMinX == 450)
    #expect(left.gutterWidth == 350)

    let right = KeyboardGeometry.oneHandedLayout(alignment: .right, inWidth: 800)
    #expect(right.supportsAlignment)
    #expect(right.activeAlignment == .right)
    #expect(right.contentMinX == 350)
    #expect(right.contentWidth == 450)
    #expect(right.gutterMinX == 0)
    #expect(right.gutterWidth == 350)

    // When the device's folded width is known (e.g. Duo cover screen at 466pt), match it 1:1.
    let duoMatched = KeyboardGeometry.oneHandedLayout(alignment: .right, inWidth: 801, foldedWidth: 466)
    #expect(duoMatched.contentWidth == 466)
    #expect(duoMatched.contentMinX == 335)
    #expect(duoMatched.gutterWidth == 335)

    // Narrower phone portrait width is preserved when rotated to landscape.
    let phoneMatched = KeyboardGeometry.oneHandedLayout(alignment: .left, inWidth: 690, foldedWidth: 393)
    #expect(phoneMatched.contentWidth == 393)
    #expect(phoneMatched.gutterWidth == 297)

    // Minimum wide threshold still preserves a gutter for the side controls.
    let minWide = KeyboardGeometry.oneHandedLayout(alignment: .left, inWidth: 500, foldedWidth: 466)
    #expect(minWide.contentWidth == 428)
    #expect(minWide.gutterWidth == 72)
}

@Test func touchPointNormalizationMapsKeyVisualCentersExactlyAcrossOrientations() throws {
    let method = LatinInputMethod(layout: .englishQWERTY)
    let layout = method.state.layout

    let configs: [(size: CGSize, spacing: CGSize, insets: KeyboardEdgeInsets)] = [
        (size, spacing, .zero),
        (CGSize(width: 402, height: 210.5), CGSize(width: 6, height: 11), KeyboardEdgeInsets(top: 5.5, left: 6.5, bottom: 0, right: 6.5)),
        (CGSize(width: 800, height: 160), CGSize(width: 10, height: 7), KeyboardEdgeInsets(horizontal: 6, vertical: 3.5)),
    ]

    for config in configs {
        let keyFrames = KeyboardGeometry.frames(
            for: layout,
            in: config.size,
            keySpacing: config.spacing,
            edgeInsets: config.insets
        )
        let expectedUnitWidth = (config.size.width - config.insets.left - config.insets.right + config.spacing.width) / CGFloat(layout.columns)
        let expectedUnitHeight = (config.size.height - config.insets.top - config.insets.bottom + config.spacing.height) / CGFloat(layout.rows)
        let expectedAspect = Double(expectedUnitHeight / expectedUnitWidth)

        for (placement, frame) in zip(layout.keys, keyFrames) {
            let visualCenter = CGPoint(x: frame.visualFrame.midX, y: frame.visualFrame.midY)
            let normalized = try #require(KeyboardGeometry.touchPoint(
                at: visualCenter,
                for: layout,
                in: config.size,
                keySpacing: config.spacing,
                edgeInsets: config.insets
            ))
            #expect(abs(normalized.x - Double(placement.frame.midX)) < 1e-9)
            #expect(abs(normalized.y - Double(placement.frame.midY)) < 1e-9)
            #expect(abs(normalized.keyAspectRatio - expectedAspect) < 1e-9)
        }
    }
}

@Test func wordStartWeightsGentlyExpandCommonStartersWhileProtectingRareKeysAndCenters() throws {
    let keyFrames = frames(.letters, showsGlobe: true)
    let baselineAreas = touchAreas(weights: [:], in: keyFrames)
    let wordStartWeights = Autocomplete.english.nextCharacterWeights(for: "")
    let startAreas = touchAreas(weights: wordStartWeights, in: keyFrames)

    // Visual center of every key still hits itself under word-start weights.
    for frame in keyFrames {
        let visualCenter = CGPoint(x: frame.visualFrame.midX, y: frame.visualFrame.midY)
        #expect(key(at: visualCenter, weights: wordStartWeights, in: keyFrames) == frame.key.action)
    }

    // Modifier keys retain 100% of their touch frames.
    for frame in keyFrames {
        if case .character = frame.key.action { continue }
        #expect(startAreas[frame.key.action] == baselineAreas[frame.key.action])
    }

    // High-frequency starters ('t', 'a', 's', 'i') gently gain area over rare starters ('j', 'z', 'q', 'x').
    #expect(try #require(startAreas[.character("t")]) > (try #require(baselineAreas[.character("t")])))
    #expect(try #require(startAreas[.character("s")]) > (try #require(baselineAreas[.character("s")])))
    #expect(try #require(startAreas[.character("i")]) > (try #require(baselineAreas[.character("i")])))

    // Rare word-initial letters keep the vast majority (> 75%) of their baseline area so intentional taps stay easy.
    for rare in ["j", "z", "q", "x"] {
        let baseArea = Double(try #require(baselineAreas[.character(rare)]))
        let newArea = Double(try #require(startAreas[.character(rare)]))
        #expect(newArea > baseArea * 0.75)
    }
}

@Test func typingIExpandsSoftTouchTargetsForItIsAndInToPreventFatFingeringIy() throws {
    let keyFrames = frames(.letters)
    let baselineAreas = touchAreas(weights: [:], in: keyFrames)
    let weightsAfterI = Autocomplete.english.nextCharacterWeights(for: "i")
    let expandedAreas = touchAreas(weights: weightsAfterI, in: keyFrames)

    // 't' ("it"), 's' ("is"), and 'n' ("in") all gain substantially larger invisible touch targets.
    for letter in ["t", "s", "n"] {
        let base = Double(try #require(baselineAreas[.character(letter)]))
        let expanded = Double(try #require(expandedAreas[.character(letter)]))
        #expect(expanded > base * 1.45)
    }

    // Fat-fingering 1/5 into 'y' after "i" snaps to 't' ("it" instead of "iy"),
    // while tapping 'y's visual center still hits 'y'.
    let yFrame = try touchFrame(of: .character("y"), in: keyFrames)
    let fatFingerIntoY = CGPoint(x: yFrame.minX + yFrame.width * 0.19, y: yFrame.midY)
    #expect(key(at: fatFingerIntoY, in: keyFrames) == .character("y"))
    #expect(key(at: fatFingerIntoY, weights: weightsAfterI, in: keyFrames) == .character("t"))
    let yVisualCenter = try #require(keyFrames.first { $0.key.action == .character("y") }).visualFrame
    #expect(key(at: CGPoint(x: yVisualCenter.midX, y: yVisualCenter.midY), weights: weightsAfterI, in: keyFrames) == .character("y"))

    // Similarly, slipping into 'w' near 's' snaps to 's' ("is"), and slipping into 'j' near 'n' snaps to 'n' ("in").
    let wFrame = try touchFrame(of: .character("w"), in: keyFrames)
    let slipIntoW = CGPoint(x: wFrame.maxX - 4, y: wFrame.maxY - wFrame.height * 0.18)
    #expect(key(at: slipIntoW, in: keyFrames) == .character("w"))
    #expect(key(at: slipIntoW, weights: weightsAfterI, in: keyFrames) == .character("s"))

    let jFrame = try touchFrame(of: .character("j"), in: keyFrames)
    let slipIntoJ = CGPoint(x: jFrame.midX, y: jFrame.maxY - jFrame.height * 0.22)
    #expect(key(at: slipIntoJ, in: keyFrames) == .character("j"))
    #expect(key(at: slipIntoJ, weights: weightsAfterI, in: keyFrames) == .character("n"))
}

@Test func spaceWeightExpandsSpacebarIntoDeadEndBottomRowEdgeAfterCompleteWord() throws {
    let keyFrames = frames(.letters, showsGlobe: true)
    let bTouch = try touchFrame(of: .character("b"), in: keyFrames)
    let bVisual = try #require(keyFrames.first { $0.key.action == .character("b") }).visualFrame

    let afterTry = Autocomplete.english.hitTestWeights(for: "try")
    #expect(afterTry.space > 0.45)

    // A tap near the bottom edge of 'b' (just above the spacebar) snaps to Space after "try",
    // while tapping 'b's visual center still hits 'b'.
    let bottomRimOfB = CGPoint(x: bTouch.midX, y: bTouch.maxY - bTouch.height * 0.12)
    #expect(KeyboardGeometry.keyIndex(at: bottomRimOfB, in: keyFrames).map { keyFrames[$0].key.action } == .character("b"))
    #expect(
        KeyboardGeometry.keyIndex(
            at: bottomRimOfB,
            in: keyFrames,
            characterWeights: afterTry.characters,
            spaceWeight: afterTry.space
        ).map { keyFrames[$0].key.action } == .space
    )
    let centerOfB = CGPoint(x: bVisual.midX, y: bVisual.midY)
    #expect(
        KeyboardGeometry.keyIndex(
            at: centerOfB,
            in: keyFrames,
            characterWeights: afterTry.characters,
            spaceWeight: afterTry.space
        ).map { keyFrames[$0].key.action } == .character("b")
    )

    // Even at full spaceWeight = 1.0 (e.g. after "hello"), every key's visual center and all modifier keys stay protected.
    for frame in keyFrames {
        let center = CGPoint(x: frame.visualFrame.midX, y: frame.visualFrame.midY)
        #expect(
            KeyboardGeometry.keyIndex(at: center, in: keyFrames, characterWeights: [:], spaceWeight: 1.0)
                .map { keyFrames[$0].key.action } == frame.key.action
        )
    }

    // Valid continuation letters defend their keycaps: after "good" ("goodbye"), 'b' still wins inside its keycap.
    let afterGood = Autocomplete.english.hitTestWeights(for: "good")
    let lowerInsideB = CGPoint(x: bVisual.midX, y: bVisual.maxY - 2)
    #expect(
        KeyboardGeometry.keyIndex(
            at: lowerInsideB,
            in: keyFrames,
            characterWeights: afterGood.characters,
            spaceWeight: afterGood.space
        ).map { keyFrames[$0].key.action } == .character("b")
    )
}

@Test func commonSpaceBarHitTestingCasesAcrossLayoutsAndOrientations() throws {
    let configs: [(size: CGSize, showsGlobe: Bool)] = [
        (size, false),
        (size, true),
        (CGSize(width: 800, height: 160), false),
        (CGSize(width: 800, height: 160), true),
    ]

    for config in configs {
        let keyFrames = frames(.letters, showsGlobe: config.showsGlobe, in: config.size)
        let space = try touchFrame(of: .space, in: keyFrames)

        // Direct hits across the entire spacebar (left, center, right, top edge) always hit Space.
        for xFraction in [0.05, 0.25, 0.5, 0.75, 0.95] as [CGFloat] {
            let topEdge = CGPoint(x: space.minX + space.width * xFraction, y: space.minY + 0.5)
            let mid = CGPoint(x: space.minX + space.width * xFraction, y: space.midY)
            #expect(
                KeyboardGeometry.keyIndex(
                    at: topEdge,
                    in: keyFrames,
                    characterWeights: maxWeightForAllLetters,
                    spaceWeight: 1.0
                ).map { keyFrames[$0].key.action } == .space
            )
            #expect(
                KeyboardGeometry.keyIndex(
                    at: mid,
                    in: keyFrames,
                    characterWeights: maxWeightForAllLetters,
                    spaceWeight: 0
                ).map { keyFrames[$0].key.action } == .space
            )
        }

        // After complete words with dead-end bottom-row keys ("try", "thank", "please"),
        // tapping just above Space on c/v/b/n snaps to Space; during an incomplete prefix ("hel", "ca") or at word start, it stays on the letter.
        let afterThank = Autocomplete.english.hitTestWeights(for: "thank")
        let afterHel = Autocomplete.english.hitTestWeights(for: "hel")
        let atStart = Autocomplete.english.hitTestWeights(for: "")
        for letter in ["c", "v", "b", "n"] {
            let letterTouch = try touchFrame(of: .character(letter), in: keyFrames)
            let bottomRim = CGPoint(x: letterTouch.midX, y: letterTouch.maxY - letterTouch.height * 0.10)
            #expect(
                KeyboardGeometry.keyIndex(
                    at: bottomRim,
                    in: keyFrames,
                    characterWeights: afterThank.characters,
                    spaceWeight: afterThank.space
                ).map { keyFrames[$0].key.action } == .space
            )
            #expect(
                KeyboardGeometry.keyIndex(
                    at: bottomRim,
                    in: keyFrames,
                    characterWeights: afterHel.characters,
                    spaceWeight: afterHel.space
                ).map { keyFrames[$0].key.action } == .character(letter)
            )
            #expect(
                KeyboardGeometry.keyIndex(
                    at: bottomRim,
                    in: keyFrames,
                    characterWeights: atStart.characters,
                    spaceWeight: atStart.space
                ).map { keyFrames[$0].key.action } == .character(letter)
            )
        }

        // Adjacent bottom-row modifiers (emoji, return, globe, 123) never lose area to Space.
        for frame in keyFrames where frame.key.action != .space {
            if case .character = frame.key.action { continue }
            let nearSpaceX: CGFloat = frame.touchFrame.maxX <= space.minX + 1
                ? frame.touchFrame.maxX - 0.5
                : frame.touchFrame.minX + 0.5
            let edge = CGPoint(x: nearSpaceX, y: frame.touchFrame.midY)
            #expect(
                KeyboardGeometry.keyIndex(at: edge, in: keyFrames, characterWeights: [:], spaceWeight: 1.0)
                    .map { keyFrames[$0].key.action } == frame.key.action
            )
        }
    }
}
