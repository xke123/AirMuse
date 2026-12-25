import Foundation
import Domain
import Infrastructure

// MARK: - NetEaseMusicAdapter + Browse Pages & Section Routes

extension NetEaseMusicAdapter {

    // MARK: - Primary Tab Pages

    func fetchHomePage(
        client: NetEaseMusicWebClient,
        route: BrowseRoute,
        scope: ResourceScope
    ) async throws -> BrowsePageModel {
        let isAuthenticated = await client.hasAuthenticatedSession()
        async let hotPlaylistsTask = client.fetchTopPlaylistsData(category: "全部", order: "hot", offset: 0, limit: 30)
        async let personalizedPlaylistsTask: Data? = try? await client.fetchPersonalizedPlaylistsData(limit: 30)
        async let personalizedNewSongsTask: Data? = try? await client.fetchPersonalizedNewSongsData(limit: 30)
        async let dailyPlaylistsTask: Data? = isAuthenticated
            ? (try? await client.fetchDailyRecommendPlaylistsData())
            : nil
        async let dailySongsTask: Data? = isAuthenticated
            ? (try? await client.fetchDailyRecommendSongsData())
            : nil

        let hotPlaylistsData = try await hotPlaylistsTask
        let personalizedPlaylistsData = await personalizedPlaylistsTask
        let personalizedNewSongsData = await personalizedNewSongsTask
        let dailyPlaylistsData = await dailyPlaylistsTask
        let dailySongsData = await dailySongsTask

        return NetEaseMusicParser.parseHomePage(
            hotPlaylistsData: hotPlaylistsData,
            personalizedPlaylistsData: personalizedPlaylistsData,
            dailyRecommendData: dailyPlaylistsData,
            dailySongsData: dailySongsData,
            personalizedNewSongsData: personalizedNewSongsData,
            route: route,
            scope: scope
        )
    }

    func fetchToplistPage(
        client: NetEaseMusicWebClient,
        route: BrowseRoute,
        scope: ResourceScope
    ) async throws -> BrowsePageModel {
        let catalogData = try await client.fetchToplistCatalogData()
        let entries = NetEaseMusicParser.parseToplistCatalog(catalogData)
        var firstItems: [MediaCardModel] = []
        if let first = entries.first {
            firstItems = (try? await fetchToplistTrackCards(client: client, playlistID: first.id, scope: scope)) ?? []
        }
        let sections = NetEaseMusicParser.buildToplistSections(
            entries: entries,
            firstItems: firstItems,
            scope: scope
        )
        return BrowsePageModel(
            route: route,
            title: "排行榜",
            sections: sections,
            chips: Self.discoverChips(scope: scope, selectedID: "charts")
        )
    }

    func fetchNewAlbumsPage(
        client: NetEaseMusicWebClient,
        route: BrowseRoute,
        scope: ResourceScope
    ) async throws -> BrowsePageModel {
        let areas = NetEaseMusicParser.newAlbumAreas
        var firstItems: [MediaCardModel] = []
        if let first = areas.first {
            if first.code == "HOT" {
                if let hotData = try? await client.fetchHotNewAlbumsData() {
                    firstItems = NetEaseMusicParser.parseNewAlbumsData(hotData, scope: scope)
                }
                if firstItems.isEmpty,
                   let fallbackData = try? await client.fetchNewAlbumsData(area: "ALL", offset: 0, limit: 30) {
                    firstItems = NetEaseMusicParser.parseNewAlbumsData(fallbackData, scope: scope)
                }
            } else if let albumsData = try? await client.fetchNewAlbumsData(area: first.code, offset: 0, limit: 30) {
                firstItems = NetEaseMusicParser.parseNewAlbumsData(albumsData, scope: scope)
            }
        }
        let sections: [BrowseSectionModel] = areas.enumerated().map { idx, area in
            let lazy = NetEaseSectionRouteID.newAlbum(areaCode: area.code).makeBrowseRoute(scope: scope, title: area.name)
            let items = (idx == 0) ? firstItems : []
            let isHot = (area.code == "HOT")
            return BrowseSectionModel(
                id: "netease_new_album_\(area.code)",
                title: area.name,
                items: items,
                groupID: isHot ? nil : "netease_new_album_all",
                groupTitle: isHot ? nil : "全部新碟",
                lazyRoute: items.isEmpty ? lazy : nil
            )
        }
        return BrowsePageModel(
            route: route,
            title: "新碟",
            sections: sections,
            chips: Self.discoverChips(scope: scope, selectedID: "new_albums")
        )
    }

