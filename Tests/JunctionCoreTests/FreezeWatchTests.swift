import XCTest
@testable import JunctionCore

/// The memory a test's watch reads, changed as the test goes.
private final class FakeMemory: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: UInt64

    init(_ bytes: UInt64) { self.bytes = bytes }

    var value: UInt64 {
        get { lock.withLock { bytes } }
        set { lock.withLock { bytes = newValue } }
    }
}

final class FreezeWatchTests: XCTestCase {
    private let megabyte: UInt64 = 1 << 20
    private let gigabyte: UInt64 = 1 << 30

    private func watch(memory: FakeMemory) -> (FreezeWatch, EventLog) {
        let log = EventLog(file: nil)
        return (FreezeWatch(events: log, now: 1000, memory: { memory.value }, systemLog: false), log)
    }

    func testAPromptAnswerNotesNothingAndAFreezeIsNotedWithItsLengthAndTheMemory() {
        let memory = FakeMemory(818 * megabyte)
        let (watch, log) = watch(memory: memory)
        XCTAssertTrue(watch.tick(now: 1000.25), "asks the main thread")
        watch.answered(now: 1000.26)
        XCTAssertTrue(log.recent.isEmpty, "an answer within a second is no freeze")

        XCTAssertTrue(watch.tick(now: 1000.5))
        XCTAssertFalse(watch.tick(now: 1000.75), "doesn't ask again while it waits")
        XCTAssertFalse(watch.tick(now: 1003))
        watch.answered(now: 1003.9)
        XCTAssertEqual(log.recent.map(\.kind), [.warning])
        let line = log.recent.first?.message ?? ""
        XCTAssertTrue(line.hasPrefix("The window didn't respond for 3.4 s."), line)
        XCTAssertTrue(line.contains("Junction uses 818 MB of memory."), line)

        XCTAssertTrue(watch.tick(now: 1004), "asks again once answered")
        watch.answered(now: 1004.1)
        XCTAssertEqual(log.recent.count, 1)
    }

    func testAFreezeThatGoesOnIsNotedWhileItLastsAndAgainWhenItEnds() {
        let memory = FakeMemory(900 * megabyte)
        let (watch, log) = watch(memory: memory)
        XCTAssertTrue(watch.tick(now: 1000.25))
        XCTAssertFalse(watch.tick(now: 1004))
        XCTAssertTrue(log.recent.isEmpty, "not yet five seconds")
        XCTAssertFalse(watch.tick(now: 1005.75))
        XCTAssertFalse(watch.tick(now: 1009), "noted once while it lasts")
        XCTAssertEqual(log.recent.map(\.message), ["The window hasn't responded for 5.5 s so far. Junction uses 900 MB of memory."])

        watch.answered(now: 1042.25)
        XCTAssertEqual(log.recent.last?.message, "The window responds again after 42 s. Junction uses 900 MB of memory.")
        XCTAssertEqual(log.recent.map(\.kind), [.warning, .warning])

        // The next freeze is noted afresh.
        XCTAssertTrue(watch.tick(now: 1043))
        XCTAssertFalse(watch.tick(now: 1049))
        XCTAssertEqual(log.recent.count, 3)
    }

    func testMemoryIsNotedEachTimeItPassesAnotherGigabyteWithHowLongJunctionHadRun() {
        let memory = FakeMemory(900 * megabyte)
        let (watch, log) = watch(memory: memory)
        _ = watch.tick(now: 1030)
        watch.answered(now: 1030.1)
        XCTAssertTrue(log.recent.isEmpty, "under 1 GB")

        memory.value = gigabyte + 100 * megabyte
        _ = watch.tick(now: 1000 + 14 * 60)
        watch.answered(now: 1000 + 14 * 60 + 0.1)
        XCTAssertEqual(log.recent.count, 1)
        XCTAssertEqual(log.recent.last?.kind, .info)
        XCTAssertEqual(log.recent.last?.message, "Junction uses 1.1 GB of memory, 14 min after it started.")

        memory.value = gigabyte + 500 * megabyte
        _ = watch.tick(now: 2000)
        watch.answered(now: 2000.1)
        memory.value = gigabyte  // memory that drops and comes back isn't noted again
        _ = watch.tick(now: 2001)
        watch.answered(now: 2001.1)
        memory.value = gigabyte + 600 * megabyte
        _ = watch.tick(now: 2002)
        watch.answered(now: 2002.1)
        XCTAssertEqual(log.recent.count, 1, "still between 1 and 2 GB")

        memory.value = 3 * gigabyte + 10 * megabyte  // a jump past two steps is one note
        _ = watch.tick(now: 1000 + 2 * 3600 + 13 * 60)
        XCTAssertEqual(log.recent.count, 2)
        XCTAssertEqual(log.recent.last?.kind, .warning, "2 GB and more is a warning")
        XCTAssertEqual(log.recent.last?.message, "Junction uses 3.0 GB of memory, 2 h 13 min after it started.")
        watch.answered(now: 1000 + 2 * 3600 + 13 * 60 + 0.1)
        memory.value = 3 * gigabyte + 900 * megabyte
        _ = watch.tick(now: 9000)
        XCTAssertEqual(log.recent.count, 2, "the next note waits for 4 GB")
    }

    func testAnAnswerWithoutAQuestionIsIgnored() {
        let (watch, log) = watch(memory: FakeMemory(0))
        watch.answered(now: 1100)
        XCTAssertTrue(log.recent.isEmpty)
    }

    func testTheRunningWatchAsksTheMainThreadAndNotesARealFreeze() {
        let log = EventLog(file: nil)
        let watch = FreezeWatch(events: log, systemLog: false)
        watch.start()
        // Let it ask and be answered a few times, then hold the main thread for 1.5 s.
        func freezes() -> [String] { log.recent.map(\.message).filter { $0.hasPrefix("The window") } }
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        XCTAssertEqual(freezes(), [])
        Thread.sleep(forTimeInterval: 1.5)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(freezes().count, 1, freezes().joined(separator: "\n"))
        XCTAssertTrue(freezes().first?.hasPrefix("The window didn't respond for 1.") == true, freezes().first ?? "")
    }

    func testTheFootprintIsReadAndWordsComeOutAsActivityMonitorShowsThem() {
        let footprint = FreezeWatch.footprint() ?? 0
        XCTAssertGreaterThan(footprint, 1 << 20, "a running process uses more than a megabyte")
        XCTAssertEqual(FreezeWatch.format(818 << 20), "818 MB")
        XCTAssertEqual(FreezeWatch.format((1 << 30) + (400 << 20)), "1.4 GB")
        XCTAssertEqual(FreezeWatch.seconds(3.44), "3.4 s")
        XCTAssertEqual(FreezeWatch.seconds(42.4), "42 s")
        XCTAssertEqual(FreezeWatch.duration(45), "45 s")
        XCTAssertEqual(FreezeWatch.duration(14 * 60 + 5), "14 min")
        XCTAssertEqual(FreezeWatch.duration(2 * 3600 + 13 * 60), "2 h 13 min")
    }
}
