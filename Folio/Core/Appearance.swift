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
        case appearance, white, cream, sage, mist, night

        var id: Self { self }

        var title: String {
            switch self {
            case .appearance: return "跟随外观"
            case .white: return "白纸"
            case .cream: return "米黄"
            case .sage: return "雾绿"
            case .mist: return "雾蓝"
            case .night: return "纯黑"
            }
        }

        func paper(for scheme: ColorScheme) -> ReadingSettings.Paper {
            switch self {
            case .appearance: return scheme == .dark ? .folioNight : .folioDay
            case .white: return .white
            case .cream: return .cream
            case .sage: return .sage
            case .mist: return .mist
            case .night: return .dark
            }
        }
    }

    var interface = Interface.system
    var reading = Reading.appearance
}
