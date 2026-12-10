import Foundation

/// Resolves a SwiftPM resource bundle across packaged `.app` bundles and
/// `swift run` development launches.
public enum AppResourceBundle {
    /// Looks in `Bundle.main.resourceURL` (`Contents/Resources`) before
    /// evaluating `Bundle.module`, because SwiftPM's generated accessor traps
    /// when the bundle lives inside `Contents/Resources` of a packaged `.app`.
    public static func resolve(
        bundleName: String,
        mainResourceURL: URL? = Bundle.main.resourceURL,
        fallback: () -> Bundle
    ) -> Bundle {
        if let url = mainResourceURL?.appendingPathComponent("\(bundleName).bundle", isDirectory: true),
           let bundle = Bundle(url: url) {
            return bundle
        }
        return fallback()
    }
}
