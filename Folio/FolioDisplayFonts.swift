import CoreText
import UIKit

struct FolioDisplayFonts: Hashable, Sendable {
    static let displayName = "FZDBSK--GBK1-0"
    static let captionName = "FZXBSK--GBK1-0"

    static func isDisplayFace(_ name: String) -> Bool {
        name == displayName || name == captionName
    }

    var chapter: String?
    var caption: String?

    static var current: Self {
        Self(chapter: UIFont(name: displayName, size: 26)?.fontName,
             caption: UIFont(name: captionName, size: 14)?.fontName)
    }

    static func registerBundledFaces() {
        for name in [displayName, captionName] where UIFont(name: name, size: 14) == nil {
            if let url = Bundle.main.url(forResource: name, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }

    var wordmark: UIFont {
        chapter.flatMap { UIFont(name: $0, size: 42) }
            ?? UIFont(name: "Georgia-Bold", size: 42)
            ?? UIFont.systemFont(ofSize: 42, weight: .bold)
    }

    var runningHeader: UIFont {
        caption.flatMap { UIFont(name: $0, size: 14) }
            ?? UIFont(name: "STSongti-SC-Regular", size: 14)
            ?? UIFont.systemFont(ofSize: 14, weight: .medium)
    }
}
