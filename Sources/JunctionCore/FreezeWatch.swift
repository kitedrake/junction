import Darwin
import Foundation
import os

/// Notices when Junction's window stops responding, and how much memory Junction uses, for the routing log: a freeze
/// is noted with how long it lasted once it ends, and while it lasts once it reaches `ongoing` (in case Junction has to
/// be quit); memory is noted each time it passes another `memoryStep`, with how long Junction had been running. A
/// background timer asks the main thread to answer every quarter of a second. Time the Mac sleeps doesn't count.
public final class FreezeWatch: @unchecked Sendable {
    /// A freeze at least this long is noted when it ends.
    public static let noticeable: TimeInterval = 1
    /// A freeze this long is noted while it lasts.
    public static let ongoing: TimeInterval = 5
    /// Memory is noted each time it passes another multiple of this (1 GB as Activity Monitor counts it).
    public static let memoryStep: UInt64 = 1 << 30
    static let interval: TimeInterval = 0.25
    private static let system = Logger(subsystem: "com.kitedrake.junction", category: "freezes")

    private let lock = NSLock()
    /// When the main thread was asked to answer and hasn't yet (seconds of uptime).
    private var askedAt: TimeInterval?
    private var notedOngoing = false
    private var nextMemoryNote: UInt64 = memoryStep
    private let startedAt: TimeInterval
    private let events: EventLog
    private let memory: @Sendable () -> UInt64?
    private let writesToSystemLog: Bool
    private var timer: DispatchSourceTimer?

    /// `now` is seconds of uptime (`FreezeWatch.uptime()`), as are the times tests pass to `tick` and `answered`.
    /// `systemLog: false` keeps the notes to `events` (tests).
    public init(events: EventLog = .shared, now: TimeInterval = FreezeWatch.uptime(),
                memory: @escaping @Sendable () -> UInt64? = FreezeWatch.footprint, systemLog: Bool = true) {
        self.events = events
        startedAt = now
        self.memory = memory
        writesToSystemLog = systemLog
    }

    deinit {
        timer?.cancel()
    }

    /// Starts asking the main thread to answer.
    public func start() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "com.kitedrake.junction.freeze-watch", qos: .utility))
        timer.schedule(deadline: .now() + Self.interval, repeating: Self.interval, leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in
            guard let self, self.tick(now: Self.uptime()) else { return }
            DispatchQueue.main.async { [weak self] in self?.answered(now: Self.uptime()) }
        }
        lock.withLock {
            self.timer?.cancel()
            self.timer = timer
        }
        timer.resume()
    }

    /// The background timer's step: notes memory passing a step and a freeze that goes on, and returns whether to ask
    /// the main thread now (it isn't already asked).
    func tick(now: TimeInterval) -> Bool {
        let footprint = memory()
        let (ask, notes) = lock.withLock { () -> (Bool, [(RoutingEvent.Kind, String)]) in
            var notes: [(RoutingEvent.Kind, String)] = []
            if let footprint, footprint >= nextMemoryNote {
                nextMemoryNote = (footprint / Self.memoryStep + 1) * Self.memoryStep
                notes.append((footprint >= 2 * Self.memoryStep ? .warning : .info,
                              "Junction uses \(Self.format(footprint)) of memory, \(Self.duration(now - startedAt)) after it started."))
            }
            guard let asked = askedAt else {
                askedAt = now
                return (true, notes)
            }
            if now - asked >= Self.ongoing, !notedOngoing {
                notedOngoing = true
                notes.append((.warning, "The window hasn't responded for \(Self.seconds(now - asked)) so far." + Self.memoryText(footprint)))
            }
            return (false, notes)
        }
        for (kind, message) in notes { note(kind, message) }
        return ask
    }

    /// The main thread answered.
    func answered(now: TimeInterval) {
        let message = lock.withLock { () -> String? in
            guard let asked = askedAt else { return nil }
            askedAt = nil
            let waited = now - asked
            defer { notedOngoing = false }
            if notedOngoing { return "The window responds again after \(Self.seconds(waited))." }
            return waited >= Self.noticeable ? "The window didn't respond for \(Self.seconds(waited))." : nil
        }
        guard let message else { return }
        note(.warning, message + Self.memoryText(memory()))
    }

    private func note(_ kind: RoutingEvent.Kind, _ message: String) {
        events.add(kind, message)
        guard writesToSystemLog else { return }
        switch kind {
        case .info: Self.system.notice("\(message, privacy: .public)")
        case .warning: Self.system.warning("\(message, privacy: .public)")
        case .error: Self.system.error("\(message, privacy: .public)")
        }
    }

    // MARK: Measuring

    /// Seconds since the Mac started, not counting sleep.
    public static func uptime() -> TimeInterval {
        Double(DispatchTime.now().uptimeNanoseconds) / 1e9
    }

    /// The memory Junction uses as Activity Monitor's Memory column shows it (its physical footprint).
    public static func footprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }

    // MARK: Wording

    static func memoryText(_ footprint: UInt64?) -> String {
        footprint.map { " Junction uses \(format($0)) of memory." } ?? ""
    }

    /// "818 MB", "1.4 GB", counted as Activity Monitor and `sample` count memory (1 GB = 1024 MB), in the log's
    /// English whatever the Mac's language.
    static func format(_ bytes: UInt64) -> String {
        let megabytes = Double(bytes) / Double(1 << 20)
        return megabytes < 1024 ? "\(Int(megabytes.rounded())) MB" : String(format: "%.1f GB", megabytes / 1024)
    }

    /// "3.4 s", "12 s".
    static func seconds(_ interval: TimeInterval) -> String {
        interval < 10 ? String(format: "%.1f s", interval) : "\(Int(interval.rounded())) s"
    }

    /// "45 s", "14 min", "2 h 13 min".
    static func duration(_ interval: TimeInterval) -> String {
        let minutes = Int(interval / 60)
        if minutes < 1 { return "\(Int(interval.rounded())) s" }
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(minutes % 60) min"
    }
}
