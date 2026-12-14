import Foundation
import Combine
import TokenisleCore

/// Timer state machine, tags, completion card, study history queries, monotonic clock,
/// midnight / daylight-saving boundaries, relaunch, timer logic edge cases and redraw savings.
extension TokenisleTestRunner {
    static func runTimerStoreTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }

        // 1. TimerStore tests
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleTest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = TimerStore(paths: PersistencePaths(baseDirectory: dir), enableSystemAlerts: false)

            store.setCustomFocusMinutes(100)
            check(store.formattedTime == "100:00", "pomodoro 100m format")
            check(abs(store.completedFraction - 0.0) < 0.001, "pomodoro initial fraction 0")

            store.simulateElapsed(50 * 60)
            check(abs(store.completedFraction - 0.5) < 0.001, "pomodoro 50/100 == 0.5")
            check(store.formattedTime == "50:00", "pomodoro 50:00 remaining")

            store.setMode(.stopwatch)
            store.simulateElapsed(30 * 60)
            check(abs(store.completedFraction - 0.5) < 0.001, "stopwatch 30/60 == 0.5")
            check(store.formattedTime == "30:00", "stopwatch 30:00 elapsed")

            let initialCount = store.tags.count
            let added = store.addTag(name: "Physics", colorHex: "#EC4899")
            check(added != nil && store.tags.count == initialCount + 1, "add custom tag")
            check(store.currentTag?.name == "Physics", "auto select added tag")
            if let id = added?.id {
                store.renameTag(id: id, name: "Quantum", colorHex: "#8B5CF6")
                check(store.currentTag?.name == "Quantum" && store.currentTag?.colorHex == "#8B5CF6", "rename & recolor tag")
                store.deleteTag(id: id)
                check(store.tags.count == initialCount, "delete tag")
            }
            let reloaded = TimerStore(paths: PersistencePaths(baseDirectory: dir), enableSystemAlerts: false)
            check(reloaded.tags.count == initialCount, "tag persistence roundtrip")
        }

        // 2b. Completion card + settings compatibility
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleTest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = TimerStore(paths: PersistencePaths(baseDirectory: dir), enableSystemAlerts: false)
            check(store.activeCompletionInfo == nil, "no completion info at launch")

            store.setCustomFocusMinutes(25)
            store.start()
            store.simulateElapsed(25 * 60)
            let info = store.activeCompletionInfo
            check(info?.completedPhase == .focus && info?.completedMinutes == 25, "focus completion recorded")
            check(info?.nextPhase == .shortBreak && info?.nextPhaseMinutes == store.settings.shortBreakMinutes, "completion points at short break")
            check(info?.tagName == store.currentTag?.name, "completion carries the tag")
            check(!store.isRunning && store.phase == .shortBreak, "timer waits on the next phase")

            store.startNextPhaseFromCompletion()
            check(store.activeCompletionInfo == nil && store.isRunning, "start next phase clears the card")

            store.simulateElapsed(TimeInterval(store.settings.shortBreakMinutes * 60))
            check(store.activeCompletionInfo?.completedPhase == .shortBreak && store.activeCompletionInfo?.nextPhase == .focus, "break completion points back at focus")
            store.dismissCompletionInfo()
            check(store.activeCompletionInfo == nil && !store.isRunning, "dismiss clears without starting")

            store.triggerPreviewCompletionAlert()
            check(store.activeCompletionInfo != nil && !store.isRunning && store.phase == .focus, "preview does not touch the timer")
            store.dismissCompletionInfo()

            let legacy = #"{"showMenuBar":true,"showDynamicIsland":true,"hideIslandWhenIdle":false}"#.data(using: .utf8)!
            let decoded = try? JSONDecoder().decode(SurfaceSettings.self, from: legacy)
            check(decoded?.expandIslandOnCompletion == true, "v1.0.x settings decode with completion card on")
        }

        // 11. Study history queries
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleTest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let paths = PersistencePaths(baseDirectory: dir)
            let store = TimerStore(paths: paths, enableSystemAlerts: false)

            check(store.sessions(in: .all).isEmpty && store.tagSummaries(in: .all).isEmpty, "a fresh store has no history")

            let cal = Calendar.current
            let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 12)) ?? Date()
            let startOfToday = cal.startOfDay(for: now)
            func at(daysAgo: Int, hour: Int) -> Date {
                let day = cal.date(byAdding: .day, value: -daysAgo, to: startOfToday) ?? startOfToday
                return cal.date(byAdding: .hour, value: hour, to: day) ?? day
            }
            let math = store.tags.first(where: { $0.name == "Math" })
            let cs = store.tags.first(where: { $0.name == "CS" })
            check(math != nil && cs != nil, "default tags include Math and CS")

            let todayLate = CompletedSession(tagId: math?.id, tagName: "Math", mode: .pomodoro, durationSeconds: 1500, endedAt: at(daysAgo: 0, hour: 10))
            let todayEarly = CompletedSession(tagId: cs?.id, tagName: "CS", mode: .stopwatch, durationSeconds: 900, endedAt: at(daysAgo: 0, hour: 9))
            let threeDaysAgo = CompletedSession(tagId: math?.id, tagName: "Math", mode: .pomodoro, durationSeconds: 3000, endedAt: at(daysAgo: 3, hour: 12))
            let sixDaysAgoMidnight = CompletedSession(tagId: cs?.id, tagName: "CS", mode: .pomodoro, durationSeconds: 300, endedAt: at(daysAgo: 6, hour: 0))
            let justOutsideWeek = CompletedSession(tagId: nil, tagName: "Reading", mode: .pomodoro, durationSeconds: 120, endedAt: at(daysAgo: 6, hour: 0).addingTimeInterval(-1))
            let tenDaysAgo = CompletedSession(tagId: nil, tagName: "Ghost", mode: .stopwatch, durationSeconds: 600, endedAt: at(daysAgo: 10, hour: 12))
            // Stored out of order on purpose: queries sort by themselves.
            store.sessions = [threeDaysAgo, tenDaysAgo, todayEarly, justOutsideWeek, todayLate, sixDaysAgoMidnight]

            let today = store.sessions(in: .today, now: now)
            check(today.map(\.id) == [todayLate.id, todayEarly.id], "today: only today's sessions, newest first")

            let week = store.sessions(in: .last7Days, now: now)
            check(week.map(\.id) == [todayLate.id, todayEarly.id, threeDaysAgo.id, sixDaysAgoMidnight.id], "7 days: today plus the six days before, newest first")
            check(!week.contains(justOutsideWeek), "7 days: one second before the window is out")

            let all = store.sessions(in: .all, now: now)
            check(all.count == 6 && all.first?.id == todayLate.id && all.last?.id == tenDaysAgo.id, "all: everything, newest first")
            check(store.sessions(in: .today, now: at(daysAgo: 20, hour: 12)).isEmpty, "a day with nothing recorded is empty")

            let todaySummary = store.tagSummaries(in: .today, now: now)
            check(todaySummary.map(\.tagName) == ["Math", "CS"], "summaries: largest share first")
            check(todaySummary.first?.totalSeconds == 1500 && todaySummary.first?.sessionCount == 1, "summaries: per-tag totals")
            check(abs((todaySummary.first?.fraction ?? 0) - 0.625) < 0.0001 && abs((todaySummary.last?.fraction ?? 0) - 0.375) < 0.0001, "summaries: fractions of the range total")
            check(todaySummary.first?.colorHex == math?.colorHex && todaySummary.last?.colorHex == cs?.colorHex, "summaries: carry the tag color")
            check(todaySummary.first?.id == "Math", "summary id is the tag name")

            let weekSummary = store.tagSummaries(in: .last7Days, now: now)
            check(weekSummary.count == 2 && weekSummary.first?.tagName == "Math" && weekSummary.first?.totalSeconds == 4500 && weekSummary.first?.sessionCount == 2, "summaries: sessions of one tag are merged")
            check(weekSummary.last?.totalSeconds == 1200 && weekSummary.last?.sessionCount == 2, "summaries: second tag merged too")
            check(abs(weekSummary.reduce(0) { $0 + $1.fraction } - 1.0) < 0.0001, "summaries: fractions add up to 1")

            let allSummary = store.tagSummaries(in: .all, now: now)
            check(allSummary.count == 4, "summaries: one row per tag name")
            let ghostSummary = allSummary.first(where: { $0.tagName == "Ghost" })
            let readingSummary = allSummary.first(where: { $0.tagName == "Reading" })
            let readingTag = store.tags.first(where: { $0.name == "Reading" })
            check(ghostSummary?.colorHex == TimerStore.orphanTagColorHex, "a deleted tag falls back to the neutral color")
            check(readingSummary != nil && readingSummary?.colorHex == readingTag?.colorHex, "a session without a tag id is matched by name")

            if let mathId = math?.id {
                store.renameTag(id: mathId, name: "Maths", colorHex: "#EF4444")
                check(store.tagSummaries(in: .today, now: now).first?.colorHex == "#EF4444", "a renamed tag is still found by id")
                check(store.tagColorHex(tagId: mathId, tagName: "Math") == "#EF4444", "tag color lookup prefers the id")
            }

            store.deleteSession(id: todayLate.id)
            check(store.sessions(in: .today, now: now).map(\.id) == [todayEarly.id], "delete removes exactly one session")
            check(store.sessions.count == 5, "delete leaves the rest alone")
            store.deleteSession(id: UUID())
            check(store.sessions.count == 5, "deleting an unknown id changes nothing")
            check(TimerStore(paths: paths, enableSystemAlerts: false).sessions.count == 5, "delete is saved")

            store.clearAllSessions()
            check(store.sessions.isEmpty && store.sessions(in: .all, now: now).isEmpty && store.tagSummaries(in: .all, now: now).isEmpty, "clear all empties the history")
            let reloaded = TimerStore(paths: paths, enableSystemAlerts: false)
            check(reloaded.sessions.isEmpty, "clear all is saved")
            check(reloaded.tags.count == store.tags.count, "clear all keeps the tags")
        }

        // 14. Timing: monotonic clock, system time changes, sleep
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleTest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            var mono: TimeInterval = 10_000
            var wall = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 23, minute: 50)) ?? Date()
            let store = TimerStore(paths: PersistencePaths(baseDirectory: dir), enableSystemAlerts: false,
                                   monotonicNow: { mono }, wallNow: { wall })
            store.setCustomFocusMinutes(25)
            store.start()
            mono += 90; store.tick()
            check(abs(store.elapsedSeconds - 90) < 0.001, "elapsed follows the monotonic clock")
            wall = wall.addingTimeInterval(-3600); mono += 10; store.tick()
            check(abs(store.elapsedSeconds - 100) < 0.001, "setting the system clock back does not freeze the timer")
            wall = wall.addingTimeInterval(86_400); mono += 5; store.tick()
            check(abs(store.elapsedSeconds - 105) < 0.001, "setting the system clock forward does not jump the timer")
            wall = wall.addingTimeInterval(-86_400 + 3600)

            store.pause()
            mono += 500; store.tick()
            check(abs(store.elapsedSeconds - 105) < 0.001 && !store.isRunning, "paused time does not count")
            store.start()
            mono += 15; store.tick()
            check(abs(store.elapsedSeconds - 120) < 0.001, "resuming continues from the paused value")

            // Lid closed for two hours mid-focus (the clock keeps running through sleep), waking after midnight.
            wall = wall.addingTimeInterval(7200)
            mono += 7200; store.tick()
            check(!store.isRunning && store.phase == .shortBreak, "a focus block that ran out during sleep completes on wake")
            check(store.sessions.count == 1 && store.sessions.first?.durationSeconds == 1500, "it records the planned length, not the sleep time")
            check(store.sessions.first?.endedAt == wall, "it is stamped with the wake-up wall time")
            check(Calendar.current.isDate(store.sessions.first?.endedAt ?? .distantPast, inSameDayAs: wall) && store.todaySessionCount == 1, "a session that ended after midnight counts for the new day")

            // Stopwatch across a system time change records the real elapsed time.
            store.setMode(.stopwatch)
            store.start()
            mono += 600; wall = wall.addingTimeInterval(-7200); store.tick()
            store.reset()
            check(store.sessions.count == 2 && store.sessions.last?.durationSeconds == 600, "stopwatch length ignores a clock change")
            check(TimerStore.systemMonotonicNow() > 0, "system monotonic clock is readable")
        }

        // 15. Local-day boundaries: midnight and daylight saving
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleTest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = TimerStore(paths: PersistencePaths(baseDirectory: dir), enableSystemAlerts: false)
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
            func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int, _ min: Int, _ s: Int = 0) -> Date {
                cal.date(from: DateComponents(year: y, month: m, day: day, hour: h, minute: min, second: s)) ?? Date()
            }
            func session(_ end: Date, _ secs: Int = 1500) -> CompletedSession {
                CompletedSession(tagId: nil, tagName: "Math", mode: .pomodoro, durationSeconds: secs, endedAt: end)
            }

            let crossing = session(d(2026, 12, 9, 0, 10), 2400)      // 23:30 -> 00:10
            let lastMinute = session(d(2026, 12, 8, 23, 59, 59))
            let firstSecond = session(d(2026, 12, 9, 0, 0, 0))
            store.sessions = [crossing, lastMinute, firstSecond]
            let afterMidnight = d(2026, 12, 9, 0, 20)
            let today = store.sessions(in: .today, now: afterMidnight, calendar: cal)
            check(Set(today.map(\.id)) == [crossing.id, firstSecond.id], "today starts at local midnight; a session is counted on the day it ended")
            check(store.sessions(in: .last7Days, now: afterMidnight, calendar: cal).count == 3, "7 days includes yesterday's last minute")
            check(store.tagSummaries(in: .today, now: afterMidnight, calendar: cal).first?.totalSeconds == 3900, "a session crossing midnight is counted whole on the new day")

            // Spring forward (2026-03-08 has 23 hours in Vancouver).
            let springStart = session(d(2026, 3, 8, 0, 30))
            let beforeWindow = session(d(2026, 3, 7, 23, 30))
            store.sessions = [springStart, beforeWindow]
            let week = store.sessions(in: .last7Days, now: d(2026, 3, 14, 12, 0), calendar: cal)
            check(week.map(\.id) == [springStart.id], "7-day window starts at local midnight across a DST change")
            check(store.sessions(in: .today, now: d(2026, 3, 8, 23, 30), calendar: cal).map(\.id) == [springStart.id], "a 23-hour day is still one day")

            // Fall back (2026-11-01 has 25 hours).
            let earlyFallBack = session(d(2026, 11, 1, 0, 30))
            let lateFallBack = session(d(2026, 11, 1, 23, 45))
            let nextDay = session(d(2026, 11, 2, 0, 5))
            store.sessions = [earlyFallBack, lateFallBack, nextDay]
            check(Set(store.sessions(in: .today, now: d(2026, 11, 1, 23, 50), calendar: cal).map(\.id)) == [earlyFallBack.id, lateFallBack.id], "a 25-hour day is still one day")
            check(store.sessions(in: .today, now: d(2026, 11, 2, 9, 0), calendar: cal).map(\.id) == [nextDay.id], "the day after the change starts at its own midnight")
        }

        // 16. Quit while paused, then relaunch
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleTest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let paths = PersistencePaths(baseDirectory: dir)
            var mono: TimeInterval = 50
            let store = TimerStore(paths: paths, enableSystemAlerts: false, monotonicNow: { mono })
            store.setCustomFocusMinutes(1)
            store.start(); mono += 60; store.tick()        // one focus block done -> short break
            store.start(); mono += 30; store.tick(); store.pause()
            check(store.phase == .shortBreak && store.sessions.count == 1 && !store.isRunning, "paused mid-break before quitting")
            let relaunched = TimerStore(paths: paths, enableSystemAlerts: false)
            check(relaunched.sessions.count == 1 && relaunched.sessions.first?.id == store.sessions.first?.id, "relaunch keeps the history, nothing extra recorded")
            check(relaunched.phase == .shortBreak && relaunched.settings.focusMinutes == 1, "relaunch keeps the phase and settings")
            check(!relaunched.isRunning, "relaunch never starts the timer by itself")
        }

        // 23. Timer logic: stopwatch minutes, mode switches, settings clamps, completion alerts
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleTest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            var mono: TimeInterval = 1000
            let store = TimerStore(paths: PersistencePaths(baseDirectory: dir), enableSystemAlerts: false, monotonicNow: { mono })
            store.setMode(.stopwatch)
            store.start()
            mono += 1
            store.tick()
            check(store.compactMinutes == 0, "stopwatch side island reads 0 one second in (was 1)")
            mono += 20 * 60
            store.tick()
            check(store.compactMinutes == 20, "stopwatch side island counts whole minutes done")
            let before = store.sessions.count
            store.setMode(.pomodoro)
            check(store.sessions.count == before + 1 && store.sessions.last?.durationSeconds == 20 * 60 + 1, "leaving the stopwatch keeps the timed session")
            check(store.mode == .pomodoro && store.elapsedSeconds == 0, "mode switch still starts fresh")
            check(store.compactMinutes == store.settings.focusMinutes, "pomodoro side island shows minutes left")

            store.setMode(.stopwatch)
            store.start()
            mono += 30
            store.tick()
            let count = store.sessions.count
            store.setMode(.pomodoro)
            check(store.sessions.count == count, "under a minute of stopwatch is not logged, same as Reset")

            var s = store.settings
            s.focusMinutes = 0
            s.shortBreakMinutes = 500
            s.longBreakMinutes = -3
            s.stopwatchCycleMinutes = 1
            store.updateSettings(s)
            check(store.settings.focusMinutes == 1 && store.settings.shortBreakMinutes == 60 && store.settings.longBreakMinutes == 1 && store.settings.stopwatchCycleMinutes == 5, "updateSettings clamps to the Settings ranges")

            store.prefersEnglish = true
            store.triggerPreviewCompletionAlert()
            check(store.activeCompletionInfo?.todaySummary.hasPrefix("Today") == true, "completion summary follows the app language")
            store.prefersEnglish = false
            store.triggerPreviewCompletionAlert()
            check(store.activeCompletionInfo?.todaySummary.hasPrefix("今日") == true, "completion summary in Chinese")

            let both = PhaseCompletionAlertPlan.make(soundEnabled: true, notificationsEnabled: true, islandPresentsCompletion: false)
            check(both.playAppSound && both.sendBanner && !both.bannerSound, "sound + banner rings once, not twice")
            let bannerOnly = PhaseCompletionAlertPlan.make(soundEnabled: false, notificationsEnabled: true, islandPresentsCompletion: false)
            check(!bannerOnly.playAppSound && bannerOnly.sendBanner && !bannerOnly.bannerSound, "banner stays silent when app sound is off")
            check(!PhaseCompletionAlertPlan.make(soundEnabled: true, notificationsEnabled: true, islandPresentsCompletion: true).sendBanner, "no banner while the island shows its card")
            check(NotificationPermissionStep.next(for: .notDetermined) == .askThenPost, "permission is asked when the first banner is due")
            check(NotificationPermissionStep.next(for: .denied) == .skip, "a refusal is not asked again")
            check(NotificationPermissionStep.next(for: .authorized) == .post && NotificationPermissionStep.next(for: .provisional) == .post, "granted posts directly")
        }

        // Study History text (StudyFormatting)
        do {
            check(StudyFormatting.durationText(0) == "0m", "nothing recorded shows 0m")
            check(StudyFormatting.durationText(1) == "<1m" && StudyFormatting.durationText(59) == "<1m", "under a minute shows <1m")
            check(StudyFormatting.durationText(60) == "1m" && StudyFormatting.durationText(25 * 60 + 59) == "25m", "minutes round down")
            check(StudyFormatting.durationText(3600) == "1h 0m", "a full hour keeps 0m")
            check(StudyFormatting.durationText(3600 + 5 * 60 + 30) == "1h 5m", "hours and minutes")
            check(StudyFormatting.durationText(26 * 3600) == "26h 0m", "no day unit for long totals")

            let utc = TimeZone(identifier: "UTC")!
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = utc
            func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
                calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
            }
            let now = date(2026, 12, 9, 15, 0)
            let today = date(2026, 12, 9, 14, 5)
            let earlierThisYear = date(2026, 3, 2, 9, 30)
            let lastYear = date(2025, 12, 31, 23, 50)
            check(StudyFormatting.endedAtTemplate(today, now: now, calendar: calendar) == "HHmm", "today's sessions show the time only")
            check(StudyFormatting.endedAtTemplate(earlierThisYear, now: now, calendar: calendar) == "MMMdHHmm", "this year's sessions add the date")
            check(StudyFormatting.endedAtTemplate(lastYear, now: now, calendar: calendar) == "yMMMdHHmm", "older sessions add the year")

            let todayEN = StudyFormatting.endedAtText(today, now: now, english: true, calendar: calendar, timeZone: utc)
            let todayZH = StudyFormatting.endedAtText(today, now: now, english: false, calendar: calendar, timeZone: utc)
            check(todayEN == "14:05" && todayZH == "14:05", "today's time is 24-hour in both languages")
            let yearEN = StudyFormatting.endedAtText(earlierThisYear, now: now, english: true, calendar: calendar, timeZone: utc)
            let yearZH = StudyFormatting.endedAtText(earlierThisYear, now: now, english: false, calendar: calendar, timeZone: utc)
            check(yearEN.contains("Mar") && yearEN.contains("09:30") && !yearEN.contains("2026"), "English date this year has month, no year")
            check(yearZH.contains("3月") && yearZH.contains("09:30") && !yearZH.contains("2026"), "Chinese date this year has month, no year")
            let oldEN = StudyFormatting.endedAtText(lastYear, now: now, english: true, calendar: calendar, timeZone: utc)
            check(oldEN.contains("2025") && oldEN.contains("Dec") && oldEN.contains("23:50"), "older sessions include the year")
            check(StudyFormatting.endedAtText(today, now: now, english: true, calendar: calendar, timeZone: utc) == todayEN, "cached formatter gives the same text")
            // Month names follow the in-app language, not the macOS one (Token Ledger month labels).
            check(StudyFormatting.localeIdentifier(for: .zhHans) == "zh_Hans_CN", "Simplified Chinese dates use the zh_Hans locale")
            check(StudyFormatting.localeIdentifier(for: .english) == "en_US", "English dates use the en_US locale")
            check(Set(ResolvedLanguage.allCases.map(StudyFormatting.localeIdentifier(for:))).count == ResolvedLanguage.allCases.count, "every language has its own date locale")
        }

        // Redraw savings: no publish for unchanged values, single-pass totals, contrast cache.
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleTest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = TimerStore(paths: PersistencePaths(baseDirectory: dir), enableSystemAlerts: false)
            var publishes = 0
            let token = store.objectWillChange.sink { _ in publishes += 1 }

            store.reset()
            check(publishes == 0, "reset on an idle timer publishes nothing")
            store.dismissCompletionInfo()
            check(publishes == 0, "dismissing an absent completion card publishes nothing")
            store.setCustomFocusMinutes(store.settings.focusMinutes)
            check(publishes == 0, "choosing the current focus length publishes nothing")
            store.selectTag(id: store.selectedTagId)
            check(publishes == 0, "re-selecting the current tag publishes nothing")

            store.setCustomFocusMinutes(store.settings.focusMinutes == 30 ? 45 : 30)
            check(publishes > 0, "a new focus length still publishes")
            let focus = store.settings.focusMinutes
            check(focus == 30 || focus == 45, "new focus length stored")

            store.start()
            check(store.isRunning && store.activeCompletionInfo == nil, "start without a card still starts")
            store.simulateElapsed(90)
            publishes = 0
            store.reset()
            check(publishes > 0 && !store.isRunning && store.elapsedSeconds == 0, "reset of a running timer still publishes and clears")
            check(!store.hasActiveSession, "no active session after reset")

            store.start()
            store.simulateElapsed(TimeInterval(store.settings.focusMinutes * 60))
            check(store.activeCompletionInfo != nil, "completion card appears")
            publishes = 0
            store.dismissCompletionInfo()
            check(publishes > 0 && store.activeCompletionInfo == nil, "dismissing a real card still publishes")
            token.cancel()

            // Single-pass totals agree with the filtered list they replace.
            let ref = store.todaySessions
            let totals = store.todayTotals
            check(totals.count == ref.count && totals.totalSeconds == ref.reduce(0) { $0 + $1.durationSeconds }, "todayTotals matches todaySessions")
            check(store.todaySessionCount == ref.count && store.todayTotalSeconds == totals.totalSeconds, "count / total use the same pass")
            check(ref.count >= 1, "the completed focus block counts for today")

            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
            let day = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12))!
            let startOfDay = cal.startOfDay(for: day)
            let sample = [
                CompletedSession(tagId: nil, tagName: "A", mode: .pomodoro, durationSeconds: 1500, endedAt: startOfDay),
                CompletedSession(tagId: nil, tagName: "B", mode: .pomodoro, durationSeconds: 600, endedAt: startOfDay.addingTimeInterval(-1)),
                CompletedSession(tagId: nil, tagName: "C", mode: .stopwatch, durationSeconds: 3725, endedAt: day),
                CompletedSession(tagId: nil, tagName: "D", mode: .stopwatch, durationSeconds: 61, endedAt: startOfDay.addingTimeInterval(86_400 - 1)),
                CompletedSession(tagId: nil, tagName: "E", mode: .pomodoro, durationSeconds: 300, endedAt: startOfDay.addingTimeInterval(86_400))
            ]
            let filtered = sample.filter { cal.isDate($0.endedAt, inSameDayAs: day) }
            let pure = TimerStore.dayTotals(of: sample, sameDayAs: day, calendar: cal)
            check(pure.count == 3 && pure.count == filtered.count, "day totals count the same sessions as the filter (midnight edges)")
            check(pure.totalSeconds == 1500 + 3725 + 61 && pure.totalSeconds == filtered.reduce(0) { $0 + $1.durationSeconds }, "day totals sum the same seconds")
            let empty = TimerStore.dayTotals(of: [], sameDayAs: day, calendar: cal)
            check(empty.count == 0 && empty.totalSeconds == 0, "no sessions, zero totals")
        }

        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleTest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let manager = ThemeManager(paths: PersistencePaths(baseDirectory: dir))
            var publishes = 0
            let token = manager.objectWillChange.sink { _ in publishes += 1 }
            let current = manager.systemIsDark
            manager.updateSystemIsDark(current)
            check(publishes == 0, "an appearance notification without a change publishes nothing")
            manager.updateSystemIsDark(!current)
            check(publishes == 1 && manager.systemIsDark == !current, "a real appearance change publishes once")
            manager.updateSystemIsDark(current)
            check(manager.systemIsDark == current, "appearance switches back")
            token.cancel()
        }

        do {
            let backdrops = [PaletteConfig.defaultLight.lightModeTextBackdrop, RGBAColor(hex: "#FFFFFF"), RGBAColor(hex: "#DDE7F3")]
            let colors = [
                PaletteConfig.defaultLight.glow, PaletteConfig.defaultDark.glow, PaletteConfig.usageWarningColor,
                PaletteConfig.usageCriticalColor, PaletteConfig.usageRetryColor, RGBAColor(hex: "#1E3A8A")
            ]
            var allSame = true
            var repeatSame = true
            for bg in backdrops {
                for color in colors {
                    for pill in [0, PaletteConfig.lightActionPillOpacity, 0.5] {
                        let reference = color.uncachedDarkenedForContrast(against: bg, minRatio: 4.5, pillBackgroundAlpha: pill)
                        let first = color.darkenedForContrast(against: bg, minRatio: 4.5, pillBackgroundAlpha: pill)
                        let second = color.darkenedForContrast(against: bg, minRatio: 4.5, pillBackgroundAlpha: pill)
                        if first != reference { allSame = false }
                        if second != first { repeatSame = false }
                    }
                    let strict = color.darkenedForContrast(against: bg, minRatio: 7)
                    if strict != color.uncachedDarkenedForContrast(against: bg, minRatio: 7) { allSame = false }
                }
            }
            check(allSame, "cached contrast colors equal the computed ones")
            check(repeatSame, "a cache hit returns the same color")
            let palette = PaletteConfig.defaultLight
            let lightRow = palette.usageListTextColor(for: .warning, isDark: false)
            check(lightRow == PaletteConfig.usageWarningColor.uncachedDarkenedForContrast(against: palette.lightModeTextBackdrop, minRatio: 4.5), "usage row color unchanged by the cache")
            check(palette.usageListTextColor(for: .warning, isDark: true) == PaletteConfig.usageWarningColor, "dark mode row color untouched")

            // Every key field counts: inputs that differ in one component only never share an entry.
            let white = RGBAColor(hex: "#FFFFFF")
            let base = RGBAColor(r: 0.98, g: 0.75, b: 0.14, a: 1.0)
            let variants = [
                RGBAColor(r: 0.98, g: 0.75, b: 0.14, a: 0.6),
                RGBAColor(r: 0.97, g: 0.75, b: 0.14, a: 1.0),
                RGBAColor(r: 0.98, g: 0.74, b: 0.14, a: 1.0),
                RGBAColor(r: 0.98, g: 0.75, b: 0.13, a: 1.0)
            ]
            _ = base.darkenedForContrast(against: white)
            check(variants.allSatisfy { $0.darkenedForContrast(against: white) == $0.uncachedDarkenedForContrast(against: white) },
                  "contrast cache keeps colors that differ in one component apart")
            check(base.darkenedForContrast(against: white, minRatio: 4.5).a == 1.0 && variants[0].darkenedForContrast(against: white).a == 0.6,
                  "contrast cache keeps each color's own alpha")
            let backgrounds = [
                RGBAColor(r: 1.0, g: 1.0, b: 1.0, a: 0.5),
                RGBAColor(r: 0.9, g: 1.0, b: 1.0, a: 1.0),
                RGBAColor(r: 1.0, g: 0.9, b: 1.0, a: 1.0),
                RGBAColor(r: 1.0, g: 1.0, b: 0.9, a: 1.0)
            ]
            check(backgrounds.allSatisfy { base.darkenedForContrast(against: $0) == base.uncachedDarkenedForContrast(against: $0) },
                  "contrast cache keeps backgrounds that differ in one component apart")
            check(base.darkenedForContrast(against: white, minRatio: 3) == base.uncachedDarkenedForContrast(against: white, minRatio: 3)
                  && base.darkenedForContrast(against: white, pillBackgroundAlpha: 0.3) == base.uncachedDarkenedForContrast(against: white, pillBackgroundAlpha: 0.3),
                  "contrast cache keys on the ratio and the pill opacity")
        }

        // Side bubble time-with-unit formatting (`45m` / `36s`)
        do {
            check(TimerStore.compactSideBubbleText(mode: .pomodoro, remainingSeconds: 2700, elapsedSeconds: 0) == "45m", "side bubble formats 45m")
            check(TimerStore.compactSideBubbleText(mode: .pomodoro, remainingSeconds: 59.5, elapsedSeconds: 0) == "1m", "side bubble rounds 59.5s up to 1m")
            check(TimerStore.compactSideBubbleText(mode: .pomodoro, remainingSeconds: 35.4, elapsedSeconds: 0) == "36s", "side bubble switches to seconds under 1 minute")
            check(TimerStore.compactSideBubbleText(mode: .pomodoro, remainingSeconds: 0, elapsedSeconds: 0) == "0s", "side bubble formats 0s")
            check(TimerStore.compactSideBubbleText(mode: .stopwatch, remainingSeconds: 0, elapsedSeconds: 0.5) == "0s", "stopwatch side bubble starts at 0s")
            check(TimerStore.compactSideBubbleText(mode: .stopwatch, remainingSeconds: 0, elapsedSeconds: 36.9) == "36s", "stopwatch side bubble shows seconds under 1 minute")
            check(TimerStore.compactSideBubbleText(mode: .stopwatch, remainingSeconds: 0, elapsedSeconds: 60) == "1m", "stopwatch side bubble switches to minutes at 60s")
            check(TimerStore.compactSideBubbleText(mode: .stopwatch, remainingSeconds: 0, elapsedSeconds: 750) == "12m", "stopwatch side bubble formats 12m")
        }

        // Collapsed island compact hours formatting (< 60m: MM:SS; >= 60m: XhYYm / XXhYY)
        do {
            check(TimerStore.collapsedIslandTimeText(mode: .pomodoro, remainingSeconds: 1500, elapsedSeconds: 0) == "25:00", "collapsed island: 25m stays MM:SS")
            check(TimerStore.collapsedIslandTimeText(mode: .pomodoro, remainingSeconds: 3599, elapsedSeconds: 0) == "59:59", "collapsed island: 59:59 stays MM:SS")
            check(TimerStore.collapsedIslandTimeText(mode: .pomodoro, remainingSeconds: 3599.1, elapsedSeconds: 0) == "1h00m", "collapsed island: 3599.1s ceils to 3600s -> 1h00m")
            check(TimerStore.collapsedIslandTimeText(mode: .pomodoro, remainingSeconds: 3600, elapsedSeconds: 0) == "1h00m", "collapsed island: 60m -> 1h00m")
            check(TimerStore.collapsedIslandTimeText(mode: .pomodoro, remainingSeconds: 3600.1, elapsedSeconds: 0) == "1h01m", "collapsed island: 60m01s ceils to 1h01m")
            check(TimerStore.collapsedIslandTimeText(mode: .pomodoro, remainingSeconds: 6000, elapsedSeconds: 0) == "1h40m", "collapsed island: 100m -> 1h40m")
            check(TimerStore.collapsedIslandTimeText(mode: .pomodoro, remainingSeconds: 8400, elapsedSeconds: 0) == "2h20m", "collapsed island: 140m -> 2h20m")
            check(TimerStore.collapsedIslandTimeText(mode: .pomodoro, remainingSeconds: 8399.2, elapsedSeconds: 0) == "2h20m", "collapsed island: 2h19m59.2s ceils to 2h20m")
            check(TimerStore.collapsedIslandTimeText(mode: .pomodoro, remainingSeconds: 8340.0, elapsedSeconds: 0) == "2h19m", "collapsed island: 139m -> 2h19m")
            check(TimerStore.collapsedIslandTimeText(mode: .pomodoro, remainingSeconds: 18000, elapsedSeconds: 0) == "5h00m", "collapsed island: 300m -> 5h00m")
            check(TimerStore.collapsedIslandTimeText(mode: .pomodoro, remainingSeconds: 0, elapsedSeconds: 0) == "00:00", "collapsed island: 0s -> 00:00")

            check(TimerStore.collapsedIslandTimeText(mode: .stopwatch, remainingSeconds: 0, elapsedSeconds: 0) == "00:00", "collapsed island stopwatch: 0s -> 00:00")
            check(TimerStore.collapsedIslandTimeText(mode: .stopwatch, remainingSeconds: 0, elapsedSeconds: 3599.9) == "59:59", "collapsed island stopwatch: 3599.9s floors to 59:59")
            check(TimerStore.collapsedIslandTimeText(mode: .stopwatch, remainingSeconds: 0, elapsedSeconds: 3600) == "1h00m", "collapsed island stopwatch: 60m -> 1h00m")
            check(TimerStore.collapsedIslandTimeText(mode: .stopwatch, remainingSeconds: 0, elapsedSeconds: 3659) == "1h00m", "collapsed island stopwatch: 60m59s floors to 1h00m")
            check(TimerStore.collapsedIslandTimeText(mode: .stopwatch, remainingSeconds: 0, elapsedSeconds: 3660) == "1h01m", "collapsed island stopwatch: 61m -> 1h01m")
            check(TimerStore.collapsedIslandTimeText(mode: .stopwatch, remainingSeconds: 0, elapsedSeconds: 8400) == "2h20m", "collapsed island stopwatch: 140m -> 2h20m")
            check(TimerStore.collapsedIslandTimeText(mode: .stopwatch, remainingSeconds: 0, elapsedSeconds: 36300) == "10h05", "collapsed island stopwatch: >= 10h drops trailing m")

            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleTest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = TimerStore(paths: PersistencePaths(baseDirectory: dir), enableSystemAlerts: false)
            store.setCustomFocusMinutes(140)
            check(store.formattedTime == "140:00" && store.collapsedIslandTimeText == "2h20m", "store keeps 140:00 for cards while collapsed island shows 2h20m")
        }

        // Custom duration scroll wheels: hours 0...5, minutes and seconds 0...59, clamped to 1 s ... 5 h.
        do {
            check(TimerStore.durationWheelComponents(forSeconds: 1530) == (0, 25, 30), "wheel: 25:30 splits")
            check(TimerStore.durationWheelComponents(forSeconds: 6030) == (1, 40, 30), "wheel: 1:40:30 splits into hours")
            check(TimerStore.durationWheelComponents(forSeconds: 5) == (0, 0, 5) && TimerStore.durationWheelComponents(forSeconds: 0) == (0, 0, 1), "wheel: 5 s stays 5 s; below 1 s clamps up")
            check(TimerStore.durationWheelComponents(forSeconds: 99_999) == (5, 0, 0), "wheel: above 5 h clamps down")
            check(TimerStore.durationWheelTotalSeconds(hours: 0, minutes: 0, seconds: 10) == 10 && TimerStore.durationWheelTotalSeconds(hours: 0, minutes: 0, seconds: 0) == 1, "wheel: 0:00:10 stays; 0:00:00 rolls to 0:00:01")
            check(TimerStore.durationWheelTotalSeconds(hours: 5, minutes: 0, seconds: 20) == 18000, "wheel: 5:00:20 rolls to 5:00:00")
            check(TimerStore.durationWheelTotalSeconds(hours: 5, minutes: 30, seconds: 0) == 18000, "wheel: 5:30:00 rolls to 5:00:00")
            check(TimerStore.durationWheelTotalSeconds(hours: 0, minutes: 1, seconds: 30) == 90, "wheel: 1:30")
            check(TimerStore.durationWheelTotalSeconds(hours: 1, minutes: 40, seconds: 0) == 6000, "wheel: 1:40:00")
            check(TimerStore.durationWheelTotalSeconds(hours: 9, minutes: 99, seconds: -3) == 18000, "wheel: out-of-range parts clamp")
            check(TimerStore.parseDurationInput(TimerStore.durationInputText(forSeconds: TimerStore.durationWheelTotalSeconds(hours: 0, minutes: 12, seconds: 5))) == 725, "wheel: field text round trip")
            check(TimerStore.parseDurationInput(TimerStore.durationInputText(forSeconds: TimerStore.durationWheelTotalSeconds(hours: 2, minutes: 3, seconds: 4))) == 7384, "wheel: field text round trip past an hour")
            check(TimerStore.durationWheelHourRange == 0...5 && TimerStore.durationWheelMinuteRange == 0...59 && TimerStore.durationWheelSecondRange == 0...59, "wheel: ranges")
            for total in stride(from: 30, through: 18000, by: 37) {
                let p = TimerStore.durationWheelComponents(forSeconds: total)
                if TimerStore.durationWheelTotalSeconds(hours: p.hours, minutes: p.minutes, seconds: p.seconds) != total {
                    check(false, "wheel: \(total) s round trips through the wheels")
                    break
                }
            }
        }

        // Typed lengths with hours.
        do {
            check(TimerStore.durationInputText(forSeconds: 1500) == "25", "field text: 25")
            check(TimerStore.durationInputText(forSeconds: 90) == "1:30", "field text: 1:30")
            check(TimerStore.durationInputText(forSeconds: 6030) == "1:40:30", "field text: 1:40:30 past an hour")
            check(TimerStore.durationInputText(forSeconds: 6000) == "1h40m", "field text: 1h40m")
            check(TimerStore.minutesFieldText(forSeconds: 6000) == "100" && TimerStore.minutesFieldText(forSeconds: 1500) == "25"
                  && TimerStore.minutesFieldText(forSeconds: 3600) == "60",
                  "settings: lengths show as plain minutes (100, not 1h40m)")
            check(TimerStore.minutesFieldText(forSeconds: 90) == "1:30" && TimerStore.minutesFieldText(forSeconds: 6030) == "100:30",
                  "settings: a length that is not whole minutes shows as M:SS")
            for seconds in [30, 90, 1500, 3600, 6000, 6030, 18000] {
                check(TimerStore.parseDurationInput(TimerStore.minutesFieldText(forSeconds: seconds)) == seconds,
                      "settings: minutes text reads back to \(seconds) s")
            }
            check(TimerStore.durationInputText(forSeconds: 7200) == "2h", "field text: 2h")
            for total in stride(from: 30, through: 18000, by: 29) where TimerStore.parseDurationInput(TimerStore.durationInputText(forSeconds: total)) != total {
                check(false, "field text: \(total) s reads back")
                break
            }
            check(TimerStore.parseDurationInput("1:30:00") == 5400, "parse: H:MM:SS")
            check(TimerStore.parseDurationInput("0:05:30") == 330, "parse: H:MM:SS under an hour")
            check(TimerStore.parseDurationInput("1:60:00") == nil, "parse: H:MM:SS rejects 60 minutes")
            check(TimerStore.parseDurationInput("1:2:3:4") == nil, "parse: four colon parts rejected")
            check(TimerStore.parseDurationInput("2h") == 7200, "parse: 2h")
            check(TimerStore.parseDurationInput("1.5h") == 5400, "parse: 1.5h")
            check(TimerStore.parseDurationInput("1 hour") == 3600, "parse: 1 hour")
            check(TimerStore.parseDurationInput("2hrs") == 7200, "parse: 2hrs")
            check(TimerStore.parseDurationInput("1h30m") == 5400, "parse: 1h30m")
            check(TimerStore.parseDurationInput("1h30") == 5400, "parse: 1h30 reads minutes")
            check(TimerStore.parseDurationInput("1h 20s") == 3620, "parse: 1h 20s")
            check(TimerStore.parseDurationInput("1小时30分") == 5400, "parse: 1小时30分")
            check(TimerStore.parseDurationInput("2小時") == 7200, "parse: 2小時")
            check(TimerStore.parseDurationInput("9h") == 18000, "parse: hours clamp to 5 h")
            check(TimerStore.parseDurationInput("h30") == nil, "parse: hours marker without a number")
            check(TimerStore.parseDurationInput("1hx") == nil, "parse: junk after hours")
            check(TimerStore.parseDurationInput("30mins") == 1800, "parse: mins still minutes")
            check(TimerStore.parseDurationInput("45 seconds") == 45, "parse: seconds still seconds")
        }

        // Quick presets: one to five lengths, 1 s ... 5 h, none twice, saved with the settings.
        do {
            check(TimerSettings().focusPresetSeconds == [1500, 2700, 3600, 6000], "presets: defaults 25/45/60/100 min")
            check(TimerSettings.normalizedFocusPresets(nil) == [1500, 2700, 3600, 6000], "presets: missing list is the defaults")
            check(TimerSettings.normalizedFocusPresets([]) == [1500, 2700, 3600, 6000], "presets: an empty list is the defaults")
            check(TimerSettings.normalizedFocusPresets([600]) == [600], "presets: a single length stays single")
            check(TimerSettings.normalizedFocusPresets([0, 99_999, 1200, 77, 600, 900, 300]) == [1, 18000, 1200, 77, 600], "presets: clamped and cut to five")
            check(TimerSettings.normalizedFocusPresets([1500, 3540, 3540, 6000]) == [1500, 3540, 6000], "presets: a repeated length is kept once (no two chips light up)")
            check(TimerSettings.normalizedFocusPresets([0, 1, 1200]) == [1, 1200], "presets: lengths that clamp to the same value merge")
            check(TimerSettings.focusPresetLabel(seconds: 1500) == "25m", "presets: 25m label")
            check(TimerSettings.focusPresetLabel(seconds: 6000) == "100m", "presets: 100m label")
            check(TimerSettings.focusPresetLabel(seconds: 1170) == "19m30s", "presets: 19m30s label")
            check(TimerSettings.focusPresetLabel(seconds: 1145) == "19m05s", "presets: seconds two digits")
            check(TimerSettings.focusPresetLabel(seconds: 45) == "45s", "presets: under a minute")
            check(TimerSettings.focusLengthMenuTitle(seconds: 1500, language: .english) == "25 min", "presets: menu title en")
            check(TimerSettings.focusLengthMenuTitle(seconds: 1170, language: .zhHant) == "19 分 30 秒", "presets: menu title zh-Hant")
            check(TimerSettings.focusLengthMenuTitle(seconds: 45, language: .korean) == "45초", "presets: menu title ko")
            check(TimerSettings.focusLengthMenuTitle(seconds: 6000, language: .japanese) == "100 分", "presets: menu title ja")

            let dec = JSONDecoder()
            let old = try? dec.decode(TimerSettings.self, from: Data(#"{"focusMinutes":30}"#.utf8))
            check(old?.focusPresetSeconds == [1500, 2700, 3600, 6000], "presets: older file gets the defaults")
            let bad = try? dec.decode(TimerSettings.self, from: Data(#"{"focusPresetSeconds":"nope"}"#.utf8))
            check(bad?.focusPresetSeconds == [1500, 2700, 3600, 6000], "presets: wrong type falls back")
            var custom = TimerSettings()
            custom.focusPresetSeconds = [600, 1170, 5400, 7200]
            let round = (try? JSONEncoder().encode(custom)).flatMap { try? dec.decode(TimerSettings.self, from: $0) }
            check(round?.focusPresetSeconds == [600, 1170, 5400, 7200], "presets: encode/decode round trip")

            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TokenisleTest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = TimerStore(paths: PersistencePaths(baseDirectory: dir), enableSystemAlerts: false)
            store.setFocusPreset(at: 1, seconds: 1170)
            store.setFocusPreset(at: 3, seconds: 99_999)
            store.setFocusPreset(at: 7, seconds: 600)
            check(store.settings.focusPresetSeconds == [1500, 1170, 3600, 18000], "presets: slot set, clamped, bad index ignored")
            check(store.settings.effectiveFocusDurationSeconds == 1500, "presets: editing a slot leaves the focus length alone")
            let reloaded = TimerStore(paths: PersistencePaths(baseDirectory: dir), enableSystemAlerts: false)
            check(reloaded.settings.focusPresetSeconds == [1500, 1170, 3600, 18000], "presets: saved across launches")
            reloaded.setCustomFocusDuration(seconds: 18000)
            check(reloaded.settings.effectiveFocusDurationSeconds == 18000, "presets: a 5 h preset applies")

            // Add, remove, reorder, dedupe.
            reloaded.setFocusPreset(at: 2, seconds: 1170)
            check(reloaded.settings.focusPresetSeconds == [1500, 1170, 18000], "presets: setting a length another chip has merges the two")
            reloaded.addFocusPreset(seconds: 600)
            check(reloaded.settings.focusPresetSeconds == [1500, 1170, 18000, 600], "presets: add appends")
            reloaded.addFocusPreset(seconds: 1170)
            check(reloaded.settings.focusPresetSeconds.count == 4, "presets: adding a length already there does nothing")
            reloaded.addFocusPreset(seconds: 900)
            check(reloaded.settings.focusPresetSeconds == [1500, 1170, 18000, 600, 900] && !reloaded.canAddFocusPreset, "presets: five is full")
            reloaded.addFocusPreset(seconds: 1200)
            check(reloaded.settings.focusPresetSeconds.count == 5, "presets: no sixth length")
            reloaded.moveFocusPreset(from: 4, to: 0)
            check(reloaded.settings.focusPresetSeconds == [900, 1500, 1170, 18000, 600], "presets: move to the front")
            reloaded.moveFocusPreset(from: 0, to: 9)
            check(reloaded.settings.focusPresetSeconds.first == 900, "presets: a bad move is ignored")
            reloaded.removeFocusPreset(at: 3)
            check(reloaded.settings.focusPresetSeconds == [900, 1500, 1170, 600], "presets: remove one")
            for _ in 0..<5 { reloaded.removeFocusPreset(at: 0) }
            check(reloaded.settings.focusPresetSeconds == [600], "presets: the last one stays")
            let again = TimerStore(paths: PersistencePaths(baseDirectory: dir), enableSystemAlerts: false)
            check(again.settings.focusPresetSeconds == [600], "presets: a shorter list is saved across launches")
            again.resetFocusPresets()
            check(again.settings.focusPresetSeconds == [1500, 2700, 3600, 6000] && again.canAddFocusPreset, "presets: restore the defaults")
        }

        // Ring dial: a clock face (one turn = 60 min) snapping to 5-minute detents.
        do {
            check(TimerDialMath.seconds(forTurns: 0.25) == 900, "dial: 3 o'clock is 15 min")
            check(TimerDialMath.seconds(forTurns: 0.5) == 1800, "dial: 6 o'clock is 30 min")
            check(TimerDialMath.seconds(forTurns: 0.43) == 1500, "dial: 25.8 min snaps to 25")
            check(TimerDialMath.seconds(forTurns: 0.45) == 1500, "dial: 27 min snaps to 25")
            check(TimerDialMath.seconds(forTurns: 0.47) == 1800, "dial: 28.2 min snaps to 30")
            check(TimerDialMath.seconds(forTurns: 0.01) == 300, "dial: just past 12 snaps to the 5 min floor")
            check(TimerDialMath.seconds(forTurns: -0.3) == 300, "dial: before the start holds at 5 min")
            check(TimerDialMath.seconds(forTurns: 1.02) == 3600, "dial: just past one turn is still 60 min")
            check(TimerDialMath.seconds(forTurns: 1.25) == 4500, "dial: second turn adds an hour")
            check(TimerDialMath.seconds(forTurns: 3.4) == 10800, "dial: past three turns holds at 3 h")
            check(TimerDialMath.seconds(forNormalizedAngle: 0.5, turnOffset: 1) == 5400, "dial: angle + turn")
            check(TimerDialMath.seconds(forTurns: .nan) == 300, "dial: NaN is the floor")
            check(abs(TimerDialMath.turns(forSeconds: 2700) - 0.75) < 1e-9, "dial: 45 min is three quarters")
            check(abs(TimerDialMath.turns(forSeconds: 120) - 2.0 / 60) < 1e-9, "dial: a typed 2 min still shows where it is")
            check(TimerDialMath.normalizedAngle(forSeconds: 3600) > 0.999, "dial: a full hour draws a full ring")
            check(abs(TimerDialMath.normalizedAngle(forSeconds: 4500) - 0.25) < 1e-9, "dial: 75 min draws a quarter")
            check(TimerDialMath.normalizedAngle(forTurns: 0) == 0, "dial: nothing at zero")
            check(TimerDialMath.turnOffset(forSeconds: 3600) == 0 && TimerDialMath.turnOffset(forSeconds: 3900) == 1, "dial: turn offsets")
            for seconds in stride(from: 300, through: 10800, by: 300) {
                check(TimerDialMath.seconds(forTurns: TimerDialMath.turns(forSeconds: seconds)) == seconds, "dial: \(seconds) s round trips")
            }
        }
    }
}
