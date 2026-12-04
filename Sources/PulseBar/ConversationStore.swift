import Combine
import Foundation
import PulseCore

/// Conversation spend shown at the bottom of the quota page. Live mode indexes local session
/// records on a background queue; fixture mode drives the demo and previews.
final class ConversationStore: ObservableObject {
    @Published private(set) var report: ConversationReport
    /// How quickly the models answered in the ten minutes before the last reading.
    @Published private(set) var pace: ConversationPaceState?
    private static let paceInterval: TimeInterval = 30
    private var paceTimer: DispatchSourceTimer?

    private let client = ConversationClient()
    private let queue = DispatchQueue(label: "local.pulsebar.conversation", qos: .utility)
    private var fixture: ConversationFixture?
    private var period: ConversationPeriod
    /// The machine a fixture run stands for; live runs read every record they find.
    private var toolchain: Toolchain
    private var generation = 0
    private var lastAttempt: Date?

    init(period: ConversationPeriod = .today) {
        fixture = nil
        self.period = period
        toolchain = .complete
        report = ConversationReport(period: period, state: .loading)
        pace = .loading
    }

    init(fixture: ConversationFixture, period: ConversationPeriod = .today, now: Date = Date(),
         toolchain: Toolchain = .complete) {
        self.fixture = fixture
        self.period = period
        self.toolchain = toolchain
        report = ConversationFixtures.make(fixture, period: period, now: now, toolchain: toolchain)
        pace = ConversationFixtures.pace(fixture, now: now, toolchain: toolchain)
    }

    // MARK: - Live

    /// The popover opened; spend is recounted when it is older than the refresh window, while the
    /// pace of the last ten minutes is read at once and then twice a minute until the popover closes.
    func setActive(_ active: Bool) {
        guard fixture == nil else { return }
        if active {
            refreshIfStale()
            refreshPace()
            startPaceTimer()
        } else {
            paceTimer?.cancel()
            paceTimer = nil
        }
    }

    func refreshIfStale(now: Date = Date()) {
        guard fixture == nil else { return }
        if let lastAttempt, now.timeIntervalSince(lastAttempt) < 300 { return }
        refresh()
    }

    func refresh() {
        if let fixture {
            report = ConversationFixtures.make(fixture, period: period, toolchain: toolchain)
            return
        }
        generation += 1
        let generation = self.generation
        let period = self.period
        if report.models.isEmpty {
            report = ConversationReport(period: period, state: .loading)
        }
        queue.async { [weak self] in
            guard let self else { return }
            let result = self.client.fetch(period: period)
            DispatchQueue.main.async {
                guard generation == self.generation else { return }
                self.lastAttempt = Date()
                if self.period == period { self.report = result }
            }
        }
        // The refresh button stands behind both readings; a period switch only moves the window of the spend.
        if paceTimer != nil { refreshPace() }
    }

    func refreshPace() {
        guard fixture == nil else { return }
        let now = Date()
        queue.async { [weak self] in
            let result = self?.client.pace(now: now) ?? .unavailable("读取已取消。")
            DispatchQueue.main.async { self?.pace = result }
        }
    }

    private func startPaceTimer() {
        guard paceTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + Self.paceInterval, repeating: Self.paceInterval)
        timer.setEventHandler { [weak self] in self?.refreshPace() }
        timer.resume()
        paceTimer = timer
    }

    func setPeriod(_ period: ConversationPeriod) {
        guard period != self.period else { return }
        self.period = period
        if let fixture {
            report = ConversationFixtures.make(fixture, period: period, toolchain: toolchain)
            return
        }
        report = ConversationReport(period: period, state: .loading)
        refresh()
    }

    // MARK: - Fixtures

    /// Shows the fixture as the machine with these tools would; the fixture run keeps them from here on.
    func load(_ fixture: ConversationFixture, toolchain: Toolchain = .complete) {
        self.fixture = fixture
        self.toolchain = toolchain
        let now = Date()
        report = ConversationFixtures.make(fixture, period: period, now: now, toolchain: toolchain)
        pace = ConversationFixtures.pace(fixture, now: now, toolchain: toolchain)
    }
}