    func fetchArtistsPage(
        client: NetEaseMusicWebClient,
        route: BrowseRoute,
        scope: ResourceScope
    ) async throws -> BrowsePageModel {
        let firstPage: (items: [MediaCardModel], nextCursor: PageCursor?) =
            (try? await fetchArtistCategoryPage(client: client, key: "top", offset: 0, scope: scope)) ?? (items: [], nextCursor: nil)
        let sections = NetEaseMusicParser.buildArtistCategorySections(
            firstItems: firstPage.items,
            firstNextCursor: firstPage.nextCursor,
            scope: scope
        )
        return BrowsePageModel(
            route: route,
            title: "歌手",
            sections: sections,
            chips: Self.discoverChips(scope: scope, selectedID: "artists")
        )
    }

    func fetchArtistCategoryPage(
        client: NetEaseMusicWebClient,
        key: String,
        offset: Int,
        scope: ResourceScope
    ) async throws -> (items: [MediaCardModel], nextCursor: PageCursor?) {
        let entry = NetEaseMusicParser.artistCategories.first(where: { $0.key == key })
        switch key {
        case "top":
            if let data = try? await client.fetchTopArtistsData(offset: offset, limit: 60) {
                let page = NetEaseMusicParser.parseArtistCardsPage(data, key: key, offset: offset, limit: 60, scope: scope)
                if !page.items.isEmpty { return page }
            }
            if offset == 0,
               let fallback = try? await client.fetchArtistListData(type: -1, area: -1, initial: -1, offset: 0, limit: 60) {
                return NetEaseMusicParser.parseArtistCardsPage(fallback, key: key, offset: 0, limit: 60, scope: scope)
            }
            return ([], nil)
        case "signed":
            if let data = try? await client.fetchSignedArtistsData(offset: offset, limit: 60) {
                let page = NetEaseMusicParser.parseArtistCardsPage(data, key: key, offset: offset, limit: 60, scope: scope)
                if !page.items.isEmpty { return page }
            }
            if offset == 0,
               let fallback = try? await client.fetchTopArtistsData(offset: 0, limit: 60) {
                return NetEaseMusicParser.parseArtistCardsPage(fallback, key: key, offset: 0, limit: 60, scope: scope)
            }
            return ([], nil)
        default:
            if let area = entry?.area, let type = entry?.type {
                let data = try await client.fetchArtistListData(type: type, area: area, initial: -1, offset: offset, limit: 60)
                return NetEaseMusicParser.parseArtistCardsPage(data, key: key, offset: offset, limit: 60, scope: scope)
            }
            let parts = key.split(separator: ":")
            if parts.count == 2, let area = Int(parts[0]), let type = Int(parts[1]) {
                let data = try await client.fetchArtistListData(type: type, area: area, initial: -1, offset: offset, limit: 60)
                return NetEaseMusicParser.parseArtistCardsPage(data, key: key, offset: offset, limit: 60, scope: scope)
            }
            return ([], nil)
        }
    }

    func fetchPlaylistPlazaPage(
        client: NetEaseMusicWebClient,
        route: BrowseRoute,
        scope: ResourceScope
    ) async throws -> BrowsePageModel {
        let catalogueData = (try? await client.fetchPlaylistCatalogueData()) ?? Data()
        let categories = NetEaseMusicParser.parsePlaylistCatalogue(catalogueData)
        var firstItems: [MediaCardModel] = []
        var firstNextCursor: PageCursor?
        if let first = categories.first,
           let playlistsData = try? await client.fetchTopPlaylistsData(category: first.name, order: "hot", offset: 0, limit: 30) {
            let page = NetEaseMusicParser.parseTopPlaylistsPage(
                playlistsData,
                category: first.name,
                offset: 0,
                limit: 30,
                cursorPrefix: "netease_pl_cat",
                scope: scope
            )
            firstItems = page.items
            firstNextCursor = page.nextCursor
        }
        let sections = NetEaseMusicParser.buildPlaylistCategorySections(
            categories: categories,
            firstItems: firstItems,
            firstNextCursor: firstNextCursor,
            scope: scope
        )
        return BrowsePageModel(
            route: route,
            title: "歌单",
            sections: sections
        )
    }

