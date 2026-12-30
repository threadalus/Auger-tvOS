#if os(tvOS)
import SwiftUI
import XCTest
@testable import Silo

@MainActor
final class TVNextUpLayoutTests: XCTestCase {
    private struct Picture: UIViewRepresentable {
        let view: UIView
        func makeUIView(context: Context) -> UIView { view }
        func updateUIView(_ view: UIView, context: Context) {}
    }

    func testRightToLeftPlacesThePlayingSurfaceInTheLeftCorner() async throws {
        let player = PlayerViewModel()
        defer { player.cleanup() }
        let picture = UIView()
        let page = PlayerSurfaceLayout(isPreview: true) {
            Picture(view: picture)
        } content: {
            TVNextUpPage(viewModel: player, onClose: {})
        }
        .environment(\.layoutDirection, .rightToLeft)
        let window = try makeTestWindow(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        window.rootViewController = UIHostingController(rootView: page)
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        let deadline = ContinuousClock.now + .seconds(2)
        while picture.bounds.width != 480 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(picture.convert(picture.bounds, to: window), CGRect(x: 88, y: 88, width: 480, height: 270))
    }

    func testNewPickInTheSameSeriesCanReadItsOwnFallbackWithoutReloadingTheSeries() async throws {
        let player = PlayerViewModel()
        defer { player.cleanup() }
        func episode(_ id: String) throws -> PlayerNextUpEpisode {
            let row = try JSONDecoder().decode(EpisodeListItem.self, from: Data(
                #"{"contentId":"\#(id)","seasonNumber":1,"episodeNumber":6,"title":"The Long Tide"}"#.utf8))
            return .init(episode: row, seriesId: "series", seriesTitle: "Harbor Lights")
        }
        player.nextUpEpisode = try episode("first")
        var reads = [String]()
        let page = TVNextUpPage(viewModel: player, onClose: {}, readDetail: { id, _ in
            reads.append(id)
            return try JSONDecoder().decode(ItemDetail.self, from: Data(
                #"{"contentId":"\#(id)","type":"\#(id == "series" ? "series" : "episode")","title":"Title"}"#.utf8))
        })
        let window = try makeTestWindow(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        window.rootViewController = UIHostingController(rootView: page)
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        let deadline = ContinuousClock.now + .seconds(3)
        while reads.count < 2 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(reads, ["series", "first"])
        player.nextUpEpisode = try episode("second")
        while reads.count < 3 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(reads, ["series", "first", "second"])
    }

    func testEndKeepsTheFocusedButtonAndDoesNotRestartTheSeriesRead() async throws {
        let player = PlayerViewModel()
        defer { player.cleanup() }
        let item = try JSONDecoder().decode(EpisodeListItem.self, from: Data(
            #"{"contentId":"e6","seasonNumber":1,"episodeNumber":6,"title":"The Long Tide","stillUrl":"file:///unavailable-still.png"}"#.utf8))
        player.nextUpEpisode = .init(episode: item, seriesId: "series", seriesTitle: "Harbor Lights")
        player.showNextUpScreen = true
        let previous = TVFocusSystemProbe.keyWindow
        let window = try makeTestWindow(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
        var reads = [String]()
        var preview = CGRect.zero
        let page = TVNextUpPage(viewModel: player, onClose: {}, readDetail: { id, _ in
            reads.append(id)
            throw URLError(.notConnectedToInternet)
        })
        .overlayPreferenceValue(PlayerPreviewBoundsKey.self) { anchors in
            GeometryReader { proxy in
                let bounds = anchors.bounds.map { proxy[$0] } ?? .zero
                Color.clear.onChange(of: bounds, initial: true) { _, value in preview = value }
            }
        }
        .ignoresSafeArea()
        window.rootViewController = UIHostingController(rootView: page)
        window.makeKeyAndVisible()
        let deadline = ContinuousClock.now + .seconds(3)
        while (TVFocusSystemProbe.focusedItemFrame()?.height != 76 || preview.isEmpty || reads.isEmpty)
                && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(preview, CGRect(x: 1352, y: 88, width: 480, height: 270))
        let focused = try XCTUnwrap(TVFocusSystemProbe.focusedItem())
        let frame = try XCTUnwrap(TVFocusSystemProbe.focusedItemFrame())
        XCTAssertEqual(frame.minX, 88, accuracy: 1)
        XCTAssertEqual(frame.height, 76, accuracy: 1)
        player.nextUpCountdownSeconds = 5
        player.nextUpScreenVideoEnded = true
        while !preview.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(preview.isEmpty)
        XCTAssertTrue(focused === TVFocusSystemProbe.focusedItem())
        XCTAssertEqual(frame, TVFocusSystemProbe.focusedItemFrame())
        XCTAssertEqual(reads, ["series"])
        XCTAssertNil(player.nextUpLookupError)
    }
}
#endif
