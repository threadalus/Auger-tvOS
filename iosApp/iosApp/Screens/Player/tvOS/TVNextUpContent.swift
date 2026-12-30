#if os(tvOS)
import Foundation

/// The page content stays independent of the preview and its countdown.
struct TVNextUpContent: Equatable {
    let artworkID: String?
    let fallbackID: String?
    let backdrop: String?
    let logo: String?
    let heading: String
    let episodeLine: String?
    let overview: String?
    let error: String?
    let deck: [PlayerOnDeckItem]

    @MainActor
    init(
        _ player: PlayerViewModel, detail: ItemDetail? = nil, fallbackDetail: ItemDetail? = nil,
        spoilers: EpisodeSpoilerSettings, locale: Locale
    ) {
        let next = player.nextUpEpisode
        let watched = player.nextUpWatchedItem
        let loading = next == nil && player.isLoadingNextUpEpisode
        let seriesID = next == nil ? watched?.seriesId : next?.seriesId
        let itemID = next?.contentId ?? watched?.contentId
        let owner = loading ? nil : seriesID ?? itemID
        artworkID = owner
        // A shuffle can change the pick while the previous artwork is loading.
        let art = detail?.contentId == owner ? detail : nil
        let fallback = fallbackDetail?.contentId == itemID ? fallbackDetail : nil
        let item = owner == itemID ? art : fallback
        let episode = next?.isEpisode ?? player.nextUpFinishedItemIsEpisode
        let state = next?.watchState ?? EpisodeWatchState(watched?.userData)
        let hideItem = episode && spoilers.hidesImage(for: state, isEpisodeStill: item?.backdropIsEpisodeStill)
        let seriesArt = seriesID == nil ? nil : art?.backdropUrl
        let still = next?.hidesArtwork(using: spoilers) == true ? nil : next?.stillUrl
        let sources = [seriesArt, item?.seriesBackdropUrl, hideItem ? nil : item?.backdropUrl, still]
        backdrop = sources.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        fallbackID = !loading && seriesID != nil && backdrop == nil ? itemID : nil
        deck = player.nextUpCarouselItems

        if let next {
            let line = next.episodeLabel.map { code in
                next.shownTitle.map { EpisodeCardCaption.titled(code: code, title: $0, locale: locale) } ?? code
            }
            let seriesName = next.seriesTitle ?? (seriesID == nil ? nil : art?.title)
            if let series = seriesName?.trimmingCharacters(in: .whitespacesAndNewlines), !series.isEmpty {
                heading = series
                episodeLine = line
                logo = art?.logoUrl
            } else {
                heading = line ?? next.title
                episodeLine = nil
                logo = next.isEpisode ? nil : art?.logoUrl
            }
            overview = next.isEpisode && spoilers.hidesOverview(for: next.watchState) ? nil : next.overview
        } else {
            let finding: LocalizedStringResource = player.shuffleState == nil ? .upNextFinding : .upNextPicking
            heading = AppLanguage.string(loading ? finding : player.nextUpFinishedHeadline, locale: locale)
            episodeLine = nil
            overview = nil
            logo = nil
        }

        if let message = player.shuffleActionError {
            error = message
        } else if let failure = player.nextUpStartError {
            let message: LocalizedStringResource = player.shuffleState == nil
                ? .upNextStartFailedWithError(failure) : .upNextStartPickFailed
            error = AppLanguage.string(message, locale: locale)
        } else if player.nextUpLookupError != nil {
            error = AppLanguage.string(.upNextLookupFailedAlone, locale: locale)
        } else if !loading && next == nil && player.shuffleState != nil {
            error = AppLanguage.string(.upNextShuffleDone, locale: locale)
        } else {
            error = nil
        }
    }
}

enum TVNextUpAction: Hashable {
    case nextEpisode, playNext, pickAnother, keepWatching, close

    @MainActor
    static func row(for player: PlayerViewModel) -> [Self] {
        var actions = [Self]()
        if let next = player.nextUpEpisode {
            actions.append(next.isEpisode && player.shuffleState == nil ? .nextEpisode : .playNext)
            if player.shuffleState != nil { actions.append(.pickAnother) }
        }
        if player.nextUpOffersKeepWatching { actions.append(.keepWatching) }
        actions.append(.close)
        return actions
    }
}
#endif
