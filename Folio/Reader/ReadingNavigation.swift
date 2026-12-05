import SwiftUI

enum PageTurnStyle: String, CaseIterable {
    case instant = "无动画", slide = "水平滑动"

    static let defaultStyle = Self.slide
}

enum PageTapZone: String, CaseIterable {
    case edges = "两侧", wide = "加宽两侧"
    case leftHand = "左手", rightHand = "右手", disabled = "关闭"

    func direction(x: CGFloat, y: CGFloat) -> Int? {
        switch self {
        case .edges, .wide:
            let edge: CGFloat = self == .wide ? 0.33 : 0.22
            if x < edge { return -1 }
            if x > 1 - edge { return 1 }
        case .leftHand, .rightHand:
            if self == .leftHand ? x < 0.33 : x > 0.67 { return y < 0.5 ? -1 : 1 }
        case .disabled:
            break
        }
        return nil
    }

    var instructions: String {
        switch self {
        case .edges, .wide: return "点左侧上一页，点右侧下一页，点中间显示工具栏。"
        case .leftHand: return "点左上区域上一页，点左下区域下一页。"
        case .rightHand: return "点右上区域上一页，点右下区域下一页。"
        case .disabled: return "左右滑动翻页，点按显示工具栏。"
        }
    }
}

struct ReadingProgress {
    let source: NSString

    private var lastOffset: Int { max(0, source.length - 1) }

    func fraction(for offset: Int) -> Double {
        guard lastOffset > 0 else { return 0 }
        return Double(min(lastOffset, max(0, offset))) / Double(lastOffset)
    }

    func offset(at fraction: Double) -> Int {
        guard fraction.isFinite else { return 0 }
        return aligned(Int((min(1, max(0, fraction)) * Double(lastOffset)).rounded()))
    }

    func aligned(_ offset: Int) -> Int {
        guard source.length > 0 else { return 0 }
        return source.rangeOfComposedCharacterSequence(at: min(lastOffset, max(0, offset))).location
    }
}

struct CrossPageSelection {
    let anchor: NSRange
    var endpoint: NSRange?

    var range: NSRange { endpoint.map { NSUnionRange(anchor, $0) } ?? anchor }

    func text(in source: NSString) -> String? {
        let range = range
        guard endpoint != nil, range.location >= 0, range.location <= source.length,
              range.length <= source.length - range.location else { return nil }
        return source.substring(with: range)
    }
}

struct ReadingNavigationControls: View {
    @AppStorage("folio.pageTurnStyle") private var style = PageTurnStyle.defaultStyle
    @AppStorage("folio.pageTapZone") private var tapZone = PageTapZone.edges
    @AppStorage("folio.pageTurnHaptics") private var haptics = false

    var body: some View {
        SettingsGroup(title: "翻页", detail: tapZone.instructions) {
            SettingsChoice(title: "翻页动画", values: PageTurnStyle.allCases, selection: $style, label: \.rawValue)
            SettingsRule()
            SettingsChoice(title: "点按翻页", values: PageTapZone.allCases, selection: $tapZone, label: \.rawValue)
            SettingsRule()
            FolioToggle(title: "翻页触感", isOn: $haptics)
                .tint(FolioColors.toggle)
                .settingsRow()
        }
    }
}
