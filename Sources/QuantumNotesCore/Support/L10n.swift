import Foundation

/// Message lookup for strings produced outside SwiftUI (errors, status messages, the `qn` tool).
///
/// The Hungarian text itself is the lookup key, as in the SwiftUI views, and is returned unchanged
/// when a table has no entry. Translations live in `Resources/Localization/<lang>.lproj`.
/// In the app these are part of the main bundle. The command-line tool finds them in a
/// `Localization` folder next to the executable, or in the folder named by `QN_LOCALIZATION`.
/// Version of the running build, from the Info.plist that `scripts/build-app.sh` writes into the
/// app bundle and embeds into the executables. "dev" for plain `swift build` / `swift run`.
public enum AppVersion {
    public static var display: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["QNVersion"] as? String ?? info["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info["CFBundleVersion"] as? String
        return build.map { "\(version) (\($0))" } ?? version
    }
}

public enum L10n {
    public static let supportedLanguages = ["hu", "en", "de"]
    public static let fallbackLanguage = "en"

    private static let bundle: Bundle = resolveBundle()

    /// Looks `key` up in the current language and substitutes `args` (`%@`, `%lld`).
    public static func tr(_ key: String, _ args: CVarArg...) -> String {
        format(key, in: bundle, arguments: args)
    }

    /// Same as `tr`, for an explicit language. Used by tests and by tools that pick a language themselves.
    public static func tr(_ key: String, language: String, in directory: URL, _ args: CVarArg...) -> String {
        guard let table = Bundle(url: directory.appendingPathComponent("\(language).lproj")) else {
            return format(key, in: .main, arguments: args)
        }
        return format(key, in: table, arguments: args)
    }

    static func format(_ key: String, in bundle: Bundle, arguments: [CVarArg]) -> String {
        let pattern = bundle.localizedString(forKey: key, value: key, table: nil)
        return arguments.isEmpty ? pattern : String(format: pattern, locale: Locale.current, arguments: arguments)
    }

    /// Language codes in `preferences` order that the app has a translation for.
    public static func bestLanguage(for preferences: [String]) -> String {
        for preference in preferences {
            let code = preference.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
            if supportedLanguages.contains(code) { return code }
        }
        return fallbackLanguage
    }

    // MARK: - Bundle lookup

    private static func resolveBundle() -> Bundle {
        // The app bundle contains the .lproj folders directly.
        if Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "en") != nil {
            return .main
        }
        // Command-line tool: pick the language ourselves and use that folder as a flat bundle.
        guard let directory = commandLineLocalizationDirectory() else { return .main }
        let environment = ProcessInfo.processInfo.environment
        let preferences = [environment["QN_LANG"], environment["LC_ALL"], environment["LC_MESSAGES"], environment["LANG"]]
            .compactMap { $0 } + Locale.preferredLanguages
        let language = bestLanguage(for: preferences)
        return Bundle(url: directory.appendingPathComponent("\(language).lproj")) ?? .main
    }

    private static func commandLineLocalizationDirectory() -> URL? {
        let environment = ProcessInfo.processInfo.environment
        var candidates: [URL] = []
        if let custom = environment["QN_LOCALIZATION"] { candidates.append(URL(fileURLWithPath: custom)) }
        if let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            candidates.append(executable.deletingLastPathComponent().appendingPathComponent("Localization"))
        }
        return candidates.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("en.lproj").path) }
    }
}
