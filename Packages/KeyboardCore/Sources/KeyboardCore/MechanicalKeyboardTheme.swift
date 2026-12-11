import Foundation

/// Pure RGBA color value (0...1 per channel) shared across app and keyboard targets.
public struct ThemeColor: Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init(hex: UInt32, alpha: Double = 1) {
        self.red = Double((hex >> 16) & 0xFF) / 255.0
        self.green = Double((hex >> 8) & 0xFF) / 255.0
        self.blue = Double(hex & 0xFF) / 255.0
        self.alpha = alpha
    }
}

/// Visual color palette for one sculpted mechanical keycap role.
public struct KeycapPalette: Equatable, Hashable, Sendable {
    public var skirt: ThemeColor
    public var topSurface: ThemeColor
    public var topHighlight: ThemeColor
    public var legend: ThemeColor

    public init(skirt: ThemeColor, topSurface: ThemeColor, topHighlight: ThemeColor, legend: ThemeColor) {
        self.skirt = skirt
        self.topSurface = topSurface
        self.topHighlight = topHighlight
        self.legend = legend
    }
}

/// Hardware-accurate mechanical keyboard visual theme matching each switch option's studio board.
public struct MechanicalKeyboardTheme: Equatable, Hashable, Sendable {
    public var caseColor: ThemeColor
    public var caseRimHighlight: ThemeColor
    public var plateColor: ThemeColor
    public var accentBarColor: ThemeColor?
    public var alphaKey: KeycapPalette
    public var modifierKey: KeycapPalette
    public var accentKey: KeycapPalette
    public var spaceKey: KeycapPalette
    public var isLightCase: Bool

    public init(
        caseColor: ThemeColor,
        caseRimHighlight: ThemeColor,
        plateColor: ThemeColor,
        accentBarColor: ThemeColor? = nil,
        alphaKey: KeycapPalette,
        modifierKey: KeycapPalette,
        accentKey: KeycapPalette,
        spaceKey: KeycapPalette,
        isLightCase: Bool
    ) {
        self.caseColor = caseColor
        self.caseRimHighlight = caseRimHighlight
        self.plateColor = plateColor
        self.accentBarColor = accentBarColor
        self.alphaKey = alphaKey
        self.modifierKey = modifierKey
        self.accentKey = accentKey
        self.spaceKey = spaceKey
        self.isLightCase = isLightCase
    }

