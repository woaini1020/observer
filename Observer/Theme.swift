import UIKit

enum Theme {
    static let bg      = UIColor(red: 0.055, green: 0.063, blue: 0.086, alpha: 1) // #0E1016
    static let panel   = UIColor(red: 0.086, green: 0.102, blue: 0.141, alpha: 1) // #161A24
    static let panel2  = UIColor(red: 0.110, green: 0.129, blue: 0.188, alpha: 1) // #1C2130
    static let stroke  = UIColor(white: 1.0, alpha: 0.08)
    static let ink     = UIColor(white: 0.97, alpha: 1)
    static let dim     = UIColor(white: 0.62, alpha: 1)
    static let faint   = UIColor(white: 0.48, alpha: 1)

    static let mint    = UIColor(red: 0.361, green: 0.937, blue: 0.722, alpha: 1) // #5CEFB8
    static let amber   = UIColor(red: 1.000, green: 0.722, blue: 0.318, alpha: 1) // #FFB851
    static let coral   = UIColor(red: 1.000, green: 0.420, blue: 0.380, alpha: 1) // #FF6B61

    static let radius: CGFloat = 22
    static let cardRadius: CGFloat = 24

    static func font(_ size: CGFloat, _ weight: UIFont.Weight = .semibold) -> UIFont {
        return UIFont.systemFont(ofSize: size, weight: weight)
    }

    static func mono(_ size: CGFloat, _ weight: UIFont.Weight = .bold) -> UIFont {
        return UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    }
}
