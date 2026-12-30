#if os(tvOS)
import SwiftUI
import XCTest
@testable import Silo

@MainActor
final class TVNextUpPageTests: XCTestCase {
    private let english = Locale(identifier: "en")
    private let hidden = EpisodeSpoilerSettings(hidesImages: true, hidesOverviews: true)

    func testSeriesArtAndLogoReplaceOnlyTheirOwnFallbacks() throws {
        let player = PlayerViewModel()
        defer { player.cleanup() }
        player.nextUpEpisode = try episode()
        let fallback = TVNextUpContent(player, spoilers: .off, locale: english)
        XCTAssertEqual(fallback.heading, "Harbor Lights")
        XCTAssertEqual(fallback.episodeLine, "S1:E6 · The Long Tide")
        XCTAssertEqual(fallback.overview, "A storm.")
        XCTAssertEqual(fallback.backdrop, "https://art.example/still")
        XCTAssertNil(fallback.logo)
        let art = try detail("harbor", type: "series")
        let loaded = TVNextUpContent(player, detail: art, spoilers: hidden, locale: english)
        XCTAssertEqual(loaded.artworkID, "harbor")
        XCTAssertEqual(loaded.backdrop, "https://art.example/harbor")
        XCTAssertEqual(loaded.logo, "https://art.example/harbor-logo")
        XCTAssertEqual(loaded.heading, "Harbor Lights")
        XCTAssertNil(loaded.overview)
        let stale = TVNextUpContent(player, detail: try detail("other"), spoilers: hidden, locale: english)
        XCTAssertNil(stale.backdrop)
        XCTAssertNil(stale.logo)
        XCTAssertEqual(stale.heading, "Harbor Lights")
    }

    func testUnstartedEpisodeStillAndSynopsisFollowIndependentSwitchesInBothStages() throws {
        let player = PlayerViewModel()
        defer { player.cleanup() }
        for ended in [false, true] {
            player.nextUpScreenVideoEnded = ended
            player.nextUpEpisode = try episode()
            let safe = TVNextUpContent(player, spoilers: hidden, locale: english)
            XCTAssertNil(safe.backdrop)
            XCTAssertNil(safe.overview)
            let textOnly = TVNextUpContent(player, spoilers: .init(hidesImages: true, hidesOverviews: false), locale: english)
            XCTAssertEqual(textOnly.overview, "A storm.")
            XCTAssertNil(textOnly.backdrop)
            player.nextUpEpisode = try episode(still: false)
            XCTAssertEqual(TVNextUpContent(player, spoilers: hidden, locale: english).backdrop, "https://art.example/still")
        }
    }

