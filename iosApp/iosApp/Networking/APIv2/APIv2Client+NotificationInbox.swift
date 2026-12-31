#if os(tvOS)
import Foundation

/// One row of `GET /api/v2/notifications`.
struct InboxNotification: Decodable, Equatable, Identifiable {
    /// The `reason_flags` of a request's notice. Other types send other keys.
    struct Reason: Decodable, Equatable {
        let title: String?
        let follower: Bool?
    }

    let id: String
    let type: String
    let profileId: String
    let seriesId: String?
    let episodeId: String?
    let seriesTitle: String?
    let episodeTitle: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
    @ArtworkURL var posterUrl: String?
    let posterThumbhash: String?
    let reasonFlags: Reason?
    let createdAt: Date
    var readAt: Date?
}

struct InboxNotificationPage: Decodable {
    let items: [InboxNotification]
    let page: APIv2Page
    /// Names what `read-all` covers: nothing newer than the first page.
    let readCutoff: String
}

extension APIv2Client {
    func offersNotificationInbox(auth: CapturedOrdinaryRequestAuth) async throws -> Bool {
        struct Capability: Decodable {
            struct InApp: Decodable { let enabled: Bool }
            let inApp: InApp
        }
        let raw = try await profileCatalogRead(path: "/api/v2/notifications/capabilities", query: [:], auth: auth)
        return try HTTPClient.makeJSONDecoder().decode(Capability.self, from: raw.data).inApp.enabled
    }

    func unreadNotificationCount(auth: CapturedOrdinaryRequestAuth) async throws -> Int {
        struct Unread: Decodable { let count: Int }
        let raw = try await profileCatalogRead(path: "/api/v2/notifications/unread-count", query: [:], auth: auth)
        return max(0, try HTTPClient.makeJSONDecoder().decode(Unread.self, from: raw.data).count)
    }

    func notificationInboxPage(cursor: String?, auth: CapturedOrdinaryRequestAuth) async throws -> InboxNotificationPage {
        var query = ["limit": "50", "status": "all"]
        if let cursor { query["cursor"] = cursor }
        let raw = try await profileCatalogRead(path: "/api/v2/notifications", query: query, auth: auth)
        let page = try HTTPClient.makeJSONDecoder(artworkServerURL: raw.url).decode(InboxNotificationPage.self, from: raw.data)
        guard page.items.allSatisfy({ $0.profileId == auth.profileId }),
              !page.page.hasMore || (page.page.nextCursor?.isEmpty == false && page.page.nextCursor != cursor) else {
            throw APIv2Error.invalidNotificationContinuation
        }
        return page
    }

    func markNotificationRead(id: String, auth: CapturedOrdinaryRequestAuth) async throws {
        try await markRead(path: "/api/v2/notifications/\(try catalogPathSegment(id))/read", body: nil, auth: auth)
    }

    /// `through` is the first page's `read_cutoff`.
    func markNotificationsRead(through: String, auth: CapturedOrdinaryRequestAuth) async throws {
        let body = try JSONEncoder().encode(["through": through])
        try await markRead(path: "/api/v2/notifications/read-all", body: body, auth: auth)
    }

    private func markRead(path: String, body: Data?, auth: CapturedOrdinaryRequestAuth) async throws {
        try await gate()
        let identity = try await checkedProfileIdentity(auth)
        let raw = try await sendProfileRequest("POST", path: path, body: body, identity: identity, auth: auth)
        guard raw.statusCode == 204 else { throw APIv2Error.httpStatus(raw.statusCode) }
    }
}
#endif
