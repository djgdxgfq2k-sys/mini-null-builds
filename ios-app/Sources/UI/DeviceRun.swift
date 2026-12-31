import SwiftUI
import Darwin

/// User-started measurement session. No document text, identifiers or content in the report.
@MainActor final class DeviceRun: NSObject, ObservableObject {
    static let shared = DeviceRun()
    @Published private(set) var running = false
    @Published private(set) var report = ""
    private var display: CADisplayLink?
    private var start: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var sampled: CFTimeInterval = 0
    private var pending: (String, CFTimeInterval)?
    private var openings: [Int] = []
    private var worst = 0
    private var stalls = 0
    private var frameIntervals = 0
    private var observedActiveSeconds: CFTimeInterval = 0
    private var memorySamples = 0
    private var peak = 0
    private var initial = 0
    private var battery: Float = -1
    private var previousMonitoring = false

    func begin() {
        guard !running else { return }
        previousMonitoring = UIDevice.current.isBatteryMonitoringEnabled
        UIDevice.current.isBatteryMonitoringEnabled = true
        battery = UIDevice.current.batteryLevel
        pending = nil
        openings.removeAll()
        last = 0
        start = CACurrentMediaTime()
        sampled = start
        stalls = 0
        worst = 0
        frameIntervals = 0
        observedActiveSeconds = 0
        initial = resident()
        peak = initial
        memorySamples = initial >= 0 ? 1 : 0
        running = true
        report = ""
        NotificationCenter.default.addObserver(self, selector: #selector(resetFrame), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resetFrame), name: UIApplication.willResignActiveNotification, object: nil)
        let link = CADisplayLink(target: self, selector: #selector(sample(_:)))
        link.add(to: .main, forMode: .common)
        display = link
    }
    func opening(_ id: String) {
        if running { pending = (id, CACurrentMediaTime()) }
    }
    func laidOut(_ id: String) {
        guard running, let (target, began) = pending, target == id else { return }
        openings.append(Int((CACurrentMediaTime() - began) * 1000))
        pending = nil
    }
    @objc private func resetFrame() { last = 0 }
    @objc private func sample(_ link: CADisplayLink) {
        guard UIApplication.shared.applicationState == .active else { last = 0; return }
        if last > 0 {
            let gap = link.timestamp - last
            if gap > 0 {
                frameIntervals += 1
                observedActiveSeconds += gap
                if gap >= 0.05 { stalls += 1 }
                worst = max(worst, Int(gap * 1000))
            }
        }
        last = link.timestamp
        if last - sampled >= 0.5 {
            sampled = last
            let value = resident()
            if value >= 0 {
                memorySamples += 1
                peak = max(peak, value)
            }
        }
    }
    func end() {
        guard running else { return }
        display?.invalidate()
        display = nil
        NotificationCenter.default.removeObserver(self)
        let current = resident()
        if current >= 0 {
            memorySamples += 1
            peak = max(peak, current)
        }
        let after = UIDevice.current.batteryLevel
        let power = battery < 0 || after < 0 ? "n/a" : "\(Int((battery * 100).rounded())) → \(Int((after * 100).rounded())) %"
        UIDevice.current.isBatteryMonitoringEnabled = previousMonitoring
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        report = """
        \(Date()) · \(UIDevice.current.model) \(UIDevice.current.systemVersion) · Build \(build)
        Dauer \(Int(CACurrentMediaTime() - start)) s · Akku \(power)
        Öffnen bis Layout (ms) \(openings)
        Frame-Abstände ≥50 ms \(stalls) · Maximum \(worst) ms
        Messbare Frame-Intervalle \(frameIntervals) / aktive Beobachtung \(Int(observedActiveSeconds.rounded())) s
        RSS-Messpunkte \(memorySamples) (-1 = keine Messung)
        RSS Start / Maximum / Ende (MiB) \(initial) / \(peak) / \(current)
        """
        running = false
    }
    private func resident() -> Int {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Int(info.resident_size / 1_048_576) : -1
    }
}

struct DeviceRunView: View {
    @ObservedObject private var run = DeviceRun.shared
    var body: some View {
        VStack(alignment: .leading) {
            Button(run.running ? "Messung beenden" : "Messung starten") {
                if run.running { run.end() } else { run.begin() }
            }
            Text("Misst lokal bis zum Beenden. Speicher alle 0,5 s. Bericht vor der nächsten Messung kopieren.").font(.caption)
            if !run.report.isEmpty { Text(run.report).font(.caption.monospaced()).textSelection(.enabled) }
        }.padding()
    }
}
