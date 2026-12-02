import AVFoundation
import XCTest
@testable import OfflineFeed

final class ExternalPlaybackSessionTests: XCTestCase {
    @MainActor func testPresentationChangesKeepTheSamePlayerItemUntilWatchIsClosed() {
        let video = ExternalVideo(id: "fullscreen-test", url: URL(fileURLWithPath: "/tmp/fullscreen-test.mp4"), title: "Test", folder: "", bytes: 1)
        let session = ExternalPlaybackSession(video: video, store: ExternalVideoStore())
        let original = session.player.currentItem
        XCTAssertNotNil(original)
        // SwiftUI can reconstruct or hide the embedded view for native fullscreen.
        _ = ExternalWatchScreen(session: session)
        session.saveProgress()
        _ = ExternalWatchScreen(session: session)
        XCTAssertTrue(session.player.currentItem === original)
        // Only dismissal of the owning watch cover releases the item.
        session.stop()
        XCTAssertNil(session.player.currentItem)
        session.stop()
        XCTAssertNil(session.player.currentItem)
    }
}
