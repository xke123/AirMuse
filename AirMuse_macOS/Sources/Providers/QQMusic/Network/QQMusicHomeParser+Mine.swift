import Foundation
import Domain

// MARK: - QQMusicHomeParser
extension QQMusicHomeParser {
    // MARK: - Mine (我的)

    public static func parseMineLikedSongsPage(
        _ data: Data,
        offset: Int,
        scope: ResourceScope
    ) -> BrowseSectionModel {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req"] as? [String: Any],
              let body = req["data"] as? [String: Any],
              let rawSongs = body["songlist"] as? [[String: Any]] else {
            return BrowseSectionModel(id: "qq_mine_songs", title: "歌曲", items: [])
        }
        let cards = rawSongs.compactMap { parseSongCard(from: $0, scope: scope) }
        let totalCount = (body["total_song_num"] as? Int)
            ?? (body["total_song_num"] as? NSNumber)?.intValue
        let hasMore: Bool
        if let hm = body["hasmore"] as? Int {
            hasMore = hm != 0
        } else if let hm = body["hasmore"] as? Bool {
            hasMore = hm
        } else if let totalCount {
            hasMore = (offset + cards.count) < totalCount
        } else {
            hasMore = false
        }
        let nextCursor: PageCursor?
        if hasMore && !cards.isEmpty {
            nextCursor = PageCursor(
                opaqueToken: "qq_mine_songs:\(offset + cards.count)",
                providerID: .qqMusic,
                scope: scope,
                routeFingerprint: "qq_mine_songs"
            )
        } else {
            nextCursor = nil
        }
        return BrowseSectionModel(
            id: "qq_mine_songs",
            title: "歌曲",
            items: cards,
            nextCursor: nextCursor
        )
    }

