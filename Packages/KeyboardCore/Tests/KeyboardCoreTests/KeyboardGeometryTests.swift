import CoreGraphics
import Testing
@testable import KeyboardCore

private let size = CGSize(width: 400, height: 216)
private let spacing = CGSize(width: 6, height: 10)

private func frames(_ page: KeyboardPage, showsGlobe: Bool = false) -> [KeyFrame] {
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
