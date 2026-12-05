import Combine
import Foundation
import PulseCore

// Main-thread only for every member below; fetches run on a concurrent utility queue.
final class QuotaStore: ObservableObject {
    @Published private(set) var sources: [QuotaSource]
    @Published private(set) var refreshing = false
    /// The tools found on this Mac; a fixture run holds the machine its demo stands for.
    @Published private(set) var toolchain: Toolchain

    var refreshNote: String {
        toolchain.quotaSourceIDs.contains("antigravity") ? "每 5 分钟自动刷新 · 反重力 30 分钟" : "每 5 分钟自动刷新"
    }

    private let client = QuotaClient()
    /// A run that stands for a Mac without cc-switch keeps standing for one.
    private let ignoresGateway: Bool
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

    init(ignoringGateway: Bool = false) {
        fixture = nil
        let chain = Toolchain.detect(ignoringGateway: ignoringGateway)
        ignoresGateway = ignoringGateway
        toolchain = chain
        // A card is only kept when the tool that provides it is installed.
        sources = chain.quotaSourceIDs.map { QuotaCatalog.placeholder($0) }
    }

    init(fixture: QuotaFixture, toolchain: Toolchain = .complete, now: Date = Date()) {
        self.fixture = fixture
        self.toolchain = toolchain
        ignoresGateway = false
        sources = QuotaFixtures.make(fixture, now: now).filter { toolchain.quotaSourceIDs.contains($0.id) }
    }

    // MARK: - Scheduling (live only)

    /// The popover opened or closed; figures are refreshed when it opens and kept current while it is up.
    func setActive(_ active: Bool) {
        guard fixture == nil else { return }
        self.active = active
        updateAutoRefresh()
        if active {
            redetect()
            refreshIfStale(fastAfter: 60, slowAfter: 300)
        }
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
        for id in toolchain.quotaSourceIDs where !inFlight.contains(id) {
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
        sources = QuotaFixtures.make(fixture, now: now).filter { toolchain.quotaSourceIDs.contains($0.id) }
    }

    /// Looks again for the tools on this Mac; a card appears or leaves with its tool.
    func redetect() {
        guard fixture == nil else { return }
        let chain = Toolchain.detect(ignoringGateway: ignoresGateway)
        guard chain != toolchain else { return }
        toolchain = chain
        let ids = chain.quotaSourceIDs
        var kept = sources.filter { ids.contains($0.id) }
        for id in ids where !kept.contains(where: { $0.id == id }) { kept.append(QuotaCatalog.placeholder(id)) }
        sources = kept
        lastAttempt = lastAttempt.filter { ids.contains($0.key) }
        refreshIfStale(fastAfter: 20, slowAfter: 60)
    }

    /// Moves the demo to a machine with another set of installed tools.
    func load(_ toolchain: Toolchain, now: Date = Date()) {
        guard let fixture else { return }
        self.toolchain = toolchain
        sources = QuotaFixtures.make(fixture, now: now).filter { toolchain.quotaSourceIDs.contains($0.id) }
    }

    private func refreshFixture() {
        guard !refreshing, let fixture else { return }
        refreshing = true
        let started = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.generation == started else { return }
            self.sources = QuotaFixtures.make(fixture, now: Date()).filter { self.toolchain.quotaSourceIDs.contains($0.id) }
            self.refreshing = false
        }
    }
}
