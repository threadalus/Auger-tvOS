#if os(tvOS)
import Foundation
import Observation

/// The acting profile's notifications and how many it has not read. Emptied
/// when another profile takes over (`reset`).
@Observable
@MainActor
final class NotificationInbox {
    static let shared = NotificationInbox(api: .shared)

    /// The server keeps an inbox. The profile menu has no row without one.
    private(set) var isAvailable = false
    private(set) var unreadCount = 0
    /// Nil until the first read lands.
    private(set) var items: [InboxNotification]?
    /// Why the first read failed. A later read that fails keeps the rows.
    private(set) var error: ErrorState?
    private(set) var isLoadingMore = false
    private(set) var moreFailed = false
    /// Why the last Mark all read failed.
    private(set) var markAllError: ErrorState?

    var canMarkAllRead: Bool {
        guard let items, readCutoff != nil else { return false }
        return items.contains { $0.readAt == nil } || (nextCursor != nil && unreadCount > 0)
    }

    @ObservationIgnored private var nextCursor: String?
    @ObservationIgnored private var readCutoff: String?
    /// Read here, whatever a list the server wrote before that still says.
    @ObservationIgnored private var readIds: Set<String> = []
    @ObservationIgnored private var pendingWrites = 0
    /// A reply that a newer read, a write or another profile overtook is dropped.
    @ObservationIgnored private var owner = 0
    @ObservationIgnored private var loads = 0
    @ObservationIgnored private var writes = 0
    private let api: SiloAPI

    init(api: SiloAPI) { self.api = api }

    func reset() {
        owner += 1
        loads += 1
        isAvailable = false
        unreadCount = 0
        items = nil
        error = nil
        isLoadingMore = false
        moreFailed = false
        markAllError = nil
        nextCursor = nil
        readCutoff = nil
        readIds = []
        pendingWrites = 0
    }

    func checkAvailability() async {
        let owner = owner
        do {
            let offered = try await api.offersNotificationInbox()
            guard owner == self.owner else { return }
            isAvailable = offered
        } catch {
            guard owner == self.owner else { return }
            // An older server, or a profile that may not have one.
            if [403, 404].contains(ErrorState(error).statusCode) { isAvailable = false }
        }
        await refreshCount()
    }

    func refreshCount() async {
        guard isAvailable, pendingWrites == 0 else { return }
        let owner = owner, writes = writes
        guard let count = try? await api.unreadNotificationCount(),
              owner == self.owner, writes == self.writes else { return }
        unreadCount = count
    }

    func load() async {
        loads += 1
        let load = loads
        error = nil
        do {
            let page = try await api.notificationInboxPage(cursor: nil)
            guard load == loads else { return }
            items = shown(page.items)
            nextCursor = page.page.hasMore ? page.page.nextCursor : nil
            readCutoff = page.readCutoff
            isLoadingMore = false
            moreFailed = false
        } catch {
            if load == loads, items == nil, !(error is CancellationError) { self.error = ErrorState(error) }
        }
        await refreshCount()
    }

    func loadMore() async {
        guard let cursor = nextCursor, !isLoadingMore else { return }
        let load = loads
        isLoadingMore = true
        moreFailed = false
        do {
            let page = try await api.notificationInboxPage(cursor: cursor)
            guard load == loads else { return }
            let known = Set((items ?? []).map(\.id))
            items = (items ?? []) + shown(page.items).filter { !known.contains($0.id) }
            nextCursor = page.page.hasMore ? page.page.nextCursor : nil
        } catch {
            guard load == loads else { return }
            moreFailed = true
        }
        isLoadingMore = false
    }

    func markRead(_ item: InboxNotification) async {
        guard let index = items?.firstIndex(where: { $0.id == item.id }), items?[index].readAt == nil else { return }
        items?[index].readAt = .now
        readIds.insert(item.id)
        unreadCount = max(0, unreadCount - 1)
        await write { try await api.markNotificationRead(id: item.id) } failed: { _ in
            // The server may have saved it all the same, so ask.
            readIds.remove(item.id)
            await load()
        }
    }

    func markAllRead() async {
        guard let cutoff = readCutoff, canMarkAllRead else { return }
        markAllError = nil
        await write {
            try await api.markNotificationsRead(through: cutoff)
        } saved: {
            for index in (items ?? []).indices where items?[index].readAt == nil { items?[index].readAt = .now }
            readIds.formUnion((items ?? []).map(\.id))
            unreadCount = 0
        } failed: { error in
            markAllError = ErrorState(error)
            await load()
        }
    }

    private func shown(_ rows: [InboxNotification]) -> [InboxNotification] {
        rows.map { row in
            var row = row
            if readIds.contains(row.id), row.readAt == nil { row.readAt = .now }
            return row
        }
    }

    /// Runs one change, then reads the count once no other change is under way.
    private func write(
        _ send: () async throws -> Void, saved: () -> Void = {}, failed: (Error) async -> Void
    ) async {
        let owner = owner
        writes += 1
        pendingWrites += 1
        var failure: Error?
        do { try await send() } catch { failure = error }
        guard owner == self.owner else { return }
        writes += 1
        pendingWrites -= 1
        if let failure { await failed(failure) } else { saved() }
        await refreshCount()
    }
}
#endif
