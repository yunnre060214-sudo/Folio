import Foundation
import QuartzCore

struct PageMotionSample {
    let position: CGFloat
    let velocity: CGFloat
}

struct PageSpring {
    let target: CGFloat
    private let displacement: CGFloat
    private let initialVelocity: CGFloat
    private let frequency: CGFloat

    init(from sample: PageMotionSample, to target: CGFloat) {
        self.target = target
        displacement = sample.position - target
        initialVelocity = sample.velocity
        // A very fast release near the target needs a faster response to stop without overshoot.
        let towardTarget = sample.velocity * (displacement > 0 ? -1 : 1)
        frequency = max(31, towardTarget / max(abs(displacement), 0.5))
    }

    func sample(at elapsed: TimeInterval) -> PageMotionSample {
        let time = CGFloat(max(elapsed, 0))
        let coefficient = initialVelocity + frequency * displacement
        let decay = exp(-frequency * time)
        return PageMotionSample(position: target + (displacement + coefficient * time) * decay,
                                velocity: (initialVelocity - frequency * coefficient * time) * decay)
    }
}

enum PageDragPhysics {
    static let maximumLead: CGFloat = 6
    static func landingPage(from anchor: Int, position: CGFloat, velocity: CGFloat, width: CGFloat) -> Int {
        let rate: CGFloat = 0.998
        let projected = position + velocity / 1_000 * rate / (1 - rate)
        let relative = (projected / width - CGFloat(anchor)).rounded()
        return anchor + Int(min(1, max(-1, relative)))
    }

    static func rubberBand(_ position: CGFloat, between bounds: ClosedRange<CGFloat>, width: CGFloat)
        -> (position: CGFloat, velocityScale: CGFloat) {
        let edge = min(bounds.upperBound, max(bounds.lowerBound, position))
        let excess = position - edge
        let extent = width * 0.16
        let scale = extent / (extent + abs(excess))
        // Velocity is the derivative of the displacement with respect to the finger's position.
        return (edge + excess * scale, scale * scale)
    }

    static func displayPosition(_ position: CGFloat, velocity: CGFloat, elapsed: TimeInterval,
                                limits: ClosedRange<CGFloat>) -> CGFloat {
        let lead = CGFloat(max(0, min(elapsed, 0.012, 0.045 - elapsed)))
        let offset = min(maximumLead, max(-maximumLead, velocity * lead))
        return min(limits.upperBound, max(limits.lowerBound, position + offset))
    }
}

struct PageDragVelocity {
    private var samples: [(position: CGFloat, time: TimeInterval)] = []

    mutating func record(_ position: CGFloat, at time: TimeInterval) {
        if let last = samples.last {
            guard time >= last.time else { return }
            if time == last.time { samples.removeLast() }
        }
        samples.append((position, time))
        samples.removeAll { time - $0.time > 0.075 }
        if samples.count > 8 { samples.removeFirst() }
    }

    var pointsPerSecond: CGFloat {
        guard let last = samples.last,
              let reference = samples.dropLast().reversed().first(where: { last.time - $0.time >= 0.018 }) else { return 0 }
        return (last.position - reference.position) / (last.time - reference.time)
    }
}

@MainActor
final class HorizontalPageMotion {
    private struct DragFrame {
        let position: CGFloat
        let velocity: CGFloat
        let receivedAt: CFTimeInterval
        let limits: ClosedRange<CGFloat>?
        let required: ClosedRange<Int>
    }

    private struct Landing {
        let target: CGFloat
        let velocity: CGFloat
        let required: ClosedRange<Int>
        let completion: () -> Void
    }

    private(set) var position: CGFloat = 0
    private(set) var velocity: CGFloat = 0
    var positionChanged: ((CGFloat) -> Void)?
    private var running: (spring: PageSpring, started: CFTimeInterval, completion: () -> Void)?
    private var pending: Landing?
    private var mounted: Set<Int> = []
    private var tracking: DragFrame?
    private var displayedTouch: CFTimeInterval?
    private var link: CADisplayLink?

