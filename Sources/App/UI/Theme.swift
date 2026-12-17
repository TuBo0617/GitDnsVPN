import SwiftUI

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

enum Palette {
    static let bg = Color(hex: 0x0A0D12)
    static let card = Color(hex: 0x121821)
    static let stroke = Color(hex: 0x1F2A39)
    static let green = Color(hex: 0x3FB950)
    static let blue = Color(hex: 0x58A6FF)
    static let red = Color(hex: 0xF85149)
    static let orange = Color(hex: 0xD29922)
    static let textMain = Color(hex: 0xE6EDF3)
    static let textSub = Color(hex: 0x8B949E)
}