    public static func parseMineCollectedAlbumsPage(
        _ data: Data,
        offset: Int,
        scope: ResourceScope
    ) -> BrowseSectionModel {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return BrowseSectionModel(id: "qq_mine_albums", title: "专辑", items: [])
        }
        let body: [String: Any]?
        if let req = root["req"] as? [String: Any], let reqData = req["data"] as? [String: Any] {
            body = reqData
        } else {
            body = root["data"] as? [String: Any]
        }
        guard let body else {
            return BrowseSectionModel(id: "qq_mine_albums", title: "专辑", items: [])
        }
        let rawList = (body["v_list"] as? [[String: Any]])
            ?? (body["albumlist"] as? [[String: Any]])
            ?? (body["album_list"] as? [[String: Any]])
            ?? (body["list"] as? [[String: Any]])
            ?? []
        let cards = rawList.compactMap { dict -> MediaCardModel? in
            let mid = ((dict["mid"] as? String)
                ?? (dict["album_mid"] as? String)
                ?? (dict["albummid"] as? String)
                ?? (dict["albumMID"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let title = ((dict["name"] as? String)
                ?? (dict["title"] as? String)
                ?? (dict["album_name"] as? String)
                ?? (dict["albumname"] as? String)
                ?? (dict["albumName"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !mid.isEmpty, !title.isEmpty else { return nil }

            let singers = (dict["v_singer"] as? [[String: Any]])
                ?? (dict["singers"] as? [[String: Any]])
                ?? (dict["singer"] as? [[String: Any]])
                ?? []
            let artistNames = singers.compactMap { s -> String? in
                let n = (s["name"] as? String) ?? (s["title"] as? String) ?? (s["singer_name"] as? String) ?? ""
                let t = n.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : t
            }
            let fallbackSinger = ((dict["singer_name"] as? String)
                ?? (dict["singername"] as? String)
                ?? (dict["singerName"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let artistStr = !artistNames.isEmpty
                ? artistNames.joined(separator: " / ")
                : (fallbackSinger.isEmpty ? "QQ 音乐" : fallbackSinger)
            let pubTime: String
            if let s = (dict["pub_time"] as? String) ?? (dict["public_time"] as? String) ?? (dict["release_time"] as? String) ?? (dict["pubtime"] as? String),
               !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                pubTime = s.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if let ts = (dict["pubtime"] as? Int64) ?? (dict["pubtime"] as? Int).map(Int64.init) ?? (dict["pubtime"] as? NSNumber)?.int64Value, ts > 0 {
                let date = Date(timeIntervalSince1970: TimeInterval(ts))
                let c = shanghaiCalendar.dateComponents([.year, .month, .day], from: date)
                if let y = c.year, let m = c.month, let d = c.day {
                    pubTime = String(format: "%04d-%02d-%02d", y, m, d)
                } else {
                    pubTime = ""
                }
            } else {
                pubTime = ""
            }
            let subtitle = pubTime.isEmpty ? artistStr : "\(artistStr) · \(pubTime)"

            let pmid = ((dict["pmid"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawPic = ((dict["logo"] as? String) ?? (dict["pic"] as? String) ?? (dict["pic_url"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let artworkURL = buildAlbumArtworkURL(albumMid: mid, albumPmid: pmid) ?? normalizeHTTPSURL(rawPic)

            let identity = ResourceIdentity(
                providerID: .qqMusic,
                kind: .album,
                opaqueID: mid,
                scope: scope
            )
            return MediaCardModel(
                identity: identity,
                title: title,
                subtitle: subtitle,
                artworkURL: artworkURL,
                track: nil
            )
        }
        let total = (body["total"] as? Int)
            ?? (body["total"] as? NSNumber)?.intValue
            ?? (body["total_num"] as? Int)
            ?? (body["total_num"] as? NSNumber)?.intValue
            ?? (body["totalalbum"] as? Int)
            ?? (body["totalalbum"] as? NSNumber)?.intValue
        let hasMore: Bool
        if let hm = body["hasmore"] as? Int {
            hasMore = hm != 0
        } else if let hm = body["hasmore"] as? Bool {
            hasMore = hm
        } else if let total {
            hasMore = (offset + cards.count) < total
        } else {
            hasMore = false
        }
        let nextCursor: PageCursor?
        if hasMore && !cards.isEmpty {
            nextCursor = PageCursor(
                opaqueToken: "qq_mine_albums:\(offset + cards.count)",
                providerID: .qqMusic,
                scope: scope,
                routeFingerprint: "qq_mine_albums"
            )
        } else {
            nextCursor = nil
        }
        return BrowseSectionModel(
            id: "qq_mine_albums",
            title: "专辑",
            items: cards,
            nextCursor: nextCursor
        )
    }

    public static func parseMinePlaylistsSection(
        _ data: Data,
        scope: ResourceScope
    ) -> BrowseSectionModel {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return BrowseSectionModel(id: "qq_mine_playlists", title: "歌单", items: [])
        }

        var cards: [MediaCardModel] = []
        var seenIDs: Set<String> = []

        func parseMinePlaylistItem(_ dict: [String: Any], isCreated: Bool) -> MediaCardModel? {
            let dirID = (dict["dirId"] as? Int)
                ?? (dict["dirid"] as? Int)
                ?? (dict["dirId"] as? NSNumber)?.intValue
                ?? (dict["dirid"] as? NSNumber)?.intValue
                ?? 0
            if isCreated && dirID == 201 {
                return nil
            }
            let idStr = stringValue(dict["tid"] ?? dict["dissid"] ?? dict["id"])
            guard !idStr.isEmpty, idStr != "0", seenIDs.insert(idStr).inserted else { return nil }

            let title = ((dict["dirName"] as? String)
                ?? (dict["dirname"] as? String)
                ?? (dict["diss_name"] as? String)
                ?? (dict["dissname"] as? String)
                ?? (dict["title"] as? String)
                ?? (dict["name"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }

            let songCount = (dict["songNum"] as? Int)
                ?? (dict["songnum"] as? Int)
                ?? (dict["song_cnt"] as? Int)
                ?? (dict["song_count"] as? Int)
                ?? (dict["songNum"] as? NSNumber)?.intValue
                ?? (dict["songnum"] as? NSNumber)?.intValue
                ?? (dict["song_cnt"] as? NSNumber)?.intValue
                ?? 0
            let creator = ((dict["nickname"] as? String)
                ?? ((dict["creator"] as? [String: Any])?["name"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let prefix = isCreated ? "自建歌单" : "收藏歌单"
            var subParts: [String] = [prefix]
            if !isCreated && !creator.isEmpty {
                subParts.append(creator)
            }
            if songCount > 0 {
                subParts.append("\(songCount) 首")
            }
            let subtitle = subParts.joined(separator: " · ")

            let coverDict = dict["cover"] as? [String: Any]
            let rawPic = ((dict["picUrl"] as? String)
                ?? (dict["picurl"] as? String)
                ?? (dict["diss_cover"] as? String)
                ?? (dict["logo"] as? String)
                ?? (dict["imgurl"] as? String)
                ?? (dict["cover_url_medium"] as? String)
                ?? (dict["cover_url_big"] as? String)
                ?? (coverDict?["medium_url"] as? String)
                ?? (coverDict?["default_url"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let artworkURL = normalizeHTTPSURL(rawPic)

            let identity = ResourceIdentity(
                providerID: .qqMusic,
                kind: .playlist,
                opaqueID: idStr,
                scope: scope
            )
            return MediaCardModel(
                identity: identity,
                title: title,
                subtitle: subtitle,
                artworkURL: artworkURL,
                track: nil
            )
        }

        if let createdData = (root["created"] as? [String: Any])?["data"] as? [String: Any] {
            let list = (createdData["v_playlist"] as? [[String: Any]])
                ?? (createdData["disslist"] as? [[String: Any]])
                ?? []
            for item in list {
                if let card = parseMinePlaylistItem(item, isCreated: true) {
                    cards.append(card)
                }
            }
        }

        if let collectedData = (root["collected"] as? [String: Any])?["data"] as? [String: Any] {
            let list = (collectedData["v_list"] as? [[String: Any]])
                ?? (collectedData["cdlist"] as? [[String: Any]])
                ?? []
            for item in list {
                if let card = parseMinePlaylistItem(item, isCreated: false) {
                    cards.append(card)
                }
            }
        }

        return BrowseSectionModel(
            id: "qq_mine_playlists",
            title: "歌单",
            items: cards
        )
    }

    public static func parseMineFollowedSingersPage(
        _ data: Data,
        offset: Int,
        scope: ResourceScope
    ) -> BrowseSectionModel {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return BrowseSectionModel(id: "qq_mine_artists", title: "歌手", items: [])
        }
        let body: [String: Any]?
        if let req = root["req"] as? [String: Any], let reqData = req["data"] as? [String: Any] {
            body = reqData
        } else {
            body = root["data"] as? [String: Any]
        }
        guard let body else {
            return BrowseSectionModel(id: "qq_mine_artists", title: "歌手", items: [])
        }
        let rawList = (body["List"] as? [[String: Any]])
            ?? (body["list"] as? [[String: Any]])
            ?? (body["SingerList"] as? [[String: Any]])
            ?? (body["singerlist"] as? [[String: Any]])
            ?? (body["vec_singer"] as? [[String: Any]])
            ?? (body["v_list"] as? [[String: Any]])
            ?? []
        let cards = rawList.compactMap { dict -> MediaCardModel? in
            let mid = ((dict["Mid"] as? String)
                ?? (dict["MID"] as? String)
                ?? (dict["mid"] as? String)
                ?? (dict["singermid"] as? String)
                ?? (dict["singer_mid"] as? String)
                ?? (dict["SingerMid"] as? String)
                ?? (dict["SingerMID"] as? String)
                ?? (dict["EncryptMid"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let name = ((dict["Name"] as? String)
                ?? (dict["name"] as? String)
                ?? (dict["singername"] as? String)
                ?? (dict["singer_name"] as? String)
                ?? (dict["SingerName"] as? String)
                ?? (dict["nick"] as? String)
                ?? (dict["Nick"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !mid.isEmpty, !name.isEmpty else { return nil }

            let rawPic = ((dict["Pic"] as? String)
                ?? (dict["pic"] as? String)
                ?? (dict["pic_url"] as? String)
                ?? (dict["PicUrl"] as? String)
                ?? (dict["avatar"] as? String)
                ?? (dict["headpic"] as? String)
                ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let artworkURL = buildSingerArtworkURL(singerMid: mid) ?? normalizeHTTPSURL(rawPic)

            let identity = ResourceIdentity(
                providerID: .qqMusic,
                kind: .artist,
                opaqueID: mid,
                scope: scope
            )
            return MediaCardModel(
                identity: identity,
                title: name,
                subtitle: "已关注歌手",
                artworkURL: artworkURL,
                track: nil
            )
        }
        let total = (body["Total"] as? Int)
            ?? (body["Total"] as? NSNumber)?.intValue
            ?? (body["total"] as? Int)
            ?? (body["total"] as? NSNumber)?.intValue
            ?? (body["totalnum"] as? Int)
            ?? (body["totalnum"] as? NSNumber)?.intValue
        let hasMore: Bool
        if let hm = body["HasMore"] as? Int {
            hasMore = hm != 0
        } else if let hm = body["HasMore"] as? Bool {
            hasMore = hm
        } else if let hm = body["hasmore"] as? Int {
            hasMore = hm != 0
        } else if let hm = body["hasmore"] as? Bool {
            hasMore = hm
        } else if let total {
            hasMore = (offset + cards.count) < total
        } else {
            hasMore = false
        }
        let nextCursor: PageCursor?
        if hasMore && !cards.isEmpty {
            nextCursor = PageCursor(
                opaqueToken: "qq_mine_artists:\(offset + cards.count)",
                providerID: .qqMusic,
                scope: scope,
                routeFingerprint: "qq_mine_artists"
            )
        } else {
            nextCursor = nil
        }
        return BrowseSectionModel(
            id: "qq_mine_artists",
            title: "歌手",
            items: cards,
            nextCursor: nextCursor
        )
    }
}
