import SwiftUI
import UIKit.UIGestureRecognizerSubclass

struct ReadingTouch {
    enum Phase { case began, moved, ended, cancelled }

    struct Sample {
        let horizontalTranslation: CGFloat
        let time: TimeInterval
    }

    let phase: Phase
    let location: CGPoint
    let translation: CGSize
    let time: TimeInterval
    let history: [Sample]
}

struct ReadingSurfacePage<Content: View> {
    struct Revision: Equatable {
        let layout: UUID
        let pageIndex: Int
        let showsCaption: Bool
        let paper: ReadingSettings.Paper
        let marks: [ReadingMark]
        let searchMatch: NSRange?
        let selectingAcrossPages: Bool
        let selectedRange: NSRange?
        var increasedContrast = false
        var selectionEpoch = 0
    }

    let id: Int
    let slot: Int
    let offset: CGFloat
    let revision: Revision
    let interactive: Bool
    let accessible: Bool
    let content: Content
}

// This track intentionally hosts pages outside its local bounds. The fixed viewport clips
// the result; allow UIKit to reach those live children after a translated page settles.
final class ReadingPageTrack: UIView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let viewport = superview else { return super.point(inside: point, with: event) }
        return viewport.bounds.contains(convert(point, to: viewport))
    }
}

struct ReadingTouchSurface<Content: View>: UIViewControllerRepresentable {
    let motion: HorizontalPageMotion
    let pinned: Bool
    let pages: [ReadingSurfacePage<Content>]
    let onTouch: (ReadingTouch) -> Void

    func makeUIViewController(context: Context) -> SurfaceController {
        SurfaceController(motion: motion, onTouch: onTouch)
    }

    func updateUIViewController(_ controller: SurfaceController, context: Context) {
        controller.touchObserver.onTouch = onTouch
        let style: UIUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
        if controller.overrideUserInterfaceStyle != style { controller.overrideUserInterfaceStyle = style }
        controller.update(pages: pages, pinned: pinned)
    }

    static func dismantleUIViewController(_ controller: SurfaceController, coordinator: ()) {
        controller.disconnect()
    }

    final class SurfaceController: UIViewController {
        let touchObserver: TouchObserver
        private let motion: HorizontalPageMotion
        private let track = ReadingPageTrack()
        private struct MountedPage {
            let host: UIHostingController<Content>
            var revision: ReadingSurfacePage<Content>.Revision
            var offset: CGFloat
        }

        private var pinned = false
        private var availableSlots: Set<Int> = []
        private var trackX: CGFloat = 0
        private var hosts: [Int: MountedPage] = [:]
        private struct PageSubmission: Equatable {
            let layout: UUID
            let index: Int
        }
        private var readablePage: PageSubmission?
        private var submitted: PageSubmission?

        init(motion: HorizontalPageMotion, onTouch: @escaping (ReadingTouch) -> Void) {
            self.motion = motion
            touchObserver = TouchObserver(onTouch: onTouch)
            super.init(nibName: nil, bundle: nil)
            motion.positionChanged = { [weak self] position in self?.translateTrack(to: position) }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("Use init(motion:onTouch:)") }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            view.clipsToBounds = true
            view.addSubview(track)
            view.addGestureRecognizer(touchObserver)
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            track.bounds.size = view.bounds.size
            track.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            layoutPages()
            reportMountedPages()
            submitReadablePage()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            reportMountedPages()
            submitReadablePage()
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            motion.didMount([])
            submitted = nil
        }

