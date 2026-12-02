import Foundation
import Combine
import PulseCore

enum BarMetric: String, CaseIterable, Identifiable {
    case cpu, memory, gpu, disk, network, battery, quota
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .memory: return "内存"
        case .gpu: return "GPU"
        case .disk: return "磁盘"
        case .network: return "网络"
        case .battery: return "电池"
        case .quota: return "模型额度"
        }
    }
}

final class Preferences: ObservableObject {
    private let defaults: UserDefaults
    @Published var interval: Double { didSet { defaults.set(interval, forKey: "interval") } }
    @Published var metrics: [String] { didSet { defaults.set(metrics, forKey: "metrics") } }
    @Published var compact: Bool { didSet { defaults.set(compact, forKey: "compact") } }
    @Published var quotaAlerts: Bool { didSet { defaults.set(quotaAlerts, forKey: "quotaAlerts") } }
    @Published var paused = false
    static let intervals = [0.5, 1.0, 2.0, 5.0]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.double(forKey: "interval")
        interval = Self.intervals.contains(saved) ? saved : 1
        metrics = defaults.stringArray(forKey: "metrics") ?? ["cpu", "memory", "gpu", "disk", "network"]
        compact = defaults.bool(forKey: "compact")
        quotaAlerts = defaults.object(forKey: "quotaAlerts") as? Bool ?? true
    }

    func shows(_ metric: BarMetric) -> Bool { metrics.contains(metric.rawValue) }
    func set(_ metric: BarMetric, visible: Bool) {
        metrics = visible ? Array(Set(metrics + [metric.rawValue])).sorted() : metrics.filter { $0 != metric.rawValue }
    }
    var intervalLabel: String { interval == 0.5 ? "0.5 秒" : "\(Int(interval)) 秒" }
}

struct HistoryPoint {
    let date: Date
    let cpu: Double?
    let memory: Double?
    let gpu: Double?
    let disk: Double?
    let download: Double?
    let upload: Double?
}

// Serial utility queue isolates slow hardware queries from the menu bar and rendering.
private final class SamplingWorker {
    let queue = DispatchQueue(label: "local.pulsebar.sampling", qos: .utility)
    let sampler = SystemSampler()
    private var timer: DispatchSourceTimer?
    var receive: ((Snapshot) -> Void)?

    func start(interval: Double, paused: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.timer?.cancel(); self.timer = nil
            self.sampler.resetBaselines()
            guard !paused else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(Int(interval * 100)))
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                let sample = self.sampler.sample()
                DispatchQueue.main.async { [weak self] in self?.receive?(sample) }
            }
            self.timer = timer
            timer.resume()
        }
    }
    func stop() { queue.async { [weak self] in self?.timer?.cancel(); self?.timer = nil } }
}

final class MonitorStore: ObservableObject {
    @Published private(set) var snapshot = Snapshot()
    @Published private(set) var history: [HistoryPoint] = []
    @Published var showingSettings = false
    @Published var page: DashboardPage = .overview
    @Published var applicationSort: ApplicationSort = .cpu
    @Published var loginEnabled = false
    @Published var loginMessage: String?
    let preferences: Preferences
    let chipName = SystemSampler.chipName
    private let worker = SamplingWorker()
    private var subscriptions = Set<AnyCancellable>()
    private var wakeObserver: NSObjectProtocol?

    init(preferences: Preferences) {
        self.preferences = preferences
        worker.receive = { [weak self] sample in
            guard let self, !self.preferences.paused else { return }
            self.snapshot = sample
            self.history.append(HistoryPoint(date: sample.date, cpu: sample.cpu.usage,
                memory: sample.memory.fraction, gpu: sample.gpu.usage, disk: sample.disk.fraction,
                download: sample.network.download, upload: sample.network.upload))
            self.history.removeAll { sample.date.timeIntervalSince($0.date) > 120 }
        }
        preferences.$interval.combineLatest(preferences.$paused).sink { [weak self] interval, paused in
            self?.worker.start(interval: interval, paused: paused)
        }.store(in: &subscriptions)
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.worker.start(interval: self.preferences.interval, paused: self.preferences.paused)
            }
    }

    deinit {
        worker.stop()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
    }
}

import AppKit
