import Combine
import Foundation
import PulseCore

// Main-thread only for every member below; fetches run on a concurrent utility queue.
final class QuotaStore: ObservableObject {
    @Published private(set) var sources: [QuotaSource]
    @Published private(set) var refreshing = false
    let refreshNote: String

    private let client = QuotaClient()
    private let queue = DispatchQueue(label: "local.pulsebar.quota", qos: .utility, attributes: .concurrent)
    private var fixture: QuotaFixture?
    private var generation = 0
    private var timer: DispatchSourceTimer?
    private var active = false
    private var paused = false
    private var background = false
    private var lastAttempt: [String: Date] = [:]
    private var inFlight: Set<String> = []
    private static let fastInterval: TimeInterval = 300
    private static let slowInterval: TimeInterval = 1800

    /// Demo and preview runs must never advance the reminders that belong to the live app.
    var usesFixtures: Bool { fixture != nil }

    init() {
        fixture = nil
        sources = QuotaCatalog.order.map { QuotaCatalog.placeholder($0) }
        refreshNote = "每 5 分钟自动刷新 · 反重力 30 分钟"
    }

    init(fixture: QuotaFixture, now: Date = Date()) {
        self.fixture = fixture
        sources = QuotaFixtures.make(fixture, now: now)
        refreshNote = "每 5 分钟自动刷新"
    }

    // MARK: - Scheduling (live only)

    /// The popover opened or closed; figures are refreshed when it opens and kept current while it is up.
    func setActive(_ active: Bool) {
        guard fixture == nil else { return }
        self.active = active
        updateAutoRefresh()
        if active { refreshIfStale(fastAfter: 60, slowAfter: 300) }
    }

    func setPaused(_ paused: Bool) {
        guard fixture == nil else { return }
        self.paused = paused
        updateAutoRefresh()
        if !paused { refreshIfStale(fastAfter: 60, slowAfter: 300) }
    }

    /// Background polling exists for the menu bar figure; without it the store only refreshes on open.
    func setBackgroundEnabled(_ enabled: Bool) {
        guard fixture == nil else { return }
        background = enabled
        updateAutoRefresh()
        if enabled { refreshIfStale(fastAfter: 60, slowAfter: 300) }
    }

    private func updateAutoRefresh() {
        let enabled = !paused && (active || background)
        if enabled, timer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 60, repeating: 60, leeway: .seconds(10))
            timer.setEventHandler { [weak self] in
                DispatchQueue.main.async { self?.refreshIfStale() }
            }
            timer.resume()
            self.timer = timer
        } else if !enabled, let timer {
            timer.cancel()
            self.timer = nil
        }
    }

    /// Without explicit ages this is the steady state: 5 minutes for the HTTP sources, 30 for agy.
    func refreshIfStale(fastAfter: TimeInterval? = nil, slowAfter: TimeInterval? = nil, now: Date = Date()) {
        guard fixture == nil else { return }
        var due: Set<String> = []
        for id in QuotaCatalog.order where !inFlight.contains(id) {
            let slow = id == "antigravity"
            let limit = (slow ? slowAfter : fastAfter) ?? (slow ? Self.slowInterval : Self.fastInterval)
            if now.timeIntervalSince(lastAttempt[id] ?? .distantPast) >= limit { due.insert(id) }
        }
        if !due.isEmpty { fetch(due, now: now) }
    }

    /// The refresh button and fixture simulation share one entry point.
    func refresh() {
        guard fixture == nil else {
            refreshFixture()
            return
        }
        refreshIfStale(fastAfter: 20, slowAfter: 60)
    }

    private func fetch(_ ids: Set<String>, now: Date) {
        let work = ids.subtracting(inFlight)
        guard !work.isEmpty else { return }
        inFlight.formUnion(work)
        refreshing = true
        sources = sources.map { source in
            guard work.contains(source.id) else { return source }
            var next = source
            next.state = (source.groups.isEmpty && source.usage.isEmpty) ? .loading : .refreshing
            return next
        }
        for id in work {
            queue.async { [weak self] in
                guard let self else { return }
                let source = self.client.fetch(id)
                DispatchQueue.main.async { self.merge(source, attemptedAt: now) }
            }
        }
    }

    private func merge(_ result: QuotaSource, attemptedAt: Date) {
        inFlight.remove(result.id)
        refreshing = !inFlight.isEmpty
        lastAttempt[result.id] = attemptedAt
        let index = sources.firstIndex { $0.id == result.id }
        var next = result
        if !result.state.keepsData, let index {
            // A later failure keeps the figures it failed to replace, dimmed by the view.
            let previous = sources[index]
            if !previous.groups.isEmpty || !previous.usage.isEmpty {
                next.groups = previous.groups
                next.notices = previous.notices
                next.footnotes = previous.footnotes
                next.usage = previous.usage
                next.updatedAt = previous.updatedAt
                next.badge = previous.badge ?? result.badge
            }
        }
        if let index { sources[index] = next } else { sources.append(next) }
        sources.sort { left, right in
            (QuotaCatalog.order.firstIndex(of: left.id) ?? 0) < (QuotaCatalog.order.firstIndex(of: right.id) ?? 0)
        }
    }

    // MARK: - Fixtures (demo and previews)

    func load(_ fixture: QuotaFixture, now: Date = Date()) {
        // Cancels a simulated refresh still in flight so it cannot put the previous fixture back.
        generation += 1
        refreshing = false
        self.fixture = fixture
        sources = QuotaFixtures.make(fixture, now: now)
    }

    private func refreshFixture() {
        guard !refreshing, let fixture else { return }
        refreshing = true
        let started = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.generation == started else { return }
            self.sources = QuotaFixtures.make(fixture, now: Date())
            self.refreshing = false
        }
    }
}
