import CoreText
import UIKit

/// PostScript names of the four namespaced variable fonts in UIAppFonts.
/// Their OFL notices travel in the app. No user-imported file is embedded.
enum FolioTypeface {
    static let sans = "FolioUINotoSansSC-Thin"
    static let serif = "FolioUINotoSerifSC-ExtraLight"
    static let numbers = "FolioUIDMSans-9ptRegular"
    static let brand = "FolioUINewsreader16pt-Regular"

    /// Use a named face when Core Text exposes it, or explicitly set the OpenType
    /// weight axis on the variable face. The same UIFont feeds layout and drawing.
    private static func variableFace(_ base: String, size: CGFloat, weight: Int) -> UIFont? {
        let name: String
        switch weight {
        case 900...: name = "Black"
        case 700...: name = "Bold"
        case 600...: name = "SemiBold"
        case 500...: name = "Medium"
        default: name = "Regular"
        }
        let family = base.prefix(while: { $0 != "-" })
        if let face = UIFont(name: String(family) + "-" + name, size: size) { return face }
        if let face = UIFont(name: base, size: size) {
            let variation = UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)
            let wght = NSNumber(value: 0x77676874)
            let descriptor = face.fontDescriptor.addingAttributes([variation: [wght: NSNumber(value: weight)]])
            return UIFont(descriptor: descriptor, size: size)
        }
        return nil
    }

    static func interfaceText(size: CGFloat) -> UIFont {
        variableFace(sans, size: size, weight: 400) ?? .systemFont(ofSize: size)
    }

    static func chapterNumber(size: CGFloat) -> UIFont {
        variableFace(sans, size: size, weight: 500) ?? .systemFont(ofSize: size, weight: .medium)
    }

    static func readingSerif(size: CGFloat, weight: Int) -> UIFont {
        if let face = variableFace(serif, size: size, weight: weight) { return face }
        if let song = UIFont(name: weight >= 600 ? "STSongti-SC-Bold" : "STSongti-SC-Regular", size: size) {
            return song
        }
        let fallback = UIFont.systemFont(ofSize: size, weight: weight >= 600 ? .bold : .regular)
        return UIFont(descriptor: fallback.fontDescriptor.withDesign(.serif) ?? fallback.fontDescriptor, size: size)
    }
}