        func update(pages: [ReadingSurfacePage<Content>], pinned: Bool) {
            loadViewIfNeeded()
            self.pinned = pinned
            let active = Set(pages.map(\.id))
            var changed: Set<Int> = []
            UIView.performWithoutAnimation {
                for id in hosts.keys.filter({ !active.contains($0) }) {
                    guard let host = hosts.removeValue(forKey: id)?.host else { continue }
                    host.willMove(toParent: nil)
                    host.view.removeFromSuperview()
                    host.removeFromParent()
                }
                for page in pages {
                    var mounted: MountedPage
                    if var existing = hosts[page.id] {
                        if existing.revision != page.revision {
                            existing.host.rootView = page.content
                            existing.host.view.setNeedsLayout()
                            existing.revision = page.revision
                            changed.insert(page.id)
                        }
                        existing.offset = page.offset
                        mounted = existing
                    } else {
                        let host = UIHostingController(rootView: page.content)
                        host.safeAreaRegions = []
                        addChild(host)
                        host.view.backgroundColor = .clear
                        host.view.clipsToBounds = true
                        track.addSubview(host.view)
                        host.didMove(toParent: self)
                        mounted = MountedPage(host: host, revision: page.revision, offset: page.offset)
                        changed.insert(page.id)
                    }
                    if mounted.host.view.accessibilityElementsHidden == page.accessible {
                        mounted.host.view.accessibilityElementsHidden = !page.accessible
                    }
                    if mounted.host.view.isUserInteractionEnabled != page.interactive {
                        mounted.host.view.isUserInteractionEnabled = page.interactive
                    }
                    hosts[page.id] = mounted
                }
                layoutPages(updating: changed)
                translateTrack(to: motion.position)
            }
            availableSlots = Set(pages.map(\.slot))
            reportMountedPages()
            readablePage = pages.first(where: \.accessible).map {
                PageSubmission(layout: $0.revision.layout, index: $0.revision.pageIndex)
            }
            submitReadablePage()
        }

        private func reportMountedPages() {
            motion.didMount(pinned || view.window == nil || view.bounds.isEmpty ? [] : availableSlots)
        }

        private func submitReadablePage() {
            guard view.window != nil, !view.bounds.isEmpty, let readablePage, readablePage != submitted else { return }
            submitted = readablePage
            ReadingTrace.signposter.emitEvent("Readable Page Submitted", "page \(readablePage.index + 1)")
        }

        private func layoutPages(updating changed: Set<Int> = []) {
            for (id, page) in hosts {
                let frame = CGRect(x: page.offset, y: 0, width: view.bounds.width, height: view.bounds.height)
                if page.host.view.frame != frame {
                    page.host.view.frame = frame
                    page.host.view.layoutIfNeeded()
                } else if changed.contains(id) {
                    page.host.view.layoutIfNeeded()
                }
            }
        }

        func disconnect() {
            // A paused display link stays retained by the run loop unless invalidated.
            motion.stop()
            motion.didMount([])
            motion.positionChanged = nil
        }

        private func translateTrack(to position: CGFloat) {
            let x = pinned ? 0 : position
            guard trackX != x else { return }
            trackX = x
            // Move just the compositor layer. Page bounds and TextKit layout stay unchanged.
            // UIView's model-layer transform also keeps live text hit-testing aligned.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            track.transform = CGAffineTransform(translationX: -x, y: 0)
            CATransaction.commit()
        }
    }

    final class TouchObserver: UIGestureRecognizer {
        var onTouch: (ReadingTouch) -> Void
        private var tracked: UITouch?
        private var start = CGPoint.zero

        init(onTouch: @escaping (ReadingTouch) -> Void) {
            self.onTouch = onTouch
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }

        // Observe individual touches without competing with UITextView's selection gestures.
        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesBegan(touches, with: event)
            guard tracked == nil, touches.count == 1, let touch = touches.first else {
                if let tracked {
                    self.tracked = nil
                    send(.cancelled, for: tracked)
                }
                state = .failed
                return
            }
            tracked = touch
            start = touch.location(in: view)
            send(.began, for: touch)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesMoved(touches, with: event)
            if let tracked, touches.contains(tracked) {
                send(.moved, for: tracked, history: event.coalescedTouches(for: tracked) ?? [])
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesEnded(touches, with: event)
            guard let tracked, touches.contains(tracked) else { return }
            self.tracked = nil
            send(.ended, for: tracked, history: event.coalescedTouches(for: tracked) ?? [])
            state = .failed
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesCancelled(touches, with: event)
            guard let tracked, touches.contains(tracked) else { return }
            self.tracked = nil
            send(.cancelled, for: tracked)
            state = .failed
        }

        override func reset() {
            tracked = nil
            super.reset()
        }

        private func send(_ phase: ReadingTouch.Phase, for touch: UITouch, history: [UITouch] = []) {
            let location = touch.location(in: view)
            onTouch(ReadingTouch(phase: phase, location: location,
                                 translation: CGSize(width: location.x - start.x, height: location.y - start.y),
                                 time: touch.timestamp,
                                 history: history.map {
                                     ReadingTouch.Sample(horizontalTranslation: $0.location(in: view).x - start.x, time: $0.timestamp)
                                 }))
        }
    }
}
