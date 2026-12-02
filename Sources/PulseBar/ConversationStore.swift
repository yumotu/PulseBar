import Combine
import Foundation
import PulseCore

/// Conversation spend shown at the bottom of the quota page. This stage only serves fixtures;
/// the live reader over local session records follows once the section's mock is approved.
final class ConversationStore: ObservableObject {
    @Published private(set) var report: ConversationReport

    private var fixture: ConversationFixture
    private(set) var period: ConversationPeriod

    init(fixture: ConversationFixture, period: ConversationPeriod = .today, now: Date = Date()) {
        self.fixture = fixture
        self.period = period
        report = ConversationFixtures.make(fixture, period: period, now: now)
    }

    func setPeriod(_ period: ConversationPeriod) {
        guard period != self.period else { return }
        self.period = period
        report = ConversationFixtures.make(fixture, period: period)
    }

    func load(_ fixture: ConversationFixture) {
        self.fixture = fixture
        report = ConversationFixtures.make(fixture, period: period)
    }

    func refresh() {
        report = ConversationFixtures.make(fixture, period: period)
    }
}
