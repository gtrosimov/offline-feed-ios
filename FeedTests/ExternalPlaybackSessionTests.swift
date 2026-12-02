import AVFoundation
import XCTest
@testable import OfflineFeed

final class ExternalPlaybackSessionTests: XCTestCase {
    @MainActor func testPreparationSurvivesCancellationOfPresentingTask() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        // One second of PCM silence: a real, local playable asset, no network/USB required.
        var wav = Data("RIFF".utf8)
        func append32(_ value: UInt32) { var v = value.littleEndian; withUnsafeBytes(of: &v) { wav.append(contentsOf: $0) } }
        func append16(_ value: UInt16) { var v = value.littleEndian; withUnsafeBytes(of: &v) { wav.append(contentsOf: $0) } }
        append32(16036); wav.append(Data("WAVEfmt ".utf8)); append32(16)
        append16(1); append16(1); append32(8000); append32(16000); append16(2); append16(16)
        wav.append(Data("data".utf8)); append32(16000); wav.append(Data(repeating: 0, count: 16000))
        try wav.write(to: url)
        let video = ExternalVideo(id: UUID().uuidString, url: url, title: "Startup", folder: "", bytes: Int64(wav.count))
        let session = ExternalPlaybackSession(video: video, store: ExternalVideoStore())
        defer { session.stop() }
        let presentingTask = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            session.begin()
        }
        await presentingTask.value
        for _ in 0..<100 {
            if session.duration > 0 || !session.errorMessage.isEmpty { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(session.errorMessage, "")
        XCTAssertGreaterThan(session.duration, 0)
        XCTAssertFalse(session.loading)
        XCTAssertNotNil(session.player.currentItem)
    }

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
