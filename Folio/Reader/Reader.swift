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
        case split(Int), rename(Int), merge(Int)
        var title: String {
            switch self {
            case .split: return "在此分章"
            case .rename: return "修改章节标题"
            case .merge: return "并入上一章"
            }
        }
    }

    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .caption) private var footerType: CGFloat = 12
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("folio.pageTurnStyle") private var turnStyle = PageTurnStyle.defaultStyle
    @AppStorage("folio.pageTapZone") private var tapZone = PageTapZone.edges
    @AppStorage("folio.pageTurnHaptics") private var turnHaptics = false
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
    @State private var crossPageSelection: CrossPageSelection?
    @State private var bookmarkPull: CGFloat = 0
    @State private var formatted = false
    @State private var richPage = 0
    @State private var richTotal = 0
    @State private var richSpan: NSRange?
    @State private var richSelection: NSRange?
    @State private var richCommand: RichMarkupView.Command?
    @State private var richFailed = false
    @State private var richType = false
    @State private var richLink: URL?
    @State private var pendingRichAnchor: Int?
    @Environment(\.openURL) private var openExternal
    @Environment(\.folioOptions) private var richOptions
    @State private var panel: Panel?
    @State private var focusedBookmarks: Set<UUID>?
    @State private var markDraft: MarkDraft?
    @State private var chapterEdit: ChapterEdit?
    @State private var chapterName = ""
    @State private var pendingNote: ReadingMark?
    @State private var typographyOpen = false
    @State private var typographyDraft = ReadingSettings()
    @State private var typographyPreview: Pagination?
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
    private let toolbarHeight: CGFloat = 50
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

    var body: some View {
        Group { if formatted { richViewport } else { nativeViewport } }
        .sheet(isPresented: $richType) { richTypography }
        .alert("打开外部链接？", isPresented: Binding(get: { richLink != nil }, set: { if !$0 { richLink = nil } }), presenting: richLink) { url in
            Button("在浏览器中打开") { openExternal(url) }; Button("取消", role: .cancel) {}
        } message: { url in Text(url.absoluteString) }
        .onAppear {
            if !didIndexMarks {
                markIndex = MarkIndex(marks: book.marks, document: document, source: source)
                didIndexMarks = true
            }
        }
        .folioInterfaceAppearance(library.appearance.interface)
        .task(id: searchMatch) {
            guard let match = searchMatch else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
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
        .fileImporter(isPresented: $importingFont, allowedContentTypes: [
            UTType(filenameExtension: "ttf") ?? .font,
            UTType(filenameExtension: "otf") ?? .font
        ], onCompletion: importReadingFont)
        .onChange(of: library.fonts) { old, new in
            if old.contains(where: { !new.contains($0) }) { paginationCache.purgeLayouts() }
            if typographyOpen { typographyDraft = library.typographyWithAvailableFont(typographyDraft) }
        }
        .sheet(isPresented: $managingFonts) {
            NavigationStack {
                ImportedFontsPanel()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { managingFonts = false }.accessibilityIdentifier("fonts.manage.done")
                        }
                    }
            }
            .folioOptionHost()
        }
        .sheet(item: $panel, onDismiss: {
            if let pendingNote {
                markDraft = MarkDraft(mark: pendingNote, existing: true)
                self.pendingNote = nil
            }
        }) { panel in
            panelContent(panel)
                .folioOptionHost()
        }
        .sheet(item: $markDraft) { draft in
            NoteEditor(mark: draft.mark) { saveMark($0, updating: draft.existing) }
                .folioOptionHost()
        }
        .alert(chapterEdit?.title ?? "章节", isPresented: Binding(
            get: { chapterEdit != nil }, set: { if !$0 { chapterEdit = nil } }
        )) {
            if case .merge? = chapterEdit {
                Button("合并") { applyChapterEdit() }
            } else {
                TextField("章节标题", text: $chapterName)
                Button("保存") { applyChapterEdit() }
            }
            Button("取消", role: .cancel) { chapterEdit = nil }
        } message: {
            if case .merge? = chapterEdit { Text("合并会将本章正文接到上一章末尾。") }
        }
        .folioErrors(library)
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
            let geometry = PageGeometry(width: proxy.size.width, height: proxy.size.height,
                                        topInset: proxy.safeAreaInsets.top, bottomInset: proxy.safeAreaInsets.bottom,
                                        settings: settings, footerSpace: 55, editorialFaces: library.editorialFaces)
            let layout = LayoutRequest(geometry: geometry, editing: editingTypography, navigation: navigation,
                                       attempt: layoutAttempt, documentRevision: documentRevision, active: scenePhase == .active)
            let preload = preloadRequest(geometry: geometry, editing: editingTypography)
            let chapterExposure = settledChapterExposure(geometry: geometry)

            readingViewport(geometry: geometry, paper: paper, editing: editingTypography)
                .frame(height: geometry.height)
                .background(Color(uiColor: paper.background))
                .clipped()
                .overlay(alignment: .top) {
                    if (controls || pagination == nil) && !editingTypography { topBar.transition(.opacity) }
                }
                .overlay(alignment: .topTrailing) { bookmarkPullIndicator }
                .overlay {
                    if pagination == nil && failedLayout == nil { ProgressView().accessibilityLabel("正在排版") }
                }
                .overlay(alignment: .bottom) {
                    if let failedLayout, !editingTypography {
                        layoutRetryBar(failedLayout)
                    } else if crossPageSelection != nil {
                        crossPageBar
                    } else if let snapshot = selectionSnapshot, !editingTypography, panel == nil, markDraft == nil {
                        selectionActions(snapshot)
                    } else if editingTypography {
                        typographyPanel
                            .frame(height: panelHeight)
                            .transition(reduceMotion ? .identity : .offset(y: 24).combined(with: .opacity))
                    } else if controls {
                        bottomBar
                    }
                }
                .background(Color(uiColor: paper.background).ignoresSafeArea())
                .task(id: layout) { await updateLayout(layout) }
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
            let selectedRange = crossPageSelection.map { NSIntersectionRange($0.range, range) }
                .flatMap { $0.length > 0 ? $0 : nil }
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
                pageFooter(currentPage.layout, index: currentPage.index, paper: paper,
                           waiting: navigation != nil || currentPage.layout.geometry != geometry)
            }
        }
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
            if index == 0 && chapter.opensPage {
                chapterHeader(chapter, geometry: geometry, opening: pagination.opening)
                    .overlay(alignment: .bottomLeading) {
                        if let searchMatch, NSIntersectionRange(searchMatch, NSRange(location: chapter.start,
                            length: chapter.bodyStart - chapter.start)).length > 0 {
                            Rectangle().fill(Color(uiColor: paper.ink)).frame(height: 1).accessibilityHidden(true)
                        }
                    }
                    .frame(width: geometry.bodyWidth, alignment: .leading)
                    .offset(x: geometry.leftMargin, y: pagination.opening.headerY)
                    .accessibilityAddTraits(.isHeader)
            } else if showsCaption {
                Text(chapter.displayTitle)
                    .font(Font(geometry.runningTitleFont))
                    .lineLimit(1)
                    .frame(width: geometry.bodyWidth, alignment: .leading)
                    .foregroundStyle(Color(uiColor: paper.secondaryInk(increasedContrast: contrast == .increased)))
                    .offset(x: geometry.leftMargin, y: geometry.runningHeaderTop)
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
                         crossPageSelection?.endpoint = pagination.sourceSelection(on: index, range: range)
                     },
                     selectionChanged: { selected in
                         if isActive(), crossPageSelection == nil {
                             selection = selected != nil
                             if let selected, selected.location >= 0, selected.location < pagination.pages[index].length,
                                selected.length <= pagination.pages[index].length - selected.location {
                                 pagingTouch?.ownedByTextSelection = true
                                 // Only an intentional hold installs the persistent bar.
                                 if selectionSnapshot != nil {
                                     selectionSnapshot = pagination.sourceSelection(on: index, range: selected)
                                 }
                             }
                         }
                     }, captureStart: { local in
                         guard isActive(), navigation == nil, landingPage == nil, crossPageSelection == nil else { return }
                         pagingTouch?.ownedByTextSelection = true
                         selectionSnapshot = pagination.sourceSelection(on: index, range: local)
                         controls = false
                     })
                .frame(width: bodySize.width, height: bodySize.height)
                .offset(x: geometry.leftMargin, y: bodyTop)
        }
        .foregroundStyle(Color(uiColor: paper.ink))
        .accessibilityAction(named: Text("下一页")) { if isActive() { turn(1) } }
        .accessibilityAction(named: Text("上一页")) { if isActive() { turn(-1) } }
    }

    private func pageFooter(_ pagination: Pagination, index: Int, paper: ReadingSettings.Paper, waiting: Bool) -> some View {
        let progress = book.progress.formatted(.percent.precision(.fractionLength(0)))
        return HStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(progress)
                    .accessibilityLabel("全书进度 \(progress)")
                    .accessibilityIdentifier("reader.progress")
                    .fixedSize()
                if bookmarkOnPage != nil {
                    Button(action: toggleBookmark) {
                        Image(systemName: "bookmark.fill").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(bookmarksOnPage.count > 1 ? "管理本页书签" : "移除本页书签")
                    .accessibilityIdentifier("reader.pageBookmark")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if waiting {
                ReaderLayoutWait()
            } else if positionBeforeJump != nil {
                returnBar(paper: paper)
            }
            Text("\(index + 1) / \(pagination.pages.count)")
                .accessibilityLabel("本章第 \(index + 1) 页，共 \(pagination.pages.count) 页")
                .accessibilityValue("\(index + 1) / \(pagination.pages.count)")
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityIdentifier("reader.chapterPage")
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: min(18, footerType)).monospacedDigit())
        .foregroundStyle(Color(uiColor: paper.secondaryInk(increasedContrast: contrast == .increased)))
        // Footer anchors never change when a bookmark or return action appears.
        .padding(.leading, pagination.geometry.leftMargin)
        .padding(.trailing, pagination.geometry.rightMargin)
        .frame(height: 44)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private func chapterHeader(_ chapter: Chapter, geometry: PageGeometry, opening: PageGeometry.Opening) -> some View {
        VStack(alignment: .leading, spacing: opening.gap) {
            if !chapter.number.isEmpty {
                Text(chapter.number).font(Font(geometry.numberFont)).lineLimit(1)
            }
            if !chapter.openingTitle.isEmpty {
                Text(chapter.openingTitle)
                    .font(Font(geometry.titleFont))
                    .lineSpacing(ReaderChapterTypography.titleLineSpacing)
                    .lineLimit(opening.titleLines)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chapter.displayTitle)
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: {
                Label("书架", systemImage: "chevron.left").labelStyle(.titleAndIcon).font(.system(size: 15, weight: .medium))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            Text(book.title)
                .font(.system(size: 14))
                .foregroundStyle(FolioColors.ink)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            if book.format != .epub {
                Button { setFormatted(true) } label: { FolioIcon("textformat") }
                    .accessibilityLabel("显示 Markdown 排版").accessibilityIdentifier("rich.enable")
            }
            Button { open(.settings) } label: { FolioIcon("gearshape") }
                .accessibilityLabel("阅读偏好")
            Button(action: toggleBookmark) {
                FolioIcon(bookmarkOnPage == nil ? "bookmark" : "bookmark.fill")
            }
            .accessibilityLabel(bookmarkOnPage == nil ? "添加书签" : (bookmarksOnPage.count > 1 ? "管理本页书签" : "移除书签"))
            .disabled(pagination == nil)
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(FolioColors.paper)
        .overlay(alignment: .bottom) { ReaderChromeRule() }
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            dockButton(.contents) { open(.directory) }
            dockButton(.search) { open(.search) }
            dockButton(.typography) {
                cancelTransientPaging()
                withAnimation(typographyAnimation) {
                    typographyDraft = activeSettings
                    typographyOpen = true
                    selection = false
                }
            }
            dockButton(.marks) { open(.marks) }
            dockButton(.progress) { open(.progress) }
        }
        .foregroundStyle(FolioColors.ink)
        .padding(.horizontal, 17)
        .frame(height: toolbarHeight)
        .background(FolioColors.paper.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { ReaderChromeRule() }
    }

    private func dockButton(_ icon: ReaderDockSymbol, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            icon
                .accessibilityHidden(true)
                .frame(maxWidth: .infinity, minHeight: FolioDesign.tapTarget)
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

    private func clearCapturedSelection() {
        selectionSnapshot = nil
        selection = false
        selectionEpoch &+= 1
    }

    private func beginCross(_ span: NSRange) {
        guard span.length > 0 else { return }
        clearCapturedSelection()
        controls = false
        crossPageSelection = CrossPageSelection(anchor: span)
    }

    private func selectionActions(_ span: NSRange) -> some View {
        HStack(spacing: 4) {
            crossAction("划线", id: "start.highlight") { clearCapturedSelection(); makeMark(.highlight, range: span) }
            crossAction("笔记", id: "start.note") { clearCapturedSelection(); makeMark(.note, range: span) }
            crossAction("跨页选择", id: "start.extend") { beginCross(span) }
            Button { clearCapturedSelection() } label: { FolioIcon("xmark") }.accessibilityLabel("取消选区")
        }
        .buttonStyle(.plain).foregroundStyle(FolioColors.ink)
        .padding(.horizontal, 12)
        .background(FolioColors.paper.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { ReaderChromeRule() }
    }

    private var crossPageBar: some View {
        VStack(spacing: 0) {
            if let pick = crossPageSelection {
                let start = endpointLabel(pick.anchor)
                let end = pick.endpoint.map(endpointLabel)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(end.map { "起点 " + start + "　终点 " + $0 } ?? ("起点 " + start + "　翻页后长按终点"))
                        .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("cross.status")
                    if let pagination {
                        let label = "\(pageIndex + 1) / \(pagination.pages.count)"
                        Text(label).monospacedDigit().fixedSize()
                            .accessibilityLabel("选区所在页").accessibilityValue(label)
                            .accessibilityIdentifier("cross.chapterPage")
                    }
                }
                .font(.caption).padding(.horizontal, 14).padding(.top, 6)
                HStack(spacing: 0) {
                    Button { turn(-1) } label: { FolioIcon("chevron.left") }
                        .accessibilityLabel("选择上一页").disabled(pageIndex == 0 && chapterIndex == 0)
                    if pick.endpoint != nil {
                        crossAction("划线", id: "highlight") { finishCrossMark(.highlight) }
                        crossAction("笔记", id: "note") { finishCrossMark(.note) }
                        crossAction("复制", id: "copy", action: copyAcrossPages)
                    } else {
                        Spacer()
                        Text("选择终点").font(.subheadline)
                        Spacer()
                    }
                    Button { turn(1) } label: { FolioIcon("chevron.right") }
                        .accessibilityLabel("选择下一页")
                        .disabled(pagination?.isComplete == true && pageIndex + 1 == pagination?.pages.count &&
                                  chapterIndex + 1 == document.chapters.count)
                    Button { crossPageSelection = nil } label: { FolioIcon("xmark") }
                        .accessibilityLabel("取消跨页选择")
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(FolioColors.ink)
        .padding(.horizontal, 6)
        .background(FolioColors.paper.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { ReaderChromeRule() }
    }

    private func endpointLabel(_ range: NSRange) -> String {
        let index = document.index(containing: range.location)
        let chapter = document.chapters[index].displayTitle
        guard range.location >= 0, range.location < source.length, range.length > 0 else { return chapter }
        let count = min(8, range.length, source.length - range.location)
        let preview = source.rangeOfComposedCharacterSequences(for: NSRange(location: range.location, length: count))
        let sample = source.substring(with: preview).trimmingCharacters(in: .whitespacesAndNewlines)
        return sample.isEmpty ? chapter : "「" + sample + "」"
    }

    private func crossAction(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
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
        HStack(spacing: 0) {
            Button(action: returnToPreviousPosition) {
                Label("返回正在读", systemImage: "arrow.uturn.backward")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.leading, 12)
                    .padding(.trailing, 3)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .disabled(navigation?.history == .clear)
            Button(action: dismissReturnPoint) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("关闭返回按钮")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(uiColor: paper.ink))
        .background(Color(uiColor: paper.selection), in: Capsule())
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
            Label(multiple ? (ready ? "松手管理本页书签" : "下拉管理本页书签") : instruction, systemImage: existing ? "bookmark.slash" : (ready ? "bookmark.fill" : "bookmark"))
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .foregroundStyle(FolioColors.ink)
                .background(FolioColors.paper, in: Capsule())
                .overlay { Capsule().strokeBorder(FolioColors.rule) }
                .opacity(min(1, bookmarkPull / 28))
                .offset(y: reduceMotion ? 0 : min(bookmarkPull * 0.32, 23) - 8)
                .padding(.trailing, 18)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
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
        if typographyOpen { closeTypography() }
        if selectionSnapshot != nil { clearCapturedSelection() }
        searchMatch = nil
        panel = target
    }

    private func importReadingFont(_ result: Result<URL, Error>) {
        do {
            let face = try library.importFont(result.get())
            guard EditorialFaces.Role(rawValue: face.name) == nil else { return }
            var update = activeSettings
            update.fontName = face.name
            typographyDraft = update
            saveTypography()
        } catch {
            if (error as NSError).code != NSUserCancelledError { library.error = error.localizedDescription }
        }
    }

    // Only an actual foreground page at rest can count toward read coverage.
    // Navigation, previews, transient swipes, or a panel hiding the page do not count.
    private func settledChapterExposure(geometry: PageGeometry) -> ChapterReadCoverage.Span? {
        guard scenePhase == .active, !typographyOpen, typographyPreview == nil, panel == nil,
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
            DirectoryPanel(chapters: document.chapters, current: chapterIndex, revision: documentRevision,
                           coverage: library.book(book.id)?.chapterReadCoverage, sourceLength: source.length,
                           editable: book.format != .epub,
                           rescanText: book.format == .txt ? document.text : nil,
                           go: goToChapter, rename: renameChapter, merge: mergeChapter,
                           update: { chapters in
                               var edited = document
                               edited.chapters = chapters
                               try updateDirectory(edited, at: position)
                           })
        case .marks:
            MarksPanel(index: markIndex, focusedBookmarks: $focusedBookmarks, jump: jump,
                       edit: { mark in pendingNote = mark; self.panel = nil },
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
            SettingsPanel(fromReader: true)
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
            bookmarkPull = min(100, max(0, y))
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
        panel == nil && markDraft == nil && chapterEdit == nil && !importingFont && !managingFonts &&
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

    private func toggleBookmark() {
        // Reflow may bring several distinct bookmarks onto the same physical page.
        // Never remove whichever happens to be first in the inventory.
        if bookmarksOnPage.count > 1 {
            open(.marks)
            focusedBookmarks = Set(bookmarksOnPage.map(\.id))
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

    private func renameChapter(_ index: Int) {
        panel = nil
        chapterName = document.chapters[index].displayTitle
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { chapterEdit = .rename(index) }
    }

    private func mergeChapter(_ index: Int) {
        panel = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { chapterEdit = .merge(index) }
    }

    private func applyChapterEdit() {
        guard let chapterEdit else { return }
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
            case .rename(let index):
                guard edited.chapters.indices.contains(index), !name.isEmpty else { return }
                let parts = TextImport.heading(name) ?? ("", name)
                edited.chapters[index].number = parts.0
                edited.chapters[index].title = parts.1
                edited.chapters[index].opensPage = true
            case .merge(let index):
                guard index > 0, edited.chapters.indices.contains(index) else { return }
                edited.chapters.remove(at: index)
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
        formatted = value; controls = false
        if !value { resetPaging(); navigation = Navigation(target: .position(position)) }
    }

    private var richViewport: some View {
        let ch = document.chapters[chapterIndex]
        let end = chapterIndex + 1 < document.chapters.count ? document.chapters[chapterIndex+1].start : source.length
        let key = RichMarkupView.Key(book:book.id,start:ch.start,end:end,revision:documentRevision,prefix:content.markupCarry[ch.start] ?? "",mixed:book.format == .txt)
        let paper = library.appearance.reading.paper(for:colorScheme)
        let settings = activeSettings
        let style = ["size":"\(settings.size)px", "line":String(1.25 + settings.lineSpacing/settings.size),
                     "para":"\(settings.paragraphSpacing)px", "left":"\(settings.leftMargin)px", "right":"\(settings.rightMargin)px",
                     "ink":Self.webColor(paper.ink), "paper":Self.webColor(paper.background), "tracking":"\(settings.tracking ?? 0)px"]
        let projected = book.marks.compactMap { mark -> [Int]? in
            guard mark.kind != .bookmark, markIndex.validIDs.contains(mark.id), mark.offset < end, mark.endOffset > ch.start else { return nil }
            return [max(0,mark.offset-ch.start),min(end,mark.endOffset)-ch.start]
        }
        let hit = searchMatch.flatMap { match -> [Int]? in
            let r=NSIntersectionRange(match,NSRange(location:ch.start,length:end-ch.start))
            return r.length>0 ? [r.location-ch.start,NSMaxRange(r)-ch.start] : nil
        }
        let exposure = scenePhase == .active && panel == nil && markDraft == nil && !richType && !richFailed && !controls && richLink == nil ? richSpan : nil
        return VStack(spacing:0) {
            HStack {
                Button { dismiss() } label: { Image(systemName:"chevron.left").frame(width:44,height:44) }
                    .accessibilityLabel("返回书架")
                Text(ch.opensPage ? ch.displayTitle : book.title).font(.subheadline).lineLimit(1).frame(maxWidth:.infinity)
                Button {
                    controls = true
                    var choices = [
                        FolioChoice(title:"显示原文",icon:"doc.plaintext") { setFormatted(false) },
                        FolioChoice(title:"阅读排版",icon:"textformat.size") { richType=true },
                        FolioChoice(title:"阅读进度",icon:"chart.bar") { open(.progress) },
                        FolioChoice(title:"阅读偏好",icon:"gearshape") { open(.settings) }
                    ]
                    if positionBeforeJump != nil { choices.append(FolioChoice(title:"返回跳转前位置",icon:"arrow.uturn.backward") { returnToPreviousPosition() }) }
                    richOptions(title:"排版阅读",choices:choices)
                } label: { Image(systemName:"ellipsis.circle").frame(width:44,height:44) }
                    .accessibilityLabel("排版阅读菜单").accessibilityIdentifier("rich.menu")
            }.padding(.horizontal,8)
            Divider()
            if richFailed {
                ContentUnavailableView { Label("排版视图未能打开", systemImage:"doc.text") }
                    description: { Text("原文、进度和批注均保留，可以继续阅读。") }
                    actions: { Button("显示原文") { setFormatted(false) } }
            } else {
                RichMarkupView(key:key,source:source,offset:pendingRichAnchor ?? position,style:style,marks:projected,
                               search:hit,command:richCommand,onEvent:handleRichEvent)
            }
            Divider()
            HStack(spacing:6) {
                if let r=richSelection {
                    Button("划线") { makeMark(.highlight,range:r); clearRichSelection() }
                    Button("笔记") { makeMark(.note,range:r); clearRichSelection() }
                    Spacer()
                    Button("取消选区") { clearRichSelection() }
                } else if controls {
                    richButton("list.bullet","目录") { open(.directory) }
                    richButton("magnifyingglass","全文搜索") { open(.search) }
                    richButton(bookmarkOnPage == nil ? "bookmark" : "bookmark.fill","切换书签") { toggleBookmark() }
                    richButton("bookmark.square","标记列表") { open(.marks) }
                    richButton("textformat.size","阅读排版") { richType = true }
                } else {
                    richButton("chevron.backward","上一页") { richCommand = .init(action:"step",number:-1) }
                    Button { controls.toggle() } label: {
                        Text(richTotal>0 ? "\(richPage) / \(richTotal)" : "排版中…").font(.caption.monospacedDigit())
                            .frame(maxWidth:.infinity,minHeight:44)
                    }.accessibilityLabel(richTotal>0 ? "本章第 \(richPage) 页，共 \(richTotal) 页，显示工具栏" : "正在排版")
                        .accessibilityIdentifier("rich.pages")
                    richButton("chevron.forward","下一页") { richCommand = .init(action:"step",number:1) }
                }
            }.font(.callout).padding(.horizontal,12).frame(height:44)
        }
        .buttonStyle(.plain).foregroundStyle(Color(uiColor:paper.ink)).background(Color(uiColor:paper.background))
        .task(id:exposure) {
            guard let exposure, exposure.length>0 else { return }
            do { try await Task.sleep(for:.milliseconds(1200)) } catch { return }
            guard !Task.isCancelled, richSpan == exposure, formatted, scenePhase == .active, panel == nil,
                  markDraft == nil, !controls, richLink == nil, !richType else { return }
            library.recordChapterExposure(.init(start:exposure.location,end:NSMaxRange(exposure)),for:book.id)
        }
    }
    private static func webColor(_ color: UIColor) -> String {
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        color.getRed(&r,green:&g,blue:&b,alpha:&a)
        return String(format:"#%02x%02x%02x",Int((r*255).rounded()),Int((g*255).rounded()),Int((b*255).rounded()))
    }
    private func richButton(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action:action) { Image(systemName:icon).frame(maxWidth:.infinity,minHeight:44) }.accessibilityLabel(label)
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
        case .chrome: if richSelection == nil { controls.toggle() }
        case .link(let url): richLink=url
        case .failed: richFailed=true
        }
    }
    private var richTypography: some View {
        NavigationStack {
            Form {
                Section("排版阅读") {
                    Stepper("字号：\(Int(activeSettings.size))",value:Binding(get:{activeSettings.size},set:{ n in
                        var s=activeSettings;s.size=n;library.setTypography(s,for:book.id)
                    }),in:ReadingSettings.sizeRange,step:1)
                    Stepper("段落间距：\(Int(activeSettings.paragraphSpacing))",value:Binding(get:{activeSettings.paragraphSpacing},set:{ n in
                        var s=activeSettings;s.paragraphSpacing=n;library.setTypography(s,for:book.id)
                    }),in:ReadingSettings.paragraphSpacingRange,step:1)
                }
                Section {
                    Text("上下滑动连续阅读，左右滑动或点页脚翻页。宽表格、代码和公式可横向滑动。长按选字后可划线或写笔记。")
                    if book.format == .md && document.markupSource == nil {
                        Text("旧版导入时已简化部分格式。要恢复原件的排版，请重新导入并选择保留两本；旧书的批注会留在原版。")
                    }
                    Text("“显示原文”保留完整的原文分页、字体与跨页选字工具。")
                }
            }.navigationTitle("排版阅读").toolbar { Button("完成") { richType=false } }
        }.folioOptionHost()
    }


}

/// Only slow foreground transitions earn a status; preserve the previously readable page.
private struct ReaderLayoutWait: View {
    @State private var visible = false
    var body: some View {
        ZStack {
            if visible {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text("正在排版").font(.caption2)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("正在排版")
            }
        }
        .frame(width: 76, height: 32)
        .allowsHitTesting(false)
        .task {
            do { try await Task.sleep(for: .milliseconds(350)) }
            catch { return }
            visible = true
        }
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

    var body: some View {
        Canvas { context, _ in
            let style = StrokeStyle(lineWidth: 1.55, lineCap: .round, lineJoin: .round)
            context.stroke(outline, with: .foreground, style: style)
        }
        .frame(width: 24, height: 24)
    }

    private var outline: Path {
        Path { path in
            func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
                path.move(to: CGPoint(x: x1, y: y1))
                path.addLine(to: CGPoint(x: x2, y: y2))
            }
            switch self {
            case .contents:
                path.addRoundedRect(in: CGRect(x: 4, y: 3.5, width: 16, height: 17),
                                    cornerSize: CGSize(width: 2.6, height: 2.6))
                line(8.5, 4, 8.5, 20)
                line(12, 9, 16.5, 9)
                line(12, 13, 16.5, 13)
            case .search:
                path.addEllipse(in: CGRect(x: 4, y: 3.5, width: 13, height: 13))
                line(15.2, 14.8, 20.3, 20)
                line(8, 10, 13, 10)
            case .typography:
                path.move(to: CGPoint(x: 3.6, y: 17))
                path.addLine(to: CGPoint(x: 8.7, y: 5))
                path.addLine(to: CGPoint(x: 13.8, y: 17))
                line(5.8, 12.1, 11.6, 12.1)
                line(16.3, 10, 21, 10)
                line(16.3, 13.5, 21, 13.5)
                line(16.3, 17, 21, 17)
            case .marks:
                path.move(to: CGPoint(x: 6.4, y: 20.5))
                path.addLine(to: CGPoint(x: 6.4, y: 5.5))
                path.addQuadCurve(to: CGPoint(x: 8.4, y: 3.5), control: CGPoint(x: 6.4, y: 3.5))
                path.addLine(to: CGPoint(x: 15.6, y: 3.5))
                path.addQuadCurve(to: CGPoint(x: 17.6, y: 5.5), control: CGPoint(x: 17.6, y: 3.5))
                path.addLine(to: CGPoint(x: 17.6, y: 20.5))
                path.addLine(to: CGPoint(x: 12, y: 16.8))
                path.closeSubpath()
                line(9.4, 8.2, 14.6, 8.2)
            case .progress:
                path.addArc(center: CGPoint(x: 12, y: 11.5), radius: 7.7,
                            startAngle: .degrees(145), endAngle: .degrees(395), clockwise: false)
                line(12, 11.5, 16.1, 7.8)
                path.addEllipse(in: CGRect(x: 11.5, y: 11, width: 1, height: 1))
                line(8, 20.5, 16, 20.5)
            }
        }
    }
}
