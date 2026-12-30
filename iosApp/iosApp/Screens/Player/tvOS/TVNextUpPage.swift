#if os(tvOS)
import SwiftUI

struct TVNextUpPage: View {
    let viewModel: PlayerViewModel
    let onClose: () -> Void
    var onStopShuffling: () -> Void = {}
    var readDetail: @MainActor (String, Int?) async throws -> ItemDetail = { id, library in
        try await MetadataRequestPool.shared.itemDetail(contentId: id, libraryId: library)
    }

    @Environment(\.locale) private var locale
    @State private var artwork: (id: String, detail: ItemDetail?)?
    @State private var fallbackDetail: ItemDetail?
    @FocusState private var focusedAction: TVNextUpAction?
    @State private var lastAction: TVNextUpAction?

    var body: some View {
        let spoilers = EpisodeSpoilerPreferences.shared.settings
        let content = TVNextUpContent(
            viewModel, detail: artwork?.detail, fallbackDetail: fallbackDetail, spoilers: spoilers, locale: locale
        )
        let fallbackID = artwork?.id == content.artworkID ? content.fallbackID : nil
        VStack(alignment: .leading, spacing: 0) {
            if let scope = viewModel.shuffleState?.scopeLabel, !scope.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "shuffle").font(.system(size: 15, weight: .semibold))
                    Text(.upNextShuffling(scope)).font(.system(size: 19, weight: .semibold))
                }
                .lineLimit(1)
                .foregroundStyle(.white.opacity(0.78))
                .padding(.horizontal, 17)
                .frame(height: 38)
                .background(.white.opacity(0.1), in: Capsule())
                .frame(maxWidth: 760, alignment: .leading)
                .padding(.bottom, 24)
            }
            heading(content)
            if let episode = content.episodeLine {
                Text(verbatim: episode)
                    .font(.system(size: 28, weight: .semibold))
                    .lineLimit(1)
                    .frame(maxWidth: 1000, minHeight: 34, alignment: .leading)
                    .padding(.top, 26)
            }
            if let overview = content.overview, !overview.isEmpty {
                paragraph(overview)
            }
            if let error = content.error {
                paragraph(error)
            }

            actions.padding(.top, 24)
            if viewModel.shuffleState != nil && viewModel.nextUpEpisode != nil {
                Button(action: onStopShuffling) {
                    Text(.upNextStopShuffling)
                        .font(.system(size: 19, weight: .semibold))
                        .frame(height: 42)
                        .padding(.horizontal, 22)
                }
                .buttonStyle(TVNextUpButtonStyle(quiet: true))
                .padding(.leading, -22)
                .padding(.top, 18)
                .accessibilityIdentifier("next-up-stop-shuffling")
            }
            if !content.deck.isEmpty {
                deck(content.deck, spoilers: spoilers)
                    .padding(.top, 30)
            }
        }
        .foregroundStyle(Color.siloOnSurface)
        .padding(.horizontal, 88)
        .padding(.bottom, content.deck.isEmpty ? 88 : 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background { backdrop(content.backdrop) }
        .overlay(alignment: .topTrailing) {
            // A missing anchor would expand the persistent video to full screen.
            let ended = viewModel.nextUpScreenVideoEnded
            Color.clear
                .frame(width: ended ? 0 : 480, height: ended ? 0 : 270)
                .anchorPreference(key: PlayerPreviewBoundsKey.self, value: .bounds) { .init(bounds: $0) }
                .padding(88)
                .allowsHitTesting(false)
        }
        .ignoresSafeArea()
        .task(id: content.artworkID) {
            guard let id = content.artworkID else { return }
            let result = try? await readDetail(id, viewModel.libraryId)
            guard !Task.isCancelled else { return }
            artwork = (id, result)
        }
        .task(id: fallbackID) {
            guard let fallbackID else { return }
            let item = try? await readDetail(fallbackID, viewModel.libraryId)
            guard !Task.isCancelled else { return }
            fallbackDetail = item
        }
    }

    private func backdrop(_ url: String?) -> some View {
        ZStack {
            Color.black
            if let url {
                AsyncImageView(url: url, placeholderStyle: .clear)
                LinearGradient(stops: [
                    .init(color: .clear, location: 0.35), .init(color: .black.opacity(0.94), location: 0.82)
                ], startPoint: .top, endPoint: .bottom)
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.86), location: 0),
                    .init(color: .black.opacity(0.62), location: 0.32),
                    .init(color: .black.opacity(0.12), location: 0.58),
                    .init(color: .clear, location: 0.72)
                ], startPoint: .leading, endPoint: .trailing)
            }
        }
        .accessibilityHidden(true)
    }

    private func heading(_ content: TVNextUpContent) -> some View {
        HStack(spacing: 14) {
            if viewModel.isLoadingNextUpEpisode && viewModel.nextUpEpisode == nil {
                ProgressView().tint(.white)
            }
            TVDecodedLogoTitle(logoUrl: content.logo, accessibilityLabel: content.heading, maxWidth: 620, maxHeight: 120) {
                Text(verbatim: content.heading)
                    .font(.system(size: 64, weight: .bold))
                    .tracking(-1.28)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: 760, alignment: .leading)
            }
            .accessibilityAddTraits(.isHeader)
        }
    }

    private func paragraph(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 24))
            .lineSpacing(5)
            .padding(.vertical, 2.5)
            .lineLimit(3)
            .foregroundStyle(.white.opacity(0.78))
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.top, 10)
    }

    private var actions: some View {
        let row = TVNextUpAction.row(for: viewModel)
        let entry = lastAction.flatMap { row.contains($0) ? $0 : nil } ?? row.first
        return HStack(spacing: 18) {
            ForEach(row, id: \.self) { action in
                Button { perform(action) } label: {
                    HStack(spacing: 16) {
                        Image(systemName: action.symbol)
                            .font(.system(size: 19, weight: .semibold))
                            .frame(width: action.playsNext ? 32 : 24)
                        Text(verbatim: action.title(locale: locale))
                            .font(.system(size: 27, weight: .semibold))
                            .tracking(-0.25)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                    }
                    .padding(.horizontal, 32)
                    .frame(height: 76)
                }
                .buttonStyle(TVNextUpButtonStyle())
                .disabledWhileBusy(viewModel.isStartingNextUp && action != .close)
                .disabled(action == .pickAnother && viewModel.shuffleState?.canPickAnother != true)
                .focused($focusedAction, equals: action)
                .accessibilityIdentifier(action.identifier)

                if action.playsNext, let seconds = viewModel.nextUpCountdownSeconds {
                    CountdownRing(seconds: seconds, totalSeconds: viewModel.nextUpCountdownTotalSeconds)
                        .background(.black.opacity(0.4), in: Circle())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
        .defaultFocus($focusedAction, entry, priority: .userInitiated)
        .onChange(of: focusedAction) { _, action in
            if let action { lastAction = action }
        }
    }

    private func perform(_ action: TVNextUpAction) {
        guard !viewModel.isStartingNextUp || action == .close else { return }
        switch action {
        case .nextEpisode, .playNext: viewModel.playNextEpisodeNow()
        case .pickAnother: viewModel.pickAnotherShufflePick()
        case .keepWatching: viewModel.keepWatchingCurrentEpisode()
        case .close: onClose()
        }
    }

    private func deck(_ items: [PlayerOnDeckItem], spoilers: EpisodeSpoilerSettings) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(.upNextOnDeck)
                .font(.system(size: 28, weight: .semibold))
                .frame(height: 34)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 24) {
                    ForEach(items) { card in
                        deckCard(card, spoilers: spoilers)
                    }
                }
            }
            .frame(height: 233)
            .scrollClipDisabled()
            .focusSection()
        }
    }

    private func deckCard(_ card: PlayerOnDeckItem, spoilers: EpisodeSpoilerSettings) -> some View {
        let item = card.sectionItem
        let title = EpisodeCardCaption.cardTitle(for: item)
        let subtitle = item.isEpisodeItem ? EpisodeCardCaption.line(for: item, locale: locale)
            : CardYears.caption(for: item, locale: locale)
        let hide = item.isEpisodeItem && spoilers.hidesImage(
            for: EpisodeWatchState(sectionItem: item),
            isEpisodeStill: card.artworkUrl == item.backdropUrl ? item.backdropIsEpisodeStill : nil
        )
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                guard !viewModel.isStartingNextUp else { return }
                viewModel.playOnDeckItemNow(card)
            } label: {
                AsyncImageView(url: card.artworkUrl ?? "", thumbhash: card.artworkThumbhash, placeholderStyle: .artwork)
                    .frame(width: 300, height: 168)
                    .episodeSpoilerBlur(hide)
                    .overlay(alignment: .bottomLeading) {
                        if let progress = item.cardProgress {
                            Capsule().fill(.white.opacity(0.9))
                                .frame(width: 300 * min(1, progress), height: 3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.white.opacity(0.2))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(TVCardOutlineButtonStyle(cornerRadius: 12))
            .accessibilityLabel(Text(verbatim: [title, subtitle].compactMap { $0 }.joined(separator: ", ")))
            Text(verbatim: title)
                .font(.system(size: 23, weight: .medium))
                .foregroundStyle(.white)
                .frame(height: 28)
                .padding(.top, 12)
                .accessibilityHidden(true)
            if let subtitle {
                Text(verbatim: subtitle)
                    .font(.system(size: 19))
                    .foregroundStyle(.white.opacity(0.62))
                    .frame(height: 25)
                    .accessibilityHidden(true)
            }
        }
        .lineLimit(1)
        .frame(width: 300, alignment: .leading)
    }
}

