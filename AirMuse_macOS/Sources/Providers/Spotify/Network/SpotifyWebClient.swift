import Foundation
import Domain
import Infrastructure

// MARK: - SpotifyWebClient

/// Minimal `Sendable` client for the official Spotify Web API (`https://api.spotify.com/v1`).
/// Supplies search, user library (playlists, saved tracks, recently played), collection tracks,
/// and playback start commands targeting the Web Playback SDK device ID.
public struct SpotifyWebClient: Sendable {
    private let transport: any HTTPTransportProtocol
    private let tokenProvider: @Sendable () async -> String?

    public init(
        transport: any HTTPTransportProtocol = URLSessionHTTPTransport(),
        tokenProvider: @escaping @Sendable () async -> String?
    ) {
        self.transport = transport
        self.tokenProvider = tokenProvider
    }

    public func search(query: String, types: String = "track,album,artist,playlist", limit: Int = 20) async throws -> Data {
        try await sendAuthorized(
            method: .get,
            path: "/search",
            queryItems: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "type", value: types),
                URLQueryItem(name: "limit", value: String(limit))
            ]
        )
    }

    public func getRecentlyPlayed(limit: Int = 20) async throws -> Data {
        try await sendAuthorized(
            method: .get,
            path: "/me/player/recently-played",
            queryItems: [URLQueryItem(name: "limit", value: String(limit))]
        )
    }

    public func getUserPlaylists(limit: Int = 30) async throws -> Data {
        try await sendAuthorized(
            method: .get,
            path: "/me/playlists",
            queryItems: [URLQueryItem(name: "limit", value: String(limit))]
        )
    }

    public func getSavedTracks(limit: Int = 30) async throws -> Data {
        try await sendAuthorized(
            method: .get,
            path: "/me/tracks",
            queryItems: [URLQueryItem(name: "limit", value: String(limit))]
        )
    }

    public func getPlaylistItems(playlistID: String, limit: Int = 50) async throws -> Data {
        try await sendAuthorized(
            method: .get,
            path: "/playlists/\(playlistID)/items",
            queryItems: [URLQueryItem(name: "limit", value: String(limit))]
        )
    }

    public func getAlbumTracks(albumID: String, limit: Int = 50) async throws -> Data {
        try await sendAuthorized(
            method: .get,
            path: "/albums/\(albumID)/tracks",
            queryItems: [URLQueryItem(name: "limit", value: String(limit))]
        )
    }

    public func playTrackOnDevice(trackURI: String, deviceID: String) async throws {
        let payload: [String: Any] = ["uris": [trackURI]]
        let body = try JSONSerialization.data(withJSONObject: payload)
        _ = try await sendAuthorized(
            method: .put,
            path: "/me/player/play",
            queryItems: [URLQueryItem(name: "device_id", value: deviceID)],
            body: body
        )
    }

    private func sendAuthorized(
        method: HTTPMethod,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data? = nil
    ) async throws -> Data {
        guard let token = await tokenProvider(), !token.isEmpty else {
            throw CoreError.userCredentialInvalid
        }
        var comps = URLComponents(string: "\(SpotifyAuthConfig.apiBaseURL)\(path)")!
        if !queryItems.isEmpty {
            comps.queryItems = queryItems
        }
        guard let url = comps.url else {
            throw CoreError.transport(statusCode: nil, message: "Invalid Spotify API URL: \(path)")
        }

        var headers: [String: String] = [
            "Authorization": "Bearer \(token)",
            "Accept": "application/json"
        ]
        if body != nil {
            headers["Content-Type"] = "application/json"
        }

        let request = HTTPRequest(
            method: method,
            url: url,
            headers: headers,
            body: body,
            policy: RequestPolicy(
                totalDeadlineSeconds: 12.0,
                attemptTimeoutSeconds: 8.0,
                maxRetries: 1,
                priority: .normal,
                authScope: .publicCatalog(providerID: ProviderID.spotify.rawValue, storefront: "GLOBAL")
            )
        )
        let response = try await transport.send(request, timeoutSeconds: 10.0)
        if response.statusCode == 401 {
            throw CoreError.userCredentialInvalid
        }
        if response.statusCode == 403 {
            throw CoreError.forbidden("Spotify API 返回 HTTP 403")
        }
        if response.statusCode == 404 && path == "/me/player/play" {
            throw CoreError.engineUnavailable("未检测到活跃的 Spotify 播放设备，请确认已开启 Premium 账号并等待播放器就绪")
        }
        guard (200..<300).contains(response.statusCode) else {
            let msg = String(data: response.data, encoding: .utf8) ?? "HTTP \(response.statusCode)"
            throw CoreError.server(statusCode: response.statusCode, message: "Spotify API \(path): \(msg)")
        }
        return response.data
    }
}

