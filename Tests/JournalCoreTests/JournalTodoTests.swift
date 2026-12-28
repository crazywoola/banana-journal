import XCTest
@testable import JournalCore

final class JournalTodoTests: XCTestCase {
    func testOpenUsesSourceLinesAndExistingMarkdownCheckboxRules() {
        let text = """
        ## 计划

        - [ ] 写 **日记** [[阅读]] SCHEDULED: <2026-12-31 Thu 09:30>
        \t* [X] 已经完成
          12)   [ ]\t見直す  SCHEDULED: 2026-12-30
        [ ] Café sChEdUlE: 2026-12-29 00:00
        + [ ] 春游 📅 2028-02-29
        - [ ] 自由安排
        - [x] 休息
        [ ](https://example.com)
        文字 [ ] 演示
        > [ ] 引用
        """
        let tasks = JournalTodo.open(in: text)
        XCTAssertEqual(tasks.map(\.id), [2, 4, 5, 6, 7])
        XCTAssertEqual(tasks.map(\.line), tasks.map(\.id))
        XCTAssertEqual(tasks.map(\.text), ["写 **日记** [[阅读]]", "見直す", "Café", "春游", "自由安排"])
        XCTAssertEqual(tasks.map(\.day), ["2026-12-31", "2026-12-30", "2026-12-29", "2028-02-29", nil])
        XCTAssertEqual(tasks.map(\.time), ["09:30", nil, "00:00", nil, nil])
    }

    func testNextLineScheduleIsMetadataOnlyWhenAdjacentAndDedicated() {
        let text = """
        [ ] 第一条
            SCHEDULED: <2026-12-31 Thu 23:59>
        [ ] 第二条

        SCHEDULED: 2026-12-31
        [ ] 第三条
        正文 SCHEDULED: 2026-12-31
        [ ] 第四条
        \t📅 2028-02-29
        [ ] 第五条
        schedule: 2026-12-31 找人
        - [ ] 第六条 SCHEDULED: 2027-01-01
        SCHEDULED: 2027-01-02
        """
        let tasks = JournalTodo.open(in: text)
        XCTAssertEqual(tasks.map(\.line), [0, 2, 5, 7, 9, 11])
        XCTAssertEqual(tasks.map(\.day), ["2026-12-31", nil, nil, "2028-02-29", nil, "2027-01-01"])
        XCTAssertEqual(tasks.first?.time, "23:59")
        for line in [2, 5, 9] {
            XCTAssertEqual(JournalTodo.scheduling(in: text, line: line, day: nil, time: nil), text)
        }
    }

    func testEditInlineScheduleWithoutReformattingTaskOrChangingOtherDates() {
        let text = "🌤️\r\n \t2.  [ ]\tCafé 2026-12-31\tScHeDuLeD:\t<2026-12-31 Thu 09:30>  \r\n- [ ] 下一条"
        let updated = JournalTodo.scheduling(in: text, line: 1, day: "2027-01-01", time: "00:00")
        XCTAssertEqual(updated, text.replacingOccurrences(of: "<2026-12-31 Thu 09:30>", with: "<2027-01-01 Fri 00:00>"))
        let cleared = JournalTodo.scheduling(in: updated, line: 1, day: nil, time: nil)
        XCTAssertEqual(cleared, "🌤️\r\n \t2.  [ ]\tCafé 2026-12-31  \r\n- [ ] 下一条")
        for marker in ["📅 ", "SCHEDULE:", "scheduled:   "] {
            let task = "[ ] 原文 " + marker + "2026-12-31"
            let timed = JournalTodo.scheduling(in: task, line: 0, day: "2027-01-01", time: "11:00")
            XCTAssertEqual(timed, "[ ] 原文 " + marker + "2027-01-01 11:00")
            XCTAssertEqual(JournalTodo.scheduling(in: timed, line: 0, day: "2026-12-31", time: nil), task)
            XCTAssertEqual(JournalTodo.scheduling(in: timed, line: 0, day: nil, time: nil), "[ ] 原文")
        }
    }

    func testEditAndRemoveNextLineKeepsSurroundingNewlines() {
        let prefix = "🍌\n  - [ ] 预约  "
        let metadata = "\r\n\t SCHEDULED: <2026-12-31 Thu 09:30>  "
        for tail in ["", "\r\n", "\n\n[ ] 第二条", "\r\n后文"] {
            let text = prefix + metadata + tail
            let updated = JournalTodo.scheduling(in: text, line: 1, day: "2027-01-01", time: nil)
            XCTAssertEqual(updated, prefix + "\r\n\t SCHEDULED: <2027-01-01 Fri>  " + tail)
            let cleared = JournalTodo.scheduling(in: updated, line: 1, day: nil, time: nil)
            let remaining = tail.isEmpty ? "" : "\r\n" + tail.dropFirst()
            XCTAssertEqual(cleared, prefix + remaining)
        }
    }