    func fetchPodcastPage(
        client: NetEaseMusicWebClient,
        route: BrowseRoute,
        scope: ResourceScope
    ) async -> BrowsePageModel {
        async let recProgramsTask: Data? = try? await client.fetchRecommendedProgramsData(limit: 30, offset: 0)
        async let categoriesTask: Data? = try? await client.fetchDJRadioCategoriesData()
        let recProgramsData = await recProgramsTask
        let categoriesData = await categoriesTask
        return NetEaseMusicParser.buildPodcastPage(
            recommendedProgramsData: recProgramsData,
            categoriesData: categoriesData,
            route: route,
            scope: scope
        )
    }

    func fetchMinePage(
        client: NetEaseMusicWebClient,
        route: BrowseRoute,
        scope: ResourceScope
    ) async throws -> BrowsePageModel {
        let userID = try await client.resolveCurrentUserID()
        let playlistsData = try await client.fetchUserPlaylistsData(userID: userID, offset: 0, limit: 100)
        let bundle = NetEaseMusicParser.parseUserPlaylists(playlistsData, currentUserID: userID, scope: scope)

        let likedSongsSection = try await fetchMineLikedSongsSection(
            client: client,
            playlistID: bundle.likedPlaylistID,
            userID: userID,
            begin: 0,
            pageSize: 60,
            scope: scope
        )

        let artistsSection = BrowseSectionModel(
            id: "netease_mine_artists",
            title: "我的歌手",
            items: [],
            lazyRoute: NetEaseSectionRouteID.mineArtists.makeBrowseRoute(scope: scope, title: "我的歌手")
        )

        let albumsSection = BrowseSectionModel(
            id: "netease_mine_albums",
            title: "收藏的专辑",
            items: [],
            lazyRoute: NetEaseSectionRouteID.mineAlbums.makeBrowseRoute(scope: scope, title: "收藏的专辑")
        )

        var sections: [BrowseSectionModel] = [likedSongsSection, artistsSection, albumsSection]

        if bundle.createdPlaylists.isEmpty {
            sections.append(BrowseSectionModel(
                id: "netease_mine_created_empty",
                title: "暂无创建的歌单",
                items: [],
                groupID: "netease_mine_created_playlists",
                groupTitle: "创建的歌单"
            ))
        } else {
            for pl in bundle.createdPlaylists {
                let pid = pl.identity.opaqueID
                sections.append(BrowseSectionModel(
                    id: "netease_mine_pl_\(pid)",
                    title: pl.title,
                    items: [],
                    groupID: "netease_mine_created_playlists",
                    groupTitle: "创建的歌单",
                    lazyRoute: NetEaseSectionRouteID.mineCreatedPlaylist(playlistID: pid).makeBrowseRoute(scope: scope, title: pl.title)
                ))
            }
        }

        if bundle.collectedPlaylists.isEmpty {
            sections.append(BrowseSectionModel(
                id: "netease_mine_collected_empty",
                title: "暂无收藏的歌单",
                items: [],
                groupID: "netease_mine_collected_playlists",
                groupTitle: "收藏的歌单"
            ))
        } else {
            for pl in bundle.collectedPlaylists {
                let pid = pl.identity.opaqueID
                sections.append(BrowseSectionModel(
                    id: "netease_mine_col_pl_\(pid)",
                    title: pl.title,
                    items: [],
                    groupID: "netease_mine_collected_playlists",
                    groupTitle: "收藏的歌单",
                    lazyRoute: NetEaseSectionRouteID.mineCollectedPlaylist(playlistID: pid).makeBrowseRoute(scope: scope, title: pl.title)
                ))
            }
        }

        return BrowsePageModel(
            route: route,
            title: "我的",
            sections: sections
        )
    }

