import SwiftUI
import UIKit

extension UIColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: CGFloat((v >> 16) & 0xff) / 255,
                  green: CGFloat((v >> 8) & 0xff) / 255,
                  blue: CGFloat(v & 0xff) / 255,
                  alpha: 1)
    }
}

extension Color {
    init(hexString: String) {
        self.init(uiColor: UIColor(hex: hexString) ?? .white)
    }
}

extension UIColor {
    // sRGB #rrggbb for the wire protocol (CSS color on the Mac side).
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        let converted: UIColor
        if let srgb = cgColor.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!,
                                        intent: .defaultIntent, options: nil) {
            converted = UIColor(cgColor: srgb)
        } else {
            converted = self
        }
        converted.getRed(&r, green: &g, blue: &b, alpha: &a)
        func c(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", c(r), c(g), c(b))
    }
}