    func testAppendPreservesMarkdownHardBreaksAndEmptyTasks() {
        let text = "- [ ] 写点什么  \r\n末尾"
        let updated = JournalTodo.scheduling(in: text, line: 0, day: "2026-12-31", time: "09:30")
        XCTAssertEqual(updated, "- [ ] 写点什么 SCHEDULED: <2026-12-31 Thu 09:30>  \r\n末尾")
        XCTAssertEqual(JournalTodo.scheduling(in: updated, line: 0, day: nil, time: nil), text)
        for task in ["[ ]", "1. [ ]    ", "- [ ]\t"] {
            let updated = JournalTodo.scheduling(in: task, line: 0, day: "2026-12-31", time: nil)
            XCTAssertEqual(JournalTodo.open(in: updated).first?.text, "")
            XCTAssertEqual(JournalTodo.open(in: updated).first?.day, "2026-12-31")
            XCTAssertTrue(updated.hasPrefix(task))
        }
    }

    func testMalformedOrNonScheduleTextIsNeverRemoved() {
        let bodies = [
            "文字 reschedule: 2026-12-31", "文字 SCHEDULED: 2026-02-29", "📅 2026-12-31 24:00",
            "时间 schedule: 2026-12-31 23:60", "SCHEDULED: <2026-12-31 Thu 09:30",
            "SCHEDULED: 2026-12-31>", "SCHEDULED: <2026-12-31 ??? 09:30>",
            "只是一段话 2026-12-31", "SCHEDULED: 2026-12-31 附注", "`SCHEDULED: 2026-12-31`",
            "链接 https://example.org/schedule:2026-12-31", "SCHEDULED: <2026-12-31 Thu 09:30 +1w>"
        ]
        for body in bodies {
            let text = "- [ ] " + body
            let task = JournalTodo.open(in: text).first
            XCTAssertEqual(task?.text, body)
            XCTAssertNil(task?.day)
            XCTAssertNil(task?.time)
            XCTAssertEqual(JournalTodo.scheduling(in: text, line: 0, day: nil, time: nil), text)
            let appended = JournalTodo.scheduling(in: text, line: 0, day: "2026-12-31", time: nil)
            XCTAssertEqual(JournalTodo.scheduling(in: appended, line: 0, day: nil, time: nil), text)
        }
    }

    func testRejectInvalidScheduleInputs() {
        let text = "- [ ] 写作\n  SCHEDULED: 2026-12-31"
        for day in ["", "2026-2-01", "2026-02-29", "2026-00-00", "2026-12-31\n注入"] {
            XCTAssertEqual(JournalTodo.scheduling(in: text, line: 0, day: day, time: nil), text)
        }
        for time in ["", "1:23", "24:00", "23:60", "12:00:00", "12:00\n注入"] {
            XCTAssertEqual(JournalTodo.scheduling(in: text, line: 0, day: "2027-01-01", time: time), text)
        }
    }

    func testOnlyOpenTasksOutsideFencesCanChange() {
        let text = "````swift\n- [ ] 示例\n```\n[ ] 仍在代码中\n````\n  [X] 已做\n- [ ] 实际任务\n~~~\n[ ] 没有闭合"
        XCTAssertEqual(JournalTodo.open(in: text).map(\.line), [6])
        for line in -1...10 where line != 6 {
            XCTAssertEqual(JournalTodo.completing(in: text, line: line), text)
            XCTAssertEqual(JournalTodo.scheduling(in: text, line: line, day: "2026-12-31", time: nil), text)
        }
        let done = JournalTodo.completing(in: text, line: 6)
        XCTAssertEqual(done, text.replacingOccurrences(of: "[ ] 实际", with: "[x] 实际"))
        XCTAssertEqual(JournalTodo.completing(in: done, line: 6), done)
        XCTAssertTrue(JournalTodo.open(in: done).isEmpty)
    }

    func testLongNotesCanBeCompletedWithoutEnablingPreviewToggles() {
        for (prefix, line) in [(String(repeating: "标题\r\n", count: 410), 413),
                               (String(repeating: "語", count: 11_000) + "\n", 4)] {
            let text = prefix + "~~~\n[ ] 代码\n~~~\n\t1) [ ] 实际任务\r\n\t📅 2026-12-31\n[ ] 另一条"
            XCTAssertEqual(JournalTodo.open(in: text).map(\.line), [line, line + 2])
            XCTAssertEqual(MarkdownPreview.togglingTask(in: text, line: line), text)
            let scheduled = JournalTodo.scheduling(in: text, line: line, day: "2027-01-01", time: "09:30")
            XCTAssertEqual(scheduled, text.replacingOccurrences(of: "2026-12-31", with: "2027-01-01 09:30"))
            let done = JournalTodo.completing(in: scheduled, line: line)
            XCTAssertEqual(done, scheduled.replacingOccurrences(of: "[ ] 实际任务", with: "[x] 实际任务"))
            XCTAssertEqual(JournalTodo.open(in: done).map(\.text), ["另一条"])
        }
    }
}
