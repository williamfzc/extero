// Adaptive dark/light SwiftUI tokens mirroring Tearoom's 95% neutral / 5% micro-accent palette.
// Sole source of raw color and spacing constants for ExteroApp (see DESIGN.md).

import AppKit
import SwiftUI

enum Theme {
    private static func adaptive(dark: UInt32, darkAlpha: CGFloat = 1, light: UInt32, lightAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            let alpha = isDark ? darkAlpha : lightAlpha
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0
            let b = CGFloat(hex & 0xFF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
        })
    }

    static let bg = adaptive(dark: 0x191919, light: 0xFFFFFF)
    static let railBg = adaptive(dark: 0x141414, light: 0xF7F7F7)
    static let surface = adaptive(dark: 0x242424, light: 0xFFFFFF)
    static let surfaceSubtle = adaptive(dark: 0x2C2C2C, light: 0xF0F0F0)
    static let border = adaptive(dark: 0xFFFFFF, darkAlpha: 0.08, light: 0x000000, lightAlpha: 0.08)
    static let ink = adaptive(dark: 0xEBEBEB, light: 0x262626)
    static let muted = adaptive(dark: 0x9B9B9B, light: 0x6B6B6B)
    static let faint = adaptive(dark: 0x6F6F6F, light: 0x919191)
    static let accent = adaptive(dark: 0x78A860, light: 0x4D7C3D)
    static let warn = adaptive(dark: 0xE2A93B, light: 0xB4690E)
    static let warnBg = adaptive(dark: 0xE2A93B, darkAlpha: 0.11, light: 0xB4690E, lightAlpha: 0.09)

    static let width: CGFloat = 320
    static let padH: CGFloat = 16
    static let padV: CGFloat = 12
    static let radiusSm: CGFloat = 6
    static let radiusMd: CGFloat = 8
}
