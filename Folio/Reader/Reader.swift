import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct Reader: View {
    enum Panel: String, Identifiable {
        case directory, marks, search, progress, settings
        var id: String { rawValue }
    }

    private enum BookmarkChange {
        case added, removed

        var announcement: String {
            switch self {
            case .added: return "已添加本页书签"
            case .removed: return "已移除本页书签"
            }
        }
    }

    private struct MarkDraft: Identifiable {
        var mark: ReadingMark
        var existing = false
        var id: UUID { mark.id }
    }

    private struct PageLocation: Identifiable {
        let chapter: Int
        let index: Int
        let layout: Pagination

        var id: Int { layout.absoluteStart(of: index) }
    }

    private struct PositionedPage: Identifiable {
        let number: Int
        let location: PageLocation
        var id: Int { location.id }
    }

    private final class PagingTouch {
        let time: TimeInterval
        let start: CGFloat
        let interruptedPage: Int?
        let interruptedVelocity: CGFloat
        var axis: Axis?
        var selectedEndpoint = false
        var ownedByTextSelection = false
        var velocity = PageDragVelocity()

        init(time: TimeInterval, start: CGFloat, interruptedPage: Int?, interruptedVelocity: CGFloat) {
            self.time = time
            self.start = start
            self.interruptedPage = interruptedPage
            self.interruptedVelocity = interruptedVelocity
        }
    }

    private struct LayoutRequest: Hashable {
        let geometry: PageGeometry
        let editing: Bool
        let navigation: Navigation?
        let attempt: Int
        let documentRevision: Int
        let active: Bool
    }

    private struct Navigation: Hashable {
        enum History: Hashable { case keep, remember, clear }

        enum Target: Hashable {
            case position(Int)
            case turn(chapter: Int, page: Int?, direction: Int, slot: Int?)
        }

        let id = UUID()
        let target: Target
        var history: History = .keep
        var searchMatch: NSRange?
    }

    private struct PreloadRequest: Hashable {
        let chapter: Int
        let geometry: PageGeometry
        let documentRevision: Int
    }

    private enum ChapterEdit {
        case split(Int)
        var title: String { "在此分章" }
    }

    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("folio.pageTurnStyle") private var turnStyle = PageTurnStyle.defaultStyle
    @AppStorage("folio.pageTapZone") private var tapZone = PageTapZone.edges
    @AppStorage("folio.pageTurnHaptics") private var turnHaptics = false
    @State private var markdownSourceButtonMeasurement: ReaderActionFooter.Measurement?
    @State private var returnButtonMeasurement: ReaderActionFooter.Measurement?
    @ScaledMetric(relativeTo: .body) private var footerActionScale: CGFloat = 1

    @State private var document: BookDocument
    @State private var markIndex = MarkIndex.empty
    @State private var didIndexMarks = false
    @State private var book: Book
    @State private var position: Int
    @State private var positionBeforeJump: Int?
    @State private var searchMatch: NSRange?
    @State private var pagination: Pagination?
    @State private var chapterIndex = 0
    @State private var pageIndex = 0
    @State private var controls = false
    @State private var selection = false
    @State private var selectionSnapshot: NSRange?
    @State private var selectionEpoch = 0
    @State private var selectionBounds: CGRect?
    @State private var systemSelectionActions: ReaderSelectionActions?
    @State private var showingSystemSelectionActions = false
    @State private var nativeShare: String?
    @State private var crossStartPage: Int?
    @State private var crossEndPage: Int?
    @State private var crossPageSelection: CrossPageSelection?
    @State private var bookmarkPull: CGFloat = 0
    @State private var bookmarkNotice: BookmarkChange?
    @State private var bookmarkNoticeID = UUID()
    @State private var formatted = false
    @State private var richPage = 0
    @State private var richTotal = 0
    @State private var richSpan: NSRange?
    @State private var richSelection: NSRange?
    @State private var richCommand: RichMarkupView.Command?
    @State private var richFailed = false
    @State private var richType = false
    @State private var richMenu = false
    @State private var richGeneration = 0
    @State private var richLink: URL?
    @State private var pendingRichAnchor: Int?
    @Environment(\.openURL) private var openExternal
    @State private var panel: Panel?
    @State private var compactPanel: Panel?
    @State private var readerFontImportFailure: String?
    #if DEBUG && targetEnvironment(simulator)
    @State private var appliedReviewRoute = false
    @State private var heldReviewSelection: NSRange?
    @State private var reviewDelayedLayout: UUID?
    @State private var reviewCrossAnchorPage: Int?
    #endif
    @State private var focusedBookmarks: Set<UUID>?
    @State private var markDraft: MarkDraft?
    @State private var chapterEdit: ChapterEdit?
    @State private var chapterName = ""
    @State private var pendingNote: ReadingMark?
    @State private var typographyOpen = false
    @State private var typographyDraft = ReadingSettings()
    @State private var typographyPreview: Pagination?
    @State private var typographyScopeConfirmation: SettingsScopeDiscard?
    @State private var importingFont = false
    @State private var managingFonts = false
    @State private var pageMotion = HorizontalPageMotion()
    @State private var movingPages: [PositionedPage] = []
    @State private var settledPageNumber = 0
    @State private var landingPage: PositionedPage?
    @State private var pagingTouch: PagingTouch?
    @State private var navigation: Navigation?
    @State private var failedLayout: LayoutRequest?
    @State private var layoutAttempt = 0
    @State private var documentRevision = 0
    @State private var displayedRevision = 0
    @State private var constrainedPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var shedSpeculation = false
    private let paginationCache: PaginationCache
    private let content: ReadingContent
    private var source: NSString { content.source }
    private let toolbarHeight: CGFloat = 60
    private let bookmarkPullThreshold: CGFloat = 64

    init(book: Book, content: ReadingContent, cache: PaginationCache, preview: Bool) {
        _book = State(initialValue: book)
        _document = State(initialValue: content.document)
        let progress = ReadingProgress(source: content.source)
        _position = State(initialValue: progress.aligned(book.position))
        _positionBeforeJump = State(initialValue: book.returnPosition.map(progress.aligned))
        _panel = State(initialValue: preview ? .directory : nil)
        let rich = book.format != .epub && (book.formattedReading ?? (book.format == .md || content.markupDetected))
        _formatted = State(initialValue: rich)
        _chapterIndex = State(initialValue: content.document.index(containing: book.position))
        _pendingRichAnchor = State(initialValue: rich ? progress.aligned(book.position) : nil)
        self.content = content
        self.paginationCache = cache
    }

    private var readerInterventions: some View {
        let requestedLink = richLink
        let requestedDiscard = typographyScopeConfirmation
        return Group { if formatted { richViewport } else { nativeViewport } }
        .statusBarHidden(hidesStatusBar)
        .overlay {
            if compactPanel != nil {
                // UIKit's default dim behind this short sheet is ~13%; the branded
                // presentation uses ~32% without allowing touches through its backdrop.
                FolioColors.backdrop.opacity(0.68)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : FolioDesign.chromeAnimation, value: compactPanel)
        .folioModalOverlay(isPresented: $richMenu, title: "阅读菜单", closeTitle: "完成") { richMenuRows }
        .folioConfirmation(isPresented: Binding(get: { richLink != nil }, set: { if !$0 { richLink = nil } }),
                           title: "打开外部链接？",
                           detail: requestedLink.map { "即将在浏览器中访问 \($0.host ?? $0.absoluteString)，离开 Folio 前请核对网址。" } ?? "",
                           confirm: "在浏览器中打开", destructive: false,
                           confirmationTitleID: FolioQA.isBoard("I4") ? "review.I4" : nil) {
            if let requestedLink { openExternal(requestedLink) }
            richLink = nil
        }
        .folioConfirmation(isPresented: Binding(get: { typographyScopeConfirmation != nil },
                                               set: { if !$0 { typographyScopeConfirmation = nil } }),
                           title: "改用通用排版？",
                           detail: requestedDiscard?.detail ?? "",
                           confirm: "舍弃本书排版") {
            typographyScopeConfirmation = nil
            requestedDiscard?.action()
        }
        .folioModalOverlay(isPresented: Binding(get: { chapterEdit != nil }, set: { if !$0 { chapterEdit = nil } }),
                           title: chapterEdit?.title ?? "章节", closeTitle: "取消",
                           onClose: { clearCapturedSelection() }) { chapterEditRows }
        .sheet(isPresented: Binding(get: { nativeShare != nil }, set: { if !$0 { nativeShare = nil } })) {
            if let nativeShare { ReaderShareSheet(text: nativeShare) }
        }
    }

    var body: some View {
        readerPresentations
            .folioInterfaceAppearance(library.appearance.interface)
            .folioErrors(library)
    }

    private var trackedReader: some View {
        readerInterventions
        .task(id: currentPage?.id ?? (richTotal > 0 ? -2 : (formatted ? -3 : -1))) {
            #if DEBUG && targetEnvironment(simulator)
            // Trigger the delayed navigation only after the initially visible
            // chapter has settled. The compact status bar can still be hiding
            // when the first TextKit result arrives; freezing that earlier
            // viewport would capture a transition rather than the current page.
            if FolioQA.isBoard("M6"), currentPage != nil {
                do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
                guard !Task.isCancelled else { return }
            }
            applyReviewRouteIfReady()
            #endif
        }
        .task(id: bookmarkNoticeID) {
            guard bookmarkNotice != nil, !FolioQA.isBoard("M3") else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            withAnimation(reduceMotion ? nil : FolioDesign.chromeAnimation) { bookmarkNotice = nil }
        }
        .onAppear {
            if !didIndexMarks {
                markIndex = MarkIndex(marks: book.marks, document: document, source: source)
                didIndexMarks = true
            }
        }
        .task(id: searchMatch) {
            guard let match = searchMatch else { return }
            do { try await Task.sleep(for: .seconds(FolioQA.isBoard("D3") ? 30 : 5)) } catch { return }
            if !Task.isCancelled, searchMatch == match { searchMatch = nil }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                if selectionSnapshot != nil { clearCapturedSelection() }
                saveTypography()
                cancelTransientPaging()
                paginationCache.cancelWork()
                library.flushReadingActivity()
            } else {
                library.retryReadingCheckpointIfNeeded()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            constrainedPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            if constrainedPower { paginationCache.cancelSpeculation() }
            prepareNearbyPages()
        }
        .onChange(of: slidesWithFinger) { _, enabled in
            if case .turn = navigation?.target { navigation = nil }
            cancelTransientPaging()
            if enabled { prepareNearbyPages() }
        }
        .onDisappear {
            saveTypography()
            cancelTransientPaging()
            paginationCache.cancelWork()
            library.flushReadingActivity()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            shedSpeculation = true
            paginationCache.cancelSpeculation()
            paginationCache.purgeLayouts()
            // Release hosted neighbors as well as cached TextKit layouts. Leave an explicit
            // jump/reflow running so a memory warning cannot strand it behind a spinner.
            if navigation == nil { resetPaging() }
        }
    }

    private var readerPresentations: some View {
        trackedReader
        .fileImporter(isPresented: $importingFont, allowedContentTypes: [
            UTType(filenameExtension: "ttf") ?? .font,
            UTType(filenameExtension: "otf") ?? .font
        ], onCompletion: importReadingFont)
        .onChange(of: library.fonts) { old, new in
            if old.contains(where: { !new.contains($0) }) { paginationCache.purgeLayouts() }
            if typographyOpen { typographyDraft = library.typographyWithAvailableFont(typographyDraft) }
        }
        .fullScreenCover(isPresented: $managingFonts, onDismiss: { readerFontImportFailure = nil }) {
            NavigationStack {
                ImportedFontsPanel(initialFailure: readerFontImportFailure, didImport: adoptReadingFont,
                                   close: { managingFonts = false })
            }
            .folioOptionHost()
            .statusBarHidden(false)
        }
        .fullScreenCover(item: $panel, onDismiss: openPendingNote) { target in
            panelContent(target)
                .folioOptionHost()
                .statusBarHidden(false)
        }
        .sheet(item: $compactPanel, onDismiss: openPendingNote) { target in
            panelContent(target)
                .folioOptionHost()
                .presentationCornerRadius(24)
                .presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.disabled)
        }
        .fullScreenCover(item: $markDraft) { draft in
            NoteEditor(mark: draft.mark,
                       chapterTitle: markIndex.rows.first(where: { $0.id == draft.id })?.chapter
                           ?? document.chapters[chapterIndex].displayTitle) { saveMark($0, updating: draft.existing) }
                .folioOptionHost()
                .statusBarHidden(false)
        }
    }

    private var hidesStatusBar: Bool {
        if formatted { return !richFailed }
        return !controls && panel == nil && markDraft == nil
    }

    private func openPendingNote() {
        if let pendingNote {
            markDraft = MarkDraft(mark: pendingNote, existing: true)
            self.pendingNote = nil
        }
    }

    /// Predict the excursion state that updateLayout will commit, so a jump
    /// lands on the right page in a single pass. Retry targets retain the
    /// very same geometry; showing a toolbar does not affect this decision.
    private var reservesReturnAction: Bool {
        let jump = navigation ?? failedLayout?.navigation
        if jump?.history == .clear { return false }
        if jump?.history == .remember, case let .position(target) = jump?.target {
            return positionBeforeJump != nil || target != position
        }
        return positionBeforeJump != nil
    }

    private var nativeViewport: some View {
        GeometryReader { proxy in
            let settings = activeSettings
            let paper = library.appearance.reading.paper(for: colorScheme)
            let editingTypography = typographyOpen
            let panelHeight = ReaderTypographySheetSizing.contentHeight(
                availableHeight: proxy.size.height, topInset: proxy.safeAreaInsets.top,
                bottomInset: proxy.safeAreaInsets.bottom, accessibility: typeSize.isAccessibilitySize
            )
            let sourceMode = book.format == .md
            let width = proxy.size.width
            let scale = footerActionScale
            let hasReturn = reservesReturnAction
            let sourceHeight = markdownSourceButtonMeasurement?.height(for: width, scale: scale)
            let returnHeight = hasReturn ? returnButtonMeasurement?.height(for: width, scale: scale) : nil
            let footerReady = (!sourceMode || sourceHeight != nil) && (!hasReturn || returnHeight != nil)
            let reserve = ReaderActionFooter.reserve(format: book.format, buttonHeight: sourceHeight,
                                                     returnHeight: returnHeight)
            let geometry = PageGeometry(width: width, height: proxy.size.height,
                                        topInset: proxy.safeAreaInsets.top, bottomInset: proxy.safeAreaInsets.bottom,
                                        settings: settings,
                                        footerSpace: reserve,
                                        editorialFaces: library.editorialFaces, folioChrome: true)
            let layout = LayoutRequest(geometry: geometry, editing: editingTypography, navigation: navigation,
                                       attempt: layoutAttempt, documentRevision: documentRevision,
                                       active: scenePhase == .active && footerReady)
            let preload = preloadRequest(geometry: geometry, editing: editingTypography)
            let chapterExposure = settledChapterExposure(geometry: geometry)

            readingViewport(geometry: geometry, paper: paper, editing: editingTypography)
                .frame(height: geometry.height)
                .background(alignment: .bottom) {
                    // Measure the actual controls at the same width, even behind
                    // a transient panel. Neither hidden probe participates in AX.
                    if sourceMode {
                        MarkdownSourceSwitchControl(action: {})
                            .measureFooter(height: $markdownSourceButtonMeasurement, width: width, scale: scale)
                    }
                    if hasReturn {
                        returnBar(paper: paper)
                            .measureFooter(height: $returnButtonMeasurement, width: width, scale: scale)
                    }
                }
                .background(Color(uiColor: paper.background))
                .clipped()
                .overlay(alignment: .top) {
                    if (controls || pagination == nil) && !editingTypography { topBar.transition(.opacity) }
                }
                .overlay(alignment: .top) { bookmarkPullIndicator }
                .overlay(alignment: .topTrailing) {
                    if !controls && compactPanel == nil && bookmarkOnPage != nil && bookmarkPull == 0 {
                        Button(action: toggleBookmark) {
                            FolioSymbol("marked", size: 31, weight: .regular)
                                .foregroundStyle(Color(uiColor: ReaderOverlayPalette.warning(on: paper)))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 15)
                        .padding(.top, geometry.runningHeaderTop + 30)
                        .accessibilityLabel(bookmarksOnPage.count > 1 ? "管理本页书签" : "移除本页书签")
                        .accessibilityIdentifier("reader.pageBookmark")
                    }
                }
                .overlay {
                    if pagination == nil && failedLayout == nil { ProgressView().accessibilityLabel("正在排版") }
                }
                .overlay(alignment: .top) {
                    if let snapshot = selectionSnapshot, !editingTypography, panel == nil, compactPanel == nil,
                       markDraft == nil, crossPageSelection == nil, chapterEdit == nil {
                        selectionActions(snapshot, in: geometry)
                            .padding(.top, selectionToolbarY(in: geometry))
                    }
                }
                .overlay(alignment: .bottom) {
                    if editingTypography && typographyScopeConfirmation == nil {
                        typographyPreviewEdge(paper: paper, panelHeight: panelHeight, textSize: settings.size)
                            .transition(reduceMotion ? .identity : .opacity)
                    }
                }
                .overlay(alignment: .bottom) {
                    if let failedLayout, !editingTypography {
                        layoutRetryBar(failedLayout)
                    } else if crossPageSelection != nil {
                        crossPageBar(availableHeight: geometry.height)
                            .frame(maxHeight: typeSize.isAccessibilitySize ? min(430, geometry.height * 0.57) : nil)
                    } else if editingTypography {
                        typographyPanel
                            .frame(height: panelHeight)
                            .opacity(typographyScopeConfirmation == nil ? 1 : 0)
                            .accessibilityHidden(typographyScopeConfirmation != nil)
                            .allowsHitTesting(typographyScopeConfirmation == nil)
                            // Keep the targets at their final coordinates from the first
                            // interactive frame, even when switching rapidly from the dock.
                            .transition(reduceMotion ? .identity : .opacity)
                    } else if controls {
                        bottomBar.transition(reduceMotion ? .identity : .opacity)
                    } else if let notice = bookmarkNotice {
                        bookmarkFeedback(notice).padding(.bottom, 58)
                    } else if waitingForReaderLayout(geometry) {
                        ReaderTransientLayoutPill().padding(.bottom, 55)
                    } else if positionBeforeJump != nil && footerReady && pagination?.geometry == geometry {
                        returnBar(paper: paper).padding(.bottom, ReaderActionFooter.returnOffset)
                    } else if sourceMode && footerReady && pagination?.geometry == geometry && selectionSnapshot == nil {
                        MarkdownSourceSwitchControl { setFormatted(true) }
                            .padding(.bottom, ReaderActionFooter.bottomOffset)
                            .accessibilityIdentifier(FolioQA.isBoard("I3") ? "review.I3" : "rich.enable")
                    }
                }
                .background(Color(uiColor: paper.background).ignoresSafeArea())
                .task(id: layout) {
                    await updateLayout(layout)
                    #if DEBUG && targetEnvironment(simulator)
                    if FolioQA.isBoard("D6") { await holdReviewBookmarkPull(after: layout) }
                    #endif
                }
                .task(id: chapterExposure) {
                    guard let chapterExposure else { return }
                    do { try await Task.sleep(for: .milliseconds(1_200)) }
                    catch { return }
                    guard !Task.isCancelled, settledChapterExposure(geometry: geometry) == chapterExposure else { return }
                    library.recordChapterExposure(chapterExposure, for: book.id)
                }
                .task(id: preload, priority: .utility) {
                    if let preload { await preloadAdjacentChapters(preload) }
                }
        }

    }

    /// Hide only the partial glyphs at the temporary preview edge. Do not change
    /// the page geometry, TextKit ranges, panel frame, touch targets or AX hierarchy.
    private func typographyPreviewEdge(paper: ReadingSettings.Paper, panelHeight: CGFloat,
                                       textSize: CGFloat) -> some View {
        let paperColor = Color(uiColor: paper.background)
        let featherHeight = min(26, max(19, textSize))
        let fullyOpaqueAt = 1 - 9 / featherHeight
        return VStack(spacing: 0) {
            LinearGradient(stops: [
                .init(color: paperColor.opacity(0), location: 0),
                .init(color: paperColor, location: fullyOpaqueAt),
                .init(color: paperColor, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: featherHeight)
            Color.clear.frame(height: panelHeight)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func readingViewport(geometry: PageGeometry, paper: ReadingSettings.Paper, editing: Bool) -> some View {
        let current = currentPage
        let preview = typographyPreview != nil
        let displayed: [PositionedPage]
        if let typographyPreview {
            let location = PageLocation(chapter: chapterIndex, index: 0, layout: typographyPreview)
            displayed = [PositionedPage(number: 0, location: location)]
        } else if !movingPages.isEmpty {
            displayed = movingPages
        } else if let current {
            displayed = [PositionedPage(number: settledPageNumber, location: current)]
        } else {
            displayed = []
        }
        let pages = displayed.map { item in
            let accessible = preview || item.id == current?.id
            let interactive = accessible && !preview && !editing
            let layout = item.location.layout
            let index = item.location.index
            let range = layout.sourceRange(of: index)
            let marks = book.marks.filter { $0.kind != .bookmark && markIndex.validIDs.contains($0.id) && $0.offset < NSMaxRange(range) &&
                $0.endOffset > range.location }
            let headingRange = NSRange(location: layout.chapter.start, length: layout.chapter.bodyStart - layout.chapter.start)
            let match = searchMatch.flatMap {
                NSIntersectionRange($0, range).length > 0 ||
                (index == 0 && NSIntersectionRange($0, headingRange).length > 0) ? $0 : nil
            }
            let selectingAcrossPages = crossPageSelection != nil
            let selectedRange = visibleSelectionRange(on: range)
            let showsCaption = !controls
            return ReadingSurfacePage(id: preview ? Int.min : item.id, slot: item.number,
                                      offset: CGFloat(item.number) * geometry.width,
                                      revision: .init(layout: layout.id, pageIndex: index, showsCaption: showsCaption,
                                                      paper: paper, marks: marks, searchMatch: match,
                                                      selectingAcrossPages: selectingAcrossPages, selectedRange: selectedRange,
                                                      increasedContrast: contrast == .increased, selectionEpoch: selectionEpoch),
                                      interactive: interactive, accessible: accessible,
                                      content: page(layout, index: index, paper: paper, marks: marks, showsCaption: showsCaption,
                                                    searchMatch: match, selectingAcrossPages: selectingAcrossPages,
                                                    selectedRange: selectedRange)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
        }
        return ReadingTouchSurface(motion: pageMotion, pinned: preview, pages: pages) { input in
            if input.phase == .cancelled {
                cancelTransientPaging()
                return
            }
            guard scenePhase == .active, editing || (!preview && pagination?.geometry == geometry &&
                 displayedRevision == documentRevision) else { return }
            switch input.phase {
            case .began, .moved: updatePagingTouch(input, geometry: geometry, preview: editing)
            case .ended: endPagingTouch(input, geometry: geometry, preview: editing)
            case .cancelled: break
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay {
            if !controls && !editing && !preview && crossPageSelection == nil, let currentPage {
                pageFooter(currentPage.layout, index: currentPage.index, paper: paper)
            }
        }
    }

    private func visibleSelectionRange(on page: NSRange) -> NSRange? {
        func intersection(_ range: NSRange) -> NSRange? {
            let overlap = NSIntersectionRange(range, page)
            return overlap.length > 0 ? overlap : nil
        }
        if let selection = crossPageSelection {
            // Once both ends are chosen, the excerpt itself previews the full saved
            // span. Keep the actual touch anchors marked rather than covering the book.
            return intersection(selection.anchor) ?? selection.endpoint.flatMap(intersection)
        }
        return chapterEdit != nil ? selectionSnapshot.flatMap(intersection) : nil
    }

    private var currentPage: PageLocation? {
        guard let pagination, pagination.pages.indices.contains(pageIndex) else { return nil }
        return PageLocation(chapter: chapterIndex, index: pageIndex, layout: pagination)
    }

    private func page(_ pagination: Pagination, index: Int, paper: ReadingSettings.Paper,
                      marks: [ReadingMark], showsCaption: Bool, searchMatch: NSRange?,
                      selectingAcrossPages: Bool, selectedRange: NSRange?) -> some View {
        let geometry = pagination.geometry
        let chapter = pagination.chapter
        let bodyTop = index == 0 ? pagination.openingTop : pagination.normalTop
        let bodySize = CGSize(width: geometry.bodyWidth, height: pagination.bottom - bodyTop)
        let isActive = { self.pagination?.id == pagination.id && self.pageIndex == index && !self.typographyOpen }
        return ZStack(alignment: .topLeading) {
            if showsCaption {
                ReaderRunningHeader(book: book.title,
                                    detail: book.format == .md ? "Markdown 原文" : chapter.displayTitle,
                                    font: Font(geometry.runningTitleFont).weight(.regular),
                                    ink: Color(uiColor: paper.secondaryInk(increasedContrast: contrast == .increased)))
                    .frame(width: geometry.bodyWidth, alignment: .leading)
                    .offset(x: geometry.leftMargin, y: geometry.runningHeaderTop)
            }
            if index == 0 && chapter.opensPage {
                chapterHeader(chapter, geometry: geometry, opening: pagination.opening, paper: paper)
                    .overlay(alignment: .bottomLeading) {
                        if let searchMatch, NSIntersectionRange(searchMatch, NSRange(location: chapter.start,
                            length: chapter.bodyStart - chapter.start)).length > 0 {
                            Rectangle().fill(Color(uiColor: paper.ink)).frame(height: 1).accessibilityHidden(true)
                        }
                    }
                    .frame(width: geometry.bodyWidth, alignment: .leading)
                    .offset(x: geometry.leftMargin, y: pagination.opening.headerY)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier(FolioQA.isBoard("I6") ? "review.I6" : "reader.chapterOpening")
            }
            PageText(pagination: pagination, index: index, marks: marks,
                     size: bodySize, paper: paper, increasedContrast: contrast == .increased, searchMatch: searchMatch,
                     canSplit: book.format != .epub,
                     selectingAcrossPages: selectingAcrossPages, selectionEpoch: selectionEpoch, selectedRange: selectedRange,
                     onMark: { kind, range in
                         clearCapturedSelection()
                         makeMark(kind, range: pagination.sourceSelection(on: index, range: range))
                     },
                     onSplit: { offset in
                         clearCapturedSelection()
                         chapterName = ""
                         chapterEdit = .split(pagination.sourceSelection(on: index,
                             range: NSRange(location: offset, length: 0)).location)
                     },
                     beginCrossPageSelection: { range in
                         guard isActive(), navigation == nil, landingPage == nil else { return }
                         let anchor = pagination.sourceSelection(on: index, range: range)
                         guard anchor.length > 0 else { return }
                         beginCross(anchor)
                     },
                     selectEndpoint: { range in
                         guard isActive(), navigation == nil, landingPage == nil else { return }
                         pagingTouch?.selectedEndpoint = true
                         selectCrossEndpoint(pagination.sourceSelection(on: index, range: range), pageIndex: index)
                     },
                     selectionChanged: { local, bounds in
                         guard isActive(), navigation == nil, landingPage == nil, crossPageSelection == nil,
                               panel == nil, compactPanel == nil, markDraft == nil, chapterEdit == nil else { return }
                         guard let local else {
                             selection = false
                             if initialReviewSelection == nil {
                                 selectionSnapshot = nil
                                 selectionBounds = nil
                                 systemSelectionActions = nil
                                 showingSystemSelectionActions = false
                             }
                             return
                         }
                         // UIKit reports both touch selection and selections created without a hold
                         // (keyboard and assistive technology). A caret alone never claims paging.
                         let span = pagination.sourceSelection(on: index, range: local)
                         guard span.length > 0 else { return }
                         pagingTouch?.ownedByTextSelection = true
                         selection = true
                         if selectionSnapshot != span {
                             selectionSnapshot = span
                             systemSelectionActions = nil
                             showingSystemSelectionActions = false
                         }
                         let frame = bounds?.offsetBy(dx: geometry.leftMargin, dy: bodyTop)
                         if selectionBounds != frame { selectionBounds = frame }
                         if controls { controls = false }
                     }, initialReviewRange: isActive() ? initialReviewSelection : nil,
                        systemSelectionIsActive: {
                            isActive() && navigation == nil && landingPage == nil && crossPageSelection == nil
                                && panel == nil && compactPanel == nil && markDraft == nil && chapterEdit == nil
                                && scenePhase == .active
                        }, systemSelectionChanged: { snapshot in
                            guard isActive(), selectionSnapshot != nil else { return }
                            systemSelectionActions = snapshot
                            if snapshot == nil { showingSystemSelectionActions = false }
                        })
                .frame(width: bodySize.width, height: bodySize.height)
                .offset(x: geometry.leftMargin, y: bodyTop)
        }
        .foregroundStyle(Color(uiColor: paper.ink))
        .accessibilityAction(named: Text("下一页")) { if isActive() { turn(1) } }
        .accessibilityAction(named: Text("上一页")) { if isActive() { turn(-1) } }
    }

    private func pageFooter(_ pagination: Pagination, index: Int, paper: ReadingSettings.Paper) -> some View {
        let progress = book.progress.formatted(.percent.precision(.fractionLength(0)))
        let pages = "\(index + 1)/\(pagination.pages.count)"
        return HStack(spacing: 0) {
            Text(progress)
                .accessibilityLabel("全书进度 \(progress)")
                .accessibilityIdentifier("reader.progress")
            Spacer()
            Text(pages)
                .accessibilityLabel("本章第 \(index + 1) 页，共 \(pagination.pages.count) 页")
                .accessibilityValue("\(index + 1) / \(pagination.pages.count)")
                .accessibilityIdentifier("reader.chapterPage")
        }
        .lineLimit(1)
        .font(.folioNumber(13, .semibold))
        .foregroundStyle(Color(uiColor: paper.secondaryInk(increasedContrast: contrast == .increased)))
        .padding(.leading, pagination.geometry.leftMargin)
        .padding(.trailing, pagination.geometry.rightMargin)
        .frame(height: 44)
        .offset(y: pagination.geometry.bottomInset > 20 ? 7 : 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(FolioQA.isBoard("A2") ? "review.A2" : FolioQA.isBoard("A6") ? "review.A6" : "reader.footer")
        .allowsHitTesting(false)
    }

    private func chapterHeader(_ chapter: Chapter, geometry: PageGeometry, opening: PageGeometry.Opening,
                               paper: ReadingSettings.Paper) -> some View {
        VStack(alignment: .leading, spacing: opening.gap) {
            if !chapter.number.isEmpty {
                Text(chapter.number)
                    .font(Font(geometry.numberFont)).lineLimit(1)
                    .foregroundStyle(Color(uiColor: ReaderOverlayPalette.accent(on: paper)))
            }
            if !chapter.openingTitle.isEmpty {
                Text(chapter.openingTitle)
                    .font(Font(geometry.titleFont))
                    .lineSpacing(ReaderChapterTypography.titleLineSpacing)
                    .lineLimit(opening.titleLines)
                    .overlay(alignment: .bottomLeading) {
                        if geometry.height >= 440 {
                            Rectangle()
                                .fill(Color(uiColor: ReaderOverlayPalette.warning(on: paper)))
                                .frame(width: 29, height: 3)
                                .offset(y: 31)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chapter.displayTitle)
    }

    private var topBar: some View {
        ZStack {
            Text(book.title)
                .font(.folioSerif(16, .semibold))
                .lineLimit(1)
                .padding(.horizontal, 103)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 2) {
                Button { dismiss() } label: {
                    HStack(spacing: 12) {
                        FolioSymbol("left", size: 24, weight: .light)
                        Text("书架").font(.folio(15, .medium))
                    }
                    .padding(.leading, 10)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                Spacer()
                Button(action: toggleBookmark) {
                    FolioSymbol(bookmarkOnPage == nil ? "mark" : "marked", size: 24, weight: .light)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(bookmarkOnPage == nil ? "添加书签" : (bookmarksOnPage.count > 1 ? "管理本页书签" : "移除书签"))
                .disabled(pagination == nil)
                Button { open(.settings) } label: {
                    FolioSymbol("settings", size: 24, weight: .light)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                    .accessibilityLabel("阅读偏好")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(FolioColors.ink)
        .padding(.leading, 8)
        .padding(.trailing, 9)
        .frame(height: 44)
        .background(FolioColors.paper.ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) { FolioDivider().padding(.horizontal, FolioDesign.inset) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(FolioQA.isBoard("A3") ? "review.A3" : "reader.topBar")
    }

    private var bottomBar: some View {
        GeometryReader { proxy in
            let inset = min(36, max(0, (proxy.size.width - 5 * FolioDesign.tapTarget) / 2))
            let spacing = max(0, (proxy.size.width - 2 * inset - 5 * toolbarHeight) / 4)
            HStack(spacing: spacing) {
                dockButton(.contents) { open(.directory) }
                dockButton(.search) { open(.search) }
                dockButton(.typography) { openTypography() }
                dockButton(.marks) { open(.marks) }
                dockButton(.progress) { open(.progress) }
            }
            .padding(.horizontal, inset)
        }
        .foregroundStyle(FolioColors.ink)
        .frame(height: toolbarHeight)
        .padding(.top, 22)
        .padding(.bottom, 16)
        .background(FolioColors.paper.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { FolioDivider() }
    }

    private func openTypography() {
        cancelTransientPaging()
        withAnimation(typographyAnimation) {
            typographyDraft = activeSettings
            typographyOpen = true
            selection = false
        }
    }

    private func dockButton(_ icon: ReaderDockSymbol, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            icon
                .accessibilityHidden(true)
                .frame(maxWidth: .infinity, minHeight: toolbarHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(icon.title)
    }

    private func layoutRetryBar(_ failed: LayoutRequest) -> some View {
        HStack(spacing: 12) {
            Text("本页未能排版").font(.footnote)
            Spacer()
            Button("返回书架") { dismiss() }
                .accessibilityIdentifier("reader.layout.back")
            Button("重试") {
                #if DEBUG && targetEnvironment(simulator)
                paginationCache.unblockTestLayout()
                #endif
                self.failedLayout = nil
                navigation = failed.navigation
                layoutAttempt += 1
            }
            .accessibilityIdentifier("reader.layout.retry")
        }
        .font(.callout.weight(.medium))
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .frame(height: toolbarHeight)
        .foregroundStyle(FolioColors.ink)
        .background(FolioColors.paper.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { ReaderChromeRule() }
    }

    private var initialReviewSelection: NSRange? {
        #if DEBUG && targetEnvironment(simulator)
        return heldReviewSelection
        #else
        return nil
        #endif
    }

    private func waitingForReaderLayout(_ geometry: PageGeometry) -> Bool {
        guard let page = currentPage, selectionSnapshot == nil else { return false }
        return navigation != nil || page.layout.geometry != geometry
    }

    private func clearCapturedSelection() {
        selectionSnapshot = nil
        selectionBounds = nil
        systemSelectionActions = nil
        showingSystemSelectionActions = false
        selection = false
        #if DEBUG && targetEnvironment(simulator)
        heldReviewSelection = nil
        #endif
        selectionEpoch &+= 1
    }

    private func beginCross(_ span: NSRange) {
        guard span.length > 0 else { return }
        clearCapturedSelection()
        controls = false
        crossStartPage = pageIndex + 1
        crossEndPage = nil
        crossPageSelection = CrossPageSelection(anchor: span)
    }

    private func selectCrossEndpoint(_ span: NSRange, pageIndex: Int) {
        guard crossPageSelection != nil, span.length > 0 else { return }
        crossPageSelection?.endpoint = span
        crossEndPage = pageIndex + 1
    }

    private func selectionToolbarY(in geometry: PageGeometry) -> CGFloat {
        guard let selectionBounds else { return max(0, geometry.height * 0.28) }
        let stripHeight: CGFloat = typeSize.isAccessibilitySize ? 64 : 55
        let above = selectionBounds.minY - stripHeight - 23
        if above > 0 { return above }
        return max(0, min(geometry.height - stripHeight, selectionBounds.maxY + 12))
    }

    private func primarySelectionActions(_ span: NSRange) -> some View {
        HStack(spacing: 0) {
            crossAction("复制", id: "start.copy") {
                if let text = readableSelection(span) { UIPasteboard.general.string = text }
                clearCapturedSelection()
            }
            .accessibilityHint("也可使用共享所选文字操作")
            .accessibilityAction(named: Text("分享")) { shareSelection(span) }
            .simultaneousGesture(LongPressGesture().onEnded { _ in shareSelection(span) })
            crossAction("划线", id: "start.highlight") { clearCapturedSelection(); makeMark(.highlight, range: span) }
            crossAction("笔记", id: "start.note") { clearCapturedSelection(); makeMark(.note, range: span) }
            crossAction("跨页选择", id: "start.extend") { beginCross(span) }
            if book.format != .epub {
                crossAction("分章", id: "start.split") { prepareSplit(at: span.location) }
                    .accessibilityLabel("在此分章")
                    .accessibilityHint("撤销或保存之前不会修改原文")
            } else {
                crossAction("分享", id: "start.share") { shareSelection(span) }
            }
        }
    }

    private func selectionActions(_ span: NSRange, in geometry: PageGeometry) -> some View {
        let more = systemSelectionActions
        let top = selectionToolbarY(in: geometry)
        let stripHeight: CGFloat = typeSize.isAccessibilitySize ? 64 : 55
        // When the selection touches the page's top, both the toolbar and its
        // disclosure go below the handles. Otherwise keep them above the text.
        let hintBelow = top + stripHeight + 46 <= geometry.height
            && (top < 46 || top >= (selectionBounds?.maxY ?? CGFloat.greatestFiniteMagnitude))
        return Group {
            if showingSystemSelectionActions, let more {
                systemSelectionRow(more)
            } else {
                primarySelectionActions(span)
            }
        }
        .frame(minHeight: 55)
        .buttonStyle(.plain)
        .foregroundStyle(FolioColors.onAccent)
        .background(FolioColors.ink, in: RoundedRectangle(cornerRadius: 15))
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { swipe in
            guard more != nil, abs(swipe.translation.width) > abs(swipe.translation.height) * 1.6 else { return }
            if swipe.translation.width < 0 && !showingSystemSelectionActions { showingSystemSelectionActions = true }
            if swipe.translation.width > 0 && showingSystemSelectionActions { showingSystemSelectionActions = false }
        })
        .overlay(alignment: hintBelow ? .bottomTrailing : .topTrailing) {
            if more != nil && !showingSystemSelectionActions {
                Button { showingSystemSelectionActions = true } label: {
                    HStack(spacing: 2) {
                        Text("更多操作").font(.folio(11, .medium))
                        FolioSymbol("right", size: 13, weight: .light)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(FolioColors.ink, in: Capsule())
                    .foregroundStyle(FolioColors.onAccent)
                    .frame(minWidth: 64, minHeight: 44, alignment: hintBelow ? .topTrailing : .bottomTrailing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("系统选字操作")
                .accessibilityHint("也可以在选字工具栏向左滑")
                .accessibilityIdentifier("reader.selection.system.open")
                .offset(y: hintBelow ? 46 : -46)
            }
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(FolioQA.isBoard("F1") ? "review.F1" : "reader.selection")
        .accessibilityAction(named: Text("分享所选文字")) { shareSelection(span) }
        .accessibilityAction(named: Text("取消选区")) { clearCapturedSelection() }
        .accessibilityAction(.escape) {
            if showingSystemSelectionActions { showingSystemSelectionActions = false }
            else { clearCapturedSelection() }
        }
    }

    private func systemSelectionRow(_ actions: ReaderSelectionActions) -> some View {
        HStack(spacing: 0) {
            Button { showingSystemSelectionActions = false } label: {
                FolioSymbol("left", size: 23, weight: .light)
                    .frame(width: 44, height: 53)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("返回选字工具")
            .accessibilityIdentifier("reader.selection.system.back")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(actions.items) { item in
                        Button {
                            if !actions.perform(item.id) { systemSelectionActions = nil }
                            showingSystemSelectionActions = false
                        } label: {
                            Text(item.title)
                                .font(.folio(15, .medium)).lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(minWidth: 44, minHeight: 53)
                                .contentShape(Rectangle())
                        }
                    }
                }
            }
        }
        .frame(height: typeSize.isAccessibilitySize ? 64 : 55)
    }

    private func readableSelection(_ span: NSRange) -> String? {
        guard span.location >= 0, span.length > 0, NSMaxRange(span) <= source.length else { return nil }
        return source.substring(with: span)
    }

    private func shareSelection(_ span: NSRange) {
        if let text = readableSelection(span) { nativeShare = text }
        clearCapturedSelection()
    }

    private func prepareSplit(at offset: Int) {
        // Preserve the actual selected range beneath the opaque split form.
        chapterName = ""
        chapterEdit = .split(offset)
    }

    @ViewBuilder private var chapterEditRows: some View {
        VStack(alignment: .leading, spacing: 15) {
            if case .split(let offset) = chapterEdit {
                Text("新章节标题")
                    .font(.folio(14))
                    .foregroundStyle(FolioColors.secondaryInk)
                TextField("新章节标题", text: $chapterName)
                    .font(.folio(16))
                    .padding(14)
                    .background(FolioColors.panel, in: RoundedRectangle(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10).strokeBorder(FolioColors.rule)
                    }
                    .accessibilityIdentifier("reader.split.title")
                if let span = selectionSnapshot, let text = readableSelection(span) {
                    let excerpt = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let quote = excerpt.hasPrefix("「") && excerpt.hasSuffix("」") ? excerpt : "「" + excerpt + "」"
                    Text("新章将从\(quote)开始。")
                        .font(.folio(14))
                        .foregroundStyle(FolioColors.secondaryInk)
                        .lineLimit(2)
                        .padding(.top, 10)
                }
                Button("保存新章节") { applyChapterEdit() }
                    .buttonStyle(FolioPrimaryButtonStyle())
                    .frame(maxWidth: .infinity)
                    .disabled(!canSplit(at: offset))
                    .padding(.top, 46)
                    .accessibilityIdentifier(FolioQA.isBoard("F3") ? "review.F3" : "reader.split.save")
            }
        }
        .padding(.horizontal, FolioDesign.inset)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private func canSplit(at offset: Int) -> Bool {
        let index = document.index(containing: offset)
        return offset > document.chapters[index].bodyStart && offset < NSMaxRange(document.bodyRange(at: index, in: source))
    }

    private func crossPageBar(availableHeight: CGFloat) -> some View {
        // Keep more of the anchored selection visible above the excerpt on
        // short screens. Don't change the page, the text, or the button targets.
        let compact = availableHeight < 700 && !typeSize.isAccessibilitySize && crossPageSelection?.endpoint != nil
        let sectionGap: CGFloat = compact ? 9 : 16
        return ReaderInlineTray(title: crossPageSelection?.endpoint == nil ? "跨页选择" : "跨页摘录",
                         closeTitle: "取消", closeLabel: "取消跨页选择", close: { crossPageSelection = nil }) {
            if let pick = crossPageSelection {
                let startPage = crossStartPage ?? pageIndex + 1
                let endPage = crossEndPage ?? pageIndex + 1
                HStack(spacing: 8) {
                    Text(crossPageDescription(pick, startPage: startPage, endPage: endPage))
                        .font(.folio(14, pick.endpoint == nil ? .regular : .medium))
                        .foregroundStyle(pick.endpoint == nil ? FolioColors.secondaryInk : FolioColors.accent)
                        .accessibilityIdentifier("cross.status")
                    Spacer(minLength: 0)
                    if let pagination {
                        let label = "\(pageIndex + 1) / \(pagination.pages.count)"
                        Text(label).font(.folioNumber(12)).foregroundStyle(FolioColors.muted)
                            .accessibilityLabel("选区所在页").accessibilityValue(label)
                            .accessibilityIdentifier("cross.chapterPage")
                    }
                }
                .padding(.top, sectionGap)
                if let quote = pick.text(in: source) {
                    Text(String(quote.prefix(450)).trimmingCharacters(in: .whitespacesAndNewlines)
                        .replacingOccurrences(of: "\n+", with: " ", options: .regularExpression))
                        .font(.folioSerif(16, .regular))
                        .foregroundStyle(FolioColors.secondaryInk)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, minHeight: compact ? 76 : 104, alignment: .topLeading)
                        .padding(.top, sectionGap)
                    HStack(spacing: 10) {
                        Button("复制", action: copyAcrossPages)
                            .buttonStyle(FolioSecondaryButtonStyle())
                            .accessibilityIdentifier("cross.copy")
                        Button("划线") { finishCrossMark(.highlight) }
                            .buttonStyle(FolioSecondaryButtonStyle())
                            .accessibilityIdentifier("cross.highlight")
                        Button("写笔记") { finishCrossMark(.note) }
                            .buttonStyle(FolioPrimaryButtonStyle())
                            .accessibilityIdentifier("cross.note")
                    }
                    .padding(.top, sectionGap)
                    .padding(.bottom, compact ? 6 : 11)
                } else {
                    HStack {
                        crossTurn(direction: -1).disabled(pageIndex == 0 && chapterIndex == 0)
                        Spacer()
                        Text("选择终点").font(.folio(15, .semibold)).foregroundStyle(FolioColors.accent)
                        Spacer()
                        crossTurn(direction: 1)
                            .disabled(pagination?.isComplete == true && pageIndex + 1 == pagination?.pages.count &&
                                      chapterIndex + 1 == document.chapters.count)
                    }
                    .padding(.top, 18)
                }
            }
        }
        .accessibilityIdentifier(crossPageAccessibilityID)
    }

    private var crossPageAccessibilityID: String {
        if FolioQA.isBoard("F2") { return "review.F2" }
        #if DEBUG && targetEnvironment(simulator)
        // XCUITest must turn to the next real page, long-press a glyph, then
        // turn back to this exact page without clearing the live excerpt.
        if FolioQA.isBoard("L5"), let origin = reviewCrossAnchorPage,
           currentPage?.id == origin, crossStartPage == 1, crossEndPage == 2,
           let pick = crossPageSelection, let endpoint = pick.endpoint,
           endpoint.location >= NSMaxRange(pick.anchor), landingPage == nil, navigation == nil {
            return "review.L5"
        }
        #endif
        return "reader.crossPage"
    }

    private func crossPageDescription(_ pick: CrossPageSelection, startPage: Int, endPage: Int) -> String {
        guard let endpoint = pick.endpoint else { return "起点在第 \(startPage) 页，翻页后长按终点。" }
        let first = document.index(containing: pick.anchor.location)
        let last = document.index(containing: endpoint.location)
        if first == last { return "第 \(startPage) 页至第 \(endPage) 页" }
        let firstTitle = document.chapters[first].displayTitle
        let lastTitle = document.chapters[last].displayTitle
        return "\(firstTitle) · 第 \(startPage) 页 → \(lastTitle) · 第 \(endPage) 页"
    }

    private func crossTurn(direction: Int) -> some View {
        Button { turn(direction) } label: {
            FolioSymbol(direction < 0 ? "left" : "right", size: 24, weight: .light)
                .frame(width: 44, height: 44)
                .background(FolioColors.surface, in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel(direction < 0 ? "选择上一页" : "选择下一页")
    }

    private func crossAction(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.folio(15, .medium))
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("cross." + id)
    }

    private func finishCrossMark(_ kind: ReadingMark.Kind) {
        guard let pick = crossPageSelection, let text = pick.text(in: source) else { return }
        let range = pick.range
        let mark = ReadingMark(kind: kind, offset: range.location, length: range.length, quote: text)
        if kind == .note {
            crossPageSelection = nil
            markDraft = MarkDraft(mark: mark)
        } else if saveMark(mark) {
            crossPageSelection = nil
            UIAccessibility.post(notification: .announcement, argument: "已保存划线")
        }
    }

    private func returnBar(paper: ReadingSettings.Paper) -> some View {
        HStack(spacing: 7) {
            Button(action: returnToPreviousPosition) {
                ReaderPill(text: "返回正在读", minimumWidth: 161)
            }
            .buttonStyle(.plain)
            .disabled(navigation?.history == .clear)
            Button(action: dismissReturnPoint) {
                FolioSymbol("close", size: 19, weight: .light)
                    .foregroundStyle(Color(uiColor: paper.ink))
                    .frame(width: 44, height: 44)
                    .background(FolioColors.surface, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭返回按钮")
        }
        .accessibilityElement(children: .contain)
        .offset(x: 9)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier(FolioQA.isBoard("D3") ? "review.D3" : "reader.return")
    }

    @ViewBuilder
    private var bookmarkPullIndicator: some View {
        if bookmarkPull > 0 {
            let existing = bookmarkOnPage != nil
            let ready = bookmarkPull >= bookmarkPullThreshold
            let instruction = existing
                ? (ready ? "松手移除书签" : "下拉移除书签")
                : (ready ? "松手添加书签" : "下拉添加书签")
            let multiple = bookmarksOnPage.count > 1
            Rectangle()
                .fill(FolioColors.selection)
                .frame(height: 45)
                .background(FolioColors.selection.ignoresSafeArea(edges: .top))
                .opacity(min(1, bookmarkPull / 28))
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(multiple ? (ready ? "松手管理本页书签" : "下拉管理本页书签") : instruction)
                .accessibilityIdentifier(FolioQA.isBoard("D6") ? "review.D6" : "reader.bookmark.pull")
                .transition(.opacity)
        }
    }

    private var activeSettings: ReadingSettings {
        let settings = typographyOpen ? typographyDraft : library.readingSettings(for: book.id)
        return library.typographyWithAvailableFont(settings)
    }

    private func updateLayout(_ request: LayoutRequest) async {
        let geometry = request.geometry
        guard !Task.isCancelled, request.active, geometry.width > 100, geometry.height > 200 else { return }
        #if DEBUG && targetEnvironment(simulator)
        if let id = request.navigation?.id, id == reviewDelayedLayout {
            do { try await Task.sleep(for: .seconds(45)) } catch { return }
            guard !Task.isCancelled, navigation?.id == id else { return }
            reviewDelayedLayout = nil
        }
        #endif
        if let failure = failedLayout {
            if request.navigation == nil, !request.editing, failure.attempt == request.attempt,
               failure.documentRevision == request.documentRevision {
                // An initial error should stay visible through changing safe-area geometry
                // or a background/foreground cycle until the user asks to try again.
                if pagination == nil || failure.geometry == geometry { return }
            }
            failedLayout = nil
        }
        let sameLayout = pagination?.geometry == geometry && displayedRevision == request.documentRevision
        if sameLayout && request.navigation == nil {
            typographyPreview = nil
            if movingPages.isEmpty { prepareNearbyPages() }
            return
        }
        if !sameLayout, pagination != nil {
            // A spring belongs to the old geometry. Its completion cannot advance the
            // canonical location while the new page is being laid out around that location.
            resetPaging()
            if case .turn = request.navigation?.target {
                navigation = nil
                return
            }
        }
        if request.editing {
            paginationCache.cancelWork()
            do { try await Task.sleep(for: .milliseconds(25)) }
            catch { return }
            let index = document.index(containing: position)
            let input = paginationInput(at: index, previewAt: position)
            if let preview = await Pagination.prepare(input: input, geometry: geometry, priority: .userInitiated),
               !Task.isCancelled, typographyOpen, activeSettings == geometry.settings,
               documentRevision == request.documentRevision {
                typographyPreview = preview
                ReadingTrace.signposter.emitEvent("Typography Preview Ready")
            }
            return
        }

        let index: Int
        let offset: Int
        // Publish the chapter and its exact denominator in one transaction. The
        // cache measures only this chapter, off the main actor. Never use a
        // partial layout or typography slider preview as a settled reader page.
        switch request.navigation?.target {
        case .turn(let chapter, _, _, _):
            guard document.chapters.indices.contains(chapter) else { return }
            index = chapter
            offset = document.chapters[chapter].start
        case .position(let target):
            offset = target; index = document.index(containing: target)
        case nil:
            offset = position; index = document.index(containing: position)
        }
        paginationCache.cancelWork(keeping: index, geometry: geometry)
        let next: Pagination?
        if sameLayout, chapterIndex == index, let pagination, pagination.isComplete { next = pagination }
        else { next = await prepareChapter(index, geometry: geometry, priority: .userInitiated, goal: .complete) }
        guard !Task.isCancelled, navigation == request.navigation, request.attempt == layoutAttempt,
              !typographyOpen, activeSettings == geometry.settings, scenePhase == .active,
              documentRevision == request.documentRevision else { return }
        guard let next, next.isComplete else {
            // Never strand the reader behind a spinner after an independently cancelled
            // worker or a failed layout. Retry must replay the original destination.
            failedLayout = request
            navigation = nil
            resetPaging()
            return
        }
        typographyPreview = nil
        navigation = nil
        if sameLayout, case .turn(_, let page, let direction, let slot) = request.navigation?.target {
            let targetIndex = page ?? (direction > 0 ? 0 : next.pages.count - 1)
            guard next.pages.indices.contains(targetIndex) else { return }
            let target = PageLocation(chapter: index, index: targetIndex, layout: next)
            if let slot, slidesWithFinger {
                if !movingPages.contains(where: { $0.number == slot }) {
                    movingPages.append(PositionedPage(number: slot, location: target))
                    movingPages.sort { $0.number < $1.number }
                }
                settle(on: PositionedPage(number: slot, location: target), width: geometry.width, velocity: 0)
            } else {
                resetPaging()
                activate(target)
            }
            return
        }

        let targetPage = next.page(containing: offset)
        if let jump = request.navigation {
            let origin: Int?
            switch jump.history {
            case .remember: origin = positionBeforeJump ?? (offset == position ? nil : position)
            case .clear: origin = nil
            case .keep: origin = positionBeforeJump
            }
            // Commit explicit navigation as a single transaction before changing the visible
            // page. An unavailable store must not leave a different destination on screen.
            if book.position != offset || positionBeforeJump != origin {
                guard library.setReadingExcursion(book.id, position: offset, returnPosition: origin) else { return }
            }
            positionBeforeJump = origin
            book.returnPosition = origin
            book.position = offset
            position = offset
            searchMatch = jump.searchMatch
        }
        resetPaging()
        displayedRevision = request.documentRevision
        chapterIndex = index
        pageIndex = targetPage
        pagination = next
        selection = false
        prepareNearbyPages()
    }

    private var typographyPanel: some View {
        let bookOnly = library.book(book.id)?.typography != nil
        return ReaderTypographyPanel(
            draft: $typographyDraft,
            bookOnly: Binding(get: { bookOnly }, set: { local in
                let actual = library.setBookTypographyScope(local, draft: typographyDraft, for: book.id)
                typographyDraft = actual
            }),
            bookTitle: book.title,
            confirmScopeDiscard: { typographyScopeConfirmation = $0 },
            fonts: library.fonts,
            importFont: { importingFont = true },
            manageFonts: { managingFonts = true },
            done: closeTypography,
            commit: saveTypography
        )
        .accessibilityHidden(managingFonts || importingFont)
        .allowsHitTesting(!managingFonts && !importingFont)
    }

    private func saveTypography() {
        if typographyOpen { library.setTypography(typographyDraft, for: book.id) }
    }

    private var typographyAnimation: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.23) }

    private func closeTypography() {
        ReadingTrace.signposter.emitEvent("Typography Panel Closed")
        saveTypography()
        withAnimation(typographyAnimation) { typographyOpen = false }
    }

    private func open(_ target: Panel) {
        focusedBookmarks = nil
        richMenu = false
        bookmarkNotice = nil
        if typographyOpen { closeTypography() }
        if selectionSnapshot != nil { clearCapturedSelection() }
        searchMatch = nil
        if target == .progress { compactPanel = target } else { panel = target }
    }

    private func openPageBookmarks() {
        focusedBookmarks = Set(bookmarksOnPage.map(\.id))
        if focusedBookmarks?.isEmpty == false { compactPanel = .marks }
        else { open(.marks) }
    }

    private func importReadingFont(_ result: Result<URL, Error>) {
        do { adoptReadingFont(try library.importFont(result.get())) }
        catch {
            if (error as NSError).code != NSUserCancelledError {
                readerFontImportFailure = error.localizedDescription
                managingFonts = true
            }
        }
    }

    private func adoptReadingFont(_ face: FontFace) {
        guard EditorialFaces.Role(rawValue: face.name) == nil else { return }
        var update = activeSettings
        update.fontName = face.name
        typographyDraft = update
        saveTypography()
    }

    // Only an actual foreground page at rest can count toward read coverage.
    // Navigation, previews, transient swipes, or a panel hiding the page do not count.
    private func settledChapterExposure(geometry: PageGeometry) -> ChapterReadCoverage.Span? {
        guard scenePhase == .active, !typographyOpen, typographyPreview == nil, panel == nil, compactPanel == nil,
              markDraft == nil, chapterEdit == nil, crossPageSelection == nil, selectionSnapshot == nil, !selection, !managingFonts, !importingFont, library.error == nil,
              navigation == nil, landingPage == nil, pagingTouch == nil, displayedRevision == documentRevision,
              let page = currentPage, page.layout.geometry == geometry else { return nil }
        let layout = page.layout
        let start = layout.absoluteStart(of: page.index)
        // Include source-only boundaries (opening title, compacted blank lines, trailing whitespace)
        // in the adjacent visible page. Never extend a partial layout to the end of the chapter.
        let end: Int
        if layout.pages.indices.contains(page.index + 1) {
            end = layout.absoluteStart(of: page.index + 1)
        } else if layout.isComplete {
            end = document.chapterSpan(at: page.chapter, sourceLength: source.length)?.end ?? start
        } else {
            end = NSMaxRange(layout.sourceRange(of: page.index))
        }
        guard end > start else { return nil }
        return ChapterReadCoverage.Span(start: start, end: end)
    }

    @ViewBuilder
    private func panelContent(_ panel: Panel) -> some View {
        switch panel {
        case .directory:
            DirectoryPanel(book: book, chapters: document.chapters, current: chapterIndex, revision: documentRevision,
                           coverage: library.book(book.id)?.chapterReadCoverage, sourceLength: source.length,
                           editable: book.format != .epub,
                           rescanText: book.format == .txt ? document.text : nil,
                           go: goToChapter,
                           update: { chapters in
                               var edited = document
                               edited.chapters = chapters
                               try updateDirectory(edited, at: position)
                           })
        case .marks:
            MarksPanel(index: markIndex, focusedBookmarks: $focusedBookmarks, jump: jump,
                       edit: { mark in pendingNote = mark; self.panel = nil; compactPanel = nil },
                       remove: deleteMark)
        case .search:
            SearchPanel(document: document) { hit in
                move(to: ReadingProgress(source: source).aligned(hit.offset), history: .remember,
                     searchMatch: hit.sourceRange)
            }
        case .progress:
            ProgressPanel(document: document, progress: ReadingProgress(source: source), currentOffset: position,
                          jump: jump)
        case .settings:
            SettingsPanel(fromReader: true, enableFormattedReading: book.format == .txt && !formatted ? {
                self.panel = nil
                setFormatted(true)
            } : nil)
        }
    }

    private var bookmarkOnPage: ReadingMark? { bookmarksOnPage.first }

    private var bookmarksOnPage: [ReadingMark] {
        if formatted, let span = richSpan {
            return book.marks.filter { $0.kind == .bookmark && markIndex.validIDs.contains($0.id) && NSLocationInRange($0.offset, span) }
        }
        guard let pagination, pagination.pages.indices.contains(pageIndex) else { return [] }
        let start = pagination.absoluteStart(of: pageIndex)
        let end: Int
        if pageIndex + 1 < pagination.pages.count { end = pagination.absoluteStart(of: pageIndex + 1) }
        else if !pagination.isComplete { end = NSMaxRange(pagination.sourceRange(of: pageIndex)) }
        else if chapterIndex + 1 < document.chapters.count { end = document.chapters[chapterIndex + 1].start }
        else { end = source.length }
        return book.marks.filter { $0.kind == .bookmark && markIndex.validIDs.contains($0.id) && $0.offset >= start && $0.offset < max(start + 1, end) }
    }

    private func adjacent(to page: PageLocation, direction: Int) -> PageLocation? {
        let next = page.index + direction
        let layout = latestLayout(for: page)
        if layout.pages.indices.contains(next) {
            return PageLocation(chapter: page.chapter, index: next, layout: layout)
        }
        let other = page.chapter + direction
        guard direction < 0 || layout.isComplete, document.chapters.indices.contains(other),
              let otherLayout = paginationCache.layout(at: other, geometry: layout.geometry),
              otherLayout.isComplete else { return nil }
        return PageLocation(chapter: other, index: direction > 0 ? 0 : otherLayout.pages.count - 1, layout: otherLayout)
    }

    private func latestLayout(for page: PageLocation) -> Pagination {
        if let cached = paginationCache.layout(at: page.chapter, geometry: page.layout.geometry),
           cached.id == page.layout.id, cached.pages.count >= page.layout.pages.count { return cached }
        return page.layout
    }

    private func targetBeyond(_ page: PageLocation, direction: Int) -> (chapter: Int, page: Int?)? {
        let layout = latestLayout(for: page)
        let next = page.index + direction
        guard !layout.pages.indices.contains(next) else { return nil }
        if direction > 0, !layout.isComplete { return (page.chapter, next) }
        let index = page.chapter + direction
        return document.chapters.indices.contains(index) ? (index, nil) : nil
    }

    private var slidesWithFinger: Bool { turnStyle == .slide && !reduceMotion }

    private var nearbyPageCount: Int { constrainedPower || shedSpeculation ? 1 : 2 }

    private func prepareNearbyPages() {
        guard scenePhase == .active, !shedSpeculation, slidesWithFinger,
              let currentPage, pagingTouch == nil, landingPage == nil else { return }
        func neighbors(_ direction: Int) -> [PositionedPage] {
            var page = currentPage
            var pages: [PositionedPage] = []
            for distance in 1...nearbyPageCount {
                guard let next = adjacent(to: page, direction: direction) else { break }
                pages.append(PositionedPage(number: settledPageNumber + direction * distance, location: next))
                page = next
            }
            return pages
        }
        // One publication for the warm window; don't present an intermediate current-only
        // hierarchy or rebuild the hosted text pages as adjacent layouts arrive.
        let current = PositionedPage(number: settledPageNumber, location: currentPage)
        let prepared = Array(neighbors(-1).reversed()) + [current] + neighbors(1)
        if prepared.count != movingPages.count || zip(prepared, movingPages).contains(where: { new, old in
            new.number != old.number || new.id != old.id || new.location.layout.id != old.location.layout.id
        }) {
            movingPages = prepared
        }
    }

    private func trackPage(_ number: Int) -> PositionedPage? {
        if movingPages.isEmpty {
            guard let currentPage else { return nil }
            movingPages = [PositionedPage(number: settledPageNumber, location: currentPage)]
        }
        if let known = movingPages.first(where: { $0.number == number }) { return known }
        guard let first = movingPages.first, let last = movingPages.last else { return nil }
        let direction = number < first.number ? -1 : 1
        var edge = direction < 0 ? first : last
        while edge.number != number {
            guard let page = adjacent(to: edge.location, direction: direction) else { return nil }
            edge = PositionedPage(number: edge.number + direction, location: page)
            if direction < 0 { movingPages.insert(edge, at: 0) }
            else { movingPages.append(edge) }
        }
        return edge
    }

    private func dragPosition(_ rawPosition: CGFloat, width: CGFloat)
        -> (position: CGFloat, velocityScale: CGFloat, limits: ClosedRange<CGFloat>, required: ClosedRange<Int>) {
        let sampleSlot = rawPosition / width
        let firstSlot = Int(floor(sampleSlot))
        let lastSlot = Int(ceil(sampleSlot))
        if movingPages.isEmpty || firstSlot < (movingPages.first?.number ?? settledPageNumber) {
            _ = trackPage(firstSlot)
        }
        if lastSlot > (movingPages.last?.number ?? settledPageNumber) {
            _ = trackPage(lastSlot)
        }
        let lower = CGFloat(movingPages.first?.number ?? settledPageNumber) * width
        let upper = CGFloat(movingPages.last?.number ?? settledPageNumber) * width
        let limits = lower...upper
        var position = rawPosition
        // At an uncached chapter boundary the current text fills the screen until the target exists.
        if rawPosition < lower, let first = movingPages.first, targetBeyond(first.location, direction: -1) != nil {
            position = lower
        }
        if rawPosition > upper, let last = movingPages.last, targetBeyond(last.location, direction: 1) != nil {
            position = upper
        }
        let display = PageDragPhysics.rubberBand(position, between: limits, width: width)
        let first = movingPages.first?.number ?? settledPageNumber
        let last = movingPages.last?.number ?? settledPageNumber
        func clamp(_ slot: Int) -> Int { min(last, max(first, slot)) }
        // A display-link frame may lead the latest touch by a few points.
        let left = clamp(Int(floor((display.position - PageDragPhysics.maximumLead) / width)))
        let right = clamp(Int(ceil((display.position + PageDragPhysics.maximumLead) / width)))
        let required = left...right
        return (display.position, display.velocityScale, limits, required)
    }

    private func updatePagingTouch(_ value: ReadingTouch, geometry: PageGeometry, preview: Bool) {
        let time = value.time
        if pagingTouch == nil {
            guard value.phase == .began else { return }
            if case .turn = navigation?.target { navigation = nil }
            let interrupted = landingPage?.number
            let velocity = pageMotion.stop()
            pagingTouch = PagingTouch(time: time, start: pageMotion.position, interruptedPage: interrupted,
                                      interruptedVelocity: velocity)
            pagingTouch?.ownedByTextSelection = selection
            landingPage = nil
        }
        guard let touch = pagingTouch, !touch.selectedEndpoint, !touch.ownedByTextSelection else { return }
        let x = value.translation.width
        let y = value.translation.height
        for sample in value.history { touch.velocity.record(-sample.horizontalTranslation, at: sample.time) }
        touch.velocity.record(-x, at: time)
        if touch.axis == nil {
            if abs(x) >= 9, abs(x) > abs(y) * 1.2 {
                touch.axis = .horizontal
                ReadingTrace.signposter.emitEvent("Horizontal Drag Recognized")
            }
            else if abs(y) >= 9, abs(y) >= abs(x) { touch.axis = .vertical }
        }
        if value.phase == .moved, touch.axis == .vertical, canPullBookmark(touch, width: geometry.width) {
            let prior = bookmarkPull
            bookmarkPull = min(100, max(0, y))
            if prior < bookmarkPullThreshold, bookmarkPull >= bookmarkPullThreshold {
                UISelectionFeedbackGenerator().selectionChanged()
            }
        }
        guard value.phase != .ended, !preview, !selection, !touch.ownedByTextSelection, !touch.selectedEndpoint, touch.axis == .horizontal,
              slidesWithFinger, currentPage != nil, geometry.width > 0 else { return }
        if case .position = navigation?.target { return }
        let display = dragPosition(touch.start - x, width: geometry.width)
        pageMotion.drag(to: display.position, velocity: touch.velocity.pointsPerSecond,
                        limits: display.velocityScale == 1 ? display.limits : nil, requiring: display.required)
    }

    private func endPagingTouch(_ value: ReadingTouch, geometry: PageGeometry, preview: Bool) {
        guard pagingTouch != nil else { return }
        updatePagingTouch(value, geometry: geometry, preview: preview)
        guard let touch = pagingTouch else { return }
        pagingTouch = nil
        clearBookmarkPull()
        guard !selection, !touch.ownedByTextSelection, !touch.selectedEndpoint, geometry.width > 0, geometry.height > 0 else {
            cancelTransientPaging()
            return
        }

        if touch.axis == .vertical {
            if value.translation.height >= bookmarkPullThreshold, canPullBookmark(touch, width: geometry.width) {
                toggleBookmark()
            }
            settleNearCurrentPage(width: geometry.width)
            return
        }

        if !preview, touch.axis == .horizontal {
            if case .position = navigation?.target { return }
            ReadingTrace.signposter.emitEvent("Horizontal Drag Released")
            if slidesWithFinger, currentPage != nil {
                let rawPosition = touch.start - value.translation.width
                let velocity = touch.velocity.pointsPerSecond
                let anchor = Int((touch.start / geometry.width).rounded())
                let target = PageDragPhysics.landingPage(from: anchor, position: rawPosition, velocity: velocity,
                                                         width: geometry.width)
                let display = dragPosition(rawPosition, width: geometry.width)
                let nearest = trackPage(target) ?? movingPages.min {
                    abs($0.number - target) < abs($1.number - target)
                }
                if let nearest {
                    if target != nearest.number {
                        let direction = target > nearest.number ? 1 : -1
                        requestTurn(from: nearest.location, direction: direction, slot: nearest.number + direction)
                    }
                    settle(on: nearest, width: geometry.width, velocity: velocity * display.velocityScale)
                }
            } else if abs(value.translation.width) >= 34 {
                turn(value.translation.width < 0 ? 1 : -1)
            }
            return
        }

        let elapsed = value.time - touch.time
        let isTap = touch.axis == nil && abs(value.translation.width) < 9 && abs(value.translation.height) < 9 && elapsed < 0.35
        guard isTap else {
            settleNearCurrentPage(width: geometry.width)
            return
        }
        if preview {
            closeTypography()
            withAnimation(typographyAnimation) { controls = false }
        } else if let direction = tapZone.direction(x: value.location.x / geometry.width,
                                                    y: value.location.y / geometry.height) {
            turn(direction, from: touch.interruptedPage, velocity: touch.interruptedVelocity)
        } else if crossPageSelection == nil {
            settleNearCurrentPage(width: geometry.width)
            withAnimation(reduceMotion ? nil : FolioDesign.chromeAnimation) { controls.toggle() }
        }
    }

    private func canPullBookmark(_ touch: PagingTouch, width: CGFloat) -> Bool {
        !controls && !typographyOpen && !selection && selectionSnapshot == nil && crossPageSelection == nil && navigation == nil &&
        panel == nil && compactPanel == nil && markDraft == nil && chapterEdit == nil && !importingFont && !managingFonts &&
        touch.interruptedPage == nil && currentPage != nil &&
        abs(touch.start - CGFloat(settledPageNumber) * width) < 1
    }

    private func clearBookmarkPull() {
        guard bookmarkPull > 0 else { return }
        withAnimation(reduceMotion ? nil : FolioDesign.chromeAnimation) { bookmarkPull = 0 }
    }

    private func settleNearCurrentPage(width: CGFloat) {
        guard width > 0, !movingPages.isEmpty else { return }
        if pageMotion.position == CGFloat(settledPageNumber) * width {
            pageMotion.stop()
            return
        }
        let nearest = Int((pageMotion.position / width).rounded())
        if let page = trackPage(nearest) { settle(on: page, width: width, velocity: 0) }
    }

    private func settle(on page: PositionedPage, width: CGFloat, velocity: CGFloat) {
        let position = pageMotion.position
        let target = CGFloat(page.number) * width
        let visible = Int(floor(position / width))
        _ = trackPage(page.number - nearbyPageCount)
        _ = trackPage(page.number + nearbyPageCount)
        let displayed = (min(visible, page.number) - nearbyPageCount)...(max(visible + 1, page.number) + nearbyPageCount)
        movingPages.removeAll { !displayed.contains($0.number) }
        let first = movingPages.first?.number ?? page.number
        let last = movingPages.last?.number ?? page.number
        let required = max(first, min(visible, page.number))...min(last, max(visible + 1, page.number))
        landingPage = page
        let motionLimits = (CGFloat(required.lowerBound) * width)...(CGFloat(required.upperBound) * width)
        pageMotion.settle(at: target, velocity: velocity, requiring: required, limits: motionLimits) {
            finishLanding(on: page, width: width)
        }
    }

    private func turn(_ direction: Int, from reference: Int? = nil, velocity: CGFloat? = nil) {
        guard !typographyOpen, !selection, pagingTouch?.axis != .horizontal, displayedRevision == documentRevision,
              let currentPage else { return }
        if case .position = navigation?.target { return }
        ReadingTrace.signposter.emitEvent("Tap Turn Requested")
        guard slidesWithFinger else {
            resetPaging()
            if let page = adjacent(to: currentPage, direction: direction) { activate(page) }
            else { requestTurn(from: currentPage, direction: direction) }
            return
        }
        let width = currentPage.layout.geometry.width
        let origin = reference ?? landingPage?.number ?? Int((pageMotion.position / width).rounded())
        if let target = trackPage(origin + direction) {
            settle(on: target, width: width, velocity: velocity ?? pageMotion.velocity)
        } else if let current = trackPage(origin) {
            requestTurn(from: current.location, direction: direction, slot: origin + direction)
            settle(on: current, width: width, velocity: 0)
        }
    }

    private func requestTurn(from page: PageLocation, direction: Int, slot: Int? = nil) {
        guard let target = targetBeyond(page, direction: direction) else { return }
        ReadingTrace.signposter.emitEvent("Uncached Page Requested", "chapter index \(target.chapter)")
        navigation = Navigation(target: .turn(chapter: target.chapter, page: target.page, direction: direction, slot: slot))
    }

    private func finishLanding(on page: PositionedPage, width: CGFloat, feedback: Bool = true) {
        landingPage = nil
        pageMotion.move(to: CGFloat(page.number) * width)
        if page.id != currentPage?.id { activate(page.location, feedback: feedback) }
        settledPageNumber = page.number
        prepareNearbyPages()
    }

    private func cancelTransientPaging() {
        if case .turn = navigation?.target { navigation = nil }
        resetPaging()
    }

    private func resetPaging() {
        pageMotion.reset()
        clearBookmarkPull()
        landingPage = nil
        pagingTouch = nil
        settledPageNumber = 0
        movingPages = []
    }

    private func activate(_ target: PageLocation, feedback: Bool = true) {
        ReadingTrace.signposter.emitEvent("Page Settled")
        chapterIndex = target.chapter
        pageIndex = target.index
        pagination = latestLayout(for: target)
        if let searchMatch, NSIntersectionRange(searchMatch, target.layout.sourceRange(of: target.index)).length == 0 {
            self.searchMatch = nil
        }
        if selectionSnapshot != nil { clearCapturedSelection() }
        persist(target.id)
        failedLayout = nil
        shedSpeculation = false
        selection = false
        if turnHaptics && feedback { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    }

    private func jump(_ offset: Int) {
        move(to: ReadingProgress(source: source).aligned(offset), history: .remember)
    }

    private func dismissReturnPoint() {
        guard library.setReadingExcursion(book.id, position: position, returnPosition: nil) else { return }
        positionBeforeJump = nil
        book.returnPosition = nil
    }

    private func returnToPreviousPosition() {
        guard let previous = positionBeforeJump else { return }
        move(to: previous, history: .clear)
    }

    private func move(to offset: Int, history: Navigation.History, searchMatch: NSRange? = nil) {
        ReadingTrace.signposter.emitEvent("Jump Requested")
        panel = nil
        compactPanel = nil
        controls = false
        crossPageSelection = nil
        if selectionSnapshot != nil { clearCapturedSelection() }
        cancelTransientPaging()
        if formatted {
            let to = min(max(0,offset),max(0,source.length-1))
            let origin: Int?
            switch history {
            case .keep: origin = positionBeforeJump
            case .clear: origin = nil
            case .remember: origin = positionBeforeJump ?? (to == position ? nil : position)
            }
            guard library.setReadingExcursion(book.id, position: to, returnPosition: origin) else { return }
            positionBeforeJump=origin; book.returnPosition=origin; self.searchMatch=searchMatch
            richSelection=nil; richSpan=nil; pendingRichAnchor=to; position=to; book.position=to
            let index=document.index(containing:to)
            if index != chapterIndex { richTotal=0 }
            chapterIndex=index; richCommand = .init(action:"jump",number:to); return
        }
        navigation = Navigation(target: .position(min(max(0, offset), max(0, source.length - 1))),
                                history: history, searchMatch: searchMatch)
    }

    private func goToChapter(_ index: Int) {
        guard document.chapters.indices.contains(index) else { return }
        jump(document.chapters[index].start)
    }

    private func paginationInput(at index: Int, previewAt offset: Int? = nil) -> PaginationInput {
        PaginationInput(chapter: document.chapters[index], bodyRange: document.bodyRange(at: index, in: source),
                        source: source, previewAt: offset)
    }

    private func prepareChapter(_ index: Int, geometry: PageGeometry, priority: TaskPriority, goal: Pagination.Goal) async -> Pagination? {
        let snapshot = document
        let content = content
        return await paginationCache.prepare(at: index, geometry: geometry, priority: priority, goal: goal) {
            let source = content.source
            return PaginationInput(chapter: snapshot.chapters[index], bodyRange: snapshot.bodyRange(at: index, in: source),
                                   source: source)
        }
    }

    private func preloadRequest(geometry: PageGeometry, editing: Bool) -> PreloadRequest? {
        guard !editing, navigation == nil, scenePhase == .active, !constrainedPower, !shedSpeculation,
              let pagination, pagination.geometry == geometry,
              displayedRevision == documentRevision else { return nil }
        return PreloadRequest(chapter: chapterIndex, geometry: geometry, documentRevision: documentRevision)
    }

    private func preloadAdjacentChapters(_ request: PreloadRequest) async {
        let closer = pageIndex < (pagination?.pages.count ?? 1) / 2 ? -1 : 1
        for index in [request.chapter + closer, request.chapter - closer] where document.chapters.indices.contains(index) {
            guard !Task.isCancelled, request.documentRevision == documentRevision else { return }
            // Do not measure very long adjacent chapters speculatively.
            if document.bodyRange(at: index, in: source).length > 20_000 { continue }
            if await prepareChapter(index, geometry: request.geometry, priority: .utility, goal: .complete) != nil,
               !Task.isCancelled, request.chapter == chapterIndex, pagination?.geometry == request.geometry {
                prepareNearbyPages()
            }
        }
    }

    private func persist(_ offset: Int) {
        position = offset
        book.position = offset
        library.recordReading(book.id, position: offset)
    }

    @ViewBuilder private func bookmarkFeedback(_ notice: BookmarkChange) -> some View {
        if case .added = notice, bookmarkOnPage != nil {
            Button {
                bookmarkNotice = nil
                openPageBookmarks()
            } label: {
                ReaderPill(text: notice.announcement, minimumWidth: 196)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(notice.announcement)
            .accessibilityHint("打开本页书签")
            .accessibilityIdentifier(FolioQA.isBoard("M3") ? "review.M3" : "reader.bookmark.notice")
        } else {
            ReaderPill(text: notice.announcement, minimumWidth: 196)
                .accessibilityIdentifier("reader.bookmark.notice")
                .allowsHitTesting(false)
        }
    }

    private func toggleBookmark() {
        // Reflow may bring several distinct bookmarks onto the same physical page.
        // Never remove whichever happens to be first in the inventory.
        if bookmarksOnPage.count > 1 {
            openPageBookmarks()
            return
        }
        let change: BookmarkChange
        if let bookmarkOnPage {
            guard removeMark(bookmarkOnPage) else { return }
            change = .removed
        } else {
            guard addBookmark() else { return }
            change = .added
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIAccessibility.post(notification: .announcement, argument: change.announcement)
        withAnimation(reduceMotion ? nil : FolioDesign.chromeAnimation) {
            bookmarkNoticeID = UUID()
            bookmarkNotice = change
        }
    }

    @discardableResult
    private func addBookmark() -> Bool {
        if formatted, let span = richSpan, bookmarkOnPage == nil {
            let length = min(span.length, 60)
            let q = source.substring(with: source.rangeOfComposedCharacterSequences(for: NSRange(location: span.location, length: length)))
            return saveMark(ReadingMark(kind: .bookmark, offset: span.location, quote: q, anchorPrefix: ReadingMark.prefix(in: source, at: span.location)))
        }
        guard bookmarkOnPage == nil, let pagination else { return false }
        let range = pagination.sourceRange(of: pageIndex)
        let count = min(range.length, 60)
        let local = NSRange(location: range.location, length: count)
        let quote = count > 0 ? source.substring(with: source.rangeOfComposedCharacterSequences(for: local)) : ""
        let start = pagination.absoluteStart(of: pageIndex)
        return saveMark(ReadingMark(kind: .bookmark, offset: start, quote: quote,
                                    anchorPrefix: ReadingMark.prefix(in: source, at: start)))
    }

    private func copyAcrossPages() {
        guard let text = crossPageSelection?.text(in: source) else { return }
        UIPasteboard.general.string = text
        crossPageSelection = nil
    }

    private func makeMark(_ kind: ReadingMark.Kind, range: NSRange) {
        guard range.length > 0, NSMaxRange(range) <= source.length else { return }
        let mark = ReadingMark(kind: kind, offset: range.location, length: range.length, quote: source.substring(with: range))
        if kind == .note { markDraft = MarkDraft(mark: mark) }
        else { saveMark(mark) }
    }

    @discardableResult
    private func saveMark(_ mark: ReadingMark, updating: Bool = false) -> Bool {
        guard var marks = library.book(book.id)?.marks else { return false }
        if updating && !marks.contains(where: { $0.id == mark.id }) { return false }
        if let index = marks.firstIndex(where: { $0.id == mark.id }) { marks[index] = mark }
        else {
            if marks.contains(where: { $0.kind == mark.kind && $0.offset == mark.offset &&
                $0.length == mark.length && $0.note == mark.note }) { return true }
            marks.append(mark)
        }
        guard library.change(book.id, { $0.marks = marks }) else { return false }
        book.marks = marks
        markIndex = MarkIndex(marks: marks, document: document, source: source)
        return true
    }

    private func deleteMark(_ mark: ReadingMark) { _ = removeMark(mark) }

    private func removeMark(_ mark: ReadingMark) -> Bool {
        guard let latest = library.book(book.id)?.marks else { return false }
        let marks = latest.filter { $0.id != mark.id }
        guard marks.count != latest.count, library.change(book.id, { $0.marks = marks }) else { return false }
        book.marks = marks
        markIndex = MarkIndex(marks: marks, document: document, source: source)
        return true
    }

    private func applyChapterEdit() {
        guard let chapterEdit else { return }
        self.chapterEdit = nil
        defer { clearCapturedSelection() }
        var edited = document
        var nextOffset = position
        let name = chapterName.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            switch chapterEdit {
            case .split(let offset):
                let current = edited.index(containing: offset)
                guard offset > edited.chapters[current].bodyStart,
                      offset < NSMaxRange(edited.bodyRange(at: current, in: source)) else { throw ImportError.invalidPosition }
                let parts = TextImport.heading(name) ?? ("", name.isEmpty ? "新章节" : name)
                edited.chapters.insert(Chapter(start: offset, bodyStart: offset, number: parts.0,
                                               title: parts.1, opensPage: true), at: current + 1)
                nextOffset = offset
            }
            try updateDirectory(edited, at: nextOffset)
        } catch { library.error = error.localizedDescription }
    }

    private func updateDirectory(_ edited: BookDocument, at offset: Int) throws {
        try library.save(edited, for: book.id)
        document = edited
        markIndex = MarkIndex(marks: book.marks, document: edited, source: source)
        crossPageSelection = nil
        documentRevision += 1
        paginationCache.removeAll()
        resetPaging()
        if formatted { move(to:offset,history:.keep) } else { navigation = Navigation(target: .position(offset)) }
    }
    private func setFormatted(_ value: Bool) {
        guard book.format != .epub, formatted != value else { return }
        guard library.change(book.id, { $0.formattedReading = value }) else { return }
        book.formattedReading = value
        cancelTransientPaging(); navigation = nil; richFailed = false; richSelection = nil
        richPage = 0; richTotal = 0; richSpan = nil; pendingRichAnchor = value ? position : nil
        chapterIndex = document.index(containing: position)
        formatted = value; controls = false; richMenu = false; richType = false
        if !value { resetPaging(); navigation = Navigation(target: .position(position)) }
    }

    private var richViewport: some View {
        let ch = document.chapters[chapterIndex]
        let end = chapterIndex + 1 < document.chapters.count ? document.chapters[chapterIndex + 1].start : source.length
        let key = RichMarkupView.Key(book: book.id, start: ch.start, end: end, revision: documentRevision,
                                    prefix: content.markupCarry[ch.start] ?? "", mixed: book.format == .txt)
        let paper = library.appearance.reading.paper(for: colorScheme)
        let ink = Color(uiColor: paper.ink)
        let mutedInk = Color(uiColor: paper.secondaryInk(increasedContrast: contrast == .increased))
        let settings = activeSettings
        let style: [String: String] = ["size": "\(settings.size)px", "line": String(1.10 + settings.lineSpacing / settings.size),
                     "para": "\(settings.paragraphSpacing)px", "left": "\(settings.leftMargin)px", "right": "\(settings.rightMargin)px",
                     "ink": Self.webColor(paper.ink), "paper": Self.webColor(paper.background),
                     "tracking": "\(settings.tracking ?? 0)px",
                     "accent": Self.webColor(ReaderOverlayPalette.accent(on: paper)),
                     "table-tint": paper.isDark ? "#2a4941" : "#e2efe9",
                     "block": paper == .folioDay ? "#f4f3ed" : "color-mix(in srgb, var(--ink) 5%, var(--paper))",
                     "selection": Self.webColor(ReaderOverlayPalette.selection(on: paper)),
                     "search": Self.webColor(ReaderOverlayPalette.search(on: paper))]
        let projected = book.marks.compactMap { mark -> [Int]? in
            guard mark.kind != .bookmark, markIndex.validIDs.contains(mark.id), mark.offset < end, mark.endOffset > ch.start else { return nil }
            return [max(0, mark.offset - ch.start), min(end, mark.endOffset) - ch.start]
        }
        let hit = searchMatch.flatMap { match -> [Int]? in
            let r = NSIntersectionRange(match, NSRange(location: ch.start, length: end - ch.start))
            return r.length > 0 ? [r.location - ch.start, NSMaxRange(r) - ch.start] : nil
        }
        let exposure = scenePhase == .active && panel == nil && compactPanel == nil && markDraft == nil
            && !richType && !richMenu && !richFailed && !controls && richLink == nil ? richSpan : nil
        return GeometryReader { proxy in
            VStack(spacing: 0) {
                if richFailed {
                    richFailure
                } else {
                    ReaderRunningHeader(book: book.title, detail: ch.displayTitle,
                                        font: .folioSerif(13), ink: mutedInk)
                        .padding(.horizontal, FolioDesign.inset)
                        .padding(.top, max(0, 63 - proxy.safeAreaInsets.top))
                    RichMarkupView(key: key, source: source, offset: pendingRichAnchor ?? position,
                                   style: style, marks: projected, search: hit, command: richCommand, onEvent: handleRichEvent)
                        .id(richGeneration)
                    if positionBeforeJump != nil {
                        // Reserve real layout space here as well, so an excursion
                        // cannot obscure a search hit in the WebKit viewport.
                        let visible = !richType && !richMenu && richLink == nil && bookmarkNotice == nil
                        returnBar(paper: paper)
                            .padding(.vertical, ReaderActionFooter.textGap)
                            .opacity(visible ? 1 : 0)
                            .accessibilityHidden(!visible)
                            .allowsHitTesting(visible)
                    }
                    richFooter(mutedInk: mutedInk)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if richType {
                    let trayHeight = ReaderTypographySheetSizing.contentHeight(
                        availableHeight: proxy.size.height, topInset: proxy.safeAreaInsets.top,
                        bottomInset: proxy.safeAreaInsets.bottom, accessibility: typeSize.isAccessibilitySize)
                    richTypography(height: trayHeight)
                        .frame(height: trayHeight)
                        .transition(reduceMotion ? .identity : .offset(y: 24).combined(with: .opacity))
                } else if !richMenu && richLink == nil && !richFailed, let notice = bookmarkNotice {
                    bookmarkFeedback(notice).padding(.bottom, 58)
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(ink)
        .background(Color(uiColor: paper.background).ignoresSafeArea())
        .task(id: exposure) {
            guard let exposure, exposure.length > 0 else { return }
            do { try await Task.sleep(for: .milliseconds(1200)) } catch { return }
            guard !Task.isCancelled, richSpan == exposure, formatted, scenePhase == .active, panel == nil,
                  compactPanel == nil, markDraft == nil, !controls, richLink == nil, !richMenu, !richType else { return }
            library.recordChapterExposure(.init(start: exposure.location, end: NSMaxRange(exposure)), for: book.id)
        }
    }

    private func richFooter(mutedInk: Color) -> some View {
        HStack(spacing: 0) {
            if let r = richSelection {
                Button("复制") {
                    if let text = readableSelection(r) { UIPasteboard.general.string = text }
                    clearRichSelection()
                }
                Spacer()
                Button("划线") { makeMark(.highlight, range: r); clearRichSelection() }
                Spacer()
                Button("笔记") { makeMark(.note, range: r); clearRichSelection() }
                Spacer()
                Button("取消选区") { clearRichSelection() }
            } else if controls {
                richButton("toc", "目录") { open(.directory) }
                richButton("search", "全文搜索") { open(.search) }
                richButton(bookmarkOnPage == nil ? "mark" : "marked", "切换书签") { toggleBookmark() }
                richButton("notes", "标记列表") { open(.marks) }
                richButton("more", "排版阅读菜单") { controls = false; richMenu = true }
                    .accessibilityIdentifier("rich.menu")
            } else {
                Button { stepRichPage(-1) } label: {
                    Text(book.progress.formatted(.percent.precision(.fractionLength(0))))
                        .font(.folioNumber(13)).frame(minWidth: 44, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .disabled(richTotal == 0)
                .accessibilityLabel("上一页")
                Spacer(minLength: 0)
                Button { richMenu = true } label: {
                    FolioSymbol("more", size: 18, weight: .light)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("排版阅读菜单")
                .accessibilityIdentifier("rich.menu")
                Spacer(minLength: 0)
                Button { controls = true } label: {
                    Text(richTotal > 0 ? "\(richPage)/\(richTotal)" : "排版中…")
                        .font(.folioNumber(13, .semibold)).frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(richTotal > 0 ? "本章第 \(richPage) 页，共 \(richTotal) 页，显示工具栏" : "正在排版")
                .accessibilityIdentifier("rich.pages")
                Button { stepRichPage(1) } label: {
                    FolioSymbol("right", size: 19, weight: .light)
                        .frame(width: 44, height: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .disabled(richTotal == 0)
                .accessibilityLabel("下一页")
            }
        }
        .font(.folio(15, .medium))
        .foregroundStyle(mutedInk)
        .frame(height: 44)
        .padding(.horizontal, FolioDesign.inset)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(FolioQA.isBoard("I1") && richTotal > 0 ? "review.I1" : "rich.footer")
    }

    private func stepRichPage(_ direction: Int) {
        guard formatted, !richFailed, richTotal > 0 else { return }
        richCommand = .init(action: "step", number: direction)
    }

    private var richMenuRows: some View {
        VStack(spacing: 0) {
            richMenuRow("显示原文", "file") { setFormatted(false) }
            richMenuRow("排版阅读", "font") { richType = true }
            richMenuRow("阅读偏好", "settings") { open(.settings) }
            richMenuRow("阅读进度", "progress") { open(.progress) }
            richMenuRow("返回书架", "shelf") { dismiss() }
            if positionBeforeJump != nil {
                richMenuRow("返回跳转前位置", "undo") { returnToPreviousPosition() }
            }
        }
        .padding(.horizontal, FolioDesign.inset)
        .padding(.bottom, 22)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(FolioQA.isBoard("I2") ? "review.I2" : "rich.menu.rows")
    }

    private func richMenuRow(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Button {
                richMenu = false
                action()
            } label: {
                HStack(spacing: 13) {
                    FolioSymbol(icon, size: 22, weight: .light)
                        .foregroundStyle(FolioColors.secondaryInk)
                    Text(title).font(.folio(16))
                    Spacer(minLength: 6)
                    FolioSymbol("right", size: 20, weight: .light)
                        .foregroundStyle(FolioColors.muted)
                }
                .frame(minHeight: 65)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            FolioDivider()
        }
    }

    private var richFailure: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .leading) {
                Text(book.title).font(.folio(18, .semibold))
                    .lineLimit(1).frame(maxWidth: .infinity)
                    .padding(.horizontal, 54)
                    .accessibilityAddTraits(.isHeader)
                Button { dismiss() } label: {
                    FolioSymbol("left", size: 24, weight: .light)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("返回书架")
                .offset(x: -13)
            }
            .offset(y: -6)
            .frame(minHeight: 52)
            FolioDivider()
            ScrollView {
                ViewThatFits(in: .vertical) {
                    richFailureMessage.padding(.top, 126)
                    richFailureMessage.padding(.top, 25)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 12)
            }
        }
        .padding(.horizontal, FolioDesign.inset)
        .foregroundStyle(FolioColors.ink)
        .background(FolioColors.paper.ignoresSafeArea())
    }

    private var richFailureMessage: some View {
        VStack(spacing: 22) {
            FolioSymbol("file", size: 36, weight: .light)
                .foregroundStyle(FolioColors.accent)
                .frame(width: 74, height: 74)
                .background(FolioColors.selection, in: Circle())
                .accessibilityHidden(true)
            Text("排版视图未能打开").font(.folioSerif(22, .semibold)).accessibilityAddTraits(.isHeader)
            Text("原文、阅读进度和批注均已保留。你可以切回原文继续阅读。")
                .font(.folio(15))
                .foregroundStyle(FolioColors.secondaryInk)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 305)
                .fixedSize(horizontal: false, vertical: true)
            Button("显示原文") { setFormatted(false) }
                .buttonStyle(FolioPrimaryButtonStyle()).frame(maxWidth: 192)
                .padding(.top, 14)
                .accessibilityIdentifier(FolioQA.isBoard("I5") ? "review.I5" : "rich.failed.source")
            Button("重试排版") {
                pendingRichAnchor = position
                richGeneration &+= 1
                richFailed = false
            }
            .font(.folio(15, .semibold))
            .foregroundStyle(FolioColors.accent)
            .frame(minHeight: 44)
            .accessibilityIdentifier("rich.failed.retry")
        }
    }

    private static func webColor(_ color: UIColor) -> String {
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        color.getRed(&r,green:&g,blue:&b,alpha:&a)
        return String(format:"#%02x%02x%02x",Int((r*255).rounded()),Int((g*255).rounded()),Int((b*255).rounded()))
    }
    private func richButton(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            FolioSymbol(icon, size: 22, weight: .light)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }
    private func clearRichSelection() { richSelection=nil;richCommand = .init(action:"clear",number:0) }
    private func handleRichEvent(_ e: RichMarkupView.Event) {
        guard formatted else { return }
        switch e {
        case .page(let p,let total,let r):
            guard scenePhase == .active, r.location >= 0, NSMaxRange(r) <= source.length else { return }
            richPage=p; richTotal=total; richSpan=r
            // Keep an exact search/mark destination while it is on this page; ordinary turns
            // checkpoint the first visible canonical character of the new page.
            if let target=pendingRichAnchor, (NSLocationInRange(target,r) || target == NSMaxRange(r)) { persist(target) }
            else if !NSLocationInRange(position,r) { persist(ReadingProgress(source:source).aligned(r.location)) }
            pendingRichAnchor=nil
        case .selection(let r):
            richSelection=r.flatMap { span in
                guard span.length>0, span.location>=0, NSMaxRange(span)<=source.length else { return nil }
                return source.rangeOfComposedCharacterSequences(for:span)
            }
        case .chapter(let direction):
            let next=chapterIndex+direction; guard document.chapters.indices.contains(next) else { return }
            let at=direction>0 ? document.chapters[next].start : max(document.chapters[next].start,document.chapters[chapterIndex].start-1)
            move(to:at,history:.keep)
        case .chrome:
            if richSelection == nil {
                if richType { richType = false }
                else { controls.toggle() }
            }
        case .link(let url): richLink=url
        case .failed: richFailed=true
        }
    }

    private func richTypography(height: CGFloat) -> some View {
        // Compress spacing, not targets or instructions, on short displays.
        // The live preview keeps its 40% tray even on an iPhone SE.
        let compact = height < 300 && !typeSize.isAccessibilitySize
        return ReaderInlineTray(title: "排版阅读", closeTitle: "完成", closeLabel: nil, close: { richType = false }, fill: true) {
            VStack(spacing: compact ? 3 : 12) {
                richSlider("字号", keyPath: \.size, range: ReadingSettings.sizeRange,
                           step: ReadingSettings.sizeStep)
                richSlider("段落间距", keyPath: \.paragraphSpacing, range: ReadingSettings.paragraphSpacingRange,
                           step: ReadingSettings.paragraphSpacingStep)
                Text("上下滑动连续阅读，左右滑动或轻点页脚翻页。宽表格、代码和公式可单独横向滑动。")
                    .font(.folio(14)).foregroundStyle(FolioColors.secondaryInk)
                    .lineSpacing(compact ? 0 : 4)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("rich.gestures")
                if book.format == .md && document.markupSource == nil {
                    Text("旧版导入时已简化部分格式。要恢复原件的排版，请重新导入并选择保留两本；旧书的批注会留在原版。")
                        .font(.folio(13)).foregroundStyle(FolioColors.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button("显示原文") { setFormatted(false) }
                    .font(.folio(15, .semibold))
                    .foregroundStyle(FolioColors.accent)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 15)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, compact ? 1 : 18)
        }
        .accessibilityIdentifier(FolioQA.isBoard("M1") ? "review.M1" : "rich.typography")
    }

    private func richSlider(_ title: String, keyPath: WritableKeyPath<ReadingSettings, Double>,
                            range: ClosedRange<Double>, step: Double) -> some View {
        let value = Binding(get: { activeSettings[keyPath: keyPath] }, set: { number in
            var update = activeSettings
            update[keyPath: keyPath] = number
            library.setTypography(update, for: book.id)
        })
        let label = value.wrappedValue.formatted(.number.precision(.fractionLength(0...2))) + " pt"
        return HStack(spacing: 12) {
            Text(title).font(.folio(15)).frame(minWidth: 80, alignment: .leading)
            SettingsMetricSlider(title: title, value: value, bounds: range, step: step,
                                 valueDescription: label, commit: {})
            Text(label).font(.folioNumber(14, .medium)).foregroundStyle(FolioColors.accent)
                .frame(minWidth: 55, alignment: .trailing)
        }
        .frame(minHeight: 47)
    }

    #if DEBUG && targetEnvironment(simulator)
    /// Page IDs survive safe-area changes, but an in-flight pull must not.
    /// Drive the reader's real touch state machine after the active layout
    /// settles, and let a changed layout cancel and restart this test input.
    /// The separate gesture UI test drives and releases a physical XCUITest drag.
    private func holdReviewBookmarkPull(after layout: LayoutRequest) async {
        guard layout.active, !layout.editing, layout.navigation == nil else { return }
        do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
        let geometry = layout.geometry
        guard !Task.isCancelled, scenePhase == .active, navigation == nil, failedLayout == nil,
              currentPage?.layout.geometry == geometry, pagingTouch == nil else { return }
        let origin = CGPoint(x: geometry.width * 0.48, y: geometry.height * 0.34)
        let delta = bookmarkPullThreshold + 10
        let now = ProcessInfo.processInfo.systemUptime
        let down = ReadingTouch(phase: .began, location: origin, translation: .zero, time: now - 0.18, history: [])
        let moved = ReadingTouch(phase: .moved, location: CGPoint(x: origin.x, y: origin.y + delta),
                                 translation: CGSize(width: 0, height: delta), time: now, history: [])
        updatePagingTouch(down, geometry: geometry, preview: false)
        updatePagingTouch(moved, geometry: geometry, preview: false)
    }

    /// Opens the same panels and editing transitions used by live interactions, but only when
    /// the isolated visual-suite launch explicitly selects a reference board.
    private func applyReviewRouteIfReady() {
        guard !appliedReviewRoute, let board = FolioQA.board,
              formatted ? richTotal > 0 : (currentPage != nil) else { return }
        appliedReviewRoute = true
        switch board {
        case "A3": controls = true
        case "A4", "D1", "E1", "E2", "E3", "E4", "E5", "E6", "L3", "L6", "M4": open(.directory)
        case "D2", "K2": open(.search)
        case "D3":
            if let span = reviewQuoteRange() {
                searchMatch = span
                positionBeforeJump = book.returnPosition ?? document.chapters[max(0, chapterIndex - 1)].start
            }
        case "D4": open(.progress)
        case "D5":
            // Only actual marks in this real TextKit page can substantiate D5.
            if bookmarksOnPage.count >= 2 { openPageBookmarks() }
        case "F1":
            if let span = reviewQuoteRange() {
                selectionSnapshot = span
                heldReviewSelection = span
                selectionEpoch &+= 1
            }
        case "F2":
            if let span = reviewQuoteRange() { beginCross(span) }
        case "F3":
            if let span = reviewQuoteRange() {
                selectionSnapshot = span
                prepareSplit(at: span.location)
                chapterName = "第十三章　渡口的约定"
            }
        case "F4", "F5", "K3", "K6", "L4", "M5": open(.marks)
        case "F6", "J6", "K4":
            if let note = book.marks.first(where: { $0.id == FolioReviewFixtures.noteID && $0.kind == .note })
                ?? markIndex.rows.first(where: { $0.mark.kind == .note })?.mark
                ?? book.marks.first(where: { $0.kind == .note }) {
                markDraft = MarkDraft(mark: note, existing: true)
            }
        case "A5", "G1", "G2", "G3", "G4", "J3", "L1", "M2": openTypography()
        case "H2": open(.settings)
        case "I2": richMenu = true
        case "I4":
            // Test the exact confirmation reached by a real link event; never navigate externally.
            if let link = URL(string: "https://example.org") { handleRichEvent(.link(link)) }
        case "I5": handleRichEvent(.failed)
        case "L5":
            if let span = reviewQuoteRange(), let page = currentPage, page.layout.pages.indices.contains(page.index + 1) {
                beginCross(span)
                reviewCrossAnchorPage = page.id
            }
        case "M1": richType = true
        case "M3": if bookmarkOnPage == nil { toggleBookmark() }
        case "M6":
            let jump = Navigation(target: .position(position))
            reviewDelayedLayout = jump.id
            navigation = jump
        default: break
        }
    }

    private func reviewQuoteRange() -> NSRange? {
        guard let page = currentPage else { return nil }
        let range = page.layout.sourceRange(of: page.index)
        let found = source.range(of: "「起风的时候，去渡口等我。」", options: [.literal], range: range)
        if found.location != NSNotFound { return found }
        guard range.length > 12 else { return range.length > 0 ? range : nil }
        return source.rangeOfComposedCharacterSequences(for: NSRange(location: range.location + range.length / 3, length: 10))
    }
    #endif
}

/// Pinned actions live above progress and the chapter page number. When a
/// book has neither source mode nor an excursion, pagination stays unchanged.
enum ReaderActionFooter {
    struct Measurement: Equatable, Sendable {
        let width: CGFloat
        let scale: CGFloat
        let height: CGFloat

        func height(for width: CGFloat, scale: CGFloat) -> CGFloat? {
            self.width == width && self.scale == scale && height > 0 ? height : nil
        }
    }

    static let returnOffset: CGFloat = 48
    static let bottomOffset: CGFloat = 56
    static let textGap: CGFloat = 8
    private static let ordinaryFooter: CGFloat = 55

    static func reserve(format: BookFormat, buttonHeight: CGFloat?, returnHeight: CGFloat? = nil) -> CGFloat {
        let source = format == .md ? bottomOffset + (buttonHeight ?? 52) + textGap : ordinaryFooter
        let excursion = returnHeight.map { returnOffset + $0 + textGap } ?? ordinaryFooter
        return max(source, excursion)
    }
}

private extension View {
    func measureFooter(height: Binding<ReaderActionFooter.Measurement?>, width: CGFloat, scale: CGFloat) -> some View {
        hidden()
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .onGeometryChange(for: ReaderActionFooter.Measurement.self) { proxy in
                ReaderActionFooter.Measurement(width: width, scale: scale, height: ceil(proxy.size.height))
            } action: { measurement in
                if measurement.height > 0 { height.wrappedValue = measurement }
            }
    }
}

struct MarkdownSourceSwitchControl: View {
    let action: () -> Void

    var body: some View {
        Button("显示 Markdown 排版", action: action)
            .buttonStyle(FolioPrimaryButtonStyle())
            .frame(maxWidth: 248)
            .padding(.horizontal, FolioDesign.inset)
            .fixedSize(horizontal: false, vertical: true)
    }
}

enum ReaderTypographySheetSizing {
    static func contentHeight(availableHeight: CGFloat, topInset: CGFloat, bottomInset: CGFloat,
                              accessibility: Bool) -> CGFloat {
        let screenHeight = availableHeight + topInset + bottomInset
        let fraction: CGFloat = accessibility ? 0.52 : 0.40
        // Count the colored strip below the safe-area edge in the sheet's visual footprint.
        return min(availableHeight, max(0, screenHeight * fraction - bottomInset))
    }
}

private enum ReaderDockSymbol: View {
    case contents, search, typography, marks, progress

    var title: String {
        switch self {
        case .contents: return "目录"
        case .search: return "搜索"
        case .typography: return "排版"
        case .marks: return "书签、划线与笔记"
        case .progress: return "进度"
        }
    }

    private var name: String {
        switch self {
        case .contents: return "toc"
        case .search: return "search"
        case .typography: return "font"
        case .marks: return "mark"
        case .progress: return "progress"
        }
    }

    var body: some View {
        FolioSymbol(name, size: 27, weight: .regular)
    }
}
