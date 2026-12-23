import Foundation
import Domain

// MARK: - QQMusicHomeParser
extension QQMusicHomeParser {
    // MARK: - Toplist (排行榜)

    public struct ToplistEntry: Sendable {
        public let topID: Int
        public let title: String
        public let period: String
        public let groupID: String
        public let groupTitle: String
    }

    public static func parseToplistCatalog(_ data: Data) -> [ToplistEntry] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let groups = body["group"] as? [[String: Any]] else {
            return []
        }

        var results: [ToplistEntry] = []
        for (gIdx, group) in groups.enumerated() {
            let groupTitle = ((group["groupName"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !groupTitle.isEmpty,
                  let toplists = group["toplist"] as? [[String: Any]],
                  !toplists.isEmpty else {
                continue
            }
            let groupID = "qq_toplist_grp_\(gIdx)"
            for item in toplists {
                let topID = (item["topId"] as? Int) ?? (item["topId"] as? NSNumber)?.intValue ?? 0
                let title = ((item["title"] as? String) ?? (item["musichallTitle"] as? String) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard topID > 0, !title.isEmpty else { continue }
                let period = ((item["period"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                results.append(ToplistEntry(
                    topID: topID,
                    title: title,
                    period: period,
                    groupID: groupID,
                    groupTitle: groupTitle
                ))
            }
        }
        return results
    }

    public static func parseToplistDetailData(_ data: Data, scope: ResourceScope) -> [MediaCardModel] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let songs = body["songInfoList"] as? [[String: Any]] else {
            return []
        }
        return songs.enumerated().compactMap { idx, dict in
            guard let track = parseTrack(from: dict) else { return nil }
            let identity = ResourceIdentity(
                providerID: .qqMusic,
                kind: .song,
                opaqueID: track.id,
                scope: scope
            )
            return MediaCardModel(
                identity: identity,
                title: track.title,
                subtitle: "#\(idx + 1) · \(track.artistName)",
                artworkURL: track.artworkURL,
                track: track
            )
        }
    }

    public static func buildToplistSections(
        entries: [ToplistEntry],
        firstItems: [MediaCardModel],
        scope: ResourceScope
    ) -> [BrowseSectionModel] {
        entries.enumerated().map { idx, entry in
            let lazy = BrowseRoute(
                providerID: .qqMusic,
                scope: scope,
                kind: .section(id: "qq_toplist:\(entry.topID):\(entry.period)", title: entry.title)
            )
            let isFirst = (idx == 0)
            let items = isFirst ? firstItems : []
            return BrowseSectionModel(
                id: "qq_toplist_\(entry.topID)",
                title: entry.title,
                items: items,
                groupID: entry.groupID,
                groupTitle: entry.groupTitle,
                lazyRoute: items.isEmpty ? lazy : nil
            )
        }
    }

    // MARK: - New Albums (新碟)

    public struct NewAlbumArea: Sendable {
        public let id: Int
        public let name: String
    }

    public static func parseNewAlbumAreas(_ data: Data) -> [NewAlbumArea] {
        if !data.isEmpty,
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let req = root["req"] as? [String: Any],
           let body = req["data"] as? [String: Any],
           let areas = body["area"] as? [[String: Any]] {
            let parsed = areas.compactMap { item -> NewAlbumArea? in
                let id = (item["id"] as? Int) ?? (item["id"] as? NSNumber)?.intValue ?? 0
                let name = ((item["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard id > 0, !name.isEmpty else { return nil }
                return NewAlbumArea(id: id, name: name)
            }
            if !parsed.isEmpty {
                return parsed
            }
        }
        return [
            NewAlbumArea(id: 1, name: "内地"),
            NewAlbumArea(id: 2, name: "港台"),
            NewAlbumArea(id: 3, name: "欧美"),
            NewAlbumArea(id: 4, name: "韩国"),
            NewAlbumArea(id: 5, name: "日本")
        ]
    }

    public static func parseNewAlbumsData(_ data: Data, scope: ResourceScope) -> [MediaCardModel] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let albums = body["albums"] as? [[String: Any]] else {
            return []
        }
        return albums.compactMap { parseAlbumCard(from: $0, scope: scope) }
    }

    public static func parseAlbumDetailData(
        _ data: Data,
        begin: Int,
        identity: ResourceIdentity
    ) -> CollectionTrackPage {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let rawList = body["songList"] as? [[String: Any]] else {
            return CollectionTrackPage(tracks: [])
        }
        let tracks = rawList.compactMap { entry -> MusicTrack? in
            if let songInfo = entry["songInfo"] as? [String: Any] {
                return parseTrack(from: songInfo)
            }
            return parseTrack(from: entry)
        }
        let totalCount = (body["totalNum"] as? Int)
            ?? (body["totalNum"] as? NSNumber)?.intValue
            ?? tracks.count
        let nextCursor: PageCursor?
        if !tracks.isEmpty && (begin + tracks.count) < totalCount {
            nextCursor = PageCursor(
                opaqueToken: String(begin + tracks.count),
                providerID: .qqMusic,
                scope: identity.scope,
                routeFingerprint: "collection:\(identity.kind.rawValue):\(identity.opaqueID)"
            )
        } else {
            nextCursor = nil
        }
        return CollectionTrackPage(tracks: tracks, nextCursor: nextCursor, totalCount: totalCount)
    }

    // MARK: - Playlist Plaza Tags (分类歌单)

    public struct PlaylistTagEntry: Sendable {
        public let id: Int
        public let name: String
        public let groupID: String
        public let groupTitle: String
    }

    public static func parsePlaylistAllTags(_ data: Data) -> [PlaylistTagEntry] {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let groups = body["v_group"] as? [[String: Any]] else {
            return []
        }

        var results: [PlaylistTagEntry] = []
        var seenTagIDs: Set<Int> = []
        for (gIdx, group) in groups.enumerated() {
            let groupTitle = ((group["group_name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !groupTitle.isEmpty,
                  let items = group["v_item"] as? [[String: Any]],
                  !items.isEmpty else {
                continue
            }
            let groupID = "qq_pl_grp_\(gIdx)"
            for item in items {
                let source = (item["source"] as? Int) ?? (item["source"] as? NSNumber)?.intValue ?? 0
                guard source == 0 else { continue }
                let tagID = (item["id"] as? Int) ?? (item["id"] as? NSNumber)?.intValue ?? 0
                let name = ((item["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard tagID > 0, !name.isEmpty, seenTagIDs.insert(tagID).inserted else { continue }
                results.append(PlaylistTagEntry(
                    id: tagID,
                    name: name,
                    groupID: groupID,
                    groupTitle: groupTitle
                ))
            }
        }
        return results
    }

    public static func buildPlaylistCategorySections(
        tags: [PlaylistTagEntry],
        firstItems: [MediaCardModel],
        scope: ResourceScope
    ) -> [BrowseSectionModel] {
        tags.enumerated().map { idx, tag in
            let lazy = BrowseRoute(
                providerID: .qqMusic,
                scope: scope,
                kind: .section(id: "qq_pl_cat:\(tag.id)", title: tag.name)
            )
            let isFirst = (idx == 0)
            let items = isFirst ? firstItems : []
            return BrowseSectionModel(
                id: "qq_pl_tag_\(tag.id)",
                title: tag.name,
                items: items,
                groupID: tag.groupID,
                groupTitle: tag.groupTitle,
                lazyRoute: items.isEmpty ? lazy : nil
            )
        }
    }

    // MARK: - Radar / Radio (雷达)

    public static func parseRadioListPage(
        _ data: Data,
        route: BrowseRoute,
        scope: ResourceScope
    ) -> BrowsePageModel {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let groups = body["radio_list"] as? [[String: Any]] else {
            return BrowsePageModel(route: route, title: "雷达", sections: [])
        }

        var sections: [BrowseSectionModel] = []
        for (idx, group) in groups.enumerated() {
            let groupTitle = ((group["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !groupTitle.isEmpty,
                  let list = group["list"] as? [[String: Any]],
                  !list.isEmpty else {
                continue
            }
            let cards = list.compactMap { parseRadioCard(from: $0, scope: scope) }
            guard !cards.isEmpty else { continue }
            sections.append(BrowseSectionModel(
                id: "qq_radar_grp_\(idx)",
                title: groupTitle,
                items: cards
            ))
        }

        return BrowsePageModel(route: route, title: "雷达", sections: sections)
    }

    public static func parseRadioSongsData(
        _ data: Data,
        identity: ResourceIdentity
    ) -> CollectionTrackPage {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let rawSongs = body["track_list"] as? [[String: Any]] else {
            return CollectionTrackPage(tracks: [])
        }
        let tracks = rawSongs.compactMap { parseTrack(from: $0) }
        return CollectionTrackPage(tracks: tracks, nextCursor: nil, totalCount: tracks.count)
    }

}
