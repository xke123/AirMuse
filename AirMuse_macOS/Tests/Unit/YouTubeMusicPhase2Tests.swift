import Foundation
import Testing
@testable import Domain
@testable import Infrastructure
@testable import Providers

private actor MockInnerTubeTransport: HTTPTransportProtocol {
    private let responder: @Sendable (HTTPRequest) -> HTTPResponse
    private(set) var capturedRequests: [HTTPRequest] = []

    init(responder: @escaping @Sendable (HTTPRequest) -> HTTPResponse) {
        self.responder = responder
    }

    func send(_ request: HTTPRequest, timeoutSeconds: TimeInterval) async throws -> HTTPResponse {
        capturedRequests.append(request)
        return responder(request)
    }
}

@Suite("YouTubeMusicPhase2")
struct YouTubeMusicPhase2Tests {

    @Test("parseBrowseSections parses carousel shelves with albums, playlists, songs, and upscales artwork")
    func parseBrowseSectionsParsesMixedItems() {
        let json = """
        {
          "contents": {
            "singleColumnBrowseResultsRenderer": {
              "tabs": [
                {
                  "tabRenderer": {
                    "content": {
                      "sectionListRenderer": {
                        "contents": [
                          {
                            "musicCarouselShelfRenderer": {
                              "header": {
                                "musicCarouselShelfBasicHeaderRenderer": {
                                  "title": { "runs": [ { "text": "快速精选" } ] }
                                }
                              },
                              "contents": [
                                {
                                  "musicTwoRowItemRenderer": {
                                    "title": { "runs": [ { "text": "Midnight Album" } ] },
                                    "subtitle": { "runs": [ { "text": "Test Artist" } ] },
                                    "thumbnailRenderer": {
                                      "musicThumbnailRenderer": {
                                        "thumbnail": {
                                          "thumbnails": [
                                            { "url": "https://lh3.googleusercontent.com/cover=w226-h226-l90-rj" }
                                          ]
                                        }
                                      }
                                    },
                                    "navigationEndpoint": {
                                      "browseEndpoint": {
                                        "browseId": "MPREb_abc123",
                                        "browseEndpointContextSupportedConfigs": {
                                          "browseEndpointContextMusicConfig": {
                                            "pageType": "MUSIC_PAGE_TYPE_ALBUM"
                                          }
                                        }
                                      }
                                    }
                                  }
                                },
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "playlistItemData": { "videoId": "vid_001" },
                                    "flexColumns": [
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "Song One" } ] } } },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "Artist A • Album A • 3:45" } ] } } }
                                    ],
                                    "thumbnail": {
                                      "musicThumbnailRenderer": {
                                        "thumbnail": {
                                          "thumbnails": [ { "url": "https://lh3.googleusercontent.com/s1=w120-h120-l90-rj" } ]
                                        }
                                      }
                                    }
                                  }
                                }
                              ]
                            }
                          }
                        ]
                      }
                    }
                  }
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let sections = YouTubeMusicInnerTubeParser.parseBrowseSections(
            data: json,
            scope: .catalog(region: "US"),
            routeFingerprint: "tab:home"
        )
        #expect(sections.count == 1)
        #expect(sections[0].title == "快速精选")
        #expect(sections[0].items.count == 2)

        let album = sections[0].items[0]
        #expect(album.identity.kind == .album)
        #expect(album.identity.opaqueID == "MPREb_abc123")
        #expect(album.artworkURL?.absoluteString.contains("=w544-h544-l90-rj") == true)

        let song = sections[0].items[1]
        #expect(song.identity.kind == .song)
        #expect(song.identity.opaqueID == "vid_001")
        #expect(song.track?.durationMs == 225_000)
        #expect(song.track?.artistName == "Artist A")
        #expect(song.track?.albumTitle == "Album A")
    }

    @Test("parseSearchSections parses card shelf, result shelf, and continuation cursor")
    func parseSearchSectionsParsesTopAndShelf() {
        let json = """
        {
          "contents": {
            "tabbedSearchResultsRenderer": {
              "tabs": [
                {
                  "tabRenderer": {
                    "content": {
                      "sectionListRenderer": {
                        "contents": [
                          {
                            "musicCardShelfRenderer": {
                              "header": { "musicCardShelfHeaderBasicRenderer": { "title": { "runs": [ { "text": "最佳结果" } ] } } },
                              "title": { "runs": [ { "text": "Top Track" } ] },
                              "subtitle": { "runs": [ { "text": "歌曲 • Hero Artist" } ] },
                              "onTap": { "watchEndpoint": { "videoId": "top_vid_9" } }
                            }
                          },
                          {
                            "musicShelfRenderer": {
                              "title": { "runs": [ { "text": "歌曲" } ] },
                              "continuations": [
                                { "nextContinuationData": { "continuation": "next_search_token" } }
                              ],
                              "contents": [
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "playlistItemData": { "videoId": "vid_search_1" },
                                    "flexColumns": [
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "Search Song" } ] } } },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "Artist S • 4:02" } ] } } }
                                    ]
                                  }
                                }
                              ]
                            }
                          }
                        ]
                      }
                    }
                  }
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let sections = YouTubeMusicInnerTubeParser.parseSearchSections(
            data: json,
            query: "Hero",
            scope: .catalog(region: nil)
        )
        #expect(sections.count == 2)
        #expect(sections[0].title == "最佳结果")
        #expect(sections[0].items.first?.identity.opaqueID == "top_vid_9")
        #expect(sections[1].title == "歌曲")
        #expect(sections[1].items.first?.track?.durationMs == 242_000)
        #expect(sections[1].nextCursor?.opaqueToken == "next_search_token")
    }

    @Test("parseCollectionTracks inherits album header artwork/title and parses continuation")
    func parseCollectionTracksInheritsHeaderAndCursor() {
        let json = """
        {
          "header": {
            "musicResponsiveHeaderRenderer": {
              "title": { "runs": [ { "text": "Echoes LP" } ] },
              "thumbnail": {
                "musicThumbnailRenderer": {
                  "thumbnail": {
                    "thumbnails": [ { "url": "https://lh3.googleusercontent.com/album=w226-h226" } ]
                  }
                }
              }
            }
          },
          "contents": {
            "twoColumnBrowseResultsRenderer": {
              "secondaryContents": {
                "sectionListRenderer": {
                  "contents": [
                    {
                      "musicPlaylistShelfRenderer": {
                        "continuations": [
                          { "nextContinuationData": { "continuation": "col_next_tok" } }
                        ],
                        "contents": [
                          {
                            "musicResponsiveListItemRenderer": {
                              "playlistItemData": { "videoId": "trk_1" },
                              "flexColumns": [
                                { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "Track One" } ] } } },
                                { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "Band X" } ] } } }
                              ],
                              "fixedColumns": [
                                { "musicResponsiveListItemFixedColumnRenderer": { "text": { "runs": [ { "text": "3:45" } ] } } }
                              ]
                            }
                          }
                        ]
                      }
                    }
                  ]
                }
              }
            }
          }
        }
        """.data(using: .utf8)!

        let identity = ResourceIdentity(providerID: .youtubeMusic, kind: .album, opaqueID: "MPREb_echo", scope: .catalog(region: nil))
        let page = YouTubeMusicInnerTubeParser.parseCollectionTracks(data: json, identity: identity, fingerprint: "collection:album:MPREb_echo")
        #expect(page.tracks.count == 1)
        #expect(page.tracks[0].title == "Track One")
        #expect(page.tracks[0].albumTitle == "Echoes LP")
        #expect(page.tracks[0].artworkURL?.absoluteString.contains("=w544-h544-l90-rj") == true)
        #expect(page.tracks[0].durationMs == 225_000)
        #expect(page.nextCursor?.opaqueToken == "col_next_tok")
    }

    @Test("parseArtistDetail extracts artist header and views")
    func parseArtistDetailExtractsHeaderAndViews() {
        let json = """
        {
          "header": {
            "musicImmersiveHeaderRenderer": {
              "title": { "runs": [ { "text": "Star Artist" } ] },
              "description": { "runs": [ { "text": "Bio text" } ] },
              "thumbnail": {
                "musicThumbnailRenderer": {
                  "thumbnail": { "thumbnails": [ { "url": "https://lh3.googleusercontent.com/artist=w500-h500" } ] }
                }
              }
            }
          },
          "contents": {
            "singleColumnBrowseResultsRenderer": {
              "tabs": [
                {
                  "tabRenderer": {
                    "content": {
                      "sectionListRenderer": {
                        "contents": [
                          {
                            "musicShelfRenderer": {
                              "title": { "runs": [ { "text": "热门歌曲" } ] },
                              "contents": [
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "playlistItemData": { "videoId": "art_trk_1" },
                                    "flexColumns": [
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "Hit Song" } ] } } },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "Star Artist • 3:10" } ] } } }
                                    ]
                                  }
                                }
                              ]
                            }
                          }
                        ]
                      }
                    }
                  }
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let detail = YouTubeMusicInnerTubeParser.parseArtistDetail(data: json, artistID: "UC123")
        #expect(detail.artist.name == "Star Artist")
        #expect(detail.editorialNotes == "Bio text")
        #expect(detail.views.count == 1)
        #expect(detail.views[0].kind == .topSongs)
        #expect(detail.views[0].items.count == 1)
    }

    @Test("normalizeCollectionBrowseID prefixes playlists with VL and preserves albums")
    func normalizeBrowseID() {
        #expect(YouTubeMusicInnerTubeParser.normalizeCollectionBrowseID("LM", kind: .playlist) == "VLLM")
        #expect(YouTubeMusicInnerTubeParser.normalizeCollectionBrowseID("PL12345", kind: .playlist) == "VLPL12345")
        #expect(YouTubeMusicInnerTubeParser.normalizeCollectionBrowseID("VLLM", kind: .playlist) == "VLLM")
        #expect(YouTubeMusicInnerTubeParser.normalizeCollectionBrowseID("MPREb_xyz", kind: .album) == "MPREb_xyz")
        #expect(YouTubeMusicInnerTubeParser.normalizeCollectionBrowseID("OLAK5uy_abc", kind: .album) == "VLOLAK5uy_abc")
    }

    @Test("YouTubeMusicAdapter fetches home tab using InnerTubeClient and signs with SAPISIDHASH")
    func adapterFetchesHomeEndToEnd() async throws {
        let homeJSON = """
        {
          "contents": {
            "singleColumnBrowseResultsRenderer": {
              "tabs": [
                {
                  "tabRenderer": {
                    "content": {
                      "sectionListRenderer": {
                        "contents": [
                          {
                            "musicCarouselShelfRenderer": {
                              "header": { "musicCarouselShelfBasicHeaderRenderer": { "title": { "runs": [ { "text": "为你推荐" } ] } } },
                              "contents": [
                                {
                                  "musicTwoRowItemRenderer": {
                                    "title": { "runs": [ { "text": "Daily Mix" } ] },
                                    "subtitle": { "runs": [ { "text": "YouTube Music" } ] },
                                    "navigationEndpoint": { "browseEndpoint": { "browseId": "VLMIX1" } }
                                  }
                                }
                              ]
                            }
                          }
                        ]
                      }
                    }
                  }
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let transport = MockInnerTubeTransport { req in
            HTTPResponse(statusCode: 200, headers: [:], data: homeJSON, url: req.url)
        }
        let client = YouTubeMusicInnerTubeClient(transport: transport) {
            (cookieHeader: "SAPISID=test_sec; SID=abc", storefront: "US")
        }
        let runtime = await MainActor.run { YouTubeMusicWebRuntime(dataStore: .nonPersistent()) }
        let engine = YouTubeMusicWebEngine(runtime: runtime)
        let coord = SessionCoordinator(
            providerID: ProviderID.youtubeMusic.rawValue,
            vault: CredentialVault(store: StubSecureStore()),
            backend: YouTubeMusicAuthBackend(transport: transport)
        )
        let adapter = YouTubeMusicAdapter(
            provider: YouTubeMusicProvider(sessionCoordinator: coord),
            innerTubeClient: client
        ) { engine }

        let page = try await adapter.fetchBrowsePage(
            route: BrowseRoute(providerID: .youtubeMusic, scope: .catalog(region: "US"), kind: .tab(id: "home")),
            session: nil
        )
        #expect(page.sections.count == 1)
        #expect(page.sections[0].title == "为你推荐")
        #expect(page.sections[0].items.first?.title == "Daily Mix")

        let reqs = await transport.capturedRequests
        #expect(reqs.count == 1)
        #expect(reqs[0].headers["Authorization"]?.hasPrefix("SAPISIDHASH ") == true)
    }

    @Test("YouTubeMusicAdapterFactory exposes Option B 3 native tabs and handles explore/library")
    func adapterOptionBNativeTabs() async throws {
        let tabs = YouTubeMusicAdapterFactory.defaultDescriptor.supportedBrowseTabs
        #expect(tabs.map(\.id) == ["home", "explore", "library"])
        #expect(tabs.map(\.title) == ["首页", "探索", "媒体库"])

        let mockJSON = """
        {
          "contents": {
            "singleColumnBrowseResultsRenderer": {
              "tabs": [
                {
                  "tabRenderer": {
                    "content": {
                      "sectionListRenderer": {
                        "contents": [
                          {
                            "musicCarouselShelfRenderer": {
                              "header": { "musicCarouselShelfBasicHeaderRenderer": { "title": { "runs": [ { "text": "新发行" } ] } } },
                              "contents": [
                                {
                                  "musicTwoRowItemRenderer": {
                                    "title": { "runs": [ { "text": "New Release" } ] },
                                    "subtitle": { "runs": [ { "text": "Artist" } ] },
                                    "navigationEndpoint": { "browseEndpoint": { "browseId": "MPREb_new1" } }
                                  }
                                }
                              ]
                            }
                          }
                        ]
                      }
                    }
                  }
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let transport = MockInnerTubeTransport { req in
            HTTPResponse(statusCode: 200, headers: [:], data: mockJSON, url: req.url)
        }
        let client = YouTubeMusicInnerTubeClient(transport: transport) {
            (cookieHeader: "SAPISID=test_sec; SID=abc", storefront: "US")
        }
        let runtime = await MainActor.run { YouTubeMusicWebRuntime(dataStore: .nonPersistent()) }
        let engine = YouTubeMusicWebEngine(runtime: runtime)
        let coord = SessionCoordinator(
            providerID: ProviderID.youtubeMusic.rawValue,
            vault: CredentialVault(store: StubSecureStore()),
            backend: YouTubeMusicAuthBackend(transport: transport)
        )
        let adapter = YouTubeMusicAdapter(
            provider: YouTubeMusicProvider(sessionCoordinator: coord),
            innerTubeClient: client
        ) { engine }

        let explorePage = try await adapter.fetchBrowsePage(
            route: BrowseRoute(providerID: .youtubeMusic, scope: .catalog(region: "US"), kind: .tab(id: "explore")),
            session: nil
        )
        #expect(explorePage.title == "探索")
        #expect(!explorePage.sections.isEmpty)

        let libraryPage = try await adapter.fetchBrowsePage(
            route: BrowseRoute(providerID: .youtubeMusic, scope: .library(accountID: "u1", region: "US"), kind: .tab(id: "library")),
            session: nil
        )
        #expect(libraryPage.title == "媒体库")
        #expect(libraryPage.sections.map(\.title) == ["喜欢的音乐", "歌单", "歌曲", "专辑", "艺人", "订阅", "播放历史"])
    }

    @Test("Keeps MV (OMV/UGC), video-labeled items, and video shelves visible for audio-only playback")
    func preservesMusicVideosAndVideoShelves() {
        let json = """
        {
          "contents": {
            "singleColumnBrowseResultsRenderer": {
              "tabs": [
                {
                  "tabRenderer": {
                    "content": {
                      "sectionListRenderer": {
                        "contents": [
                          {
                            "musicCarouselShelfRenderer": {
                              "header": { "musicCarouselShelfBasicHeaderRenderer": { "title": { "runs": [ { "text": "推荐音乐视频" } ] } } },
                              "contents": [
                                {
                                  "musicTwoRowItemRenderer": {
                                    "title": { "runs": [ { "text": "MV Only Item" } ] },
                                    "subtitle": { "runs": [ { "text": "Artist" } ] },
                                    "navigationEndpoint": {
                                      "watchEndpoint": {
                                        "videoId": "mv_shelf_1",
                                        "watchEndpointMusicSupportedConfigs": {
                                          "watchEndpointMusicConfig": { "musicVideoType": "MUSIC_VIDEO_TYPE_OMV" }
                                        }
                                      }
                                    }
                                  }
                                }
                              ]
                            }
                          },
                          {
                            "musicShelfRenderer": {
                              "title": { "runs": [ { "text": "快速精选" } ] },
                              "contents": [
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "playlistItemData": { "videoId": "atv_song_1" },
                                    "flexColumns": [
                                      {
                                        "musicResponsiveListItemFlexColumnRenderer": {
                                          "text": {
                                            "runs": [
                                              {
                                                "text": "Pure Audio Song",
                                                "navigationEndpoint": {
                                                  "watchEndpoint": {
                                                    "videoId": "atv_song_1",
                                                    "watchEndpointMusicSupportedConfigs": {
                                                      "watchEndpointMusicConfig": { "musicVideoType": "MUSIC_VIDEO_TYPE_ATV" }
                                                    }
                                                  }
                                                }
                                              }
                                            ]
                                          }
                                        }
                                      },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "歌曲 • Artist A • 3:20" } ] } } }
                                    ]
                                  }
                                },
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "playlistItemData": { "videoId": "omv_song_2" },
                                    "flexColumns": [
                                      {
                                        "musicResponsiveListItemFlexColumnRenderer": {
                                          "text": {
                                            "runs": [
                                              {
                                                "text": "Official MV",
                                                "navigationEndpoint": {
                                                  "watchEndpoint": {
                                                    "videoId": "omv_song_2",
                                                    "watchEndpointMusicSupportedConfigs": {
                                                      "watchEndpointMusicConfig": { "musicVideoType": "MUSIC_VIDEO_TYPE_OMV" }
                                                    }
                                                  }
                                                }
                                              }
                                            ]
                                          }
                                        }
                                      },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "Artist A • 3:50" } ] } } }
                                    ]
                                  }
                                },
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "playlistItemData": { "videoId": "ugc_song_3" },
                                    "flexColumns": [
                                      {
                                        "musicResponsiveListItemFlexColumnRenderer": {
                                          "text": {
                                            "runs": [
                                              {
                                                "text": "User Upload Cover",
                                                "navigationEndpoint": {
                                                  "watchEndpoint": {
                                                    "videoId": "ugc_song_3",
                                                    "watchEndpointMusicSupportedConfigs": {
                                                      "watchEndpointMusicConfig": { "musicVideoType": "MUSIC_VIDEO_TYPE_UGC" }
                                                    }
                                                  }
                                                }
                                              }
                                            ]
                                          }
                                        }
                                      },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "Uploader • 4:00" } ] } } }
                                    ]
                                  }
                                },
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "playlistItemData": { "videoId": "vid_label_4" },
                                    "flexColumns": [
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "Live Video Clip" } ] } } },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "视频 • Artist B • 4:10" } ] } } }
                                    ]
                                  }
                                }
                              ]
                            }
                          }
                        ]
                      }
                    }
                  }
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let sections = YouTubeMusicInnerTubeParser.parseBrowseSections(
            data: json,
            scope: .catalog(region: "US"),
            routeFingerprint: "tab:home"
        )
        #expect(sections.count == 2)
        #expect(sections[0].title == "推荐音乐视频")
        #expect(sections[0].items.count == 1)
        #expect(sections[0].items[0].identity.opaqueID == "mv_shelf_1")
        #expect(sections[1].title == "快速精选")
        #expect(sections[1].items.count == 4)
        #expect(sections[1].items.map(\.identity.opaqueID) == ["atv_song_1", "omv_song_2", "ugc_song_3", "vid_label_4"])
        #expect(YouTubeMusicInnerTubeParser.isVideoOnlySectionTitle("Music videos") == true)
        #expect(YouTubeMusicInnerTubeParser.isVideoOnlySectionTitle("视频") == true)
        #expect(YouTubeMusicInnerTubeParser.isVideoOnlySectionTitle("快速精选") == false)
    }
}

private final class StubSecureStore: SecureKeyValueStore, @unchecked Sendable {
    func save(_ value: String, forKey key: String) throws {}
    func load(key: String) throws -> String { throw KeychainError.itemNotFound }
    func delete(key: String) throws {}
    func exists(key: String) -> Bool { false }
}
