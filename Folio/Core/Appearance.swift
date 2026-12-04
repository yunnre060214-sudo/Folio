import SwiftUI
import UIKit

struct AppearanceSettings: Codable, Equatable {
    enum Interface: String, Codable, CaseIterable, Identifiable {
        case system, light, dark

        var id: Self { self }

        var title: String {
            switch self {
            case .system: return "跟随系统"
            case .light: return "浅色"
            case .dark: return "深色"
            }
        }

        var interfaceStyle: UIUserInterfaceStyle {
            switch self {
            case .system: return .unspecified
            case .light: return .light
            case .dark: return .dark
            }
        }
    }

    enum Reading: String, Codable, CaseIterable, Identifiable {
        case appearance, white, night

        var id: Self { self }

        var title: String {
            switch self {
            case .appearance: return "跟随外观"
            case .white: return "白纸"
            case .night: return "夜间模式"
            }
        }

        func paper(for scheme: ColorScheme) -> ReadingSettings.Paper {
            switch self {
            case .appearance: return scheme == .dark ? .dark : .white
            case .white: return .white
            case .night: return .dark
            }
        }
    }

    var interface = Interface.system
    var reading = Reading.appearance
}