    public static func theme(for sound: KeySound) -> MechanicalKeyboardTheme {
        let resolved = sound == .off ? KeyboardSettings.defaultKeySound : sound
        switch resolved {
        case .off, .tactile:
            // Cherry MX Brown — retro industrial warm-gray case, warm off-white alphas, medium-gray modifiers, chestnut accent
            return MechanicalKeyboardTheme(
                caseColor: ThemeColor(hex: 0x7A7872),
                caseRimHighlight: ThemeColor(hex: 0xA8A59E, alpha: 0.55),
                plateColor: ThemeColor(hex: 0x262523),
                alphaKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xB9B5A8),
                    topSurface: ThemeColor(hex: 0xE7E3D7),
                    topHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.55),
                    legend: ThemeColor(hex: 0x2B2A28)
                ),
                modifierKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x74736D),
                    topSurface: ThemeColor(hex: 0x9A9992),
                    topHighlight: ThemeColor(hex: 0xD4D3CD, alpha: 0.38),
                    legend: ThemeColor(hex: 0x22211F)
                ),
                accentKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x5E3824),
                    topSurface: ThemeColor(hex: 0x87543A),
                    topHighlight: ThemeColor(hex: 0xC69378, alpha: 0.35),
                    legend: ThemeColor(hex: 0xF8F3EE)
                ),
                spaceKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xB9B5A8),
                    topSurface: ThemeColor(hex: 0xE7E3D7),
                    topHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.55),
                    legend: ThemeColor(hex: 0x4A4842)
                ),
                isLightCase: false
            )

        case .softFoam:
            // Soft Foam Cream — matte warm oatmeal-cream aluminum case, off-white alphas, latte-beige modifiers, caramel accent
            return MechanicalKeyboardTheme(
                caseColor: ThemeColor(hex: 0xD6CEBF),
                caseRimHighlight: ThemeColor(hex: 0xF5F0E6, alpha: 0.7),
                plateColor: ThemeColor(hex: 0x3D372E),
                alphaKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xC7BDAC),
                    topSurface: ThemeColor(hex: 0xF1ECE1),
                    topHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.65),
                    legend: ThemeColor(hex: 0x463F35)
                ),
                modifierKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xA89C88),
                    topSurface: ThemeColor(hex: 0xD2C6B2),
                    topHighlight: ThemeColor(hex: 0xEFE7D8, alpha: 0.5),
                    legend: ThemeColor(hex: 0x3C342B)
                ),
                accentKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x9C7248),
                    topSurface: ThemeColor(hex: 0xC69767),
                    topHighlight: ThemeColor(hex: 0xE8C49E, alpha: 0.45),
                    legend: ThemeColor(hex: 0xFFFFFF)
                ),
                spaceKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xC7BDAC),
                    topSurface: ThemeColor(hex: 0xEFEAE0),
                    topHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.65),
                    legend: ThemeColor(hex: 0x5E5548)
                ),
                isLightCase: true
            )

        case .softPebble:
            // Soft Pebble — slim matte warm-titanium silver case, pebble-gray & river-stone keycaps, muted sage-slate Enter
            return MechanicalKeyboardTheme(
                caseColor: ThemeColor(hex: 0xA8A69E),
                caseRimHighlight: ThemeColor(hex: 0xDCDAD3, alpha: 0.65),
                plateColor: ThemeColor(hex: 0x2F3130),
                alphaKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x9E9F9B),
                    topSurface: ThemeColor(hex: 0xCECFCA),
                    topHighlight: ThemeColor(hex: 0xEFEFEC, alpha: 0.55),
                    legend: ThemeColor(hex: 0x2F312F)
                ),
                modifierKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x838580),
                    topSurface: ThemeColor(hex: 0xB0B2AC),
                    topHighlight: ThemeColor(hex: 0xDBDCD7, alpha: 0.45),
                    legend: ThemeColor(hex: 0x292B29)
                ),
                accentKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x586C65),
                    topSurface: ThemeColor(hex: 0x768D85),
                    topHighlight: ThemeColor(hex: 0xADC2BA, alpha: 0.4),
                    legend: ThemeColor(hex: 0xF5FAF8)
                ),
                spaceKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x9E9F9B),
                    topSurface: ThemeColor(hex: 0xCECFCA),
                    topHighlight: ThemeColor(hex: 0xEFEFEC, alpha: 0.55),
                    legend: ThemeColor(hex: 0x464846)
                ),
                isLightCase: true
            )

        case .softThock:
            // Muted Thock — dark American walnut hardwood case, espresso-charcoal alphas, warm taupe modifiers, terracotta accent
            return MechanicalKeyboardTheme(
                caseColor: ThemeColor(hex: 0x5B3D29),
                caseRimHighlight: ThemeColor(hex: 0x8E6548, alpha: 0.5),
                plateColor: ThemeColor(hex: 0x1E1713),
                alphaKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x26211D),
                    topSurface: ThemeColor(hex: 0x3B342E),
                    topHighlight: ThemeColor(hex: 0x6A5F55, alpha: 0.35),
                    legend: ThemeColor(hex: 0xDFD5CA)
                ),
                modifierKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x453B33),
                    topSurface: ThemeColor(hex: 0x62554B),
                    topHighlight: ThemeColor(hex: 0x948477, alpha: 0.35),
                    legend: ThemeColor(hex: 0xF0E8DF)
                ),
                accentKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x73412B),
                    topSurface: ThemeColor(hex: 0x9E5C3E),
                    topHighlight: ThemeColor(hex: 0xD29577, alpha: 0.38),
                    legend: ThemeColor(hex: 0xFFF7F2)
                ),
                spaceKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x26211D),
                    topSurface: ThemeColor(hex: 0x3B342E),
                    topHighlight: ThemeColor(hex: 0x6A5F55, alpha: 0.35),
                    legend: ThemeColor(hex: 0xB8ACA0)
                ),
                isLightCase: false
            )

        case .softPillow:
            // Pillow Silent — cloud-white matte e-coated case, snow-white alphas, mist-gray modifiers, soft powder-blue accent
            return MechanicalKeyboardTheme(
                caseColor: ThemeColor(hex: 0xE6E9EC),
                caseRimHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.8),
                plateColor: ThemeColor(hex: 0x43484E),
                alphaKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xD2D6DB),
                    topSurface: ThemeColor(hex: 0xF7F9FB),
                    topHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.8),
                    legend: ThemeColor(hex: 0x363C44)
                ),
                modifierKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xA9B0B8),
                    topSurface: ThemeColor(hex: 0xCFD5DC),
                    topHighlight: ThemeColor(hex: 0xEEF2F6, alpha: 0.6),
                    legend: ThemeColor(hex: 0x31373F)
                ),
                accentKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x7092B3),
                    topSurface: ThemeColor(hex: 0x98B8D8),
                    topHighlight: ThemeColor(hex: 0xCDE1F4, alpha: 0.55),
                    legend: ThemeColor(hex: 0xFFFFFF)
                ),
                spaceKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xD2D6DB),
                    topSurface: ThemeColor(hex: 0xF7F9FB),
                    topHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.8),
                    legend: ThemeColor(hex: 0x555D66)
                ),
                isLightCase: true
            )

        case .nkCream:
            // NovelKeys Cream — warm e-white/ivory case + brushed brass top accent strip, vanilla-ivory alphas, wheat-cream mods, peach accent
            return MechanicalKeyboardTheme(
                caseColor: ThemeColor(hex: 0xE2DDD1),
                caseRimHighlight: ThemeColor(hex: 0xFAF7F0, alpha: 0.75),
                plateColor: ThemeColor(hex: 0x3D3931),
                accentBarColor: ThemeColor(hex: 0xC6A96E),
                alphaKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xD0C8B6),
                    topSurface: ThemeColor(hex: 0xF4EFE2),
                    topHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.7),
                    legend: ThemeColor(hex: 0x484034)
                ),
                modifierKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xB8AD95),
                    topSurface: ThemeColor(hex: 0xDDD3BC),
                    topHighlight: ThemeColor(hex: 0xF5EFE0, alpha: 0.55),
                    legend: ThemeColor(hex: 0x40382C)
                ),
                accentKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xC28B6B),
                    topSurface: ThemeColor(hex: 0xEBB696),
                    topHighlight: ThemeColor(hex: 0xFDE0CE, alpha: 0.55),
                    legend: ThemeColor(hex: 0x462B1D)
                ),
                spaceKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xD0C8B6),
                    topSurface: ThemeColor(hex: 0xF4EFE2),
                    topHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.7),
                    legend: ThemeColor(hex: 0x625849)
                ),
                isLightCase: true
            )

        case .oreo:
            // Everglide Oreo — matte jet-black case, crisp pure-white alphas & spacebar, deep matte-black modifiers
            return MechanicalKeyboardTheme(
                caseColor: ThemeColor(hex: 0x1A1B1E),
                caseRimHighlight: ThemeColor(hex: 0x4A4D55, alpha: 0.45),
                plateColor: ThemeColor(hex: 0x0B0C0E),
                alphaKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xC9CCD1),
                    topSurface: ThemeColor(hex: 0xF5F6F8),
                    topHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.8),
                    legend: ThemeColor(hex: 0x1A1B1E)
                ),
                modifierKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x1B1C20),
                    topSurface: ThemeColor(hex: 0x2F3137),
                    topHighlight: ThemeColor(hex: 0x626670, alpha: 0.35),
                    legend: ThemeColor(hex: 0xEAECEF)
                ),
                accentKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x23252A),
                    topSurface: ThemeColor(hex: 0x3D4048),
                    topHighlight: ThemeColor(hex: 0x7A7F8C, alpha: 0.4),
                    legend: ThemeColor(hex: 0xFFFFFF)
                ),
                spaceKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xC9CCD1),
                    topSurface: ThemeColor(hex: 0xF5F6F8),
                    topHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.8),
                    legend: ThemeColor(hex: 0x45484F)
                ),
                isLightCase: false
            )

        case .creamy:
            // Holy Panda — warm ivory case, off-white alphas, deep slate-charcoal modifiers, warm salmon-coral Return accent
            return MechanicalKeyboardTheme(
                caseColor: ThemeColor(hex: 0xDDD7C9),
                caseRimHighlight: ThemeColor(hex: 0xF7F3E9, alpha: 0.7),
                plateColor: ThemeColor(hex: 0x24262A),
                alphaKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xC6BFAF),
                    topSurface: ThemeColor(hex: 0xEFEAE0),
                    topHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.65),
                    legend: ThemeColor(hex: 0x2B2C2F)
                ),
                modifierKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x26292E),
                    topSurface: ThemeColor(hex: 0x3E424A),
                    topHighlight: ThemeColor(hex: 0x727885, alpha: 0.35),
                    legend: ThemeColor(hex: 0xEAE8E3)
                ),
                accentKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xB85F4D),
                    topSurface: ThemeColor(hex: 0xE38470),
                    topHighlight: ThemeColor(hex: 0xF8B8AA, alpha: 0.48),
                    legend: ThemeColor(hex: 0xFFFFFF)
                ),
                spaceKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xC6BFAF),
                    topSurface: ThemeColor(hex: 0xEFEAE0),
                    topHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.65),
                    legend: ThemeColor(hex: 0x52514D)
                ),
                isLightCase: true
            )

        case .alpaca:
            // JWK Alpaca — smoky dark-graphite CNC case, charcoal PBT keycaps, subtle cream legends, pastel blush-pink Return accent
            return MechanicalKeyboardTheme(
                caseColor: ThemeColor(hex: 0x3A3C41),
                caseRimHighlight: ThemeColor(hex: 0x6E727B, alpha: 0.5),
                plateColor: ThemeColor(hex: 0x131417),
                alphaKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x23252A),
                    topSurface: ThemeColor(hex: 0x383B42),
                    topHighlight: ThemeColor(hex: 0x6A6E79, alpha: 0.36),
                    legend: ThemeColor(hex: 0xE6E4E0)
                ),
                modifierKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x1C1E22),
                    topSurface: ThemeColor(hex: 0x2E3036),
                    topHighlight: ThemeColor(hex: 0x5D616B, alpha: 0.34),
                    legend: ThemeColor(hex: 0xD6D4D0)
                ),
                accentKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xB5888A),
                    topSurface: ThemeColor(hex: 0xE2B5B7),
                    topHighlight: ThemeColor(hex: 0xFADCDC, alpha: 0.52),
                    legend: ThemeColor(hex: 0x2B2224)
                ),
                spaceKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x23252A),
                    topSurface: ThemeColor(hex: 0x383B42),
                    topHighlight: ThemeColor(hex: 0x6A6E79, alpha: 0.36),
                    legend: ThemeColor(hex: 0xA8A6A4)
                ),
                isLightCase: false
            )

        case .crystalPurple:
            // EG Crystal Purple — frosted clear/lavender translucent polycarb case, milky-white alphas, lilac modifiers, amethyst accent
            return MechanicalKeyboardTheme(
                caseColor: ThemeColor(hex: 0xA89FB6),
                caseRimHighlight: ThemeColor(hex: 0xE6DCF5, alpha: 0.72),
                plateColor: ThemeColor(hex: 0x342E3F),
                alphaKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xD0CCD9),
                    topSurface: ThemeColor(hex: 0xF3F1F8),
                    topHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.8),
                    legend: ThemeColor(hex: 0x382E4A)
                ),
                modifierKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x9C89BA),
                    topSurface: ThemeColor(hex: 0xC2B1DC),
                    topHighlight: ThemeColor(hex: 0xE6DCFA, alpha: 0.55),
                    legend: ThemeColor(hex: 0x322547)
                ),
                accentKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x4E3280),
                    topSurface: ThemeColor(hex: 0x6E4AA8),
                    topHighlight: ThemeColor(hex: 0xAC8AE0, alpha: 0.45),
                    legend: ThemeColor(hex: 0xFFFFFF)
                ),
                spaceKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xD0CCD9),
                    topSurface: ThemeColor(hex: 0xF3F1F8),
                    topHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.8),
                    legend: ThemeColor(hex: 0x5B4F70)
                ),
                isLightCase: true
            )

        case .linear:
            // Gateron Black Ink — matte obsidian CNC case + razor-thin brushed brass top accent bar, stealth black-on-charcoal keycaps
            return MechanicalKeyboardTheme(
                caseColor: ThemeColor(hex: 0x1C1D20),
                caseRimHighlight: ThemeColor(hex: 0x4E5058, alpha: 0.45),
                plateColor: ThemeColor(hex: 0x090A0C),
                accentBarColor: ThemeColor(hex: 0xC4A86B),
                alphaKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x1B1C20),
                    topSurface: ThemeColor(hex: 0x2B2D32),
                    topHighlight: ThemeColor(hex: 0x5A5E68, alpha: 0.34),
                    legend: ThemeColor(hex: 0x9A9DA6)
                ),
                modifierKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x151619),
                    topSurface: ThemeColor(hex: 0x23252A),
                    topHighlight: ThemeColor(hex: 0x4F535C, alpha: 0.30),
                    legend: ThemeColor(hex: 0x8A8D96)
                ),
                accentKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x826C3D),
                    topSurface: ThemeColor(hex: 0xB5985B),
                    topHighlight: ThemeColor(hex: 0xE2CB96, alpha: 0.45),
                    legend: ThemeColor(hex: 0x181612)
                ),
                spaceKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x1B1C20),
                    topSurface: ThemeColor(hex: 0x2B2D32),
                    topHighlight: ThemeColor(hex: 0x5A5E68, alpha: 0.34),
                    legend: ThemeColor(hex: 0x7A7D86)
                ),
                isLightCase: false
            )

        case .clicky:
            // Kailh Box Navy — deep midnight navy-blue CNC case, arctic-white alphas, deep navy modifiers, electric-cobalt accent
            return MechanicalKeyboardTheme(
                caseColor: ThemeColor(hex: 0x1E2D45),
                caseRimHighlight: ThemeColor(hex: 0x4D6A96, alpha: 0.5),
                plateColor: ThemeColor(hex: 0x0C1320),
                alphaKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xC6CCD6),
                    topSurface: ThemeColor(hex: 0xF1F4F8),
                    topHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.78),
                    legend: ThemeColor(hex: 0x17253B)
                ),
                modifierKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x162236),
                    topSurface: ThemeColor(hex: 0x243652),
                    topHighlight: ThemeColor(hex: 0x5473A1, alpha: 0.38),
                    legend: ThemeColor(hex: 0xE8EEF7)
                ),
                accentKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x12478F),
                    topSurface: ThemeColor(hex: 0x1E65C4),
                    topHighlight: ThemeColor(hex: 0x6BA4F2, alpha: 0.48),
                    legend: ThemeColor(hex: 0xFFFFFF)
                ),
                spaceKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0xC6CCD6),
                    topSurface: ThemeColor(hex: 0xF1F4F8),
                    topHighlight: ThemeColor(hex: 0xFFFFFF, alpha: 0.78),
                    legend: ThemeColor(hex: 0x455670)
                ),
                isLightCase: false
            )

        case .silent:
            // Topre Silent — iconic HHKB dark charcoal resin case, dark charcoal alphas, subtly deeper stealth modifiers
            return MechanicalKeyboardTheme(
                caseColor: ThemeColor(hex: 0x26282C),
                caseRimHighlight: ThemeColor(hex: 0x52565E, alpha: 0.42),
                plateColor: ThemeColor(hex: 0x111214),
                alphaKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x212327),
                    topSurface: ThemeColor(hex: 0x33363C),
                    topHighlight: ThemeColor(hex: 0x636872, alpha: 0.32),
                    legend: ThemeColor(hex: 0x9FA4AE)
                ),
                modifierKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x1B1D20),
                    topSurface: ThemeColor(hex: 0x2A2D32),
                    topHighlight: ThemeColor(hex: 0x565A63, alpha: 0.30),
                    legend: ThemeColor(hex: 0x8F949E)
                ),
                accentKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x2F333A),
                    topSurface: ThemeColor(hex: 0x464B54),
                    topHighlight: ThemeColor(hex: 0x7A808E, alpha: 0.36),
                    legend: ThemeColor(hex: 0xE6E8EC)
                ),
                spaceKey: KeycapPalette(
                    skirt: ThemeColor(hex: 0x212327),
                    topSurface: ThemeColor(hex: 0x33363C),
                    topHighlight: ThemeColor(hex: 0x636872, alpha: 0.32),
                    legend: ThemeColor(hex: 0x7E828C)
                ),
                isLightCase: false
            )
        }
    }
}
