import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct Reader: View {
    enum Panel: String, Identifiable {
        case directory, marks, search
        var id: String { rawValue }
    }

    private struct MarkDraft: Identifiable {
        var mark: ReadingMark
        var id: UUID { mark.id }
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
    @State private var document: BookDocument
    @State private var book: Book
    @State private var position: Int
    @State private var pagination: Pagination?
    @State private var chapterIndex = 0
    @State private var pageIndex = 0
    @State private var controls = false
    @State private var selection = false
    @State private var panel: Panel?
    @State private var markDraft: MarkDraft?
    @State private var chapterEdit: ChapterEdit?
    @State private var chapterName = ""
    @State private var pendingNote: ReadingMark?
    @State private var typographyDraft: ReadingSettings?
    @State private var typographyPreview: Pagination?
    @State private var importingFont = false
    private let source: NSString
    private let toolbarHeight: CGFloat = 50

    init(book: Book, document: BookDocument, preview: Bool) {
        _book = State(initialValue: book)
        _document = State(initialValue: document)
        _position = State(initialValue: book.position)
        _panel = State(initialValue: preview ? .directory : nil)
        source = document.text as NSString
    }

    var body: some View {
        GeometryReader { proxy in
            let settings = activeSettings
            let editingTypography = typographyDraft != nil
            let panelHeight = min(218, proxy.size.height * 0.31)
            let viewportHeight = proxy.size.height - (editingTypography ? panelHeight + toolbarHeight : 0)
            let geometry = PageGeometry(width: proxy.size.width, height: viewportHeight,
                                        topInset: proxy.safeAreaInsets.top,
                                        bottomInset: editingTypography ? 0 : proxy.safeAreaInsets.bottom,
                                        settings: settings, footerSpace: editingTypography ? 15 : 55)

            VStack(spacing: 0) {
                readingViewport(geometry: geometry, preview: editingTypography)
                    .frame(height: viewportHeight)
                    .clipped()
                    .overlay(alignment: .top) {
                        if controls && !editingTypography { topBar }
                    }
                    .overlay(alignment: .bottom) {
                        if controls && !editingTypography { bottomBar }
                    }
                if editingTypography {
                    typographyPanel(settings)
                        .frame(height: panelHeight)
                    bottomBar
                }
            }
            .background(Color(uiColor: settings.paper.background).ignoresSafeArea())
            .task(id: geometry) { @MainActor in
                guard geometry.width > 100, geometry.height > 200 else { return }
                if editingTypography {
                    let index = document.index(containing: position)
                    typographyPreview = paginate(index, geometry: geometry, previewAt: position)
                } else {
                    show(position, geometry: geometry, save: false)
                }
            }
        }
        .preferredColorScheme(library.settings.paper == .dark ? .dark : .light)
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { saveTypography() }
        }
        .fileImporter(isPresented: $importingFont, allowedContentTypes: [
            UTType(filenameExtension: "ttf") ?? .font,
            UTType(filenameExtension: "otf") ?? .font
        ], onCompletion: importReadingFont)
        .sheet(item: $panel, onDismiss: {
            if let pendingNote {
                markDraft = MarkDraft(mark: pendingNote)
                self.pendingNote = nil
            }
        }) { panel in
            panelContent(panel)
        }
        .sheet(item: $markDraft) { draft in
            NoteEditor(mark: draft.mark, onSave: saveMark)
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

    private func readingViewport(geometry: PageGeometry, preview: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            if preview, let typographyPreview {
                page(typographyPreview, index: 0, preview: true)
            } else if let pagination, pagination.pages.indices.contains(pageIndex) {
                page(pagination, index: pageIndex, preview: preview)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .simultaneousGesture(SpatialTapGesture().onEnded { value in
            guard !selection else { return }
            if preview { closeTypography(); controls = false }
            else if value.location.x < geometry.width * 0.22 { turn(-1) }
            else if value.location.x > geometry.width * 0.78 { turn(1) }
            else { withAnimation(.easeOut(duration: 0.13)) { controls.toggle() } }
        })
        .simultaneousGesture(DragGesture(minimumDistance: 34).onEnded { value in
            guard !preview, !selection, abs(value.translation.width) > abs(value.translation.height) * 1.3 else { return }
            turn(value.translation.width < 0 ? 1 : -1)
        })
    }

    private func page(_ pagination: Pagination, index: Int, preview: Bool) -> some View {
        let geometry = pagination.geometry
        let chapter = pagination.chapter
        let range = pagination.pages[index]
        let absolute = pagination.sourceStart + range.location
        let bodyTop = geometry.bodyTop(for: chapter, opening: index == 0)
        let bodySize = CGSize(width: geometry.bodyWidth, height: geometry.bodyBottom - bodyTop)
        return ZStack(alignment: .topLeading) {
            if index == 0 && chapter.opensPage {
                chapterHeader(chapter, geometry: geometry)
                    .frame(width: geometry.bodyWidth, alignment: .leading)
                    .offset(x: geometry.margin, y: geometry.headerTop)
                    .accessibilityAddTraits(.isHeader)
            } else if !controls || preview {
                Text(chapter.displayTitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(FolioColors.ink)
                    .lineLimit(1)
                    .frame(width: geometry.bodyWidth, alignment: .leading)
                    .offset(x: geometry.margin, y: 16)
            }
            PageText(content: pagination.attributedPage(index, marks: book.marks),
                     size: bodySize, ink: geometry.settings.paper.ink,
                     canSplit: book.format != .epub,
                     onMark: { kind, range in
                         makeMark(kind, range: NSRange(location: absolute + range.location, length: range.length))
                     },
                     onSplit: { offset in
                         chapterName = ""
                         chapterEdit = .split(absolute + offset)
                     },
                     selectionChanged: { selection = $0 })
                .frame(width: bodySize.width, height: bodySize.height)
                .offset(x: geometry.margin, y: bodyTop)
                .allowsHitTesting(!preview)
            if !controls && !preview {
                VStack {
                    Spacer(minLength: 0)
                    HStack {
                        if let mark = bookmarkOnPage {
                            Button { deleteMark(mark) } label: {
                                Image(systemName: "bookmark.fill").font(.system(size: 13))
                                    .padding(.vertical, 7)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("移除本页书签")
                        }
                        Spacer()
                        Text("\(index + 1) / \(pagination.pages.count)")
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .accessibilityLabel("本章第 \(index + 1) 页，共 \(pagination.pages.count) 页")
                    }
                    .foregroundStyle(FolioColors.ink)
                    .padding(.horizontal, geometry.margin)
                    .padding(.bottom, 9)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityAction(named: Text("下一页")) { if !preview { turn(1) } }
        .accessibilityAction(named: Text("上一页")) { if !preview { turn(-1) } }
    }

    private func chapterHeader(_ chapter: Chapter, geometry: PageGeometry) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if !chapter.number.isEmpty {
                Text(chapter.number).font(Font(geometry.numberFont)).lineLimit(1)
            }
            if !chapter.title.isEmpty {
                Text(chapter.title)
                    .font(Font(geometry.titleFont))
                    .lineSpacing(5)
                    .lineLimit(4)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Color(uiColor: geometry.settings.paper.ink))
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: {
                Label("书架", systemImage: "chevron.left").labelStyle(.titleAndIcon).font(.system(size: 15, weight: .medium))
            }
            .frame(minHeight: 44)
            Text(book.title)
                .font(.system(size: 14))
                .foregroundStyle(FolioColors.ink)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            Button(action: toggleBookmark) {
                Image(systemName: bookmarkOnPage == nil ? "bookmark" : "bookmark.fill")
                    .font(.system(size: 19))
                    .frame(width: 44, height: 45)
            }
            .accessibilityLabel(bookmarkOnPage == nil ? "添加书签" : "移除书签")
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(Color(uiColor: library.settings.paper.background))
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            dockButton("目录", icon: "list.bullet") { open(.directory) }
            dockButton("标注", icon: "bookmark") { open(.marks) }
            dockButton("搜索", icon: "magnifyingglass") { open(.search) }
            Button {
                if typographyDraft == nil { typographyDraft = activeSettings; selection = false }
                else { closeTypography() }
            } label: {
                Text("A")
                    .font(.system(size: 21, weight: .semibold, design: .serif))
                    .frame(width: 52, height: 35)
                    .foregroundStyle(typographyDraft == nil ? FolioColors.ink : FolioColors.paper)
                    .background(typographyDraft == nil ? Color.clear : FolioColors.ink,
                                in: RoundedRectangle(cornerRadius: 9))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("排版")
            .accessibilityAddTraits(typographyDraft != nil ? .isSelected : [])
        }
        .foregroundStyle(FolioColors.ink)
        .padding(.horizontal, 17)
        .frame(height: toolbarHeight)
        .background(FolioColors.paper.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(FolioColors.ink.opacity(0.12)).frame(height: 1) }
    }

    private func dockButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium))
                Text(title).font(.system(size: 10, weight: .medium))
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var activeSettings: ReadingSettings {
        var settings = typographyDraft ?? library.readingSettings(for: book.id)
        settings.paper = library.settings.paper
        return settings
    }

    private func typographyPanel(_ active: ReadingSettings) -> some View {
        ReaderTypographyPanel(
            settings: Binding(get: { activeSettings }, set: { typographyDraft = $0 }),
            bookOnly: Binding(get: { library.book(book.id)?.typography != nil }, set: { local in
                saveTypography()
                library.change(book.id) { $0.typography = local ? activeSettings : nil }
                typographyDraft = library.readingSettings(for: book.id)
            }),
            nightMode: Binding(get: { active.paper == .dark }, set: { library.setPaper($0 ? .dark : .white) }),
            fonts: library.fonts,
            importFont: { importingFont = true },
            commit: saveTypography
        )
    }

    private func saveTypography() {
        if let typographyDraft { library.setTypography(typographyDraft, for: book.id) }
    }

    private func closeTypography() {
        saveTypography()
        typographyDraft = nil
        typographyPreview = nil
    }

    private func open(_ target: Panel) {
        if typographyDraft != nil { closeTypography() }
        panel = target
    }

    private func importReadingFont(_ result: Result<URL, Error>) {
        do {
            let face = try library.importFont(result.get())
            var update = activeSettings
            update.fontName = face.name
            typographyDraft = update
            saveTypography()
        } catch {
            if (error as NSError).code != NSUserCancelledError { library.error = error.localizedDescription }
        }
    }

    @ViewBuilder
    private func panelContent(_ panel: Panel) -> some View {
        switch panel {
        case .directory:
            DirectoryPanel(chapters: document.chapters, current: chapterIndex, editable: book.format != .epub,
                           go: goToChapter, rename: renameChapter, merge: mergeChapter)
        case .marks:
            MarksPanel(marks: book.marks, jump: jump,
                       edit: { mark in pendingNote = mark; self.panel = nil },
                       remove: deleteMark)
        case .search:
            SearchPanel(document: document, jump: jump)
        }
    }

    private var bookmarkOnPage: ReadingMark? {
        guard let pagination, pagination.pages.indices.contains(pageIndex) else { return nil }
        let start = pagination.absoluteStart(of: pageIndex)
        let end: Int
        if pageIndex + 1 < pagination.pages.count { end = pagination.absoluteStart(of: pageIndex + 1) }
        else if chapterIndex + 1 < document.chapters.count { end = document.chapters[chapterIndex + 1].start }
        else { end = source.length }
        return book.marks.first { $0.kind == .bookmark && $0.offset >= start && $0.offset < end }
    }

    private func turn(_ direction: Int) {
        guard let pagination else { return }
        let next = pageIndex + direction
        if pagination.pages.indices.contains(next) {
            pageIndex = next
            persist(pagination.absoluteStart(of: next))
        } else {
            let other = chapterIndex + direction
            guard document.chapters.indices.contains(other) else { return }
            let chapter = document.chapters[other]
            if direction > 0 { show(chapter.start, geometry: pagination.geometry) }
            else {
                let previous = paginate(other, geometry: pagination.geometry)
                show(previous.absoluteStart(of: previous.pages.count - 1), geometry: pagination.geometry, layout: previous)
            }
        }
        selection = false
    }

    private func jump(_ offset: Int) {
        panel = nil
        controls = false
        if let geometry = pagination?.geometry { show(offset, geometry: geometry) }
        else { persist(offset) }
    }

    private func goToChapter(_ index: Int) {
        guard document.chapters.indices.contains(index) else { return }
        jump(document.chapters[index].start)
    }

    private func show(_ offset: Int, geometry: PageGeometry, save: Bool = true, layout: Pagination? = nil) {
        let safeOffset = min(max(0, offset), max(0, source.length - 1))
        let index = document.index(containing: safeOffset)
        let next = layout ?? paginate(index, geometry: geometry)
        chapterIndex = index
        pageIndex = next.page(containing: safeOffset)
        pagination = next
        if save { persist(safeOffset) }
    }

    private func paginate(_ index: Int, geometry: PageGeometry, previewAt offset: Int? = nil) -> Pagination {
        Pagination(chapter: document.chapters[index], bodyRange: document.bodyRange(at: index, in: source),
                   source: source, geometry: geometry, previewAt: offset)
    }

    private func persist(_ offset: Int) {
        position = offset
        book.position = offset
        library.change(book.id) { $0.position = offset }
    }

    private func toggleBookmark() {
        if let bookmarkOnPage { deleteMark(bookmarkOnPage); return }
        guard let pagination else { return }
        let range = pagination.pages[pageIndex]
        let count = min(range.length, 60)
        let local = NSRange(location: pagination.sourceStart + range.location, length: count)
        let quote = count > 0 ? source.substring(with: source.rangeOfComposedCharacterSequences(for: local)) :
            pagination.chapter.displayTitle
        saveMark(ReadingMark(kind: .bookmark, offset: pagination.absoluteStart(of: pageIndex), quote: quote))
    }

    private func makeMark(_ kind: ReadingMark.Kind, range: NSRange) {
        guard range.length > 0, NSMaxRange(range) <= source.length else { return }
        let mark = ReadingMark(kind: kind, offset: range.location, length: range.length, quote: source.substring(with: range))
        if kind == .note { markDraft = MarkDraft(mark: mark) }
        else { saveMark(mark) }
    }

    private func saveMark(_ mark: ReadingMark) {
        if let index = book.marks.firstIndex(where: { $0.id == mark.id }) { book.marks[index] = mark }
        else {
            if book.marks.contains(where: { $0.kind == mark.kind && $0.offset == mark.offset &&
                $0.length == mark.length && $0.note == mark.note }) { return }
            book.marks.append(mark)
        }
        library.change(book.id) { $0.marks = book.marks }
    }

    private func deleteMark(_ mark: ReadingMark) {
        book.marks.removeAll { $0.id == mark.id }
        library.change(book.id) { $0.marks = book.marks }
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
            try library.save(edited, for: book.id)
            document = edited
            if let geometry = pagination?.geometry { show(nextOffset, geometry: geometry) }
        } catch { library.error = error.localizedDescription }
    }
}
