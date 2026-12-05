import SwiftUI

struct ProgressPanel: View {
    let document: BookDocument
    let progress: ReadingProgress
    let currentOffset: Int
    let jump: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var fraction: Double

    init(document: BookDocument, progress: ReadingProgress, currentOffset: Int, jump: @escaping (Int) -> Void) {
        self.document = document
        self.progress = progress
        self.currentOffset = currentOffset
        self.jump = jump
        _fraction = State(initialValue: progress.fraction(for: currentOffset))
    }

    var body: some View {
        let target = progress.offset(at: fraction)
        let chapter = document.chapters[document.index(containing: target)]
        let percent = fraction.formatted(.percent.precision(.fractionLength(0...1)))
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(chapter.displayTitle)
                            .font(.headline)
                            .accessibilityLabel("目标章节 \(chapter.displayTitle)")
                        Spacer()
                        Text(percent).font(.title3.monospacedDigit())
                    }
                    Slider(value: $fraction, in: 0...1)
                        .accessibilityLabel("全书进度")
                        .accessibilityValue(percent)
                    Button { jump(target) } label: {
                        Text("跳转到此处")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: FolioDesign.tapTarget)
                            .foregroundStyle(FolioColors.paper)
                            .background(FolioColors.ink, in: RoundedRectangle(cornerRadius: FolioDesign.controlRadius))
                    }
                    .buttonStyle(.plain)
                    .disabled(target == progress.aligned(currentOffset))
                }
                .padding(FolioDesign.inset)
            }
            .foregroundStyle(FolioColors.ink)
            .background(FolioColors.paper)
            .folioPanelTitle("阅读进度")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
