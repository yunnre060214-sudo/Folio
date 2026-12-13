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
    static func readingSerif(size: CGFloat, weight: Int) -> UIFont {
        let name: String
        switch weight {
        case 900...: name = "Black"
        case 700...: name = "Bold"
        case 600...: name = "SemiBold"
        case 500...: name = "Medium"
        default: name = "Regular"
        }
        if let face = UIFont(name: "FolioUINotoSerifSC-" + name, size: size) { return face }
        if let face = UIFont(name: serif, size: size) {
            let variation = UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)
            let wght = NSNumber(value: 0x77676874)
            let descriptor = face.fontDescriptor.addingAttributes([variation: [wght: NSNumber(value: weight)]])
            return UIFont(descriptor: descriptor, size: size)
        }
        if let song = UIFont(name: weight >= 600 ? "STSongti-SC-Bold" : "STSongti-SC-Regular", size: size) {
            return song
        }
        let fallback = UIFont.systemFont(ofSize: size, weight: weight >= 600 ? .bold : .regular)
        return UIFont(descriptor: fallback.fontDescriptor.withDesign(.serif) ?? fallback.fontDescriptor, size: size)
    }
}