    func fetchMineCreatedPlaylistSection(
        client: NetEaseMusicWebClient,
        playlistID: String,
        title: String,
        begin: Int,
        pageSize: Int,
        scope: ResourceScope
    ) async throws -> BrowseSectionModel {
        let identity = ResourceIdentity(providerID: .neteaseMusic, kind: .playlist, opaqueID: playlistID, scope: scope)
        let page = try await fetchPaginatedPlaylistTracks(
            client: client,
            playlistID: playlistID,
            begin: begin,
            pageSize: pageSize,
            identity: identity
        )
        let nextOffset = page.nextCursor.flatMap { Int($0.opaqueToken) }
        return NetEaseMusicParser.buildMinePlaylistTracksSection(
            sectionID: "netease_mine_pl_\(playlistID)",
            title: title,
            tracks: page.tracks,
            nextOffset: nextOffset,
            playlistID: playlistID,
            cursorPrefix: "netease_mine_pl_page",
            groupID: "netease_mine_created_playlists",
            groupTitle: "创建的歌单",
            scope: scope
        )
    }

    func fetchMineCollectedPlaylistSection(
        client: NetEaseMusicWebClient,
        playlistID: String,
        title: String,
        begin: Int,
        pageSize: Int,
        scope: ResourceScope
    ) async throws -> BrowseSectionModel {
        let identity = ResourceIdentity(providerID: .neteaseMusic, kind: .playlist, opaqueID: playlistID, scope: scope)
        let page = try await fetchPaginatedPlaylistTracks(
            client: client,
            playlistID: playlistID,
            begin: begin,
            pageSize: pageSize,
            identity: identity
        )
        let nextOffset = page.nextCursor.flatMap { Int($0.opaqueToken) }
        return NetEaseMusicParser.buildMinePlaylistTracksSection(
            sectionID: "netease_mine_col_pl_\(playlistID)",
            title: title,
            tracks: page.tracks,
            nextOffset: nextOffset,
            playlistID: playlistID,
            cursorPrefix: "netease_mine_col_pl_page",
            groupID: "netease_mine_collected_playlists",
            groupTitle: "收藏的歌单",
            scope: scope
        )
    }

    func fetchMineLikedSongsSection(
        client: NetEaseMusicWebClient,
        playlistID: String?,
        userID: String?,
        begin: Int,
        pageSize: Int,
        scope: ResourceScope
    ) async throws -> BrowseSectionModel {
        if let playlistID, !playlistID.isEmpty {
            let identity = ResourceIdentity(providerID: .neteaseMusic, kind: .playlist, opaqueID: playlistID, scope: scope)
            let page = try await fetchPaginatedPlaylistTracks(
                client: client,
                playlistID: playlistID,
                begin: begin,
                pageSize: pageSize,
                identity: identity
            )
            let nextOffset = page.nextCursor.flatMap { Int($0.opaqueToken) }
            return NetEaseMusicParser.buildMineLikedSongsSection(
                tracks: page.tracks,
                nextOffset: nextOffset,
                playlistID: playlistID,
                scope: scope
            )
        }

        guard let userID, !userID.isEmpty else {
            return NetEaseMusicParser.buildMineLikedSongsSection(tracks: [], nextOffset: nil, playlistID: nil, scope: scope)
        }
        let idsData = try await client.fetchLikedSongIDsData(userID: userID)
        let allIDs = NetEaseMusicParser.parseLikedSongIDs(idsData)
        guard begin < allIDs.count else {
            return NetEaseMusicParser.buildMineLikedSongsSection(tracks: [], nextOffset: nil, playlistID: nil, scope: scope)
        }
        let end = min(allIDs.count, begin + pageSize)
        let slice = Array(allIDs[begin..<end])
        let songsData = try await client.fetchSongDetailsData(songIDs: slice)
        let tracks = NetEaseMusicParser.parseSongDetails(songsData)
        return NetEaseMusicParser.buildMineLikedSongsSection(
            tracks: tracks,
            nextOffset: nil,
            playlistID: nil,
            scope: scope
        )
    }

