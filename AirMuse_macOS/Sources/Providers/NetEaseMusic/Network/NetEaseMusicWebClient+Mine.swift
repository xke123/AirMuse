import Foundation
import Domain
import Infrastructure

// MARK: - NetEaseMusicWebClient + Mine (我的音乐)

extension NetEaseMusicWebClient {

    /// Resolves and caches the authenticated NetEase user ID.
    /// Throws `CoreError.userCredentialInvalid` when no authenticated cookie session is available.
    public func resolveCurrentUserID() async throws -> String {
        guard await hasAuthenticatedSession() else {
            cachedUserID = nil
            throw CoreError.userCredentialInvalid
        }
        if let cached = cachedUserID, !cached.isEmpty {
            return cached
        }
        let profile = try await fetchAccountInfo()
        cachedUserID = profile.userID
        return profile.userID
    }

    /// Fetches playlists created and collected by the user (`/weapi/user/playlist`).
    public func fetchUserPlaylistsData(
        userID: String,
        offset: Int = 0,
        limit: Int = 100
    ) async throws -> Data {
        let trimmed = userID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let numericUID = Int64(trimmed) else {
            throw CoreError.userCredentialInvalid
        }
        let payload: [String: Any] = [
            "uid": numericUID,
            "limit": limit,
            "offset": offset,
            "includeVideo": true
        ]
        return try await postWeapi(
            weapiPath: "/weapi/user/playlist",
            payload: payload,
            allowAnonymousFallback: false
        )
    }

    /// Fetches all liked song IDs for the authenticated user (`/weapi/song/like/get`).
    public func fetchLikedSongIDsData(userID: String) async throws -> Data {
        let trimmed = userID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let numericUID = Int64(trimmed) else {
            throw CoreError.userCredentialInvalid
        }
        let payload: [String: Any] = [
            "uid": numericUID
        ]
        return try await postWeapi(
            weapiPath: "/weapi/song/like/get",
            payload: payload,
            allowAnonymousFallback: false
        )
    }

    /// Fetches followed/subscribed artists for the authenticated user (`/weapi/artist/sublist`).
    public func fetchFollowedArtistsData(
        offset: Int = 0,
        limit: Int = 50
    ) async throws -> Data {
        guard await hasAuthenticatedSession() else {
            throw CoreError.userCredentialInvalid
        }
        let payload: [String: Any] = [
            "limit": limit,
            "offset": offset,
            "total": true
        ]
        return try await postWeapi(
            weapiPath: "/weapi/artist/sublist",
            payload: payload,
            allowAnonymousFallback: false
        )
    }
}
