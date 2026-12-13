import SwiftUI
import UIKit

/// A decorative Material Symbols Rounded glyph from the Folio design.
/// Use the containing control's accessibility label and tap-target frame.
struct FolioSymbol: View {
    static let opticalSizes: [String: [String: [Int]]] = [
        "addmark": ["light": [24]],
        "arrow": ["regular": [22]],
        "book": ["light": [22, 23]],
        "check": ["light": [19], "regular": [24]],
        "checkcircle": ["light": [49]],
        "clock": ["light": [22]],
        "close": ["light": [19, 24]],
        "edit": ["light": [20, 22]],
        "file": ["light": [22, 36]],
        "font": ["light": [22], "regular": [27]],
        "grid": ["light": [24]],
        "info": ["light": [22]],
        "left": ["light": [24]],
        "link": ["light": [21]],
        "list": ["light": [22, 24]],
        "mark": ["light": [24, 36], "regular": [27]],
        "marked": ["light": [20, 22], "regular": [31]],
        "minus": ["light": [20]],
        "more": ["light": [18, 19, 20, 24]],
        "notes": ["light": [22]],
        "pen": ["light": [20]],
        "pin": ["light": [22]],
        "plus": ["light": [20, 26]],
        "progress": ["light": [22], "regular": [27]],
        "refresh": ["light": [22]],
        "right": ["light": [19, 20, 21, 23, 24]],
        "search": ["light": [24, 36], "regular": [27]],
        "settings": ["light": [22, 24]],
        "share": ["light": [22]],
        "shelf": ["light": [22]],
        "sort": ["light": [23]],
        "toc": ["light": [36], "regular": [27]],
        "trash": ["light": [22]],
        "undo": ["light": [22]],
        "warning": ["light": [22, 23, 36]],
    ]

    let name: String
    let size: CGFloat
    let weight: Font.Weight
    @ScaledMetric(relativeTo: .body) private var scale = 1.0

    init(_ name: String, size: CGFloat = 24, weight: Font.Weight = .light) {
        self.name = name
        self.size = size
        self.weight = weight
    }

    var body: some View {
        let inset = size * min(max(scale, 0.8), 1.28)
        let designation = weight == .light || weight == .ultraLight || weight == .thin ? "light" : "regular"
        Group {
            if let asset = assetName(designation: designation), let image = UIImage(named: asset) {
                Image(uiImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: name)
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: inset, height: inset)
        .accessibilityHidden(true)
    }

    func assetName(designation: String) -> String? {
        let key = name.lowercased()
        guard let weights = Self.opticalSizes[key] else { return nil }
        let alternate = designation == "light" ? "regular" : "light"
        let chosen = weights[designation] != nil ? designation : alternate
        guard let closest = weights[chosen]?.min(by: {
            abs(CGFloat($0) - size) < abs(CGFloat($1) - size)
        }) else { return nil }
        return "FolioSymbol-\(key)-\(chosen)-\(closest)"
    }
}
