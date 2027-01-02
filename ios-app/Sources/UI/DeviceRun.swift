import SwiftUI
import Darwin

/// Local package inventory. A file count is separate from runtime font availability.
struct InstalledAssets {
    static let catalogs = ["GN6App_GN6App", "GN6DesignSystemColor_GN6DesignSystemColor",
                           "GN6DesignSystemIcons_GN6DesignSystemIcons", "GN6DesignSystemIcons_GN6ToolbarIcons",
                           "GNLibraryUI_GNLibraryUIAssets", "GNLibraryUI_GNNewDocumentPopover"]
    static let fonts = ["Roobert-Regular", "Roobert-Medium", "Roobert-SemiBold"]
    static var expected: [String] {
        let bundles = catalogs.flatMap { ["\($0).bundle/Info.plist", "\($0).bundle/Assets.car"] }
        let paper = ["blank", "dottedgrid", "grid", "ruledNarrow", "ruledWide"].map { "Templates/\($0).svg" }
        let boards = WhiteboardTemplate.sections.flatMap { $0.1 }.flatMap {
            ["WhiteboardTemplates/\($0.name)-dark.jpg", "WhiteboardTemplates/\($0.name)-light.jpg"]
        }
        return bundles + paper + boards + fonts.map { "Fonts/\($0).ttf" }
    }
    let count: Int
    let missing: [String]
    let unloaded: [String]

    init(hasFile: (String) -> Bool, hasFont: (String) -> Bool) {
        let files = Self.expected
        count = files.count
        missing = files.filter { !hasFile($0) }
        unloaded = Self.fonts.filter { !hasFont($0) }
    }

    @MainActor static let current: InstalledAssets = {
        let root = Bundle.main.resourceURL?.appendingPathComponent("OriginalAssets")
        _ = ReferenceFont.isAvailable
        return InstalledAssets(hasFile: { path in
            guard let url = root?.appendingPathComponent(path),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else { return false }
            return values.isRegularFile == true && (values.fileSize ?? 0) > 0
        }, hasFont: { UIFont(name: $0, size: 12) != nil })
    }()

    var summary: String {
        "Originaldateien \(count - missing.count)/\(count) · Schriften \(Self.fonts.count - unloaded.count)/\(Self.fonts.count)"
    }

    var details: String {
        var lines = [summary]
        if !unloaded.isEmpty { lines.append("Nicht geladen\n" + unloaded.joined(separator: "\n")) }
        if !missing.isEmpty { lines.append("Fehlt oder leer\n" + missing.joined(separator: "\n")) }
        return lines.joined(separator: "\n")
    }
}

/// One-millisecond buckets keep the sample cost and memory bounded on long runs.
struct FrameTimings {
    private var buckets = [Int](repeating: 0, count: 1001)
    private(set) var count = 0
    private(set) var stalls = 0
    private(set) var worst = 0

    mutating func record(seconds: Double) {
        guard seconds.isFinite, seconds > 0, seconds < Double(Int.max) / 2000 else { return }
        let ms = Int((seconds * 1000).rounded())
        buckets[min(ms, 1000)] += 1
        count += 1
        if seconds >= 0.05 { stalls += 1 }
        worst = max(worst, ms)
    }

    func percentile(_ percent: Int) -> String {
        guard count > 0, (1...100).contains(percent) else { return "n/a" }
        var remaining = (count * percent + 99) / 100
        for (ms, frequency) in buckets.enumerated() {
            remaining -= frequency
            if remaining <= 0 { return ms == 1000 ? "≥1000" : String(ms) }
        }
        return "n/a"
    }

    var summary: String {
        guard count > 0 else { return "Keine Frame-Intervalle gemessen" }
        return "Frame-Abstände ≥50 ms \(stalls) · Maximum \(worst) ms\nP50 / P95 / P99 (ms) \(percentile(50)) / \(percentile(95)) / \(percentile(99))"
    }
}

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
    private var frames = FrameTimings()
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
        frames = FrameTimings()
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
    @objc private func resetFrame() {
        last = 0
        // Discard incomplete opens spanning a background transition.
        pending = nil
    }
    @objc private func sample(_ link: CADisplayLink) {
        guard UIApplication.shared.applicationState == .active else { last = 0; return }
        if last > 0 {
            let gap = link.timestamp - last
            if gap > 0 {
                frames.record(seconds: gap)
                observedActiveSeconds += gap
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
        let revision = Bundle.main.object(forInfoDictionaryKey: "NullMiniRevision") as? String ?? "?"
        let ci = Bundle.main.object(forInfoDictionaryKey: "NullMiniRun") as? Int
        report = """
        \(Date()) · \(UIDevice.current.model) \(UIDevice.current.systemVersion) · Build \(build)
        CI \(ci.map { String($0) } ?? "?") · \(revision.prefix(12))
        \(InstalledAssets.current.details)
        Dauer \(Int(CACurrentMediaTime() - start)) s · Akku \(power)
        Öffnen bis Layout (ms) \(openings)
        \(frames.summary)
        Messbare Frame-Intervalle \(frames.count) / aktive Beobachtung \(Int(observedActiveSeconds.rounded())) s
        RSS-Messpunkte \(memorySamples) (-1 = keine Messung)
        RSS Start / Maximum / Ende (MiB) \(initial) / \(memorySamples == 0 ? -1 : peak) / \(current)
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
    @State private var copied = false
    private let assets = InstalledAssets.current
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if assets.missing.isEmpty && assets.unloaded.isEmpty {
                Label(assets.summary, systemImage: "checkmark.circle").font(.caption)
            } else {
                DisclosureGroup(assets.summary) {
                    Text(assets.details).font(.caption).textSelection(.enabled)
                }
            }
            Button(run.running ? "Messung beenden" : "Messung starten") {
                copied = false
                if run.running { run.end() } else { run.begin() }
            }
            Text("Misst lokal bis zum Beenden. Speicher alle 0,5 s. Bericht vor der nächsten Messung kopieren.").font(.caption)
            if !run.report.isEmpty {
                Button(copied ? "Bericht kopiert" : "Bericht kopieren") {
                    UIPasteboard.general.setItems([["public.utf8-plain-text": run.report]], options: [.localOnly: true])
                    copied = true
                }
                Text(run.report).font(.caption.monospaced()).textSelection(.enabled)
            }
        }.padding()
    }
}
