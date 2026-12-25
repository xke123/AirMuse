import Foundation

// MARK: - SpotifyAuthConfig

/// Shared constants and non-secret configuration persistence for Spotify OAuth 2.0 PKCE.
/// Never stores client secrets, access tokens, or refresh tokens in `UserDefaults`.
public enum SpotifyAuthConfig: Sendable {
    public static let dataStoreIdentifier = UUID(uuidString: "C4D1E92A-7B34-4F6E-9A51-8E2D0B7C5F11")!
    public static let loopbackPort: UInt16 = 43824
    public static let redirectURI = "http://127.0.0.1:43824/callback"
    public static let apiBaseURL = "https://api.spotify.com/v1"
    public static let authorizeURL = "https://accounts.spotify.com/authorize"
    public static let tokenURL = "https://accounts.spotify.com/api/token"
    public static let webOrigin = "https://open.spotify.com"
    public static let developerDashboardURL = "https://developer.spotify.com/dashboard"

    public static let scopes: [String] = [
        "streaming",
        "user-read-email",
        "user-read-private",
        "user-library-read",
        "playlist-read-private",
        "playlist-read-collaborative",
        "user-read-recently-played",
        "user-read-playback-state",
        "user-modify-playback-state"
    ]

    public static let clientIDDefaultsKey = "mlog.spotify.client_id"

    public static func loadClientID() -> String {
        UserDefaults.standard.string(forKey: clientIDDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    public static func saveClientID(_ clientID: String) {
        let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: clientIDDefaultsKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: clientIDDefaultsKey)
        }
    }
}
