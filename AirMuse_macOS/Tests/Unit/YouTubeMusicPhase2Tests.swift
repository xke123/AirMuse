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

    @Test("parseBrowsePage extracts secondary chips, section actions, page continuation, and navigation buttons")
    func parseBrowsePageExtractsChipsActionsAndContinuations() {
        let json = """
        {
          "contents": {
            "singleColumnBrowseResultsRenderer": {
              "tabs": [
                {
                  "tabRenderer": {
                    "content": {
                      "sectionListRenderer": {
                        "header": {
                          "chipCloudRenderer": {
                            "chips": [
                              {
                                "chipCloudChipRenderer": {
                                  "text": { "runs": [ { "text": "专注" } ] },
                                  "isSelected": false,
                                  "navigationEndpoint": {
                                    "browseEndpoint": { "browseId": "FEmusic_home", "params": "ggMPOg1uX1JOQWZFeDlu" }
                                  },
                                  "onDeselectedCommand": {
                                    "browseEndpoint": { "browseId": "FEmusic_home" }
                                  }
                                }
                              },
                              {
                                "chipCloudChipRenderer": {
                                  "text": { "runs": [ { "text": "休闲放松" } ] },
                                  "isSelected": true,
                                  "navigationEndpoint": {
                                    "browseEndpoint": { "browseId": "FEmusic_home", "params": "ggMPOg1uX1JOQWZFeDluRELAX" }
                                  }
                                }
                              }
                            ]
                          }
                        },
                        "continuations": [
                          { "nextContinuationData": { "continuation": "page_next_tok_1" } }
                        ],
                        "contents": [
                          {
                            "musicCarouselShelfRenderer": {
                              "header": {
                                "musicCarouselShelfBasicHeaderRenderer": {
                                  "title": { "runs": [ { "text": "新曲上线" } ] },
                                  "moreContentButton": {
                                    "buttonRenderer": {
                                      "text": { "runs": [ { "text": "更多" } ] },
                                      "navigationEndpoint": {
                                        "browseEndpoint": { "browseId": "FEmusic_new_releases_albums", "params": "abc" }
                                      }
                                    }
                                  }
                                }
                              },
                              "contents": [
                                {
                                  "musicNavigationButtonRenderer": {
                                    "buttonText": { "runs": [ { "text": "流行" } ] },
                                    "clickCommand": {
                                      "browseEndpoint": { "browseId": "FEmusic_moods_and_genres_category", "params": "p_pop" }
                                    }
                                  }
                                }
                              ]
                            }
                          },
                          {
                            "musicCarouselShelfRenderer": {
                              "header": {
                                "musicCarouselShelfBasicHeaderRenderer": {
                                  "title": { "runs": [ { "text": "歌曲合辑" } ] },
                                  "moreContentButton": {
                                    "buttonRenderer": {
                                      "text": { "runs": [ { "text": "全部播放" } ] },
                                      "navigationEndpoint": {
                                        "watchPlaylistEndpoint": { "playlistId": "RDAMPL123" }
                                      }
                                    }
                                  }
                                }
                              },
                              "continuations": [
                                { "nextContinuationData": { "continuation": "shelf_next_tok_1" } }
                              ],
                              "contents": [
                                {
                                  "musicMultiRowListItemRenderer": {
                                    "title": { "runs": [ { "text": "Podcast Ep 1" } ] },
                                    "subtitle": { "runs": [ { "text": "Show A • 30 min" } ] },
                                    "onTap": {
                                      "watchEndpoint": { "videoId": "pod_vid_1" }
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

        let route = BrowseRoute(providerID: .youtubeMusic, scope: .catalog(region: "US"), kind: .tab(id: "home"))
        let page = YouTubeMusicInnerTubeParser.parseBrowsePage(
            data: json,
            route: route,
            scope: .catalog(region: "US"),
            routeFingerprint: "tab:home",
            defaultTabID: "home"
        )

        #expect(page.chips.count == 2)
        #expect(page.chips[0].title == "专注")
        #expect(page.chips[0].isSelected == false)
        #expect(page.chips[0].deselectRoute != nil)
        #expect(page.chips[1].title == "休闲放松")
        #expect(page.chips[1].isSelected == true)
        #expect(page.nextPageCursor?.opaqueToken == "page_next_tok_1")

        #expect(page.sections.count == 2)
        if case .browseMore(let title, let targetRoute) = page.sections[0].action {
            #expect(title == "更多")
            if case .browseTarget(let bID, let params, _) = targetRoute.kind {
                #expect(bID == "FEmusic_new_releases_albums")
                #expect(params == "abc")
            } else {
                Issue.record("Expected .browseTarget route")
            }
        } else {
            Issue.record("Expected .browseMore action on 新曲上线")
        }
        #expect(page.sections[0].items.first?.identity.kind == .section)
        #expect(page.sections[0].items.first?.identity.opaqueID == "FEmusic_moods_and_genres_category|p_pop")

        if case .playAll(let title, let playlistID, _, _) = page.sections[1].action {
            #expect(title == "全部播放")
            #expect(playlistID == "RDAMPL123")
        } else {
            Issue.record("Expected .playAll action on 歌曲合辑")
        }
        #expect(page.sections[1].nextCursor?.opaqueToken == "shelf_next_tok_1")
        #expect(page.sections[1].items.first?.identity.opaqueID == "pod_vid_1")
    }

    @Test("YouTubeMusicAdapter provides secondary chips for explore and library and preserves library scope on chip route")
    func exploreAndLibrarySecondaryChips() async throws {
        let sampleShelf = """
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
                                  "title": { "runs": [ { "text": "示例分类" } ] }
                                }
                              },
                              "contents": [
                                {
                                  "musicTwoRowItemRenderer": {
                                    "title": { "runs": [ { "text": "Item 1" } ] },
                                    "subtitle": { "runs": [ { "text": "Sub" } ] },
                                    "navigationEndpoint": {
                                      "browseEndpoint": { "browseId": "MPREb_test" }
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

        let transport = MockInnerTubeTransport { request in
            HTTPResponse(statusCode: 200, headers: [:], data: sampleShelf, url: request.url)
        }
        let client = YouTubeMusicInnerTubeClient(transport: transport) {
            (cookieHeader: "SAPISID=abc123; SID=xyz", storefront: "US")
        }
        let session = SessionCoordinator(
            providerID: ProviderID.youtubeMusic.rawValue,
            vault: CredentialVault(store: StubSecureStore()),
            backend: YouTubeMusicAuthBackend()
        )
        let adapter = YouTubeMusicAdapter(
            provider: YouTubeMusicProvider(sessionCoordinator: session),
            innerTubeClient: client,
            engineFactory: { fatalError("unused") }
        )

        let explorePage = try await adapter.fetchBrowsePage(
            route: BrowseRoute(providerID: .youtubeMusic, scope: .catalog(region: "US"), kind: .tab(id: "explore")),
            session: nil
        )
        #expect(!explorePage.chips.isEmpty)
        #expect(explorePage.chips.contains(where: { $0.title == "新发行" }))

        let libraryPage = try await adapter.fetchBrowsePage(
            route: BrowseRoute(providerID: .youtubeMusic, scope: .library(accountID: "u1", region: "US"), kind: .tab(id: "library")),
            session: nil
        )
        #expect(libraryPage.chips.count >= 5)
        let likedChip = try #require(libraryPage.chips.first(where: { $0.title == "喜欢的音乐" }))

        let chipPage = try await adapter.fetchBrowsePage(route: likedChip.route, session: nil)
        #expect(chipPage.sections.first?.items.first?.identity.scope.isLibrary == true)
    }

    @Test("parseBrowsePage extracts chart country filterMenu and YouTubeMusicAdapter sends selectedValues")
    func chartCountryFilterMenuAndFormData() async throws {
        let chartJSON = """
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
                            "musicShelfRenderer": {
                              "subheaders": [
                                {
                                  "musicSideAlignedItemRenderer": {
                                    "startItems": [
                                      {
                                        "musicSortFilterButtonRenderer": {
                                          "title": { "runs": [ { "text": "日本" } ] },
                                          "menu": {
                                            "musicMultiSelectMenuRenderer": {
                                              "options": [
                                                {
                                                  "musicMultiSelectMenuItemRenderer": {
                                                    "title": { "runs": [ { "text": "全球" } ] },
                                                    "selected": false,
                                                    "formItemEntityKey": "ZZ"
                                                  }
                                                },
                                                {
                                                  "musicMultiSelectMenuItemRenderer": {
                                                    "title": { "runs": [ { "text": "日本" } ] },
                                                    "selected": true,
                                                    "formItemEntityKey": "JP"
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
                              ],
                              "contents": []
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

        let chartRoute = BrowseRoute(providerID: .youtubeMusic, scope: .catalog(region: "JP"), kind: .chip(tabID: "explore", browseID: "FEmusic_charts", params: nil, title: "排行榜"))
        let parsed = YouTubeMusicInnerTubeParser.parseBrowsePage(data: chartJSON, route: chartRoute, scope: .catalog(region: "JP"), routeFingerprint: "chart:test", defaultTabID: "explore")
        #expect(parsed.filterMenu?.title == "日本")
        #expect(parsed.filterMenu?.options.count == 2)
        #expect(parsed.filterMenu?.options.first(where: { $0.id == "JP" })?.isSelected == true)

        let transport = MockInnerTubeTransport { req in
            HTTPResponse(statusCode: 200, headers: [:], data: chartJSON, url: req.url)
        }
        let client = YouTubeMusicInnerTubeClient(transport: transport) {
            (cookieHeader: "SAPISID=abc123; SID=xyz", storefront: "US")
        }
        let session = SessionCoordinator(
            providerID: ProviderID.youtubeMusic.rawValue,
            vault: CredentialVault(store: StubSecureStore()),
            backend: YouTubeMusicAuthBackend()
        )
        let adapter = YouTubeMusicAdapter(
            provider: YouTubeMusicProvider(sessionCoordinator: session),
            innerTubeClient: client,
            engineFactory: { fatalError("unused") }
        )

        let targetRoute = BrowseRoute(providerID: .youtubeMusic, scope: .catalog(region: "JP"), kind: .chartCountry(tabID: "explore", browseID: "FEmusic_charts", countryCode: "JP", title: "日本"))
        let fetched = try await adapter.fetchBrowsePage(route: targetRoute, session: nil)
        #expect(fetched.filterMenu?.title == "日本")

        let captured = await transport.capturedRequests
        let bodyData = try #require(captured.last?.body)
        let bodyJSON = try #require(try JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        let formData = try #require(bodyJSON["formData"] as? [String: Any])
        let selectedValues = try #require(formData["selectedValues"] as? [String])
        #expect(selectedValues == ["JP"])

        // Default charts chip (even with non-nil params from Explore) must omit params, send formData TW, and override client.gl to TW
        let defaultChartsChip = BrowseRoute(providerID: .youtubeMusic, scope: .catalog(region: "US"), kind: .chip(tabID: "explore", browseID: "FEmusic_charts", params: "some_explore_params", title: "排行榜"))
        let defaultFetched = try await adapter.fetchBrowsePage(route: defaultChartsChip, session: nil)
        let defaultCaptured = await transport.capturedRequests
        let defaultBodyData = try #require(defaultCaptured.last?.body)
        let defaultBodyJSON = try #require(try JSONSerialization.jsonObject(with: defaultBodyData) as? [String: Any])
        #expect(defaultBodyJSON["params"] == nil)
        let defaultFormData = try #require(defaultBodyJSON["formData"] as? [String: Any])
        let defaultSelected = try #require(defaultFormData["selectedValues"] as? [String])
        #expect(defaultSelected == ["TW"])
        let defaultContext = try #require(defaultBodyJSON["context"] as? [String: Any])
        let defaultClient = try #require(defaultContext["client"] as? [String: Any])
        #expect(defaultClient["gl"] as? String == "TW")
        #expect(defaultFetched.filterMenu?.title == "台湾")

        // Continuation token (>2 chars) in .chartCountry must call browseContinuation
        let reloadRoute = BrowseRoute(providerID: .youtubeMusic, scope: .catalog(region: "TW"), kind: .chartCountry(tabID: "explore", browseID: "FEmusic_charts", countryCode: "reload_token_tw_12345", title: "台湾"))
        _ = try await adapter.fetchBrowsePage(route: reloadRoute, session: nil)
        let reloadCaptured = await transport.capturedRequests
        let reloadBodyData = try #require(reloadCaptured.last?.body)
        let reloadBodyJSON = try #require(try JSONSerialization.jsonObject(with: reloadBodyData) as? [String: Any])
        #expect(reloadBodyJSON["continuation"] as? String == "reload_token_tw_12345")
    }

    @Test("parseSearchPage parses filter chips, topResult hero card with buttons and 3 related tracks, and shelf sections")
    func parseSearchPageParsesChipsAndTopResult() throws {
        let json = """
        {
          "contents": {
            "tabbedSearchResultsRenderer": {
              "tabs": [
                {
                  "tabRenderer": {
                    "content": {
                      "sectionListRenderer": {
                        "header": {
                          "chipCloudRenderer": {
                            "chips": [
                              {
                                "chipCloudChipRenderer": {
                                  "text": { "runs": [ { "text": "音乐人" } ] },
                                  "isSelected": false,
                                  "navigationEndpoint": {
                                    "searchEndpoint": { "query": "周杰伦", "params": "EgWKAQIgAWoKEAkQBRAKEAMQBA%3D%3D" }
                                  }
                                }
                              },
                              {
                                "chipCloudChipRenderer": {
                                  "text": { "runs": [ { "text": "歌曲" } ] },
                                  "isSelected": false,
                                  "navigationEndpoint": {
                                    "searchEndpoint": { "query": "周杰伦", "params": "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D" }
                                  }
                                }
                              }
                            ]
                          }
                        },
                        "contents": [
                          {
                            "musicCardShelfRenderer": {
                              "title": { "runs": [ { "text": "周杰倫" } ] },
                              "subtitle": { "runs": [ { "text": "音乐人 • 每月听众：1600万" } ] },
                              "thumbnail": {
                                "musicThumbnailRenderer": {
                                  "thumbnail": {
                                    "thumbnails": [ { "url": "https://lh3.googleusercontent.com/jay=w544-h544" } ]
                                  }
                                }
                              },
                              "onTap": {
                                "browseEndpoint": {
                                  "browseId": "UC8CU5nVhKHIdAG2S-3qY5lA",
                                  "browseEndpointContextSupportedConfigs": {
                                    "browseEndpointContextMusicConfig": { "pageType": "MUSIC_PAGE_TYPE_ARTIST" }
                                  }
                                }
                              },
                              "buttons": [
                                {
                                  "buttonRenderer": {
                                    "text": { "runs": [ { "text": "随机播放" } ] },
                                    "icon": { "iconType": "MUSIC_SHUFFLE" },
                                    "command": { "watchPlaylistEndpoint": { "playlistId": "OLAK5uy_shuffle" } }
                                  }
                                },
                                {
                                  "buttonRenderer": {
                                    "text": { "runs": [ { "text": "合辑" } ] },
                                    "icon": { "iconType": "MIX" },
                                    "command": { "watchPlaylistEndpoint": { "playlistId": "RDEM_jay_mix" } }
                                  }
                                }
                              ],
                              "contents": [
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "playlistItemData": { "videoId": "song_1" },
                                    "flexColumns": [
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "太陽之子" } ] } } },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "歌曲 • 4:58 • 播放次数：1330万" } ] } } }
                                    ]
                                  }
                                },
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "playlistItemData": { "videoId": "song_2" },
                                    "flexColumns": [
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "說好不哭" } ] } } },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "歌曲 • 3:41 • 播放次数：1.2亿" } ] } } }
                                    ]
                                  }
                                },
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "playlistItemData": { "videoId": "song_3" },
                                    "flexColumns": [
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "黑色毛衣" } ] } } },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "歌曲 • 4:12 • 播放次数：3743万" } ] } } }
                                    ]
                                  }
                                }
                              ]
                            }
                          },
                          {
                            "musicShelfRenderer": {
                              "title": { "runs": [ { "text": "专辑" } ] },
                              "contents": [
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "flexColumns": [
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "七里香" } ] } } },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "专辑 • 周杰倫 • 2004年" } ] } } }
                                    ],
                                    "navigationEndpoint": {
                                      "browseEndpoint": {
                                        "browseId": "MPREb_qilixiang",
                                        "browseEndpointContextSupportedConfigs": {
                                          "browseEndpointContextMusicConfig": { "pageType": "MUSIC_PAGE_TYPE_ALBUM" }
                                        }
                                      }
                                    }
                                  }
                                }
                              ],
                              "continuations": [
                                { "nextContinuationData": { "continuation": "search_page_2_tok" } }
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

        let route = BrowseRoute(providerID: .youtubeMusic, scope: .catalog(region: nil), kind: .search(query: "周杰伦", scope: "catalog", params: nil))
        let page = YouTubeMusicInnerTubeParser.parseSearchPage(data: json, route: route, query: "周杰伦", scopeStr: "catalog", scope: .catalog(region: nil))

        #expect(page.chips.count == 2)
        #expect(page.chips[0].title == "音乐人")
        if case .search(let q, let s, let p) = page.chips[0].route.kind {
            #expect(q == "周杰伦")
            #expect(s == "catalog")
            #expect(p == "EgWKAQIgAWoKEAkQBRAKEAMQBA%3D%3D")
        } else {
            Issue.record("Expected .search route on search chip")
        }
        if case .search(_, _, let dp) = page.chips[0].deselectRoute?.kind {
            #expect(dp == nil)
        } else {
            Issue.record("Expected .search deselectRoute with nil params")
        }

        let top = try #require(page.topResult)
        #expect(top.card.title == "周杰倫")
        #expect(top.card.identity.kind == .artist)
        #expect(top.actions.count == 2)
        #expect(top.actions[0].title == "随机播放")
        #expect(top.actions[0].isShuffle == true)
        #expect(top.actions[0].playlistID == "OLAK5uy_shuffle")
        #expect(top.actions[1].title == "合辑")
        #expect(top.actions[1].symbolName == "dot.radiowaves.left.and.right")
        #expect(top.actions[1].playlistID == "RDEM_jay_mix")
        #expect(top.relatedItems.count == 3)
        #expect(top.relatedItems.map(\.title) == ["太陽之子", "說好不哭", "黑色毛衣"])

        // Shelf sections must not duplicate the topResult card
        #expect(page.sections.count == 1)
        #expect(page.sections[0].title == "专辑")
        #expect(page.sections[0].items.first?.title == "七里香")
        #expect(page.sections[0].nextCursor?.opaqueToken == "search_page_2_tok")
    }

    @Test("YouTubeMusicAdapter.fetchSectionPage routes both search and search: fingerprints to searchContinuation")
    func adapterRoutesSearchContinuations() async throws {
        let contJSON = """
        {
          "continuationContents": {
            "musicShelfContinuation": {
              "contents": [
                {
                  "musicResponsiveListItemRenderer": {
                    "playlistItemData": { "videoId": "cont_song_1" },
                    "flexColumns": [
                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "Continued Song" } ] } } },
                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "歌曲 • Jay • 3:00" } ] } } }
                    ]
                  }
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let transport = MockInnerTubeTransport { req in
            HTTPResponse(statusCode: 200, headers: [:], data: contJSON, url: req.url)
        }
        let client = YouTubeMusicInnerTubeClient(transport: transport) {
            (cookieHeader: "SAPISID=abc; SID=xyz", storefront: "TW")
        }
        let session = SessionCoordinator(
            providerID: ProviderID.youtubeMusic.rawValue,
            vault: CredentialVault(store: StubSecureStore()),
            backend: YouTubeMusicAuthBackend()
        )
        let adapter = YouTubeMusicAdapter(
            provider: YouTubeMusicProvider(sessionCoordinator: session),
            innerTubeClient: client,
            engineFactory: { fatalError("unused") }
        )

        for fp in ["search:周杰伦:shelf:1", "search"] {
            let cursor = PageCursor(opaqueToken: "tok_\(fp)", providerID: .youtubeMusic, scope: .catalog(region: nil), routeFingerprint: fp)
            let sec = try await adapter.fetchSectionPage(cursor: cursor, session: nil)
            #expect(sec.items.first?.title == "Continued Song")
            let lastReq = await transport.capturedRequests.last
            #expect(lastReq?.url.path.hasSuffix("/youtubei/v1/search") == true)
        }
    }

    @Test("parseSearchPage parses itemSectionRenderer mixed results below musicCardShelfRenderer without duplicating topResult tracks")
    func parseSearchPageParsesItemSectionRendererResults() throws {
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
                              "title": { "runs": [ { "text": "周杰倫" } ] },
                              "subtitle": { "runs": [ { "text": "音乐人 • 每月听众：1600万" } ] },
                              "onTap": {
                                "browseEndpoint": {
                                  "browseId": "UC_jay",
                                  "browseEndpointContextSupportedConfigs": {
                                    "browseEndpointContextMusicConfig": { "pageType": "MUSIC_PAGE_TYPE_ARTIST" }
                                  }
                                }
                              },
                              "contents": [
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "playlistItemData": { "videoId": "top_1" },
                                    "flexColumns": [
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "太陽之子" } ] } } },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "歌曲 • 4:58" } ] } } }
                                    ]
                                  }
                                },
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "playlistItemData": { "videoId": "top_2" },
                                    "flexColumns": [
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "說好不哭" } ] } } },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "歌曲 • 3:41" } ] } } }
                                    ]
                                  }
                                },
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "playlistItemData": { "videoId": "top_3" },
                                    "flexColumns": [
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "黑色毛衣" } ] } } },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "歌曲 • 4:12" } ] } } }
                                    ]
                                  }
                                }
                              ]
                            }
                          },
                          {
                            "itemSectionRenderer": {
                              "contents": [
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "flexColumns": [
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "七里香" } ] } } },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "专辑 • 周杰倫 • 2004年" } ] } } }
                                    ],
                                    "navigationEndpoint": {
                                      "browseEndpoint": {
                                        "browseId": "MPREb_qilixiang",
                                        "browseEndpointContextSupportedConfigs": {
                                          "browseEndpointContextMusicConfig": { "pageType": "MUSIC_PAGE_TYPE_ALBUM" }
                                        }
                                      }
                                    }
                                  }
                                }
                              ]
                            }
                          },
                          {
                            "itemSectionRenderer": {
                              "contents": [
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "flexColumns": [
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "周杰倫精選60首" } ] } } },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "播放列表 • Steve L" } ] } } }
                                    ],
                                    "navigationEndpoint": {
                                      "browseEndpoint": {
                                        "browseId": "VLPL_jay60",
                                        "browseEndpointContextSupportedConfigs": {
                                          "browseEndpointContextMusicConfig": { "pageType": "MUSIC_PAGE_TYPE_PLAYLIST" }
                                        }
                                      }
                                    }
                                  }
                                }
                              ]
                            }
                          },
                          {
                            "itemSectionRenderer": {
                              "contents": [
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "playlistItemData": { "videoId": "vid_coral" },
                                    "flexColumns": [
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "珊瑚海" } ] } } },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "歌曲 • 周杰倫" } ] } } }
                                    ]
                                  }
                                }
                              ]
                            }
                          },
                          {
                            "itemSectionRenderer": {
                              "contents": [
                                {
                                  "musicResponsiveListItemRenderer": {
                                    "flexColumns": [
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "周杰倫24H音樂時光機" } ] } } },
                                      { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [ { "text": "电台 • 周杰倫" } ] } } }
                                    ],
                                    "navigationEndpoint": {
                                      "watchPlaylistEndpoint": { "playlistId": "RDAMPL_jay24h" }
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

        let route = BrowseRoute(providerID: .youtubeMusic, scope: .catalog(region: nil), kind: .search(query: "周杰伦", scope: "catalog", params: nil))
        let page = YouTubeMusicInnerTubeParser.parseSearchPage(data: json, route: route, query: "周杰伦", scopeStr: "catalog", scope: .catalog(region: nil))

        let top = try #require(page.topResult)
        #expect(top.relatedItems.map(\.title) == ["太陽之子", "說好不哭", "黑色毛衣"])

        #expect(page.sections.count == 1)
        let titles = page.sections[0].items.map(\.title)
        #expect(titles == ["七里香", "周杰倫精選60首", "珊瑚海", "周杰倫24H音樂時光機"])
        #expect(page.sections[0].items.map(\.identity.kind) == [.album, .playlist, .song, .station])
    }
}

private final class StubSecureStore: SecureKeyValueStore, @unchecked Sendable {
    func save(_ value: String, forKey key: String) throws {}
    func load(key: String) throws -> String { throw KeychainError.itemNotFound }
    func delete(key: String) throws {}
    func exists(key: String) -> Bool { false }
}