// MARK: - SpotifyWebParser

public enum SpotifyWebParser: Sendable {
    public static func parseTracks(fromItemsArray items: [[String: Any]]) -> [MusicTrack] {
        items.compactMap { parseTrack(from: $0) }
    }

    public static func parseTrack(from dict: [String: Any], fallbackArtworkURL: String? = nil) -> MusicTrack? {
        guard let id = dict["id"] as? String, !id.isEmpty,
              let name = dict["name"] as? String, !name.isEmpty else {
            return nil
        }
        let artists = (dict["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
        let artistName = artists.joined(separator: ", ")
        let albumDict = dict["album"] as? [String: Any]
        let albumTitle = (albumDict?["name"] as? String) ?? ""
        let artworkURL = firstImageURL(in: albumDict?["images"]) ?? fallbackArtworkURL
        let durationMs = (dict["duration_ms"] as? Double) ?? ((dict["duration_ms"] as? Int).map(Double.init)) ?? 0
        return MusicTrack(
            id: id,
            title: name,
            artistName: artistName,
            albumTitle: albumTitle,
            durationMs: Int64(max(0, durationMs)),
            artworkURL: artworkURL.flatMap(URL.init(string:)),
            providerID: ProviderID.spotify.rawValue,
            providerTrackID: id
        )
    }

    public static func parseRecentlyPlayedSection(data: Data, scope: ResourceScope) -> BrowseSectionModel? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["items"] as? [[String: Any]] else {
            return nil
        }
        var seen = Set<String>()
        var items: [MediaCardModel] = []
        for entry in entries {
            guard let trackDict = entry["track"] as? [String: Any],
                  let track = parseTrack(from: trackDict),
                  seen.insert(track.id).inserted else {
                continue
            }
            items.append(makeTrackCard(track: track, scope: scope))
        }
        guard !items.isEmpty else { return nil }
        return BrowseSectionModel(id: "spotify_recent", title: "最近播放", items: items)
    }

    public static func parseSavedTracksSection(data: Data, scope: ResourceScope) -> BrowseSectionModel? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["items"] as? [[String: Any]] else {
            return nil
        }
        let items: [MediaCardModel] = entries.compactMap { entry in
            guard let trackDict = entry["track"] as? [String: Any],
                  let track = parseTrack(from: trackDict) else {
                return nil
            }
            return makeTrackCard(track: track, scope: scope)
        }
        guard !items.isEmpty else { return nil }
        return BrowseSectionModel(id: "spotify_saved_tracks", title: "喜欢的歌曲", items: items)
    }