    func fetchSearchPage(
        client: NetEaseMusicWebClient,
        query: String,
        route: BrowseRoute,
        scope: ResourceScope
    ) async -> BrowsePageModel {
        async let songsTask: Data? = try? await client.fetchSearchData(query: query, type: 1, offset: 0, limit: 30)
        async let albumsTask: Data? = try? await client.fetchSearchData(query: query, type: 10, offset: 0, limit: 30)
        async let playlistsTask: Data? = try? await client.fetchSearchData(query: query, type: 1000, offset: 0, limit: 30)
        async let artistsTask: Data? = try? await client.fetchSearchData(query: query, type: 100, offset: 0, limit: 5)

        let (songsData, albumsData, playlistsData, artistsData) = await (
            songsTask,
            albumsTask,
            playlistsTask,
            artistsTask
        )

        return NetEaseMusicParser.parseSearchBundle(
            songsData: songsData,
            albumsData: albumsData,
            playlistsData: playlistsData,
            artistsData: artistsData,
            query: query,
            limit: 30,
            route: route,
            scope: scope
        )
    }

    // MARK: - Typed Section Routes

    func fetchSectionRoute(
        id: String,
        title: String?,
        route: BrowseRoute,
        scope: ResourceScope,
        client: NetEaseMusicWebClient
    ) async throws -> BrowsePageModel {
        guard let parsed = NetEaseSectionRouteID(rawID: id) else {
            return BrowsePageModel(route: route, title: title ?? id, sections: [])
        }

        switch parsed {
        case .homePlaylist(let category):
            let data = try await client.fetchTopPlaylistsData(category: category, order: "hot", offset: 0, limit: 30)
            let page = NetEaseMusicParser.parseTopPlaylistsPage(
                data,
                category: category,
                offset: 0,
                limit: 30,
                cursorPrefix: "netease_home_pl",
                scope: scope
            )
            let secTitle = title ?? category
            return BrowsePageModel(
                route: route,
                title: secTitle,
                sections: [
                    BrowseSectionModel(
                        id: id,
                        title: secTitle,
                        items: page.items,
                        nextCursor: page.nextCursor,
                        groupID: NetEaseMusicParser.hotRecommendGroupID,
                        groupTitle: NetEaseMusicParser.hotRecommendGroupTitle
                    )
                ]
            )

        case .homePersonal(let subKey):
            let cards = try await fetchHomePersonalCards(subKey: subKey, client: client, scope: scope)
            let secTitle = title ?? "个性化推荐"
            return BrowsePageModel(
                route: route,
                title: secTitle,
                sections: [
                    BrowseSectionModel(
                        id: id,
                        title: secTitle,
                        items: cards,
                        groupID: NetEaseMusicParser.personalRecommendGroupID,
                        groupTitle: NetEaseMusicParser.personalRecommendGroupTitle
                    )
                ]
            )

        case .plazaCategory(let category):
            let data = try await client.fetchTopPlaylistsData(category: category, order: "hot", offset: 0, limit: 30)
            let page = NetEaseMusicParser.parseTopPlaylistsPage(
                data,
                category: category,
                offset: 0,
                limit: 30,
                cursorPrefix: "netease_pl_cat",
                scope: scope
            )
            let secTitle = title ?? (category == "全部" ? "全部歌单" : category)
            return BrowsePageModel(
                route: route,
                title: secTitle,
                sections: [
                    BrowseSectionModel(id: id, title: secTitle, items: page.items, nextCursor: page.nextCursor)
                ]
            )

        case .podcastCategory(let cateID):
            let data = try await client.fetchDJRadiosByCategoryData(cateID: cateID, offset: 0, limit: 30)
            let page = NetEaseMusicParser.parseDJRadiosCategoryPage(data, cateID: cateID, offset: 0, limit: 30, scope: scope)
            let secTitle = title ?? "播客分类"
            return BrowsePageModel(
                route: route,
                title: secTitle,
                sections: [
                    BrowseSectionModel(
                        id: id,
                        title: secTitle,
                        items: page.items,
                        nextCursor: page.nextCursor,
                        groupID: "netease_podcast_categories",
                        groupTitle: "播客分类"
                    )
                ]
            )

        case .podcastSection(let subKey):
            let cards: [MediaCardModel]
            var nextCursor: PageCursor?
            switch subKey {
            case "rec_programs":
                let data = try await client.fetchRecommendedProgramsData(limit: 30, offset: 0)
                let page = NetEaseMusicParser.parsePodcastProgramsPage(data, subKey: "rec_programs", offset: 0, limit: 30, scope: scope)
                cards = page.items
                nextCursor = page.nextCursor
            case "toplist":
                let data = try await client.fetchProgramToplistData(limit: 30, offset: 0)
                let page = NetEaseMusicParser.parsePodcastProgramsPage(data, subKey: "toplist", offset: 0, limit: 30, scope: scope)
                cards = page.items
                nextCursor = page.nextCursor
            case "rec_radios":
                let data = try await client.fetchRecommendedDJRadiosData(limit: 30)
                cards = NetEaseMusicParser.parseDJRadiosData(data, scope: scope)
            case "hot_radios":
                let data = try await client.fetchHotDJRadiosData(offset: 0, limit: 30)
                cards = NetEaseMusicParser.parseDJRadiosData(data, scope: scope)
            default:
                cards = []
            }
            let secTitle = title ?? "播客"
            return BrowsePageModel(
                route: route,
                title: secTitle,
                sections: [
                    BrowseSectionModel(id: id, title: secTitle, items: cards, nextCursor: nextCursor)
                ]
            )

        case .mineSongs:
            let userID = try await client.resolveCurrentUserID()
            let playlistsData = try await client.fetchUserPlaylistsData(userID: userID, offset: 0, limit: 100)
            let bundle = NetEaseMusicParser.parseUserPlaylists(playlistsData, currentUserID: userID, scope: scope)
            let section = try await fetchMineLikedSongsSection(
                client: client,
                playlistID: bundle.likedPlaylistID,
                userID: userID,
                begin: 0,
                pageSize: 60,
                scope: scope
            )
            return BrowsePageModel(route: route, title: "我喜欢的音乐", sections: [section])

        case .mineArtists:
            let data = try await client.fetchFollowedArtistsData(offset: 0, limit: 50)
            let section = NetEaseMusicParser.parseFollowedArtistsSection(data, offset: 0, scope: scope)
            return BrowsePageModel(route: route, title: "我的歌手", sections: [section])

        case .mineAlbums:
            let data = try await client.fetchCollectedAlbumsData(offset: 0, limit: 50)
            let section = NetEaseMusicParser.parseCollectedAlbumsSection(data, offset: 0, scope: scope)
            return BrowsePageModel(route: route, title: "收藏的专辑", sections: [section])

        case .mineCreatedPlaylist(let playlistID):
            let secTitle = title ?? "创建的歌单"
            let section = try await fetchMineCreatedPlaylistSection(
                client: client,
                playlistID: playlistID,
                title: secTitle,
                begin: 0,
                pageSize: 60,
                scope: scope
            )
            return BrowsePageModel(route: route, title: secTitle, sections: [section])

        case .mineCollectedPlaylist(let playlistID):
            let secTitle = title ?? "收藏的歌单"
            let section = try await fetchMineCollectedPlaylistSection(
                client: client,
                playlistID: playlistID,
                title: secTitle,
                begin: 0,
                pageSize: 60,
                scope: scope
            )
            return BrowsePageModel(route: route, title: secTitle, sections: [section])

        case .toplist(let playlistID):
            let cards = try await fetchToplistTrackCards(client: client, playlistID: playlistID, scope: scope)
            let secTitle = title ?? "排行榜"
            return BrowsePageModel(
                route: route,
                title: secTitle,
                sections: [
                    BrowseSectionModel(id: id, title: secTitle, items: cards)
                ]
            )

        case .artistCategory(let key):
            let entry = NetEaseMusicParser.artistCategories.first(where: { $0.key == key })
            let page = try await fetchArtistCategoryPage(client: client, key: key, offset: 0, scope: scope)
            let secTitle = title ?? entry?.title ?? "歌手"
            return BrowsePageModel(
                route: route,
                title: secTitle,
                sections: [
                    BrowseSectionModel(
                        id: "netease_artist_cat_\(key)",
                        title: secTitle,
                        items: page.items,
                        nextCursor: page.nextCursor,
                        groupID: entry?.groupID,
                        groupTitle: entry?.groupTitle
                    )
                ]
            )

        case .newAlbum(let areaCode):
            var cards: [MediaCardModel] = []
            var nextCursor: PageCursor?
            if areaCode == "HOT" {
                if let hotData = try? await client.fetchHotNewAlbumsData() {
                    cards = NetEaseMusicParser.parseNewAlbumsData(hotData, scope: scope)
                }
                if cards.isEmpty {
                    let fallback = try await client.fetchNewAlbumsData(area: "ALL", offset: 0, limit: 30)
                    let page = NetEaseMusicParser.parseNewAlbumsPage(fallback, area: "ALL", offset: 0, limit: 30, scope: scope)
                    cards = page.items
                    nextCursor = page.nextCursor
                }
            } else {
                let data = try await client.fetchNewAlbumsData(area: areaCode, offset: 0, limit: 30)
                let page = NetEaseMusicParser.parseNewAlbumsPage(data, area: areaCode, offset: 0, limit: 30, scope: scope)
                cards = page.items
                nextCursor = page.nextCursor
            }
            let secTitle = title ?? "新碟"
            return BrowsePageModel(
                route: route,
                title: secTitle,
                sections: [
                    BrowseSectionModel(id: id, title: secTitle, items: cards, nextCursor: nextCursor)
                ]
            )

        case .hotSearch:
            let data = try await client.fetchHotSearchData()
            let queries = NetEaseMusicParser.parseHotSearchQueries(data, limit: 5)
            let cards = queries.enumerated().map { idx, q in
                MediaCardModel(
                    identity: ResourceIdentity(providerID: .neteaseMusic, kind: .section, opaqueID: "hot_\(idx)", scope: scope),
                    title: q,
                    subtitle: "热门搜索"
                )
            }
            return BrowsePageModel(
                route: route,
                title: "热门搜索",
                sections: [BrowseSectionModel(id: "netease_hot_search", title: "热门搜索", items: cards)]
            )
        }
    }