    func move(to position: CGFloat) {
        guard self.position != position else { return }
        self.position = position
        positionChanged?(position)
    }

    func didMount(_ slots: Set<Int>) {
        mounted = slots
    }

    func reset() {
        stop()
        mounted.removeAll()
        // Keep the visible track in place until UIKit has received the replacement pages.
        position = 0
    }

    func drag(to position: CGFloat, velocity: CGFloat, limits: ClosedRange<CGFloat>?, requiring slots: ClosedRange<Int>) {
        let receivedAt = CACurrentMediaTime()
        if tracking == nil, slots.allSatisfy(mounted.contains) {
            move(to: position)
            displayedTouch = receivedAt
        }
        tracking = DragFrame(position: position, velocity: velocity, receivedAt: receivedAt, limits: limits, required: slots)
        startDisplayLink()
    }

    @discardableResult
    func stop() -> CGFloat {
        let lastVelocity = velocity
        link?.invalidate()
        link = nil
        running = nil
        pending = nil
        tracking = nil
        displayedTouch = nil
        velocity = 0
        return lastVelocity
    }

    func settle(at target: CGFloat, velocity: CGFloat, requiring slots: ClosedRange<Int>,
                completion: @escaping () -> Void) {
        stop()
        let landing = Landing(target: target, velocity: velocity, required: slots, completion: completion)
        if slots.allSatisfy(mounted.contains) {
            start(landing)
        } else {
            pending = landing
            startDisplayLink()
        }
    }

    private func start(_ landing: Landing) {
        guard abs(position - landing.target) >= 0.5 else {
            stop()
            move(to: landing.target)
            landing.completion()
            return
        }
        velocity = landing.velocity
        let spring = PageSpring(from: PageMotionSample(position: position, velocity: velocity), to: landing.target)
        running = (spring, CACurrentMediaTime(), landing.completion)
        startDisplayLink()
    }

    private func startDisplayLink() {
        guard link == nil else { return }
        let target = FrameTarget(owner: self)
        let displayLink = CADisplayLink(target: target, selector: #selector(FrameTarget.tick(_:)))
        displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        displayLink.add(to: .main, forMode: .common)
        link = displayLink
    }

    private func tick(_ frame: CADisplayLink) {
        if let tracking {
            guard tracking.required.allSatisfy(mounted.contains) else { return }
            // Touch events can arrive less often than display frames. Fill the gap with a short,
            // bounded estimate and correct it on the next real sample.
            if displayedTouch == tracking.receivedAt, let limits = tracking.limits {
                move(to: PageDragPhysics.displayPosition(tracking.position, velocity: tracking.velocity,
                                                         elapsed: frame.targetTimestamp - tracking.receivedAt,
                                                         limits: limits))
            } else {
                move(to: tracking.position)
                displayedTouch = tracking.receivedAt
            }
            return
        }
        if let pending {
            guard pending.required.allSatisfy(mounted.contains) else { return }
            self.pending = nil
            start(pending)
        }
        guard let running else { return }
        let elapsed = max(0, frame.targetTimestamp - running.started)
        let sample = running.spring.sample(at: elapsed)
        if (abs(running.spring.target - sample.position) < 0.75 && abs(sample.velocity) < 22) || elapsed > 0.48 {
            stop()
            move(to: running.spring.target)
            running.completion()
        } else {
            move(to: sample.position)
            velocity = sample.velocity
        }
    }

    private final class FrameTarget: NSObject {
        weak var owner: HorizontalPageMotion?

        init(owner: HorizontalPageMotion) { self.owner = owner }

        @MainActor @objc func tick(_ sender: CADisplayLink) {
            if let owner { owner.tick(sender) }
            else { sender.invalidate() }
        }
    }
}
