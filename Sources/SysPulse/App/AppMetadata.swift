import Foundation

public struct AppMetadata {
    public static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.23"
    }

    public static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "100"
    }

    public static var channel: String {
        let raw = (Bundle.main.infoDictionary?["SysPulseChannel"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return (raw?.isEmpty == false) ? raw! : "release"
    }

    public static var isPreRelease: Bool {
        channel != "release"
    }

    public static var channelLabel: String? {
        switch channel {
        case "beta": return "Beta"
        case "debug": return "Debug"
        default: return nil
        }
    }

    public static var versionDisplay: String {
        if let label = channelLabel {
            return "v\(version) \(label)"
        }
        return "v\(version)"
    }

    public static var fullVersionDisplay: String {
        let suffix = channelLabel.map { " \($0)" } ?? ""
        return "版本 \(version)\(suffix) (Build \(build))"
    }
}
