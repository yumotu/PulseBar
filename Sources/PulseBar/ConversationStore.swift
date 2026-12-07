import Combine
import Foundation
import PulseCore

/// Conversation spend shown at the bottom of the quota page. Live mode indexes local session
/// records on a background queue; fixture mode drives the demo and previews.
///
/// One reading of the records yields the figures of both periods. They stay on screen while the
/// next reading runs, so a period switch or a refresh never clears the section.
final class ConversationStore: ObservableObject {
    @Published private(set) var report: ConversationReport
    /// How quickly the models answered in the ten minutes before the last reading.
    @Published private(set) var pace: ConversationPaceState?
    /// The records are being read again; the figures shown are those of the reading before.
    @Published private(set) var reading = false
    private static let paceInterval: TimeInterval = 30
    private var paceTimer: DispatchSourceTimer?

    private let client = ConversationClient()
    private let queue = DispatchQueue(label: "local.pulsebar.conversation", qos: .utility)
    private var fixture: ConversationFixture?
    private var period: ConversationPeriod
    /// The tools installed on this Mac, looked for again whenever the panel opens.
    private var toolchain: Toolchain
    /// A run that stands for a Mac without cc-switch keeps standing for one.
    private let ignoresGateway: Bool
    /// The figures of each period as the last reading reported them.
    private var reports: [ConversationPeriod: ConversationReport]
    private let savedReportsURL: URL
    private var generation = 0
    private var lastAttempt: Date?

    init(period: ConversationPeriod = .today, ignoringGateway: Bool = false) {
        fixture = nil
        self.period = period
        ignoresGateway = ignoringGateway
        toolchain = Toolchain.detect(ignoringGateway: ignoringGateway)
        savedReportsURL = client.savedReportsURL
        // What an earlier run of today read stands in until this run has read the records itself.
        reports = Self.savedReports(at: savedReportsURL)
        report = reports[period] ?? ConversationReport(period: period, state: .loading)
        pace = .loading
    }

    init(fixture: ConversationFixture, period: ConversationPeriod = .today, now: Date = Date(),
         toolchain: Toolchain = .complete) {
        self.fixture = fixture
        self.period = period
        self.toolchain = toolchain
        ignoresGateway = false
        reports = [:]
        savedReportsURL = client.savedReportsURL
        report = ConversationFixtures.make(fixture, period: period, now: now, toolchain: toolchain)
        pace = ConversationFixtures.pace(fixture, now: now, toolchain: toolchain)
    }

    // MARK: - Live

    /// The popover opened; spend is recounted when it is older than the refresh window, while the
    /// pace of the last ten minutes is read at once and then twice a minute until the popover closes.
    func setActive(_ active: Bool) {
        guard fixture == nil else { return }
        if active {
            redetect()
            refreshIfStale()
            refreshPace()
            startPaceTimer()
        } else {
            paceTimer?.cancel()
            paceTimer = nil
        }
    }

    /// A tool may have been installed or removed since the last look; the records counted follow.
    private func redetect() {
        let found = Toolchain.detect(ignoringGateway: ignoresGateway)
        guard found != toolchain else { return }
        toolchain = found
        refresh()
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
        let toolchain = self.toolchain
        // A period without any figures yet waits for them; the others keep what they show.
        if reports[period] == nil {
            report = ConversationReport(period: period, state: .loading)
        }
        reading = true
        queue.async { [weak self] in
            guard let self else { return }
            let latest = self.client.read(toolchain: toolchain)
            var reports: [ConversationPeriod: ConversationReport] = [:]
            for period in ConversationPeriod.allCases { reports[period] = latest.report(for: period) }
            DispatchQueue.main.async {
                guard generation == self.generation else { return }
                self.lastAttempt = Date()
                self.reading = false
                self.reports = reports
                if let current = reports[self.period] { self.report = current }
                self.saveReports()
            }
        }
        // The refresh button stands behind both readings; a period switch only moves the window of the spend.
        if paceTimer != nil { refreshPace() }
    }

    func refreshPace() {
        guard fixture == nil else { return }
        let now = Date()
        let toolchain = self.toolchain
        queue.async { [weak self] in
            let result = self?.client.pace(now: now, toolchain: toolchain) ?? .unavailable("读取已取消。")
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

    /// Shows the other period's figures from the last reading at once; they are read again only
    /// when that reading has grown stale, and the newer figures replace them when they arrive.
    func setPeriod(_ period: ConversationPeriod) {
        guard period != self.period else { return }
        self.period = period
        if let fixture {
            report = ConversationFixtures.make(fixture, period: period, toolchain: toolchain)
            return
        }
        report = reports[period] ?? ConversationReport(period: period, state: .loading)
        refreshIfStale()
    }

    // MARK: - Saved figures

    /// The figures an earlier run of today saved. Those of another day describe another window,
    /// so a new day starts with a reading.
    private static func savedReports(at url: URL) -> [ConversationPeriod: ConversationReport] {
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode([ConversationReport].self, from: data) else { return [:] }
        var reports: [ConversationPeriod: ConversationReport] = [:]
        for report in saved {
            guard let updatedAt = report.updatedAt, Calendar.current.isDateInToday(updatedAt) else { continue }
            reports[report.period] = report
        }
        return reports
    }

    private func saveReports() {
        let saved = ConversationPeriod.allCases.compactMap { reports[$0] }
        let url = savedReportsURL
        queue.async {
            guard let data = try? JSONEncoder().encode(saved) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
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
