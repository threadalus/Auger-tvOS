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
    /// Why the read failed.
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
    /// What Mark all read covers: this list and its later pages, nothing newer.
    /// Nil once it has been used.
    private var readCutoff: String?
    /// Read here, whatever a list the server wrote before that still says.
    @ObservationIgnored private var readIds: Set<String> = []
    /// Mark all read went through for this list.
    @ObservationIgnored private var allRead = false
    @ObservationIgnored private var isLoading = false
    @ObservationIgnored private var pendingWrites = 0
    /// A reply that a newer read, a write or another profile overtook is dropped.
    @ObservationIgnored private var owner = 0
    @ObservationIgnored private var loads = 0
    @ObservationIgnored private var writes = 0
    private let api: SiloAPI

    init(api: SiloAPI) { self.api = api }

    /// The session has another owner, or none.
    func reset() {
        owner += 1
        isAvailable = false
        unreadCount = 0
        readIds = []
        pendingWrites = 0
        clearList()
    }

    private func clearList() {
        loads += 1
        items = nil
        error = nil
        isLoading = false
        isLoadingMore = false
        moreFailed = false
        markAllError = nil
        nextCursor = nil
        readCutoff = nil
        allRead = false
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

    /// Reads the list from the top. Every visit to the page starts here.
    func open() async {
        clearList()
        isLoading = true
        let load = loads
        do {
            let page = try await api.notificationInboxPage(cursor: nil)
            guard load == loads else { return }
            items = shown(page.items)
            nextCursor = page.page.hasMore ? page.page.nextCursor : nil
            readCutoff = page.readCutoff
        } catch {
            guard load == loads else { return }
            if !(error is CancellationError) { self.error = ErrorState(error) }
        }
        isLoading = false
        await refreshCount()
    }

    func loadMore() async {
        guard let cursor = nextCursor, !isLoadingMore, !isLoading else { return }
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
        guard setRead(item.id, .now) else { return }
        readIds.insert(item.id)
        unreadCount = max(0, unreadCount - 1)
        await write { try await api.markNotificationRead(id: item.id) } failed: { _ in
            readIds.remove(item.id)
            guard !allRead else { return }
            setRead(item.id, nil)
            unreadCount += 1
        }
    }

    func markAllRead() async {
        guard let cutoff = readCutoff, canMarkAllRead else { return }
        // Taken at once, so a second press sends nothing.
        readCutoff = nil
        markAllError = nil
        let load = loads
        await write {
            try await api.markNotificationsRead(through: cutoff)
        } saved: {
            // Of a list read since, only the server knows which rows it covers.
            guard load == loads else { return }
            allRead = true
            unreadCount = 0
            items = items.map(shown)
        } failed: { error in
            guard load == loads else { return }
            readCutoff = cutoff
            markAllError = ErrorState(error)
        }
    }

    @discardableResult
    private func setRead(_ id: String, _ date: Date?) -> Bool {
        guard let index = items?.firstIndex(where: { $0.id == id }), (items?[index].readAt == nil) == (date != nil) else {
            return false
        }
        items?[index].readAt = date
        return true
    }

    private func shown(_ rows: [InboxNotification]) -> [InboxNotification] {
        rows.map { row in
            var row = row
            // Pages that follow Mark all read are part of what it covered.
            if row.readAt == nil, allRead || readIds.contains(row.id) { row.readAt = .now }
            return row
        }
    }

    /// Runs one change, then reads the count once no other change is under way.
    private func write(
        _ send: () async throws -> Void, saved: () -> Void = {}, failed: (Error) -> Void
    ) async {
        let owner = owner
        writes += 1
        pendingWrites += 1
        var failure: Error?
        do { try await send() } catch { failure = error }
        guard owner == self.owner else { return }
        writes += 1
        pendingWrites -= 1
        if let failure { failed(failure) } else { saved() }
        await refreshCount()
    }
}
#endif
