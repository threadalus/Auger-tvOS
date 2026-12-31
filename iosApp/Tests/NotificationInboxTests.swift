#if os(tvOS)
import SwiftUI
import XCTest
@testable import Silo

@MainActor
final class NotificationInboxTests: XCTestCase {
    private let list = "/api/v2/notifications"
    private let count = "/api/v2/notifications/unread-count"
    private let readAll = "/api/v2/notifications/read-all"
    private let capabilities = "/api/v2/notifications/capabilities"

    private func client(stub: APIv2TestStub) async throws -> SiloAPI {
        let name = "NotificationInboxTests.\(UUID().uuidString)"
        let suite = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        let tokens = TokenStore(keychain: SharedKeychain(service: name, accessGroup: nil),
            defaults: SharedDefaults(suite: suite, standard: suite))
        await tokens.switchActiveServer(serverId: "inbox-test")
        await tokens.setServerUrl("https://inbox.example")
        await tokens.setProfileId("profile-one")
        let http = HTTPClient(session: stub.makeSession(), tokenStore: tokens)
        return SiloAPI(http: http, tokenStore: tokens)
    }

    private func row(_ id: String, read: Bool = false, profile: String = "profile-one") -> String {
        let readAt = read ? #""2026-12-30T10:00:00Z""# : "null"
        return #"{"id":"\#(id)","type":"episode.available","profile_id":"\#(profile)","series_id":"series:1","episode_id":"episode:\#(id)","series_title":"Show","episode_title":"Pilot","season_number":1,"episode_number":2,"poster_url":"/art/\#(id)","reason_flags":{"favorite":true},"created_at":"2026-12-30T09:00:00Z","read_at":\#(readAt)}"#
    }

