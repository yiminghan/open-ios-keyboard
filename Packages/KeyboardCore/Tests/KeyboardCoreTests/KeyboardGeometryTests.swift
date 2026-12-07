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
