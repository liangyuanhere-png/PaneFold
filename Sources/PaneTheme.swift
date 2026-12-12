import AppKit
import SwiftUI

enum PaneTheme {
    static let accent = adaptive(0x245BDF, 0x80A8FF)
    static let violet = adaptive(0x6545DB, 0xAA98FF)
    static let panel = adaptive(0xF4F6FB, 0x141720)
    static let surface = adaptive(0xFFFFFF, 0x202430)
    static let line = adaptive(0xDCE1ED, 0x363C4B)

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                           green: CGFloat((rgb >> 8) & 0xFF) / 255,
                           blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        })
    }
}