    func testAnEpisodeWithoutASeriesCannotBypassSpoilersWithItsOwnDetail() throws {
        let player = PlayerViewModel()
        defer { player.cleanup() }
        let item = try JSONDecoder().decode(EpisodeListItem.self, from: Data(
            #"{"contentId":"six","seasonNumber":1,"episodeNumber":6,"title":"The Long Tide"}"#.utf8))
        player.nextUpEpisode = .init(episode: item, seriesId: nil, seriesTitle: nil)
        let own = try detail("six", type: "episode")
        let safe = TVNextUpContent(player, detail: own, spoilers: hidden, locale: english)
        XCTAssertNil(safe.backdrop)
        XCTAssertNil(safe.logo)
        XCTAssertEqual(safe.heading, "S1:E6 · The Long Tide")
        XCTAssertNil(safe.episodeLine)
        let allowed = TVNextUpContent(player, detail: own, spoilers: .off, locale: english)
        XCTAssertEqual(allowed.backdrop, "https://art.example/six")
    }

    func testFilmAndFinaleUseWatchedArtOrBlackNeverTheDeck() throws {
        for isEpisode in [false, true] {
            let player = PlayerViewModel()
            defer { player.cleanup() }
            let version = try JSONDecoder().decode(FileVersion.self, from: Data(#"{"fileId":1}"#.utf8))
            let series = isEpisode ? "Harbor Lights" : nil
            let watch = WatchDetail(
                contentId: "paper", type: isEpisode ? "episode" : "movie", title: "Paper Moons",
                year: nil, overview: nil, versions: [version], subtitles: nil, intro: nil, credits: nil, userData: nil,
                seriesId: isEpisode ? "harbor" : nil, seriesTitle: series, seasonNumber: nil, episodeNumber: nil,
                effectiveSubtitleLanguage: nil, effectiveSubtitleMode: nil,
                effectiveShowForcedSubtitles: nil, effectiveSubtitleTrackSignature: nil
            )
            player.bindMarkerReconciliationForTesting(sessionId: "session", detail: watch, version: version)
            player.metadata = PlayerMetadata(seriesTitle: series, primaryTitle: "Paper Moons", badges: [])
            player.nextUpOnDeckItems = [try deckItem()]
            player.nextUpScreenVideoEnded = true
            let id = isEpisode ? "harbor" : "paper"
            let empty = TVNextUpContent(player, spoilers: hidden, locale: english)
            XCTAssertEqual(empty.heading, isEpisode ? "You've finished Harbor Lights" : "You've finished Paper Moons")
            XCTAssertEqual(empty.artworkID, id)
            XCTAssertNil(empty.backdrop)
            XCTAssertEqual(empty.deck.map(\.contentId), ["deck"])
            let loaded = TVNextUpContent(player, detail: try detail(id, type: isEpisode ? "series" : "movie"),
                                         spoilers: hidden, locale: english)
            XCTAssertEqual(loaded.backdrop, "https://art.example/\(id)")
            XCTAssertNil(loaded.episodeLine)
            XCTAssertEqual(TVNextUpAction.row(for: player), [.close])
        }
    }

    func testNaturalEndKeepsLoadedContentAndAcceptsPlayOnThatSameTurn() async throws {
        let harness = try PlayerSettingsHarness()
        await harness.settings.refreshFromServer()
        harness.settings.setAutoPlayNextEpisode(false)
        let player = PlayerViewModel(settings: harness.settings)
        defer { player.cleanup() }
        player.nextUpEpisode = try episode()
        player.nextUpOnDeckItems = [try deckItem()]
        player.duration = 1200
        player.currentTime = 1195
        player.showNextUpNow()
        let art = try detail("harbor", type: "series")
        let before = TVNextUpContent(player, detail: art, spoilers: .off, locale: english)
        XCTAssertEqual(TVNextUpAction.row(for: player), [.nextEpisode, .keepWatching, .close])
        player.currentTime = 1200
        player.handleEndOfFile()
        XCTAssertTrue(player.showNextUpScreen)
        XCTAssertTrue(player.nextUpScreenVideoEnded)
        XCTAssertEqual(before, TVNextUpContent(player, detail: art, spoilers: .off, locale: english))
        XCTAssertEqual(TVNextUpAction.row(for: player), [.nextEpisode, .close])
        XCTAssertNil(player.nextUpCountdownSeconds)
        player.playNextEpisodeNow()
        XCTAssertEqual(player.lastLoadRequest?.contentId, "six")
    }

    func testLoadingFailureFilmAndShuffleActions() throws {
        let player = PlayerViewModel()
        defer { player.cleanup() }
        player.isLoadingNextUpEpisode = true
        XCTAssertEqual(TVNextUpAction.row(for: player), [.keepWatching, .close])
        XCTAssertEqual(TVNextUpContent(player, spoilers: .off, locale: english).heading, "Finding the next episode")
        player.isLoadingNextUpEpisode = false
        player.nextUpLookupError = "offline"
        XCTAssertNotNil(TVNextUpContent(player, spoilers: .off, locale: english).error)
        player.nextUpLookupError = nil
        let shuffle = try HTTPClient.makeJSONDecoder().decode(APIv2Shuffle.self, from: Data(#"""
        {"id":"s","scope":{"kind":"library","id":"1","title":"Comedies"},
         "current":{"content_id":"playing","type":"movie","title":"Playing"},
         "next":{"content_id":"paper","type":"movie","title":"Paper Moons","backdrop_url":"https://art.example/movie"}}
        """#.utf8))
        player.nextUpEpisode = .init(shufflePick: shuffle.next)
        let film = TVNextUpContent(player, spoilers: hidden, locale: english)
        XCTAssertEqual(film.heading, "Paper Moons")
        XCTAssertNil(film.episodeLine)
        XCTAssertEqual(film.backdrop, "https://art.example/movie")
        XCTAssertEqual(TVNextUpAction.row(for: player), [.playNext, .keepWatching, .close])
        player.loadAndPlay(contentId: "playing", startFromBeginning: true, shuffle: shuffle)
        player.nextUpEpisode = try episode()
        XCTAssertEqual(TVNextUpAction.row(for: player), [.playNext, .pickAnother, .keepWatching, .close])
        player.nextUpScreenVideoEnded = true
        XCTAssertEqual(TVNextUpAction.row(for: player), [.playNext, .pickAnother, .close])
    }

    private func episode(still: Bool = true) throws -> PlayerNextUpEpisode {
        let item = try JSONDecoder().decode(EpisodeListItem.self, from: Data(#"""
        {"contentId":"six","seasonNumber":1,"episodeNumber":6,"title":"The Long Tide","overview":"A storm.",
         "stillUrl":"https://art.example/still","stillIsEpisodeStill":\#(still)}
        """#.utf8))
        return .init(episode: item, seriesId: "harbor", seriesTitle: "Harbor Lights")
    }

    private func deckItem() throws -> PlayerOnDeckItem {
        .init(item: try JSONDecoder().decode(SectionItem.self, from: Data(
            #"{"contentId":"deck","type":"movie","title":"Elsewhere","backdropUrl":"https://art.example/deck"}"#.utf8)))
    }

    private func detail(_ id: String, type: String = "movie") throws -> ItemDetail {
        try JSONDecoder().decode(ItemDetail.self, from: Data(#"""
        {"contentId":"\#(id)","type":"\#(type)","title":"Title","backdropUrl":"https://art.example/\#(id)",
         "logoUrl":"https://art.example/\#(id)-logo"}
        """#.utf8))
    }
}
#endif
