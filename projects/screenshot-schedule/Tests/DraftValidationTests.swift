import Foundation

@main
enum DraftValidationTests {
    static func main() throws {
        let start = Date(timeIntervalSince1970: 2_000_000_000)
        var draft = Draft(title: "活动", start: start, end: nil, location: "", notes: "", startConfirmed: true, endConfirmed: false)
        expect(DraftValidation.issue(for: draft) == nil, "missing end is valid")
        expect(DraftValidation.confirmedEnd(for: draft) == nil, "missing end stays nil")

        draft.title = "  \n"
        expect(DraftValidation.issue(for: draft) == .missingTitle, "title is required")
        draft.title = "活动"

        draft.startConfirmed = false
        expect(DraftValidation.issue(for: draft) == .unconfirmedStart, "start must be confirmed")
        draft.startConfirmed = true

        draft.start = Date(timeIntervalSince1970: .nan)
        expect(DraftValidation.issue(for: draft) == .invalidStart, "non-finite start is invalid")
        draft.start = start

        draft.endConfirmed = true
        draft.end = start
        expect(DraftValidation.issue(for: draft) == .endNotAfterStart, "end must follow start")
        draft.end = start.addingTimeInterval(-1)
        expect(DraftValidation.issue(for: draft) == .endNotAfterStart, "earlier end is invalid")
        draft.end = start.addingTimeInterval(1800)
        expect(DraftValidation.issue(for: draft) == nil, "later end is valid")

        draft.endConfirmed = false
        draft.end = start.addingTimeInterval(3600)
        expect(DraftValidation.confirmedEnd(for: draft) == nil, "legacy unconfirmed placeholder is ignored")
        expect(DraftValidation.issue(for: draft) == nil, "legacy unconfirmed placeholder does not block")

        draft.calendarEventIdentifier = "already-created"
        expect(DraftValidation.issue(for: draft) == .alreadyAdded, "saved event cannot be added again")

        let legacyJSON = """
        {"id":"00000000-0000-0000-0000-000000000001","title":"旧草稿","start":\(start.timeIntervalSince1970),"end":\(start.addingTimeInterval(3600).timeIntervalSince1970),"location":"","notes":"","createdAt":0,"startConfirmed":true,"endConfirmed":false}
        """
        let legacyDraft = try JSONDecoder().decode(Draft.self, from: Data(legacyJSON.utf8))
        expect(DraftValidation.confirmedEnd(for: legacyDraft) == nil, "legacy data decodes with optional end semantics")

        let noEndJSON = """
        {"id":"00000000-0000-0000-0000-000000000002","title":"新草稿","start":\(start.timeIntervalSince1970),"end":null,"location":"","notes":"","createdAt":0,"startConfirmed":true,"endConfirmed":false}
        """
        let noEndDraft = try JSONDecoder().decode(Draft.self, from: Data(noEndJSON.utf8))
        expect(noEndDraft.end == nil && DraftValidation.issue(for: noEndDraft) == nil, "new no-end draft decodes")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let fixedNow = calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 8))!
        let parsed = EventParser.parse("标题：项目会议\n2027年4月2日\n下午三点\n地点：会议室", now: fixedNow, calendar: calendar)
        expect(parsed.draft.title == "项目会议", "labeled title is parsed")
        expect(parsed.draft.location == "会议室", "labeled location is parsed")
        expect(parsed.draft.startConfirmed == true, "date and time confirm start")
        expect(calendar.component(.year, from: parsed.draft.start) == 2027, "year is parsed")
        expect(calendar.component(.hour, from: parsed.draft.start) == 15, "Chinese afternoon time is parsed")
        expect(parsed.draft.end == nil, "parser never fabricates end time")

        let missingStart = EventParser.parse("标题：项目会议\n2027年4月2日", now: fixedNow, calendar: calendar)
        expect(missingStart.draft.startConfirmed == false, "date without time leaves start unconfirmed")
        expect(DraftValidation.issue(for: missingStart.draft) == .unconfirmedStart, "unconfirmed parsed start cannot be saved")
        print("Draft validation checks passed")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            fputs("FAILED: \(message)\n", stderr)
            exit(1)
        }
    }
}
