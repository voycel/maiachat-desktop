import Foundation
import Testing
@testable import MaiaCore

struct ScheduledTaskTests {
    private static var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    // MARK: - Next Fire Date & Labels

    @Test func nextFireDateCalculatesMinutesHoursAndDailyCorrectly() {
        let cal = Self.utcCalendar
        let base = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 8, minute: 30, second: 0))!

        // Minutes
        let every15m = TaskSchedule.everyMinutes(15)
        #expect(every15m.displayLabel == "Every 15 minutes")
        #expect(every15m.nextFireDate(after: base, calendar: cal) == base.addingTimeInterval(15 * 60))

        let every1m = TaskSchedule.everyMinutes(0) // clamped to 1
        #expect(every1m.displayLabel == "Every 1 minute")
        #expect(every1m.nextFireDate(after: base, calendar: cal) == base.addingTimeInterval(60))

        // Hours
        let every1h = TaskSchedule.everyHours(1)
        #expect(every1h.displayLabel == "Every 1 hour")
        #expect(every1h.nextFireDate(after: base, calendar: cal) == base.addingTimeInterval(3600))

        let every2h = TaskSchedule.everyHours(2)
        #expect(every2h.displayLabel == "Every 2 hours")
        #expect(every2h.nextFireDate(after: base, calendar: cal) == base.addingTimeInterval(7200))

        // Daily: later today (08:30 -> 09:00 same day)
        let dailyMorning = TaskSchedule.daily(hour: 9, minute: 0)
        #expect(dailyMorning.displayLabel == "Daily at 09:00")
        let expectedSameDay = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 9, minute: 0, second: 0))!
        #expect(dailyMorning.nextFireDate(after: base, calendar: cal) == expectedSameDay)

        // Daily: already passed today (08:30 -> 08:00 next day)
        let dailyEarlier = TaskSchedule.daily(hour: 8, minute: 0)
        #expect(dailyEarlier.displayLabel == "Daily at 08:00")
        let expectedNextDay = cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 8, minute: 0, second: 0))!
        #expect(dailyEarlier.nextFireDate(after: base, calendar: cal) == expectedNextDay)
    }

    // MARK: - JSON Persistence Round-Trip & Run History Cap

    @Test func storePersistsAndReloadsTasksWithHistoryCapAndTemplate() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "maiachat-sched-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ScheduledTaskStore(fileURL: tempDir.appending(path: "scheduled-tasks.json"))
        #expect(store.load().isEmpty)

        let baseDate = Date(timeIntervalSince1970: 1_796_990_000)
        var task = ScheduledTask(
            name: "Nightly test check",
            prompt: "Run swift test and summarize results",
            workspacePath: "/tmp/demo-workspace",
            schedule: .daily(hour: 9, minute: 15),
            isEnabled: true,
            allowComputerControl: false,
            createdAt: baseDate
        )

        // Record 13 runs and confirm history caps cleanly at 10 newest-first
        for i in 1...13 {
            let started = baseDate.addingTimeInterval(Double(i * 60))
            let finished = started.addingTimeInterval(5)
            task.recordRun(ScheduledTaskRunRecord(
                startedAt: started,
                finishedAt: finished,
                status: .succeeded,
                summary: "Run #\(i)"
            ))
        }
        #expect(task.runHistory.count == ScheduledTask.maxRunHistoryCount)
        #expect(task.runHistory.first?.summary == "Run #13")
        #expect(task.runHistory.last?.summary == "Run #4")

        let starter = ScheduledTask.ebayGPUDealTemplate(workspacePath: "/tmp/demo-workspace", now: baseDate)
        #expect(!starter.isEnabled)
        #expect(starter.allowComputerControl)
        #expect(starter.schedule == .everyHours(2))

        try store.save([task, starter])
        let reloaded = store.load()
        #expect(reloaded.count == 2)
        #expect(reloaded[0].name == "Nightly test check")
        #expect(reloaded[0].runHistory.count == 10)
        #expect(reloaded[0].schedule == .daily(hour: 9, minute: 15))
        #expect(reloaded[1].name == "eBay GPU Deal Check")
        #expect(!reloaded[1].isEnabled)
    }

    // MARK: - Due Trigger, Overlap Guard & Panic-Stop

    @Test func schedulerTriggersDueTasksPreventsOverlapAndRespectsPanicStop() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "maiachat-sched-runner-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ScheduledTaskStore(fileURL: tempDir.appending(path: "scheduled-tasks.json"))
        let baseDate = Date(timeIntervalSince1970: 1_797_000_000)

        let dueTask = ScheduledTask(
            name: "Hourly GPU check",
            prompt: "Check GPU listings",
            workspacePath: "/tmp/ws",
            schedule: .everyHours(1),
            isEnabled: true,
            allowComputerControl: true,
            createdAt: baseDate.addingTimeInterval(-7200),
            nextRunAt: baseDate.addingTimeInterval(-60)
        )
        let disabledTask = ScheduledTask(
            name: "Disabled task",
            prompt: "Should not run",
            workspacePath: "/tmp/ws",
            schedule: .everyMinutes(5),
            isEnabled: false,
            allowComputerControl: false,
            createdAt: baseDate.addingTimeInterval(-7200),
            nextRunAt: baseDate.addingTimeInterval(-60)
        )
        try store.save([dueTask, disabledTask])

        actor Counter {
            var count = 0
            func inc() -> Int { count += 1; return count }
            func value() -> Int { count }
        }
        let counter = Counter()
        let isolatedGuard = ComputerUseSafetyGuard(scope: .browserOnly)

        let scheduler = ScheduledTaskScheduler(
            store: store,
            pollIntervalSeconds: 15,
            calendar: Self.utcCalendar,
            clock: { baseDate },
            safetyGuard: isolatedGuard,
            executor: { _ in
                _ = await counter.inc()
                try await Task.sleep(nanoseconds: 120_000_000)
                return ScheduledTaskExecutionResult(succeeded: true, summary: "Checked 3 prices")
            }
        )

        // Launch two overlapping runs for the same task concurrently — second must be rejected by overlap guard.
        async let firstRun = scheduler.runNow(taskID: dueTask.id)
        try await Task.sleep(nanoseconds: 25_000_000)
        let overlappingRun = await scheduler.runNow(taskID: dueTask.id)
        let firstRecord = await firstRun

        #expect(firstRecord?.status == .succeeded)
        #expect(overlappingRun == nil)
        #expect(await counter.value() == 1)

        // Advance time past nextRunAt (+2 hours) and call tick() — only enabled dueTask runs.
        let future = baseDate.addingTimeInterval(7200)
        let fired = await scheduler.tick(now: future)
        #expect(fired == [dueTask.id])
        #expect(await counter.value() == 2)

        // Trigger Panic-Stop on safetyGuard — Computer Control task must fail safely without calling executor.
        isolatedGuard.triggerPanicStop(reason: "Test panic stop")
        let panicRecord = await scheduler.runNow(taskID: dueTask.id)
        #expect(panicRecord?.status == .failed)
        #expect(panicRecord?.errorMessage?.contains("Panic-Stop") == true)
        #expect(await counter.value() == 2)

        // Confirm persisted history matches
        let persisted = store.load()
        let savedDue = persisted.first { $0.id == dueTask.id }
        #expect(savedDue?.runHistory.count == 3)
        #expect(savedDue?.lastStatus == .failed)
    }

    // MARK: - Portability

    @Test func scheduledTaskFilesContainZeroHardcodedUserPaths() throws {
        let forbiddenFragment = "/Users/"
        let thisFileURL = URL(fileURLWithPath: #filePath)
        let repoRoot = thisFileURL
            .deletingLastPathComponent() // MaiaCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // macos-swift

        let relativeFiles = [
            "Sources/MaiaCore/LocalEngines/ScheduledTaskStore.swift",
            "Sources/MaiaCore/LocalEngines/ScheduledTaskRunner.swift",
            "Sources/MaiaChat/Workspace/ScheduledTasksView.swift",
        ]

        for relativePath in relativeFiles {
            let fileURL = repoRoot.appending(path: relativePath)
            let contents = try String(contentsOf: fileURL, encoding: .utf8)
            #expect(
                !contents.contains(forbiddenFragment),
                "Found hardcoded user path in \(relativePath)"
            )
        }

        let defaultURL = ScheduledTaskStore.defaultFileURL()
        #expect(defaultURL.lastPathComponent == "scheduled-tasks.json")
        #expect(defaultURL.deletingLastPathComponent().lastPathComponent == "MaiaChat")
    }
}
