import Combine
import Foundation
import PulseCore

// Main-thread only. Serves fixtures until live fetching is wired in.
final class QuotaStore: ObservableObject {
    @Published private(set) var sources: [QuotaSource]
    @Published private(set) var refreshing = false
    let refreshNote: String
    private var fixture: QuotaFixture?
    private var generation = 0

    init(fixture: QuotaFixture? = nil, now: Date = Date()) {
        self.fixture = fixture
        sources = fixture.map { QuotaFixtures.make($0, now: now) } ?? []
        refreshNote = "每 5 分钟自动刷新"
    }

    func refresh() {
        guard !refreshing, fixture != nil else { return }
        refreshing = true
        let started = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.generation == started else { return }
            if let fixture = self.fixture { self.sources = QuotaFixtures.make(fixture, now: Date()) }
            self.refreshing = false
        }
    }

    func load(_ fixture: QuotaFixture, now: Date = Date()) {
        // Cancels a simulated refresh still in flight so it cannot put the previous fixture back.
        generation += 1
        refreshing = false
        self.fixture = fixture
        sources = QuotaFixtures.make(fixture, now: now)
    }
}
