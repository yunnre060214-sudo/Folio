import UIKit

/// Resolve by the font's internal PostScript name, never by a translated label or filename.
/// A snapshot travels with PageGeometry so layout and display agree even after a font import.
struct EditorialFaces: Hashable, Sendable {
    enum Role: String, CaseIterable {
        case display = "FZDBSK--GBK1-0"
        case runningTitle = "FZXBSK--GBK1-0"

        var usage: String {
            self == .display ? "章号、章名与书架字标" : "阅读页眉"
        }
    }

    var hasDisplay = false
    var hasRunningTitle = false

    static func resolved() -> Self {
        Self(hasDisplay: UIFont(name: Role.display.rawValue, size: 16) != nil,
             hasRunningTitle: UIFont(name: Role.runningTitle.rawValue, size: 16) != nil)
    }

    func font(_ role: Role, size: CGFloat) -> UIFont {
        if (role == .display ? hasDisplay : hasRunningTitle),
           let face = UIFont(name: role.rawValue, size: size) { return face }
        let bold = role == .display
        if let song = UIFont(name: bold ? "STSongti-SC-Bold" : "STSongti-SC-Regular", size: size) { return song }
        let base = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
        guard let descriptor = base.fontDescriptor.withDesign(.serif) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }
}
