import Foundation

@MainActor
final class PaginationCache {
    private struct Key: Hashable {
        let chapter: Int
        let geometry: PageGeometry
    }

    private final class Work {
        let id = UUID()
        let task: Task<Pagination?, Never>
        var speculative: Bool

        init(speculative: Bool, task: Task<Pagination?, Never>) {
            self.speculative = speculative
            self.task = task
        }
    }

    private let capacity = 5
    private let byteBudget = 16 * 1_024 * 1_024
    private var recent: [(key: Key, layout: Pagination)] = []
    private var pending: [Key: Work] = [:]
    private(set) var generation = 0

    #if DEBUG && targetEnvironment(simulator)
    // Test a persistent cold read error, not an accidentally cancelled invocation
    // during push animation. Only the isolated fixture can activate this.
    private var blockedTestLayout = ProcessInfo.processInfo.arguments.contains("-folio-test-reader") &&
        ProcessInfo.processInfo.arguments.contains("-folio-test-layout-retry")
    func unblockTestLayout() { blockedTestLayout = false }
    #endif

    func layout(at chapter: Int, geometry: PageGeometry) -> Pagination? {
        let key = Key(chapter: chapter, geometry: geometry)
        guard let index = recent.firstIndex(where: { $0.key == key }) else { return nil }
        let entry = recent.remove(at: index)
        recent.append(entry)
        return entry.layout
    }

    func insert(_ layout: Pagination, at chapter: Int) {
        let key = Key(chapter: chapter, geometry: layout.geometry)
        recent.removeAll { $0.key == key }
        recent.append((key, layout))
        while recent.count > capacity || (recent.count > 1 && recent.reduce(0, { $0 + $1.layout.estimatedBytes }) > byteBudget) {
            recent.removeFirst()
        }
    }

    func prepare(at chapter: Int, geometry: PageGeometry, priority: TaskPriority, goal: Pagination.Goal = .complete,
                 input: @escaping @Sendable () -> PaginationInput) async -> Pagination? {
        #if DEBUG && targetEnvironment(simulator)
        if blockedTestLayout && priority == .userInitiated { return nil }
        #endif
        let key = Key(chapter: chapter, geometry: geometry)
        while !Task.isCancelled {
            let cached = layout(at: chapter, geometry: geometry)
            if let cached, cached.covers(goal) { return cached }
            let work: Work
            if let existing = pending[key] {
                if priority == .userInitiated { existing.speculative = false }
                work = existing
            } else {
                work = Work(speculative: priority != .userInitiated, task: Task.detached(priority: priority) {
                    guard !Task.isCancelled else { return nil }
                    if let cached { return try? cached.extended(through: goal) }
                    return try? Pagination(input: input(), geometry: geometry, goal: goal)
                })
                pending[key] = work
            }
            let prepared = await work.task.value
            if pending[key]?.id == work.id {
                pending[key] = nil
                if let prepared, !work.task.isCancelled { insert(prepared, at: chapter) }
            }
            guard !Task.isCancelled, !work.task.isCancelled, let prepared else { return nil }
            if prepared.covers(goal) { return prepared }
        }
        return nil
    }

    func cancelSpeculation() {
        for key in Array(pending.keys) where pending[key]?.speculative == true {
            pending.removeValue(forKey: key)?.task.cancel()
        }
    }

    func cancelWork(keeping chapter: Int? = nil, geometry: PageGeometry? = nil) {
        for key in Array(pending.keys) where key.chapter != chapter || key.geometry != geometry {
            pending.removeValue(forKey: key)?.task.cancel()
        }
    }

    func removeAll() {
        cancelWork()
        generation += 1
        purgeLayouts()
    }

    func purgeLayouts() {
        recent.removeAll()
    }
}