    private func page(_ rows: [String], next: String? = nil, cutoff: String = "cut-1") -> APIv2TestStub.Reply {
        let page = next.map { #"{"has_more":true,"next_cursor":"\#($0)"}"# } ?? #"{"has_more":false}"#
        return .json(200, #"{"items":[\#(rows.joined(separator: ","))],"page":\#(page),"read_cutoff":"\#(cutoff)"}"#)
    }

    private func inbox(_ stub: APIv2TestStub, unread: Int) async throws -> NotificationInbox {
        stub.reply(path: capabilities, .json(200, #"{"state":"available","in_app":{"enabled":true}}"#))
        stub.reply(path: count, .json(200, #"{"count":\#(unread)}"#))
        let inbox = NotificationInbox(api: try await client(stub: stub))
        await inbox.checkAvailability()
        return inbox
    }

    func testAnOlderServerHasNoInbox() async throws {
        let stub = APIv2TestStub(fallback: .json(404, #"{"status":404}"#))
        let inbox = NotificationInbox(api: try await client(stub: stub))
        await inbox.checkAvailability()
        XCTAssertFalse(inbox.isAvailable)
        XCTAssertEqual(stub.requests.map(\.path), [capabilities], "no count is asked of it")
    }

    func testPagesFollowEachOtherWithoutRepeats() async throws {
        let stub = APIv2TestStub()
        let inbox = try await inbox(stub, unread: 2)
        XCTAssertEqual(inbox.unreadCount, 2)
        stub.sequence(path: list, [page([row("a"), row("b", read: true)], next: "c2")])
        await inbox.load()
        stub.sequence(path: list, [page([row("b", read: true), row("c")])])
        await inbox.loadMore()
        await inbox.loadMore()

        XCTAssertEqual(inbox.items?.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(inbox.items?.first?.posterUrl, "https://inbox.example/art/a")
        let reads = stub.requests.filter { $0.path == list }
        XCTAssertEqual(reads.map { $0.query["cursor"] }, [nil, "c2"], "the last page asks for no more")
        XCTAssertEqual(reads.first?.query["status"], "all")
    }

    func testAnotherProfilesRowsAreRefused() async throws {
        let stub = APIv2TestStub()
        let inbox = try await inbox(stub, unread: 1)
        stub.reply(path: list, page([row("a", profile: "profile-two")]))
        await inbox.load()
        XCTAssertNil(inbox.items)
        XCTAssertNotNil(inbox.error)
    }

    func testSelectingARowMarksItReadOnce() async throws {
        let stub = APIv2TestStub()
        let inbox = try await inbox(stub, unread: 1)
        stub.reply(path: list, page([row("a")]))
        await inbox.load()
        let item = try XCTUnwrap(inbox.items?.first)
        stub.reply(path: list + "/a/read", .json(204, ""))
        stub.reply(path: count, .json(200, #"{"count":0}"#))
        await inbox.markRead(item)
        await inbox.markRead(item)
        XCTAssertNotNil(inbox.items?.first?.readAt)
        XCTAssertEqual(inbox.unreadCount, 0)
        XCTAssertEqual(stub.requests.filter { $0.path == list + "/a/read" }.map(\.method), ["POST"])

        // A list written before the change landed still says unread.
        await inbox.load()
        XCTAssertNotNil(inbox.items?.first?.readAt)
    }

    func testACountReadBeforeAMarkIsDropped() async throws {
        let stub = APIv2TestStub()
        let inbox = try await inbox(stub, unread: 1)
        stub.reply(path: list, page([row("a")]))
        await inbox.load()
        stub.hold(path: count)
        let stale = Task { await inbox.refreshCount() }
        await stub.waitUntilHeld()
        stub.reply(path: list + "/a/read", .json(204, ""))
        stub.reply(path: count, .json(200, #"{"count":0}"#))
        await inbox.markRead(try XCTUnwrap(inbox.items?.first))
        stub.release()
        await stale.value
        XCTAssertEqual(inbox.unreadCount, 0)
    }

    func testAFailedMarkShowsWhatTheServerHas() async throws {
        let stub = APIv2TestStub()
        let inbox = try await inbox(stub, unread: 1)
        stub.reply(path: list, page([row("a")]))
        await inbox.load()
        stub.reply(path: list + "/a/read", .json(500, #"{"status":500}"#))
        await inbox.markRead(try XCTUnwrap(inbox.items?.first))
        XCTAssertNil(inbox.items?.first?.readAt)
        XCTAssertEqual(inbox.unreadCount, 1)
    }

    /// `read-all` stops at the first page's cutoff, so a notification that came
    /// after it stays unread and the count shows it.
    func testMarkAllReadStopsAtTheListOnScreen() async throws {
        let stub = APIv2TestStub()
        let inbox = try await inbox(stub, unread: 2)
        stub.reply(path: list, page([row("a"), row("b")], cutoff: "cut-9"))
        await inbox.load()
        XCTAssertTrue(inbox.canMarkAllRead)
        stub.reply(path: readAll, .json(204, ""))
        stub.reply(path: count, .json(200, #"{"count":1}"#))
        await inbox.markAllRead()
        XCTAssertEqual(inbox.items?.contains { $0.readAt == nil }, false)
        XCTAssertFalse(inbox.canMarkAllRead)
        XCTAssertEqual(inbox.unreadCount, 1)
        let sent = try XCTUnwrap(stub.requests.first { $0.path == readAll }?.body)
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: sent), ["through": "cut-9"])
    }

    func testAnotherProfileStartsEmpty() async throws {
        let stub = APIv2TestStub()
        let inbox = try await inbox(stub, unread: 3)
        stub.reply(path: list, page([row("a")]))
        await inbox.load()
        inbox.reset()
        XCTAssertNil(inbox.items)
        XCTAssertEqual(inbox.unreadCount, 0)
        XCTAssertFalse(inbox.isAvailable)
    }

    func testThePageOpensOnTheNewestRow() async throws {
        let stub = APIv2TestStub()
        let inbox = try await inbox(stub, unread: 2)
        stub.reply(path: list, page([row("a"), row("b"), row("c", read: true)]))
        let previous = TVFocusSystemProbe.keyWindow
        let window = try makeTestWindow(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        window.rootViewController = UIHostingController(rootView: TVNotificationsView(inbox: inbox).environment(AppRouter()))
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while (TVFocusSystemProbe.focusedItemFrame()?.height ?? 0) < 108, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let frame = try XCTUnwrap(TVFocusSystemProbe.focusedItemFrame())
        XCTAssertGreaterThan(frame.height, 108, "focus is on a row, not on Mark all read")
        XCTAssertLessThan(frame.minY, 260, "it is the first row")
    }

    func testRowsSayWhatHappened() throws {
        func text(_ fields: String) throws -> NotificationText {
            let json = #"{"id":"n","profile_id":"p","created_at":"2026-12-30T09:00:00Z",\#(fields)}"#
            let item = try HTTPClient.makeJSONDecoder().decode(InboxNotification.self, from: Data(json.utf8))
            return NotificationText(item, locale: Locale(identifier: "en"))
        }
        let episode = try text(#""type":"episode.available","series_title":"Show","episode_title":"Pilot","season_number":1,"episode_number":2"#)
        XCTAssertEqual(episode.title, "Show")
        XCTAssertEqual(episode.detail, EpisodeCardCaption.titled(code: "S01E02", title: "Pilot", locale: Locale(identifier: "en")))
        let declined = try text(#""type":"request.declined","reason_flags":{"title":"Heat","reason":"no"}"#)
        XCTAssertEqual(declined.title, "Heat")
        XCTAssertEqual(declined.detail, "Your request was declined")
        let followed = try text(#""type":"request.fulfilled","series_title":"Heat","reason_flags":{"follower":true}"#)
        XCTAssertEqual(followed.detail, "A title you followed is now available")
        let unknown = try text(#""type":"something.new","reason_flags":{"title":""}"#)
        XCTAssertEqual(unknown.title, "Notification")
        XCTAssertNil(unknown.detail)
    }
}
#endif
