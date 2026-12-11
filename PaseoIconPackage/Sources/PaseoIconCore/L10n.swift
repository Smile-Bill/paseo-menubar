import Foundation

/// Shared strings for the AppKit, SwiftUI, and tray model surfaces.
public enum L10n {
    private static let bundle = AppResourceBundle.resolve(bundleName: "PaseoIconPackage_PaseoIconCore") { .module }

    public static func text(_ key: String) -> String {
        bundle.localizedString(forKey: key, value: key, table: nil)
    }

    public static func format(_ key: String, _ arguments: any CustomStringConvertible...) -> String {
        let values: [CVarArg] = arguments.map { value in
            if let integer = value as? Int { return integer.formatted() }
            return value.description
        }
        return String(format: text(key), locale: .current, arguments: values)
    }
}