private extension TVNextUpAction {
    var playsNext: Bool { self == .nextEpisode || self == .playNext }

    var symbol: String {
        switch self {
        case .nextEpisode, .playNext: "play.fill"
        case .pickAnother: "shuffle"
        case .keepWatching: "rectangle.inset.filled"
        case .close: "xmark"
        }
    }

    var identifier: String {
        switch self {
        case .nextEpisode, .playNext: "next-up-play-now"
        case .pickAnother: "next-up-pick-another"
        case .keepWatching: "next-up-keep-watching"
        case .close: "next-up-close"
        }
    }

    func title(locale: Locale) -> String {
        let resource: LocalizedStringResource = switch self {
        case .nextEpisode: .settingsPlaybackNextEpisode
        case .playNext: .upNextPlayNow
        case .pickAnother: .upNextPickAnother
        case .keepWatching: .upNextKeepWatching
        case .close: .upNextClose
        }
        let title = AppLanguage.string(resource, locale: locale)
        return self == .nextEpisode && locale.language.languageCode == .english ? title.capitalized(with: locale) : title
    }
}

private struct TVNextUpButtonStyle: ButtonStyle {
    var quiet = false
    @Environment(\.isFocused) private var focused

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(focused ? .black : .white.opacity(quiet ? 0.6 : 1))
            .background {
                Capsule(style: .circular)
                    .fill(focused ? .white : Color(hex: "#28282C").opacity(quiet ? 0 : 0.72))
                    .shadow(color: .black.opacity(focused ? 0.24 : 0), radius: 10, y: 4)
            }
            .opacity(configuration.isPressed ? 0.75 : 1)
            .focusEffectDisabled()
    }
}
#endif
