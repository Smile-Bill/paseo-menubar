import Foundation

/// The version the panel shows. The packaged app reads its own Info.plist;
/// `swift run` has no bundle to read, so a bare "dev" stands in rather than
/// pretending a number the bytes do not carry.
public enum AppVersion {
    public static let display: String = {
        let packaged = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        guard let packaged, !packaged.isEmpty else { return "dev" }
        return packaged
    }()
}