    // MARK: - Shared Helpers

    private func fetchHomePersonalCards(
        subKey: String,
        client: NetEaseMusicWebClient,
        scope: ResourceScope
    ) async throws -> [MediaCardModel] {
        switch subKey {
        case "daily_songs":
            let isAuth = await client.hasAuthenticatedSession()
            if isAuth, let data = try? await client.fetchDailyRecommendSongsData() {
                let daily = NetEaseMusicParser.parseDailyRecommendSongsData(data, scope: scope)
                if !daily.isEmpty { return daily }
            }
            if let fallback = try? await client.fetchPersonalizedNewSongsData(limit: 30) {
                return NetEaseMusicParser.parsePersonalizedNewSongsData(fallback, scope: scope)
            }
            return []

        case "daily_pl":
            let isAuth = await client.hasAuthenticatedSession()
            if isAuth,
               let data = try? await client.fetchDailyRecommendPlaylistsData(),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let list = root["recommend"] as? [[String: Any]] {
                return list.compactMap { NetEaseMusicParser.parsePlaylistCard(from: $0, scope: scope) }
            }
            if let fallback = try? await client.fetchPersonalizedPlaylistsData(limit: 30),
               let root = try? JSONSerialization.jsonObject(with: fallback) as? [String: Any],
               let list = root["result"] as? [[String: Any]] {
                return list.compactMap { NetEaseMusicParser.parsePlaylistCard(from: $0, scope: scope) }
            }
            return []

        case "fm":
            let fmData = (try? await client.fetchPersonalFMData()) ?? Data()
            let fmIdentity = ResourceIdentity(providerID: .neteaseMusic, kind: .playlist, opaqueID: "netease_fm", scope: scope)
            let page = NetEaseMusicParser.parsePersonalFMTracks(fmData, identity: fmIdentity)
            return page.tracks.map { track in
                MediaCardModel(
                    identity: ResourceIdentity(providerID: .neteaseMusic, kind: .song, opaqueID: track.id, scope: scope),
                    title: track.title,
                    subtitle: track.artistName,
                    artworkURL: track.artworkURL,
                    track: track
                )
            }

        case "newsong":
            let data = try await client.fetchPersonalizedNewSongsData(limit: 30)
            return NetEaseMusicParser.parsePersonalizedNewSongsData(data, scope: scope)

        default:
            return []
        }
    }

