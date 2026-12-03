import Combine
import Foundation
import PulseCore

/// Conversation spend shown at the bottom of the quota page. Live mode indexes local session
/// records on a background queue; fixture mode drives the demo and previews.
final class ConversationStore: ObservableObject {
    @Published private(set) var report: ConversationReport
    /// How quickly the models answered in the last ten minutes; nil until a source provides it.
    @Published private(set) var pace: ConversationPaceState?

    private let client = ConversationClient()
    private let queue = DispatchQueue(label: "local.pulsebar.conversation", qos: .utility)
    private var fixture: ConversationFixture?
    private var period: ConversationPeriod
    private var generation = 0
    private var lastAttempt: Date?

    init(period: ConversationPeriod = .today) {
        fixture = nil
        self.period = period
        report = ConversationReport(period: period, state: .loading)
    }

    init(fixture: ConversationFixture, period: ConversationPeriod = .today, now: Date = Date()) {
        self.fixture = fixture
        self.period = period
        report = ConversationFixtures.make(fixture, period: period, now: now)
        pace = ConversationFixtures.pace(fixture, now: now)
    }

    // MARK: - Live

    /// The popover opened; figures are recounted when they are older than the refresh window.
    func setActive(_ active: Bool) {
        guard fixture == nil, active else { return }
        refreshIfStale()
    }

    func refreshIfStale(now: Date = Date()) {
        guard fixture == nil else { return }
        if let lastAttempt, now.timeIntervalSince(lastAttempt) < 300 { return }
        refresh()
    }

    func refresh() {
        if let fixture {
            report = ConversationFixtures.make(fixture, period: period)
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
    }

    func setPeriod(_ period: ConversationPeriod) {
        guard period != self.period else { return }
        self.period = period
        if let fixture {
            report = ConversationFixtures.make(fixture, period: period)
            return
        }
        report = ConversationReport(period: period, state: .loading)
        refresh()
    }

    // MARK: - Fixtures

    func load(_ fixture: ConversationFixture) {
        self.fixture = fixture
        report = ConversationFixtures.make(fixture, period: period)
        pace = ConversationFixtures.pace(fixture)
    }
}
