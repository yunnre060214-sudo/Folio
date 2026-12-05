import Foundation
import QuartzCore
import os

struct PageMotionSample {
    let position: CGFloat
    let velocity: CGFloat
}

struct PageSpring {
    let target: CGFloat
    private let displacement: CGFloat
    private let initialVelocity: CGFloat
    private let frequency: CGFloat

    init(from sample: PageMotionSample, to target: CGFloat, limits: ClosedRange<CGFloat>? = nil) {
        self.target = target
        displacement = sample.position - target
        let springFrequency: CGFloat = 31
        guard displacement != 0 else {
            initialVelocity = 0
            frequency = springFrequency
            return
        }
        let direction: CGFloat = displacement > 0 ? -1 : 1
        let towardTarget = sample.velocity * direction
        if towardTarget >= 0 {
            initialVelocity = sample.velocity
            // Match the release speed without crossing the destination.
            frequency = max(springFrequency, towardTarget / abs(displacement))
        } else {
            frequency = springFrequency
            if let limits {
                // For a reversal, the maximum excursion away from the target is bounded by
                // |v|/(e * frequency). Keep full momentum when there's room in mounted pages.
                let room = direction > 0 ? sample.position - limits.lowerBound : limits.upperBound - sample.position
                initialVelocity = -direction * min(-towardTarget, max(0, room) * exp(CGFloat(1)) * springFrequency)
            } else {
                initialVelocity = sample.velocity
            }
        }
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
    static let maximumPredictionTime: TimeInterval = 0.012

    // Predict only for the next display submission. Do not repeatedly move forward and then
    // backward between touch events, and don't extrapolate an input delayed by a hitch.
    static func nextDisplayPosition(_ position: CGFloat, velocity: CGFloat,
                                    elapsed: TimeInterval, limits: ClosedRange<CGFloat>) -> CGFloat {
        guard elapsed >= 0, elapsed < 0.034 else { return position }
        let offset = min(maximumLead, max(-maximumLead, velocity * CGFloat(min(elapsed, maximumPredictionTime))))
        return min(limits.upperBound, max(limits.lowerBound, position + offset))
    }

    static func landingPage(from anchor: Int, position: CGFloat, velocity: CGFloat, width: CGFloat) -> Int {
        guard width.isFinite, width > 0, position.isFinite, velocity.isFinite else { return anchor }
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
        guard extent > 0, extent.isFinite else { return (edge, 0) }
        let scale = extent / (extent + abs(excess))
        // Velocity is the derivative of the displacement with respect to the finger's position.
        return (edge + excess * scale, scale * scale)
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
        let limits: ClosedRange<CGFloat>?
        let completion: () -> Void
    }

    private(set) var position: CGFloat = 0
    private(set) var velocity: CGFloat = 0
    var positionChanged: ((CGFloat) -> Void)?
    private var running: (spring: PageSpring, started: CFTimeInterval, completion: () -> Void)?
    private var pending: Landing?
    private var mounted: Set<Int> = []
    private var tracking: DragFrame?
    private var needsDragFrame = false
    private var submittedDragFrame = false
    private var link: CADisplayLink?
    private var trace: OSSignpostIntervalState?

    private var isWaitingForVisiblePages: Bool {
        if let tracking { return !tracking.required.allSatisfy(mounted.contains) }
        if let pending { return !pending.required.allSatisfy(mounted.contains) }
        return false
    }

    func move(to position: CGFloat) {
        guard self.position != position else { return }
        self.position = position
        positionChanged?(position)
    }

    func didMount(_ slots: Set<Int>) {
        guard mounted != slots else { return }
        mounted = slots
        if !isWaitingForVisiblePages, needsDragFrame || pending != nil { startDisplayLink() }
    }

    func reset() {
        stop()
        mounted.removeAll()
        // Keep the visible track in place until UIKit has received the replacement pages.
        position = 0
    }

    func drag(to position: CGFloat, velocity: CGFloat, limits: ClosedRange<CGFloat>?, requiring slots: ClosedRange<Int>) {
        let firstFrame = tracking == nil
        tracking = DragFrame(position: position, velocity: velocity, receivedAt: CACurrentMediaTime(),
                             limits: limits, required: slots)
        needsDragFrame = true
        guard !isWaitingForVisiblePages else {
            link?.isPaused = true
            return
        }
        if firstFrame {
            // Give recognition an immediate visible response. Subsequent events submit at most
            // once per refresh and use the most recent input that's available.
            submitDragFrame(at: position)
            needsDragFrame = false
        } else {
            startDisplayLink()
        }
    }

    @discardableResult
    func stop() -> CGFloat {
        let lastVelocity = velocity
        link?.invalidate()
        link = nil
        running = nil
        pending = nil
        tracking = nil
        needsDragFrame = false
        submittedDragFrame = false
        if let trace {
            ReadingTrace.signposter.endInterval("Horizontal Page Settle", trace)
            self.trace = nil
        }
        velocity = 0
        return lastVelocity
    }

    func settle(at target: CGFloat, velocity: CGFloat, requiring slots: ClosedRange<Int>,
                limits: ClosedRange<CGFloat>? = nil, completion: @escaping () -> Void) {
        stop()
        let landing = Landing(target: target, velocity: velocity, required: slots, limits: limits, completion: completion)
        if slots.allSatisfy(mounted.contains) {
            start(landing)
        } else {
            // didMount wakes an exact first frame when all required hosts are laid out.
            // No display polling while waiting for pagination or SwiftUI publication.
            pending = landing
        }
    }

    private func start(_ landing: Landing) {
        guard abs(position - landing.target) >= 0.5 else {
            stop()
            move(to: landing.target)
            landing.completion()
            return
        }
        let travel = min(position, landing.target)...max(position, landing.target)
        let spring = PageSpring(from: PageMotionSample(position: position, velocity: landing.velocity),
                                to: landing.target, limits: landing.limits ?? travel)
        velocity = spring.sample(at: 0).velocity
        running = (spring, CACurrentMediaTime(), landing.completion)
        trace = ReadingTrace.signposter.beginInterval("Horizontal Page Settle")
        startDisplayLink()
    }

    private func startDisplayLink() {
        if let link {
            link.isPaused = false
            return
        }
        let target = FrameTarget(owner: self)
        let displayLink = CADisplayLink(target: target, selector: #selector(FrameTarget.tick(_:)))
        configureFrameRate(displayLink)
        displayLink.add(to: .main, forMode: .common)
        link = displayLink
    }

    private func configureFrameRate(_ displayLink: CADisplayLink) {
        // A hint, not a requirement: the device/system still controls the refresh rate.
        let process = ProcessInfo.processInfo
        let constrained = process.isLowPowerModeEnabled ||
            process.thermalState == .serious || process.thermalState == .critical
        let maximum: Float = constrained ? 60 : 120
        let range = displayLink.preferredFrameRateRange
        if range.minimum != 30 || range.maximum != maximum || range.preferred != maximum {
            displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: maximum, preferred: maximum)
        }
    }

    private func tick(_ frame: CADisplayLink) {
        if let tracking {
            // If the necessary UIKit hosts just arrived after a delay, show the real sample
            // first rather than guessing a position from stale velocity.
            if needsDragFrame, !isWaitingForVisiblePages {
                let elapsed = frame.targetTimestamp - tracking.receivedAt
                let position = tracking.limits.map {
                    PageDragPhysics.nextDisplayPosition(tracking.position, velocity: tracking.velocity,
                                                        elapsed: elapsed, limits: $0)
                } ?? tracking.position
                needsDragFrame = false
                submitDragFrame(at: position)
            }
            link?.isPaused = true
            return
        }
        if let pending {
            guard !isWaitingForVisiblePages else {
                link?.isPaused = true
                return
            }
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

    private func submitDragFrame(at position: CGFloat) {
        guard position != self.position else { return }
        if !submittedDragFrame {
            submittedDragFrame = true
            ReadingTrace.signposter.emitEvent("Horizontal Drag First Submit")
        }
        move(to: position)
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
