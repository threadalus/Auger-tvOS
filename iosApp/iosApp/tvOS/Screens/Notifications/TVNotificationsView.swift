#if os(tvOS)
import SwiftUI

/// Notifications in the profile menu on Apple TV: new episodes, answers to
/// requests and notices from the server. Selecting one marks it read and opens
/// its title.
///
/// Focus (`docs/tvos-focus.md`): a native graph, Mark all read above one column
/// of rows. The page opens on the newest row. Focus moves by itself only when
/// Mark all read goes away under it.
struct TVNotificationsView: View {
    @State private var inbox = NotificationInbox.shared
    @FocusState private var focused: Target?
    @Environment(AppRouter.self) private var router
    @Environment(\.locale) private var locale

    private enum Target: Hashable { case markAll, row(String), retry }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            if let error = inbox.error {
                ErrorView(state: error, onRetry: { Task { await inbox.load() } }, primaryFocusRequest: 1)
            } else if let items = inbox.items, !items.isEmpty {
                list(items)
            } else {
                placeholder(inbox.items == nil ? .commonLoading : .Auger.inboxEmpty)
            }
        }
        .frame(maxWidth: 1240, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .safeAreaPadding(.horizontal, SiloTheme.Skyline.safeAreaX)
        .safeAreaPadding(.top, 64)
        .background(SettingsBackdrop())
        .task { await inbox.load() }
        .onChange(of: inbox.items?.first?.id) { old, first in
            if old == nil, let first { focused = .row(first) }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 5) {
                Text(.Auger.inboxTitle)
                    .font(.system(size: 42, weight: .bold))
                    .foregroundStyle(Color.siloOnSurface)
                    .accessibilityAddTraits(.isHeader)
                if let error = inbox.markAllError {
                    Text(verbatim: error.message)
                        .font(.system(size: 20))
                        .foregroundStyle(Color.siloSecondaryText)
                }
            }
            Spacer(minLength: 24)
            if inbox.canMarkAllRead {
                Button {
                    // The button leaves once everything is read.
                    if let first = inbox.items?.first { focused = .row(first.id) }
                    Task { await inbox.markAllRead() }
                } label: {
                    Text(.Auger.inboxMarkAllRead).font(.system(size: 26, weight: .medium))
                }
                .buttonStyle(TVSettingsPaneRowStyle())
                .fixedSize()
                .focused($focused, equals: .markAll)
            }
        }
        .frame(minHeight: 68)
        .padding(.leading, 42)
        .padding(.trailing, 18)
        .focusSection()
    }

    private func list(_ items: [InboxNotification]) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 8) {
                ForEach(items) { item in
                    row(item).onAppear {
                        if item.id == items.last?.id { Task { await inbox.loadMore() } }
                    }
                }
                if inbox.moreFailed {
                    Button { Task { await inbox.loadMore() } } label: {
                        Text(.commonRetry).font(.system(size: 26, weight: .medium))
                    }
                    .buttonStyle(TVSettingsPaneRowStyle())
                    .focused($focused, equals: .retry)
                }
            }
            .padding(.bottom, 64)
        }
        .contentMargins(.horizontal, 18, for: .scrollContent)
        .scrollClipDisabled()
        .focusSection()
    }

    private func placeholder(_ text: LocalizedStringResource) -> some View {
        Text(text)
            .font(.system(size: 26))
            .foregroundStyle(Color.siloSecondaryText)
            .padding(.horizontal, 42)
            .tvPageFocusOwner(focusRequest: 0, isTopMenuFocused: false,
                              accessibilityLabel: AppLanguage.string(text, locale: locale), onMoveUp: nil)
    }

    private func row(_ item: InboxNotification) -> some View {
        let text = NotificationText(item, locale: locale)
        return Button { open(item) } label: {
            HStack(spacing: 20) {
                AsyncImageView(
                    url: item.posterUrl ?? "",
                    thumbhash: item.posterThumbhash,
                    targetSize: CGSize(width: 72, height: 108),
                    placeholderSymbol: item.episodeId == nil ? "bell.fill" : ArtworkPlaceholderSymbol.forMediaType("series")
                )
                .frame(width: 72, height: 108)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: text.title)
                        .font(.system(size: 26, weight: item.readAt == nil ? .semibold : .medium))
                        .lineLimit(1)
                    if let detail = text.detail {
                        Text(verbatim: detail)
                            .font(.system(size: 19))
                            .opacity(0.62)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 24)
                Text(item.createdAt, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))
                    .font(.system(size: 19))
                    .opacity(0.62)
                    .fixedSize()
                Circle()
                    .frame(width: 12, height: 12)
                    .opacity(item.readAt == nil ? 1 : 0)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(TVSettingsPaneRowStyle())
        .accessibilityValue(item.readAt == nil ? Text(.Auger.inboxUnread) : Text(verbatim: ""))
        .focused($focused, equals: .row(item.id))
    }

    private func open(_ item: InboxNotification) {
        Task { await inbox.markRead(item) }
        guard let id = item.seriesId ?? item.episodeId else { return }
        let context = item.episodeId == nil && item.seasonNumber == nil ? nil : item.seriesId.map {
            SeriesDetailContext(seriesContentId: $0, episodeContentId: item.episodeId, seasonNumber: item.seasonNumber)
        }
        router.navigate(to: .itemDetail(contentId: id, seriesContext: context))
    }
}

/// The title a notification is about, and what happened to it.
struct NotificationText: Equatable {
    let title: String
    let detail: String?

    init(_ item: InboxNotification, locale: Locale) {
        let event: LocalizedStringResource = switch item.type {
        case "episode.available": .Auger.inboxNewEpisode
        case "request.fulfilled": item.reasonFlags?.follower == true ? .Auger.inboxFollowedAvailable : .Auger.inboxRequestAvailable
        case "request.approved": .Auger.inboxRequestApproved
        case "request.declined": .Auger.inboxRequestDeclined
        case "webhook.auto_disabled": .Auger.inboxWebhookStopped
        default: .Auger.inboxGeneric
        }
        let names = [item.seriesTitle, item.reasonFlags?.title, item.episodeTitle]
        guard let name = names.compactMap({ $0 }).first(where: { !$0.isEmpty }) else {
            title = AppLanguage.string(event, locale: locale)
            detail = nil
            return
        }
        title = name
        detail = Self.episodeLine(item, locale: locale) ?? AppLanguage.string(event, locale: locale)
    }

    private static func episodeLine(_ item: InboxNotification, locale: Locale) -> String? {
        guard item.type == "episode.available", let season = item.seasonNumber, let episode = item.episodeNumber else { return nil }
        let code = EpisodeLabel.text(season: season, episode: episode, labels: nil, airDate: nil, locale: locale)
        guard let name = item.episodeTitle, !name.isEmpty else { return code }
        return EpisodeCardCaption.titled(code: code, title: name, locale: locale)
    }
}
#endif