    func fetchToplistTrackCards(
        client: NetEaseMusicWebClient,
        playlistID: String,
        scope: ResourceScope
    ) async throws -> [MediaCardModel] {
        let identity = ResourceIdentity(
            providerID: .neteaseMusic,
            kind: .playlist,
            opaqueID: playlistID,
            scope: scope
        )
        let page = try await fetchPaginatedPlaylistTracks(
            client: client,
            playlistID: playlistID,
            begin: 0,
            pageSize: 100,
            identity: identity
        )
        return page.tracks.map { track in
            MediaCardModel(
                identity: ResourceIdentity(
                    providerID: .neteaseMusic,
                    kind: .song,
                    opaqueID: track.id,
                    scope: scope
                ),
                title: track.title,
                subtitle: track.artistName,
                artworkURL: track.artworkURL,
                track: track
            )
        }
    }

    func fetchPaginatedPlaylistTracks(
        client: NetEaseMusicWebClient,
        playlistID: String,
        begin: Int,
        pageSize: Int,
        identity: ResourceIdentity
    ) async throws -> CollectionTrackPage {
        // Reuse cached playlist metadata across scroll pages (refreshing on page 0).
        let meta = try await client.fetchCachedPlaylistDetailMeta(
            playlistID: playlistID,
            forceRefresh: begin == 0
        )
        let routeFP = "collection:\(identity.kind.rawValue):\(identity.opaqueID)"

        if begin < meta.embeddedTracks.count {
            let end = min(meta.embeddedTracks.count, begin + pageSize)
            let hasFullEmbedded = meta.allTrackIDs.isEmpty || end == begin + pageSize || end >= meta.allTrackIDs.count
            if hasFullEmbedded {
                let slice = Array(meta.embeddedTracks[begin..<end])
                let total = max(meta.totalCount, meta.allTrackIDs.count)
                let nextCursor: PageCursor? = end < total
                    ? PageCursor(opaqueToken: String(end), providerID: .neteaseMusic, scope: identity.scope, routeFingerprint: routeFP)
                    : nil
                return CollectionTrackPage(tracks: slice, nextCursor: nextCursor, totalCount: total)
            }
        }

        if !meta.allTrackIDs.isEmpty {
            guard begin < meta.allTrackIDs.count else {
                return CollectionTrackPage(tracks: [], nextCursor: nil, totalCount: meta.totalCount)
            }
            let end = min(meta.allTrackIDs.count, begin + pageSize)
            let idSlice = Array(meta.allTrackIDs[begin..<end])
            let songsData = try await client.fetchSongDetailsData(songIDs: idSlice)
            let tracks = NetEaseMusicParser.parseSongDetails(songsData)
            let nextCursor: PageCursor? = end < meta.allTrackIDs.count
                ? PageCursor(opaqueToken: String(end), providerID: .neteaseMusic, scope: identity.scope, routeFingerprint: routeFP)
                : nil
            return CollectionTrackPage(tracks: tracks, nextCursor: nextCursor, totalCount: meta.totalCount)
        }

        return CollectionTrackPage(tracks: [], nextCursor: nil, totalCount: meta.totalCount)
    }

    static func discoverChips(scope: ResourceScope, selectedID: String = "charts") -> [BrowseChipModel] {
        let entries: [(String, String)] = [
            ("排行榜", "charts"),
            ("新碟", "new_albums"),
            ("歌手", "artists")
        ]
        let deselect = BrowseRoute(providerID: .neteaseMusic, scope: scope, kind: .tab(id: "discover"))
        return entries.map { title, browseID in
            BrowseChipModel(
                id: "netease_discover:\(browseID)",
                title: title,
                isSelected: browseID == selectedID,
                route: BrowseRoute(
                    providerID: .neteaseMusic,
                    scope: scope,
                    kind: .chip(tabID: "discover", browseID: browseID, params: nil, title: title)
                ),
                deselectRoute: deselect
            )
        }
    }
}
