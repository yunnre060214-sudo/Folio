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

    func testReleaseNeverLeavesVisibleTravelWhenFingerJustReversed() {
        for (start, target, initialVelocity) in [(CGFloat(375), CGFloat(400), CGFloat(-2_400)),
                                                (CGFloat(21), CGFloat(0), CGFloat(2_400)),
                                                (CGFloat(399.75), CGFloat(400), CGFloat(2_400)),
                                                (CGFloat(300), CGFloat(0), CGFloat(-2_400))] {
            let travel = min(start, target)...max(start, target)
            let spring = PageSpring(from: PageMotionSample(position: start, velocity: initialVelocity),
                                    to: target, limits: travel)
            var previous = start
            for frame in 0...60 {
                let sample = spring.sample(at: Double(frame) / 120)
                XCTAssertGreaterThanOrEqual(sample.position, min(start, target) - 0.000_001)
                XCTAssertLessThanOrEqual(sample.position, max(start, target) + 0.000_001)
                XCTAssertLessThanOrEqual(abs(sample.position - target), abs(previous - target) + 0.000_001)
                previous = sample.position
            }
            XCTAssertEqual(previous, target, accuracy: 0.001)
        }
    }

    func testReversalRetainsMomentumOnlyWhileMountedTravelAllowsIt() {
        let roomy = PageSpring(from: PageMotionSample(position: 200, velocity: 2_400), to: 0, limits: 0...400)
        XCTAssertEqual(roomy.sample(at: 0).velocity, 2_400)
        XCTAssertGreaterThan(roomy.sample(at: 0.012).position, 200)
        for (start, destination, release, edge) in [(CGFloat(398), CGFloat(0), CGFloat(9_000), CGFloat(400)),
                                                     (CGFloat(2), CGFloat(400), CGFloat(-9_000), CGFloat(0))] {
            let spring = PageSpring(from: PageMotionSample(position: start, velocity: release),
                                    to: destination, limits: 0...400)
            XCTAssertGreaterThan(abs(spring.sample(at: 0).velocity), 0)
            XCTAssertLessThan(abs(spring.sample(at: 0).velocity), abs(release))
            for frame in 0...120 {
                let position = spring.sample(at: Double(frame) / 240).position
                XCTAssertGreaterThanOrEqual(position, min(destination, edge))
                XCTAssertLessThanOrEqual(position, max(destination, edge))
            }
        }
    }

    func testReleaseBeforeLayoutDoesNotAdvance() {
        XCTAssertEqual(PageDragPhysics.landingPage(from: 7, position: 0, velocity: 3_000, width: 0), 7)
        XCTAssertEqual(PageDragPhysics.rubberBand(-30, between: 0...0, width: 0).position, 0)
    }

    @MainActor
    func testCancelledLoadingLandingCannotCommitAfterHostMounts() async throws {
        let motion = HorizontalPageMotion()
        defer { motion.stop() }
        motion.didMount([0])
        var completed = 0
        motion.settle(at: 400, velocity: 0, requiring: 0...1) { completed += 1 }
        XCTAssertEqual(motion.position, 0)
        XCTAssertEqual(completed, 0)
        motion.stop()
        motion.didMount([0, 1])
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(motion.position, 0)
        XCTAssertEqual(completed, 0)
    }

    @MainActor
    func testWaitingReleaseAdvancesOnlyOnceAfterDestinationMounts() async throws {
        let motion = HorizontalPageMotion()
        defer { motion.stop() }
        motion.didMount([0])
        let landed = expectation(description: "destination landed")
        var completed = 0
        motion.settle(at: 400, velocity: 0, requiring: 0...1) {
            completed += 1
            landed.fulfill()
        }
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(motion.position, 0)
        XCTAssertEqual(completed, 0)
        motion.didMount([0, 1])
        await fulfillment(of: [landed], timeout: 5)
        XCTAssertEqual(motion.position, 400)
        XCTAssertEqual(completed, 1)
    }
}
