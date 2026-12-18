import Foundation

enum CorrectionLevel: String, CaseIterable, Sendable {
    case conservative, balanced, aggressive

    var automaticMargin: Double {
        switch self {
        case .conservative: 1.15
        case .balanced: 0.75
        case .aggressive: 0.45
        }
    }

    var splitMinimum: Int {
        switch self {
        case .conservative: 60
        case .balanced: 20
        case .aggressive: 5
        }
    }
}
