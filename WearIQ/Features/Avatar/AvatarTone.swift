import SwiftUI
import UIKit

/// The colour of the avatar's body: the neutral mannequin, or a skin tone the user picks.
enum AvatarTone: String, CaseIterable, Identifiable {
    case mannequin, light, medium, tan, deep

    static let storageKey = "avatarTone"

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .mannequin: "Mannequin"
        case .light: "Light"
        case .medium: "Medium"
        case .tan: "Tan"
        case .deep: "Deep"
        }
    }

    /// Red, green, blue and alpha, 0 to 1.
    var rgba: SIMD4<Float> {
        switch self {
        case .mannequin: SIMD4(0.74, 0.75, 0.77, 1)
        case .light: SIMD4(0.89, 0.73, 0.63, 1)
        case .medium: SIMD4(0.78, 0.59, 0.46, 1)
        case .tan: SIMD4(0.62, 0.43, 0.31, 1)
        case .deep: SIMD4(0.38, 0.25, 0.19, 1)
        }
    }

    var color: UIColor {
        UIColor(red: CGFloat(rgba.x), green: CGFloat(rgba.y), blue: CGFloat(rgba.z), alpha: 1)
    }
}