    public static func parsePlaylistsSection(data: Data, scope: ResourceScope) -> BrowseSectionModel? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["items"] as? [[String: Any]] else {
            return nil
        }
        let items: [MediaCardModel] = entries.compactMap { dict in
            guard let id = dict["id"] as? String, !id.isEmpty,
                  let name = dict["name"] as? String, !name.isEmpty else {
                return nil
            }
            let owner = (dict["owner"] as? [String: Any])?["display_name"] as? String ?? "Spotify"
            let artwork = firstImageURL(in: dict["images"]).flatMap(URL.init(string:))
            let identity = ResourceIdentity(providerID: .spotify, kind: .playlist, opaqueID: id, scope: scope)
            return MediaCardModel(
                identity: identity,
                title: name,
                subtitle: owner,
                artworkURL: artwork
            )
        }
        guard !items.isEmpty else { return nil }
        return BrowseSectionModel(id: "spotify_playlists", title: "我的歌单", items: items)
    }

    public static func parseSearchPage(data: Data, route: BrowseRoute, query: String, scope: ResourceScope) -> BrowsePageModel {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return BrowsePageModel(route: route, title: "搜索：\(query)", sections: [])
        }
        var sections: [BrowseSectionModel] = []

        if let tracksObj = root["tracks"] as? [String: Any],
           let items = tracksObj["items"] as? [[String: Any]] {
            let cards = items.compactMap { dict -> MediaCardModel? in
                guard let track = parseTrack(from: dict) else { return nil }
                return makeTrackCard(track: track, scope: scope)
            }
            if !cards.isEmpty {
                sections.append(BrowseSectionModel(id: "spotify_search_tracks", title: "单曲", items: cards))
            }
        }

        if let albumsObj = root["albums"] as? [String: Any],
           let items = albumsObj["items"] as? [[String: Any]] {
            let cards = items.compactMap { dict -> MediaCardModel? in
                guard let id = dict["id"] as? String, !id.isEmpty,
                      let name = dict["name"] as? String, !name.isEmpty else {
                    return nil
                }
                let artist = ((dict["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []).joined(separator: ", ")
                let artwork = firstImageURL(in: dict["images"]).flatMap(URL.init(string:))
                let identity = ResourceIdentity(providerID: .spotify, kind: .album, opaqueID: id, scope: scope)
                return MediaCardModel(identity: identity, title: name, subtitle: artist, artworkURL: artwork)
            }
            if !cards.isEmpty {
                sections.append(BrowseSectionModel(id: "spotify_search_albums", title: "专辑", items: cards))
            }
        }

        if let playlistsObj = root["playlists"] as? [String: Any],
           let items = playlistsObj["items"] as? [[String: Any]] {
            let cards = items.compactMap { dict -> MediaCardModel? in
                guard let id = dict["id"] as? String, !id.isEmpty,
                      let name = dict["name"] as? String, !name.isEmpty else {
                    return nil
                }
                let owner = (dict["owner"] as? [String: Any])?["display_name"] as? String ?? "Spotify"
                let artwork = firstImageURL(in: dict["images"]).flatMap(URL.init(string:))
                let identity = ResourceIdentity(providerID: .spotify, kind: .playlist, opaqueID: id, scope: scope)
                return MediaCardModel(identity: identity, title: name, subtitle: owner, artworkURL: artwork)
            }
            if !cards.isEmpty {
                sections.append(BrowseSectionModel(id: "spotify_search_playlists", title: "歌单", items: cards))
            }
        }

        return BrowsePageModel(route: route, title: "搜索：\(query)", sections: sections)
    }

    public static func parseCollectionTracks(data: Data, identity: ResourceIdentity) -> CollectionTrackPage {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["items"] as? [[String: Any]] else {
            return CollectionTrackPage(tracks: [], nextCursor: nil)
        }
        let tracks: [MusicTrack]
        if identity.kind == .album {
            tracks = entries.compactMap { parseTrack(from: $0) }
        } else {
            tracks = entries.compactMap { entry in
                if let itemDict = entry["item"] as? [String: Any] {
                    return parseTrack(from: itemDict)
                }
                if let trackDict = entry["track"] as? [String: Any] {
                    return parseTrack(from: trackDict)
                }
                return nil
            }
        }
        return CollectionTrackPage(tracks: tracks, nextCursor: nil)
    }

    private static func makeTrackCard(track: MusicTrack, scope: ResourceScope) -> MediaCardModel {
        let identity = ResourceIdentity(providerID: .spotify, kind: .song, opaqueID: track.id, scope: scope)
        return MediaCardModel(
            identity: identity,
            title: track.title,
            subtitle: track.artistName,
            artworkURL: track.artworkURL,
            track: track
        )
    }

    private static func firstImageURL(in node: Any?) -> String? {
        guard let images = node as? [[String: Any]] else { return nil }
        return images.first?["url"] as? String
    }
}
