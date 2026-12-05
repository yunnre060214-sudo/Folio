import UIKit
import XCTest
@testable import Folio

final class HorizontalPagingTests: XCTestCase {
    @MainActor
    func testTranslatedTrackKeepsTheSettledPageHittable() {
        let viewport = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 750))
        viewport.clipsToBounds = true
        let track = ReadingPageTrack(frame: viewport.bounds)
        viewport.addSubview(track)
        let next = UIView(frame: CGRect(x: 400, y: 0, width: 400, height: 750))
        track.addSubview(next)
        track.transform = CGAffineTransform(translationX: -400, y: 0)
        let viewportPoint = CGPoint(x: 120, y: 270)
        let trackPoint = viewport.convert(viewportPoint, to: track)
        XCTAssertGreaterThan(trackPoint.x, track.bounds.maxX)
        XCTAssertTrue(track.point(inside: trackPoint, with: nil))
        XCTAssertIdentical(track.hitTest(trackPoint, with: nil), next)
        XCTAssertFalse(track.point(inside: CGPoint(x: 900, y: 200), with: nil))
    }

    @MainActor
    func testNewDragSamplesOnlySubmitOncePerRefresh() async throws {
        let motion = HorizontalPageMotion()
        defer { motion.stop() }
        motion.didMount([0, 1])
        var frames: [CGFloat] = []
        let settledInput = expectation(description: "latest coalesced sample")
        motion.positionChanged = { position in
            frames.append(position)
            if position == 185 { settledInput.fulfill() }
        }
        motion.drag(to: 20, velocity: 0, limits: 0...400, requiring: 0...1)
        motion.drag(to: 90, velocity: 0, limits: 0...400, requiring: 0...1)
        motion.drag(to: 185, velocity: 0, limits: 0...400, requiring: 0...1)
        XCTAssertEqual(frames, [20])
        await fulfillment(of: [settledInput], timeout: 5)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(frames, [20, 185], "A stationary finger shouldn't keep producing compositor updates")
    }
}
