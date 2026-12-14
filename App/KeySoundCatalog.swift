import KeyboardCore
import SwiftUI

/// Visual metadata for presenting each mechanical switch in the app.
struct KeySoundPresentation {
    let imageName: String
    let accentColor: Color
}

extension KeySound {
    var presentation: KeySoundPresentation? {
        switch self {
        case .off:
            nil
        case .softFoam:
            KeySoundPresentation(
                imageName: "KeySound_softFoam",
                accentColor: Color(red: 0.66, green: 0.46, blue: 0.30)
            )
        case .softPebble:
            KeySoundPresentation(
                imageName: "KeySound_softPebble",
                accentColor: Color(red: 0.34, green: 0.48, blue: 0.46)
            )
        case .softThock:
            KeySoundPresentation(
                imageName: "KeySound_softThock",
                accentColor: Color(red: 0.62, green: 0.37, blue: 0.24)
            )
        case .softPillow:
            KeySoundPresentation(
                imageName: "KeySound_softPillow",
                accentColor: Color(red: 0.32, green: 0.50, blue: 0.68)
            )
        case .nkCream:
            KeySoundPresentation(
                imageName: "KeySound_nkCream",
                accentColor: Color(red: 0.72, green: 0.46, blue: 0.30)
            )
        case .oreo:
            KeySoundPresentation(
                imageName: "KeySound_oreo",
                accentColor: Color(red: 0.38, green: 0.40, blue: 0.45)
            )
        case .creamy:
            KeySoundPresentation(
                imageName: "KeySound_creamy",
                accentColor: Color(red: 0.78, green: 0.36, blue: 0.30)
            )
        case .alpaca:
            KeySoundPresentation(
                imageName: "KeySound_alpaca",
                accentColor: Color(red: 0.76, green: 0.38, blue: 0.48)
            )
        case .crystalPurple:
            KeySoundPresentation(
                imageName: "KeySound_crystalPurple",
                accentColor: Color(red: 0.54, green: 0.36, blue: 0.78)
            )
        case .linear:
            KeySoundPresentation(
                imageName: "KeySound_linear",
                accentColor: Color(red: 0.64, green: 0.50, blue: 0.24)
            )
        case .tactile:
            KeySoundPresentation(
                imageName: "KeySound_tactile",
                accentColor: Color(red: 0.58, green: 0.38, blue: 0.26)
            )
        case .clicky:
            KeySoundPresentation(
                imageName: "KeySound_clicky",
                accentColor: Color(red: 0.22, green: 0.44, blue: 0.78)
            )
        case .silent:
            KeySoundPresentation(
                imageName: "KeySound_silent",
                accentColor: Color(red: 0.36, green: 0.40, blue: 0.48)
            )
        }
    }
}

extension KeySound.Category {
    static let ordered: [KeySound.Category] = [.subtle, .creamy, .classic]

    var title: String {
        switch self {
        case .subtle: "Subtle & Soft"
        case .creamy: "Creamy & Nutty"
        case .classic: "Classic Mechanical"
        }
    }

    var sounds: [KeySound] {
        KeySound.allCases.filter { $0.category == self }
    }
}
