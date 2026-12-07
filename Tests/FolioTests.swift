import XCTest
@testable import Folio

final class FolioTests: XCTestCase {
    func testLegacyReadingThemesPreserveTypography() throws {
        var old = ReadingSettings()
        old.size = 27
        old.lineSpacing = 19
        old.margin = 41
        let stored = try JSONEncoder().encode(old)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: stored) as? [String: Any])
        for previousTheme in ["暖纸", "护眼"] {
            json["paper"] = previousTheme
            let settings = try JSONDecoder().decode(ReadingSettings.self, from: JSONSerialization.data(withJSONObject: json))
            XCTAssertEqual(settings.paper, .white)
            XCTAssertEqual(settings.size, 27)
            XCTAssertEqual(settings.lineSpacing, 19)
            XCTAssertEqual(settings.leftMargin, 41)
            XCTAssertEqual(settings.rightMargin, 41)
            XCTAssertNil(settings.topPadding)
            XCTAssertNil(settings.bodyWeight)
        }
        let oldBook = Book(id: "old", title: "旧书", author: "", format: .txt, length: 100)
        let data = try JSONEncoder().encode(oldBook)
        let restored = try JSONDecoder().decode(Book.self, from: data)
        XCTAssertNil(restored.typography)
        XCTAssertNil(restored.pinned)
    }

    func testShelfSearchAndSortKeepPinnedBooksFirst() throws {
        var atlas = Book(id: "a", title: "Atlas 2", author: "Lin", format: .txt, length: 101)
        atlas.opened = Date(timeIntervalSinceReferenceDate: 100)
        atlas.position = 20
        var rivers = Book(id: "b", title: "Rivers", author: "Lín", format: .epub, length: 101)
        rivers.opened = Date(timeIntervalSinceReferenceDate: 200)
        rivers.position = 80
        var pinned = Book(id: "c", title: "Zebra", author: "Alba", format: .md, length: 101)
        pinned.pinned = true
        let books = [atlas, rivers, pinned]

        XCTAssertEqual(ShelfSort.recent.books(books, matching: "").map(\.id), ["c", "b", "a"])
        XCTAssertEqual(ShelfSort.title.books(books, matching: "").map(\.id), ["c", "a", "b"])
        XCTAssertEqual(ShelfSort.progress.books(books, matching: "  lin ").map(\.id), ["b", "a"])
        XCTAssertEqual(ShelfSort.title.books(books, matching: "ATLAS").map(\.id), ["a"])
        XCTAssertEqual(try JSONDecoder().decode(Book.self, from: JSONEncoder().encode(pinned)).pinned, true)
    }

    func testIndependentTypographySettingsRoundTrip() throws {
        var settings = ReadingSettings()
        settings.leftMargin = 18
        settings.rightMargin = 49
        settings.topPadding = 15
        settings.bottomPadding = 21
        settings.tracking = 1.5
        settings.bodyWeight = .regular
        settings.justifyText = false
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(ReadingSettings.self, from: data), settings)
        let geometry = PageGeometry(width: 375, height: 728, topInset: 59, bottomInset: 34, settings: settings)
        XCTAssertEqual(geometry.bodyWidth, 308)
        XCTAssertEqual(geometry.normalBodyTop, 69)
        XCTAssertEqual(geometry.bodyBottom, 670)
        XCTAssertEqual(geometry.style().alignment, .natural)
    }

    func testTapZonesKeepSpaceForTheToolbar() {
        for zone in PageTapZone.allCases {
            XCTAssertNil(zone.direction(x: 0.5, y: 0.5))
        }
        XCTAssertNil(PageTapZone.edges.direction(x: 0.27, y: 0.7))
        XCTAssertEqual(PageTapZone.wide.direction(x: 0.27, y: 0.7), -1)
        XCTAssertEqual(PageTapZone.edges.direction(x: 0.9, y: 0.2), 1)
        for (zone, x) in [(PageTapZone.leftHand, 0.12), (.rightHand, 0.9)] {
            XCTAssertEqual(zone.direction(x: x, y: 0.25), -1)
            XCTAssertEqual(zone.direction(x: x, y: 0.75), 1)
            XCTAssertNil(zone.direction(x: 1 - x, y: 0.75))
        }
        XCTAssertNil(PageTapZone.disabled.direction(x: 0.97, y: 0.2))
    }

    func testPageTurnProjectsVelocityAndSettlesAtMostOnePageFromTheGestureAnchor() {
        let width = CGFloat(400)
        XCTAssertEqual(PageDragPhysics.landingPage(from: 0, position: 202, velocity: 0, width: width), 1)
        XCTAssertEqual(PageDragPhysics.landingPage(from: 0, position: 42, velocity: 480, width: width), 1)
        XCTAssertEqual(PageDragPhysics.landingPage(from: 0, position: 42, velocity: 0, width: width), 0)
        XCTAssertEqual(PageDragPhysics.landingPage(from: 0, position: 240, velocity: -180, width: width), 0)
        XCTAssertEqual(PageDragPhysics.landingPage(from: 3, position: 1_150, velocity: -9_000, width: width), 2)
    }

    func testPageSpringResumesFromAnInterruptedFrameWithoutOvershooting() {
        let original = PageSpring(from: PageMotionSample(position: 80, velocity: 900), to: 400)
        XCTAssertEqual(original.sample(at: 0).position, 80)
        XCTAssertEqual(original.sample(at: 0).velocity, 900)
        let inFlight = original.sample(at: 0.055)
        let reversed = PageSpring(from: inFlight, to: 0)
        XCTAssertEqual(reversed.sample(at: 0).position, inFlight.position)
        XCTAssertEqual(reversed.sample(at: 0).velocity, inFlight.velocity)
        XCTAssertGreaterThanOrEqual(reversed.sample(at: 0.15).position, 0)
        XCTAssertLessThan(reversed.sample(at: 0.31).position, 0.75)

        let tap = PageSpring(from: PageMotionSample(position: 0, velocity: 0), to: 402)
        XCTAssertLessThan(abs(tap.sample(at: 0.29).position - 402), 0.75)
        let nearEdge = PageSpring(from: PageMotionSample(position: 390, velocity: 2_800), to: 400)
        let positions = (0...60).map { nearEdge.sample(at: Double($0) / 240).position }
        XCTAssertTrue(positions.allSatisfy { $0 <= 400 })
        XCTAssertTrue(zip(positions, positions.dropFirst()).allSatisfy { previous, next in previous <= next })
    }

    func testPageTrackingIsOneToOneInsideAndResistsOnlyAtTheBookEdges() {
        let bounds = CGFloat(0)...CGFloat(800)
        let inside = PageDragPhysics.rubberBand(120, between: bounds, width: 400)
        XCTAssertEqual(inside.position, 120)
        XCTAssertEqual(inside.velocityScale, 1)
        let near = PageDragPhysics.rubberBand(-25, between: bounds, width: 400)
        let far = PageDragPhysics.rubberBand(-100, between: bounds, width: 400)
        let end = PageDragPhysics.rubberBand(900, between: bounds, width: 400)
        XCTAssertLessThan(abs(near.position), 25)
        XCTAssertLessThan(far.velocityScale, near.velocityScale)
        XCTAssertEqual(end.position - 800, abs(far.position), accuracy: 0.001)
    }

    func testDragFramePredictionIsBoundedAndExpiresWhenInputIsStale() {
        let limits = CGFloat(0)...CGFloat(400)
        XCTAssertEqual(PageDragPhysics.nextDisplayPosition(100, velocity: 250, elapsed: 0.008, limits: limits), 102)
        XCTAssertEqual(PageDragPhysics.nextDisplayPosition(100, velocity: 2_000, elapsed: 0.015, limits: limits), 106)
        XCTAssertEqual(PageDragPhysics.nextDisplayPosition(399, velocity: 900, elapsed: 0.008, limits: limits), 400)
        XCTAssertEqual(PageDragPhysics.nextDisplayPosition(100, velocity: 900, elapsed: 0.05, limits: limits), 100)
        XCTAssertEqual(PageDragPhysics.nextDisplayPosition(100, velocity: 900, elapsed: -0.001, limits: limits), 100)
    }

    @MainActor
    func testPageMotionWaitsForAllVisiblePagesBeforeLanding() async throws {
        let motion = HorizontalPageMotion()
        motion.didMount([0, 2])
        var reached: [CGFloat] = []
        motion.positionChanged = { reached.append($0) }
        let settled = expectation(description: "land after intermediate page has mounted")
        motion.settle(at: 804, velocity: 0, requiring: 0...2) { settled.fulfill() }

        try await Task.sleep(for: .milliseconds(90))
        XCTAssertEqual(motion.position, 0)
        XCTAssertTrue(reached.isEmpty)
        motion.didMount([0, 1, 2])
        await fulfillment(of: [settled], timeout: 5)
        XCTAssertEqual(motion.position, 804)
        XCTAssertTrue(reached.contains { $0 > 0 && $0 < 804 })
    }

    @MainActor
    func testUnrenderedBackDragWaitsAndInterruptedLandingIsReplaced() async throws {
        let motion = HorizontalPageMotion()
        motion.didMount([0])
        motion.drag(to: -140, velocity: -200, limits: -402...0, requiring: -1...0)
        XCTAssertEqual(motion.position, 0)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(motion.position, 0)
        let dragShown = expectation(description: "display drag once the preceding page is mounted")
        motion.positionChanged = { _ in
            motion.positionChanged = nil
            dragShown.fulfill()
        }
        motion.didMount([-1, 0])
        await fulfillment(of: [dragShown], timeout: 5)
        XCTAssertEqual(motion.position, -140, accuracy: 1)

        var abandoned = false
        motion.settle(at: -804, velocity: 0, requiring: -2...0) { abandoned = true }
        let settled = expectation(description: "return to the current page")
        motion.settle(at: 0, velocity: 0, requiring: -1...0) { settled.fulfill() }
        motion.didMount([-2, -1, 0])
        await fulfillment(of: [settled], timeout: 5)
        XCTAssertFalse(abandoned)
        XCTAssertEqual(motion.position, 0)
    }

    func testReleaseVelocityReflectsTheLastDirectionAndDropsAfterHoldingStill() {
        var tracker = PageDragVelocity()
        tracker.record(0, at: 0)
        tracker.record(45, at: 0.025)
        tracker.record(73, at: 0.047)
        XCTAssertEqual(tracker.pointsPerSecond, 28 / 0.022, accuracy: 0.1)
        tracker.record(55, at: 0.072)
        XCTAssertEqual(tracker.pointsPerSecond, -720, accuracy: 0.1)
        tracker.record(55, at: 0.2)
        XCTAssertEqual(tracker.pointsPerSecond, 0)
    }

    @MainActor
    func testPaginationCacheEvictsOldLayoutsAndSeparatesTypography() throws {
        let geometry = PageGeometry(width: 375, height: 720, topInset: 59, bottomInset: 34, settings: ReadingSettings())
        let source: NSString = "一行字。"
        let chapter = Chapter(start: 0, bodyStart: 0, number: "", title: "正文", opensPage: false)
        let page = try Pagination(chapter: chapter, bodyRange: NSRange(location: 0, length: source.length),
                              source: source, geometry: geometry)
        let cache = PaginationCache()
        for index in 0..<5 { cache.insert(page, at: index) }
        let generation = cache.generation
        XCTAssertEqual(cache.layout(at: 0, geometry: geometry)?.id, page.id)
        cache.insert(page, at: 5)
        XCTAssertEqual(cache.layout(at: 0, geometry: geometry)?.id, page.id)
        XCTAssertNil(cache.layout(at: 1, geometry: geometry))
        var larger = geometry
        larger.settings.size += 1
        XCTAssertNil(cache.layout(at: 0, geometry: larger))
        cache.removeAll()
        XCTAssertNotEqual(cache.generation, generation)
        XCTAssertNil(cache.layout(at: 0, geometry: geometry))
    }

    @MainActor
    func testBackgroundPaginationKeepsVisibleTextAndSourceOffsetsInLargeBook() async throws {
        let line = "　　她问：「今天 12:30 出发吗？」他写下 CAFÉ、𠮷、👩🏽‍🚀 和 e\u{301}。\n"
        let count = 1_000_000 / line.count + 1
        let sourceText = String(repeating: line, count: count)
        let document = try TextImport.read(sourceText, markdown: false)
        let source = document.text as NSString
        let index = document.chapters.count / 2
        let range = document.bodyRange(at: index, in: source)
        let input = PaginationInput(chapter: document.chapters[index], bodyRange: range, source: source)
        let geometry = PageGeometry(width: 402, height: 735, topInset: 62, bottomInset: 34, settings: ReadingSettings())
        let result = await Pagination.prepare(input: input, geometry: geometry, priority: .utility)
        let pagination = try XCTUnwrap(result)
        XCTAssertEqual(pagination.sourceStart, range.location)
        XCTAssertGreaterThan(pagination.pages.count, 5)
        XCTAssertEqual(pagination.pages.map { pagination.text.attributedSubstring(from: $0).string }.joined(),
                       source.substring(with: range))
        let host = ReadingPageView()
        let height = pagination.bottom - pagination.normalTop
        host.setPageSize(CGSize(width: geometry.bodyWidth, height: height))
        for index in pagination.pages.indices {
            let page = pagination.attributedPage(index, marks: [])
            XCTAssertEqual(host.visibleLength(of: page, height: height), page.length)
        }
    }

    @MainActor
    func testForegroundReusesPreparedChapterAndInvalidationDiscardsInFlightLayout() async throws {
        let cache = PaginationCache()
        let geometry = PageGeometry(width: 402, height: 735, topInset: 62, bottomInset: 34, settings: ReadingSettings())
        let chapter = Chapter(start: 0, bodyStart: 0, number: "", title: "正文", opensPage: false)
        let input: @Sendable () -> PaginationInput = {
            let source = "夜雨 👩🏽‍🚀 Cafe\u{301}。" as NSString
            return PaginationInput(chapter: chapter, bodyRange: NSRange(location: 0, length: source.length), source: source)
        }
        let started = expectation(description: "speculative layout started")
        let gate = DispatchSemaphore(value: 0)
        let preload = Task {
            await cache.prepare(at: 0, geometry: geometry, priority: .utility) {
                started.fulfill()
                _ = gate.wait(timeout: .now() + 5)
                return input()
            }
        }
        await fulfillment(of: [started], timeout: 5)
        let foreground = Task {
            await cache.prepare(at: 0, geometry: geometry, priority: .userInitiated) {
                XCTFail("Expected to share the pending or cached layout")
                return input()
            }
        }
        gate.signal()
        let backgroundLayout = await preload.value
        let displayedLayout = await foreground.value
        XCTAssertNotNil(displayedLayout)
        XCTAssertEqual(backgroundLayout?.id, displayedLayout?.id)

        let invalidating = expectation(description: "old directory layout started")
        let editingGate = DispatchSemaphore(value: 0)
        let stale = Task {
            await cache.prepare(at: 1, geometry: geometry, priority: .utility) {
                invalidating.fulfill()
                _ = editingGate.wait(timeout: .now() + 5)
                return input()
            }
        }
        await fulfillment(of: [invalidating], timeout: 5)
        cache.removeAll()
        editingGate.signal()
        let obsolete = await stale.value
        XCTAssertNil(obsolete)
        XCTAssertNil(cache.layout(at: 1, geometry: geometry))
    }

    @MainActor
    func testCompactDisplayPreservesSourceRangesAndSceneBreaks() throws {
        let paragraph = "看见灯光。\r\n\r\n下一段 Café、𠮷、👩🏽‍🚀 与 e\u{301}。\r\n\r\n\r\n转场。\r\n\r\n＊＊＊\r\n\r\n续读。"
        let expected = paragraph.replacingOccurrences(of: "看见灯光。\r\n\r\n", with: "看见灯光。\r\n")
        let source = Array(repeating: paragraph, count: 16).joined(separator: "\r\n") as NSString
        let chapter = Chapter(start: 0, bodyStart: 0, number: "", title: "正文", opensPage: false)
        var settings = ReadingSettings()
        settings.tracking = -1
        settings.paragraphSpacing = 0.5
        settings.compactBlankLines = true
        let geometry = PageGeometry(width: 402, height: 530, topInset: 62, bottomInset: 34, settings: settings)
        let pagination = try Pagination(chapter: chapter, bodyRange: NSRange(location: 0, length: source.length),
                                        source: source, geometry: geometry)
        let selection = source.range(of: "看见灯光。\r\n\r\n下一段 Café、𠮷、👩🏽‍🚀")
        let mark = ReadingMark(kind: .note, offset: selection.location, length: selection.length, quote: "")
        let views = pagination.pages.indices.map { pagination.attributedPage($0, marks: [mark]) }
        XCTAssertEqual(views.map(\.string).joined(), Array(repeating: expected, count: 16).joined(separator: "\r\n"))
        let displaySelection = (views[0].string as NSString).range(of: "看见灯光。\r\n下一段 Café、𠮷、👩🏽‍🚀")
        XCTAssertEqual(pagination.sourceSelection(on: 0, range: displaySelection), selection)
        XCTAssertNotNil(views[0].attribute(.underlineStyle, at: NSMaxRange(displaySelection) - 1, effectiveRange: nil))
        let rangeBeforeGap = (views[0].string as NSString).range(of: "看见灯光。\r\n")
        XCTAssertEqual(pagination.sourceSelection(on: 0, range: rangeBeforeGap).length, rangeBeforeGap.length)
        var nextStart = 0
        for index in pagination.pages.indices {
            let canonical = pagination.sourceRange(of: index)
            XCTAssertEqual(canonical.location, nextStart)
            XCTAssertEqual(pagination.page(containing: canonical.location), index)
            nextStart = NSMaxRange(canonical)
            XCTAssertEqual(NSMaxRange(source.rangeOfComposedCharacterSequence(at: nextStart - 1)), nextStart)
        }
        XCTAssertEqual(nextStart, source.length)
    }

    @MainActor
    func testParagraphSpacingAddsOnlyTheRequestedSpaceBetweenOrdinaryParagraphs() throws {
        let host = ReadingPageView()
        let source = "窗边有一盏灯。\n外面还在下雨。\n窗已经关上。" as NSString
        let chapter = Chapter(start: 0, bodyStart: 0, number: "", title: "正文", opensPage: false)
        var measured: [CGFloat] = []
        for value in [0.0, 0.5, 1, 8] {
            var settings = ReadingSettings()
            settings.lineSpacing = 0
            settings.paragraphSpacing = value
            let geometry = PageGeometry(width: 402, height: 710, topInset: 62, bottomInset: 34, settings: settings)
            let layout = try Pagination(chapter: chapter, bodyRange: NSRange(location: 0, length: source.length),
                                        source: source, geometry: geometry)
            host.setPageSize(CGSize(width: geometry.bodyWidth, height: layout.bottom - layout.normalTop))
            let view = host.textView
            view.attributedText = layout.attributedPage(0, marks: [])
            let glyphs = view.layoutManager.glyphRange(for: view.textContainer)
            var tops: [CGFloat] = []
            view.layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in tops.append(used.minY) }
            XCTAssertEqual(tops.count, 3)
            measured.append(try XCTUnwrap(tops.last) - (try XCTUnwrap(tops.first)))
        }
        for (delta, expected) in zip(measured.dropFirst().map { $0 - measured[0] }, [1.0, 2.0, 16.0]) {
            XCTAssertEqual(delta, expected, accuracy: 0.5)
        }
    }

    @MainActor
    func testLegacyInventoryKeepsLatestProgressAndMetadataAcrossQueuedWrites() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = Book(id: "old", title: "旧书", author: "", format: .txt, length: 100, position: 12)
        let another = Book(id: "other", title: "另一本", author: "", format: .txt, length: 200, position: 20)
        let file = root.appendingPathComponent("library.json")
        try JSONEncoder().encode([old, another]).write(to: file)
        let library = Library(root: root)
        XCTAssertEqual(library.book(old.id)?.position, 12)
        library.recordReading(old.id, position: 18)
        library.recordReading(old.id, position: 32, opened: Date(timeIntervalSinceReferenceDate: 1234))
        XCTAssertEqual(library.book(old.id)?.position, 32)
        library.flushReadingActivity()

        let note = ReadingMark(kind: .note, offset: 30, length: 2, quote: "原文", note: "保留")
        library.change(old.id) { $0.marks = [note] }
        library.recordReading(old.id, position: 47)
        library.recordReading(another.id, position: 93)
        library.change(another.id) { $0.author = "新作者" }
        library.recordReading(old.id, position: 52)
        await withCheckedContinuation { continuation in
            library.flushReadingActivity { continuation.resume() }
        }

        let reopened = Library(root: root)
        XCTAssertEqual(reopened.book(old.id)?.position, 52)
        XCTAssertEqual(reopened.book(old.id)?.marks, [note])
        XCTAssertEqual(reopened.book(old.id)?.opened, Date(timeIntervalSinceReferenceDate: 1234))
        XCTAssertEqual(reopened.book(another.id)?.position, 93)
        XCTAssertEqual(reopened.book(another.id)?.author, "新作者")

        library.recordReading(old.id, position: 63)
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(3)
        var checkpoint: Int?
        while clock.now < deadline {
            let saved = try JSONDecoder().decode([Book].self, from: Data(contentsOf: file))
            checkpoint = saved.first(where: { $0.id == old.id })?.position
            if checkpoint == 63 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(checkpoint, 63)
    }

    @MainActor
    func testIncrementalPaginationMatchesCompleteLayoutAndKeepsPublishedPagesStable() async throws {
        let source = String(repeating: "　　甲说：「CAFÉ、𠮷、👩🏽‍🚀 和 e\u{301}。」\n\n第二段。\n", count: 190) as NSString
        let chapter = Chapter(start: 0, bodyStart: 0, number: "第1章", title: "雨", opensPage: true)
        let input = PaginationInput(chapter: chapter, bodyRange: NSRange(location: 0, length: source.length), source: source)
        var settings = ReadingSettings()
        settings.compactBlankLines = true
        let geometry = PageGeometry(width: 390, height: 690, topInset: 60, bottomInset: 34, settings: settings)
        let cache = PaginationCache()
        let initial = await cache.prepare(at: 0, geometry: geometry, priority: .userInitiated, goal: .offset(0)) { input }
        let first = try XCTUnwrap(initial)
        XCTAssertFalse(first.isComplete)
        XCTAssertGreaterThanOrEqual(first.pages.count, 4)
        let target = source.rangeOfComposedCharacterSequence(at: source.length * 3 / 4).location
        let resumed = await cache.prepare(at: 0, geometry: geometry, priority: .userInitiated, goal: .offset(target)) { input }
        let late = try XCTUnwrap(resumed)
        let extended = try late.extended(through: .complete)
        let complete = try Pagination(input: input, geometry: geometry)
        XCTAssertEqual(first.id, late.id)
        XCTAssertEqual(first.pages, extended.pages.prefix(first.pages.count))
        XCTAssertEqual(late.pages, extended.pages.prefix(late.pages.count))
        XCTAssertEqual(extended.pages, complete.pages)
        XCTAssertEqual(late.page(containing: target), complete.page(containing: target))
        XCTAssertTrue(NSLocationInRange(target, late.sourceRange(of: late.page(containing: target))))
        XCTAssertTrue(extended.isComplete)
    }

    @MainActor
    func testInventoryRecoveryPreservesLatestDataAndIsolatesDamagedBooks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let copy = root.appendingPathExtension("copy")
        let files = FileManager.default
        defer {
            try? files.removeItem(at: root)
            try? files.removeItem(at: copy)
        }
        let library = Library(root: root)
        let one = try BookImportSource(filename: "甲.txt", data: Data("第1章 山\n她看到窗外的月亮。👩🏽‍🚀".utf8))
        let two = try BookImportSource(filename: "乙.txt", data: Data("这本书的正文单独损坏。".utf8))
        let good = try await library.storeImport(BookLoader.prepare(one), source: one, decision: .add)
        let bad = try await library.storeImport(BookLoader.prepare(two), source: two, decision: .add)
        let note = ReadingMark(kind: .note, offset: 5, length: 2, quote: "她看", note: "留存")
        var settings = ReadingSettings()
        settings.size = 24
        library.set(settings)
        library.setInterfaceAppearance(.dark)
        XCTAssertTrue(library.change(good.id) {
            $0.pinned = true
            $0.marks = [note]
            $0.typography = settings
        })
        let primary = root.appendingPathComponent("library.json")
        let saved = root.appendingPathComponent("index-working.json")
        try files.moveItem(at: primary, to: saved)
        try files.createDirectory(at: primary, withIntermediateDirectories: false)
        try Data([1]).write(to: primary.appendingPathComponent("write-failure"))
        library.recordReading(good.id, position: 7)
        await withCheckedContinuation { continuation in
            library.flushReadingActivity { continuation.resume() }
        }
        XCTAssertFalse(library.change(good.id) { $0.title = "这次写入失败" })
        try files.removeItem(at: primary)
        try files.moveItem(at: saved, to: primary)
        library.recordReading(good.id, position: 12)
        XCTAssertTrue(library.change(good.id) { $0.author = "新作者" })

        try files.copyItem(at: root, to: copy)
        let corrupted = Data("[invalid-json".utf8)
        try corrupted.write(to: copy.appendingPathComponent("library.json"), options: .atomic)
        try corrupted.write(to: copy.appendingPathComponent("Books/\(bad.id).json"), options: .atomic)
        let recovered = Library(root: copy)
        let item = try XCTUnwrap(recovered.book(good.id))
        XCTAssertEqual(item.position, 12)
        XCTAssertEqual(item.author, "新作者")
        XCTAssertEqual(item.title, good.title)
        XCTAssertEqual(item.marks, [note])
        XCTAssertEqual(item.typography, settings)
        XCTAssertEqual(item.pinned, true)
        XCTAssertEqual(recovered.appearance.interface, .dark)
        XCTAssertEqual(recovered.settings, settings)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(recovered.originalURL(for: item))), one.data)
        let intact = try await recovered.document(good.id)
        XCTAssertTrue(intact.text.contains("窗外的月亮"))
        let preservedFiles = try files.contentsOfDirectory(at: copy, includingPropertiesForKeys: nil)
        let damagedIndex = try XCTUnwrap(preservedFiles.first { $0.lastPathComponent.hasPrefix("library-damaged-") })
        XCTAssertEqual(try Data(contentsOf: damagedIndex), corrupted)
        do {
            _ = try await recovered.document(bad.id)
            XCTFail("Unexpected readable document")
        } catch {
            XCTAssertEqual(recovered.books.count, 2)
        }
    }

    @MainActor
    func testTypographyPreviewUsesCurrentTextAndReflowsForNewSize() throws {
        let line = "她在桥边等着天亮，眼前的江水倒映出两岸零星的灯火。\n"
        let document = try TextImport.read("第1章 天明\n" + String(repeating: line, count: 80), markdown: false)
        let chapter = document.chapters[0]
        let source = document.text as NSString
        let range = document.bodyRange(at: 0, in: source)
        let anchor = chapter.bodyStart + (line as NSString).length * 5
        var geometry = PageGeometry(width: 402, height: 490, topInset: 62, bottomInset: 0,
                                    settings: ReadingSettings(), footerSpace: 15)
        let before = try Pagination(chapter: chapter, bodyRange: range, source: source, geometry: geometry, previewAt: anchor)
        XCTAssertEqual(before.pages.count, 1)
        XCTAssertEqual(before.sourceStart, anchor)
        XCTAssertFalse(before.chapter.opensPage)
        XCTAssertTrue(before.attributedPage(0, marks: []).string.hasPrefix("她在桥边"))
        geometry.settings.size = 30
        let after = try Pagination(chapter: chapter, bodyRange: range, source: source, geometry: geometry, previewAt: anchor)
        XCTAssertEqual(after.sourceStart, anchor)
        XCTAssertLessThan(after.pages[0].length, before.pages[0].length)
        XCTAssertEqual(ReadingSettings.Paper.dark.background, UIColor.black)
    }

    func testMixedChineseChapterHeadingsAndSearch() throws {
        let book = try TextImport.read("""
        序章
        窗外下着雨。
        第 ００１章：听见雨声
        她把书放回原处。
        【第十三章】 下一页
        她又打开了一扇门。
        第十四章的情节她早已忘了。
        番外：雨停以后
        门外有一棵树。
        """, markdown: false)
        XCTAssertEqual(book.chapters.map(\.number), ["序章", "第 ００１章", "第十三章", "番外"])
        XCTAssertEqual(book.chapters[1].title, "听见雨声")
        let hits = book.search(for: "放回")
        XCTAssertEqual(hits.count, 1)
        XCTAssertTrue(hits[0].excerpt.contains("把书放回"))
        XCTAssertEqual(book.index(containing: hits[0].offset), 1)
    }

    func testPlainLongTextSplitsAtSafeUnicodeOffsets() throws {
        let text = String(repeating: "📚读书", count: 16_000)
        let book = try TextImport.read(text, markdown: false)
        XCTAssertGreaterThan(book.chapters.count, 1)
        let source = book.text as NSString
        let restored = book.chapters.indices.map { source.substring(with: book.bodyRange(at: $0, in: source)) }.joined()
        XCTAssertEqual(text, restored)
        XCTAssertTrue(book.chapters.allSatisfy { !$0.opensPage })
    }

    func testMarkdownHeadingsAndInlineSyntax() throws {
        let book = try TextImport.read("# 序章\n\n**一张纸**。\n\n## 第1章 灯\n> 他说：[继续](https://example.com)。",
                                       markdown: true)
        XCTAssertEqual(book.chapters.map(\.number), ["序章", "第1章"])
        XCTAssertTrue(book.text.contains("**一张纸**。"))
        XCTAssertTrue(book.text.contains("> 他说：[继续](https://example.com)。"))
        XCTAssertEqual(book.markupSource, true)
    }

    func testEPUBDirectoryAndChineseText() throws {
        let bundle = Bundle(for: Self.self)
        let url = try XCTUnwrap(bundle.url(forResource: "LocalNovel", withExtension: "epub"))
        let publication = try EPUB.read(Data(contentsOf: url))
        XCTAssertEqual(publication.title, "雨夜")
        XCTAssertEqual(publication.author, "林")
        let book = publication.document
        XCTAssertEqual(book.chapters.map(\.number), ["第1章", "第2章"])
        let source = book.text as NSString
        XCTAssertEqual(source.substring(with: book.bodyRange(at: 0, in: source)), "窗外下着雨。")
        XCTAssertEqual(source.substring(with: book.bodyRange(at: 1, in: source)), "门开了。")
    }

    @MainActor
    func testNativePageViewWrapsLongChineseParagraphsWithinPage() throws {
        let paragraph = "　　她已经把那份行业研究报告交上去了。窗外的雨落在路面上，他把手里的书翻到了下一页。"
        let document = try TextImport.read("第1章 相遇\n" + Array(repeating: paragraph, count: 12).joined(separator: "\n"),
                                           markdown: false)
        let source = document.text as NSString
        let chapter = document.chapters[0]
        let range = document.bodyRange(at: 0, in: source)
        let host = ReadingPageView()
        let textView = host.textView
        XCTAssertTrue(textView.isSelectable)

        for width: CGFloat in [402, 375] {
            var settings = ReadingSettings()
            settings.size = width == 402 ? 20 : 27
            let geometry = PageGeometry(width: width, height: 770, topInset: 62, bottomInset: 34, settings: settings)
            let pagination = try Pagination(chapter: chapter, bodyRange: range, source: source, geometry: geometry)
            XCTAssertGreaterThan(pagination.pages.count, 1)
            XCTAssertEqual(pagination.pages.map { pagination.text.attributedSubstring(from: $0).string }.joined(),
                           source.substring(with: range))
            for page in pagination.pages.indices {
                let bodyTop = geometry.bodyTop(for: chapter, opening: page == 0)
                let size = CGSize(width: geometry.bodyWidth, height: geometry.bodyBottom - bodyTop)
                // The view also has to lay out correctly when updated before its host is sized.
                host.frame = .zero
                host.setPageSize(size)
                textView.attributedText = pagination.attributedPage(page, marks: [])
                host.frame = CGRect(origin: .zero, size: size)
                host.layoutIfNeeded()
                textView.layoutIfNeeded()
                XCTAssertEqual(textView.frame.size, size)
                XCTAssertEqual(textView.textContainer.size.width, size.width)

                let layout = textView.layoutManager
                let glyphs = layout.glyphRange(for: textView.textContainer)
                XCTAssertEqual(layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil).length,
                               pagination.pages[page].length)
                var lineTops: [CGFloat] = []
                layout.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in
                    XCTAssertGreaterThanOrEqual(used.minX, -1)
                    XCTAssertLessThanOrEqual(used.maxX, size.width + 1)
                    XCTAssertLessThanOrEqual(used.maxY, size.height + 1)
                    lineTops.append(used.minY)
                }
                if page == 0 { XCTAssertGreaterThan(lineTops.count, 3) }
                for (previous, current) in zip(lineTops, lineTops.dropFirst()) {
                    XCTAssertLessThanOrEqual(current - previous, geometry.font.lineHeight + settings.lineSpacing + settings.paragraphSpacing + 6)
                }
            }
        }
    }

    @MainActor
    func testOpeningPageUsesScreenMidlineAndAllTextRemainsReachable() throws {
        let book = try TextImport.read("第42章 相遇\n" + String(repeating: "书架旁放着一本书。\n", count: 200), markdown: false)
        let chapter = book.chapters[0]
        let source = book.text as NSString
        let range = book.bodyRange(at: 0, in: source)
        let geometry = PageGeometry(width: 402, height: 768, topInset: 62, bottomInset: 44, settings: ReadingSettings())
        XCTAssertEqual(geometry.bodyTop(for: chapter, opening: true) + geometry.topInset, geometry.fullHeight / 2, accuracy: 6)
        let pagination = try Pagination(chapter: chapter, bodyRange: range, source: source, geometry: geometry)
        XCTAssertGreaterThan(pagination.pages.count, 1)
        XCTAssertEqual(pagination.pages.reduce(0) { $0 + $1.length }, range.length)
        XCTAssertEqual(pagination.page(containing: pagination.absoluteStart(of: 1)), 1)
        XCTAssertEqual(pagination.attributedPage(0, marks: []).string.prefix(2), "书架")
    }

    @MainActor
    func testMixedScriptPaginationKeepsSourceAndAnnotationsAtExtremeSizes() throws {
        let paragraph = "　　她问：「今天 12:30 出发吗？」他写下 CAFÉ、𠮷、👩🏽‍🚀 和 e\u{301}。\n"
        let document = try TextImport.read("第3章 行程\n" + String(repeating: paragraph, count: 110), markdown: false)
        let source = document.text as NSString
        let range = document.bodyRange(at: 0, in: source)
        let markOffset = source.range(of: "👩🏽‍🚀", options: [], range: NSRange(location: 300, length: 200)).location
        let quote = "👩🏽‍🚀"
        let mark = ReadingMark(kind: .note, offset: markOffset, length: (quote as NSString).length, quote: quote)
        let host = ReadingPageView()

        for size in [14.0, 34.0] {
            var settings = ReadingSettings()
            settings.size = size
            settings.leftMargin = 15
            settings.rightMargin = 54
            settings.topPadding = 24
            settings.bottomPadding = 40
            settings.tracking = 2.5
            settings.lineSpacing = size == 34 ? 22 : 0
            settings.paragraphSpacing = size == 34 ? 24 : 0
            let geometry = PageGeometry(width: 375, height: 680, topInset: 59, bottomInset: 34, settings: settings)
            let pagination = try Pagination(chapter: document.chapters[0], bodyRange: range, source: source, geometry: geometry)
            let pages = pagination.pages.indices.map { pagination.attributedPage($0, marks: [mark]) }
            XCTAssertEqual(pages.map(\.string).joined(), source.substring(with: range))
            let target = pagination.page(containing: mark.offset)
            let local = mark.offset - pagination.sourceStart - pagination.pages[target].location
            XCTAssertEqual(pages[target].attribute(.underlineStyle, at: local, effectiveRange: nil) as? Int,
                           NSUnderlineStyle.single.rawValue)
            for (index, page) in pages.enumerated() {
                let height = geometry.bodyBottom - geometry.bodyTop(for: pagination.chapter, opening: index == 0)
                host.setPageSize(CGSize(width: geometry.bodyWidth, height: height))
                XCTAssertEqual(host.visibleLength(of: page, height: height), page.length, "字号 \(size)，页 \(index + 1)")
                let last = NSMaxRange(pagination.pages[index]) - 1
                XCTAssertEqual(NSMaxRange((pagination.text.string as NSString).rangeOfComposedCharacterSequence(at: last)),
                               last + 1)
            }
        }
    }

    @MainActor
    func testContinuationOfUnbrokenChapterDoesNotAddAnIndent() throws {
        let document = try TextImport.read(String(repeating: "夜色渐深。", count: 7_000), markdown: false)
        let index = 1
        let source = document.text as NSString
        let range = document.bodyRange(at: index, in: source)
        let geometry = PageGeometry(width: 375, height: 720, topInset: 59, bottomInset: 34, settings: ReadingSettings())
        let pagination = try Pagination(chapter: document.chapters[index], bodyRange: range, source: source, geometry: geometry)
        let text = pagination.attributedPage(0, marks: [])
        let style = try XCTUnwrap(text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(style.firstLineHeadIndent, 0)
        XCTAssertEqual(pagination.sourceStart, range.location)
    }

    @MainActor
    func testTrailingSingleLineRebalancesAcrossPages() throws {
        var settings = ReadingSettings()
        settings.paragraphSpacing = 0
        settings.lineSpacing = 0
        let geometry = PageGeometry(width: 375, height: 325, topInset: 59, bottomInset: 34, settings: settings)
        let height = geometry.bodyBottom - geometry.normalBodyTop
        let host = ReadingPageView()
        host.setPageSize(CGSize(width: geometry.bodyWidth, height: height))
        let line = "灯还亮着。"
        let probe = NSAttributedString(string: Array(repeating: line, count: 40).joined(separator: "\n"),
                                       attributes: geometry.attributes)
        let firstPageCapacity = host.lineEnds(of: probe, height: height).count
        XCTAssertGreaterThan(firstPageCapacity, 3)
        let source = Array(repeating: line, count: firstPageCapacity + 1).joined(separator: "\n") as NSString
        let chapter = Chapter(start: 0, bodyStart: 0, number: "", title: "正文", opensPage: false)
        let pagination = try Pagination(chapter: chapter, bodyRange: NSRange(location: 0, length: source.length),
                                    source: source, geometry: geometry)
        let pages = pagination.pages.indices.map { pagination.attributedPage($0, marks: []) }
        XCTAssertEqual(pages.count, 2)
        XCTAssertEqual(pages.map(\.string).joined(), source as String)
        XCTAssertEqual(host.lineEnds(of: try XCTUnwrap(pages.last), height: height).count, 2)
    }

    @MainActor
    func testChinesePunctuationStaysWithItsTextAtLineAndPageBreaks() throws {
        let text = String(repeating: "街灯亮了，她说：「再等十分钟。」他合上书（第十二页），望向窗外。", count: 34)
        let source = text as NSString
        let chapter = Chapter(start: 0, bodyStart: 0, number: "", title: "正文", opensPage: false)
        let host = ReadingPageView()
        for width: CGFloat in [320, 375, 402] {
            let geometry = PageGeometry(width: width, height: 470, topInset: 59, bottomInset: 34, settings: ReadingSettings())
            let height = geometry.bodyBottom - geometry.normalBodyTop
            host.setPageSize(CGSize(width: geometry.bodyWidth, height: height))
            let pagination = try Pagination(chapter: chapter, bodyRange: NSRange(location: 0, length: source.length),
                                        source: source, geometry: geometry)
            for index in pagination.pages.indices {
                let page = pagination.attributedPage(index, marks: [])
                let pageSource = page.string as NSString
                var start = 0
                for end in host.lineEnds(of: page, height: height) {
                    let line = pageSource.substring(with: NSRange(location: start, length: end - start))
                    let first = try XCTUnwrap(line.first)
                    let last = try XCTUnwrap(line.last)
                    XCTAssertFalse("，。！？、；：」）】".contains(first), line)
                    XCTAssertFalse("「（【".contains(last), line)
                    start = end
                }
            }
        }
    }
}
