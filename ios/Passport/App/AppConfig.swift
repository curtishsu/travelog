import Foundation

/// Keys that come from Config/Secrets.xcconfig through Info.plist.
struct AppConfig {
    let supabaseURL: URL
    let supabaseAnonKey: String
    let hasMapboxToken: Bool
    /// The web app's address, or nil to read trips from Supabase directly.
    let webAppURL: URL?

    static let current: AppConfig? = {
        let host = value("SupabaseHost")
        let key = value("SupabaseAnonKey")
        guard !host.isEmpty, !key.isEmpty, let url = URL(string: "https://\(host)") else { return nil }
        let webAppHost = value("WebAppHost")
        return AppConfig(
            supabaseURL: url,
            supabaseAnonKey: key,
            hasMapboxToken: value("MBXAccessToken").hasPrefix("pk."),
            webAppURL: webAppHost.isEmpty ? nil : URL(string: "https://\(webAppHost)")
        )
    }()

    private static func value(_ key: String) -> String {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}
