// UIKit host types. iOS ignores `CALayer.filters` and `compositingFilter`, so
// the renderer bakes row blur into bitmaps (vImage) and draws emphasis glow as
// a layer shadow cast by the glyph outlines.

import CoreGraphics
import UIKit

/// The native view class `LyricsView` inherits from: `UIView` on iOS.
public typealias MelismaPlatformView = UIView

enum PlatformColor {
    /// White with the given alpha.
    static func white(alpha: Double = 1) -> CGColor {
        return UIColor(white: 1, alpha: alpha).cgColor
    }

    static var clear: CGColor {
        return UIColor.clear.cgColor
    }

    static func srgb(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double) -> CGColor {
        return UIColor(red: red, green: green, blue: blue, alpha: alpha).cgColor
    }

    static func displayP3(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double) -> CGColor {
        return UIColor(displayP3Red: red, green: green, blue: blue, alpha: alpha).cgColor
    }
}
