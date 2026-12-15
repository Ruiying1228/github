import Foundation

struct Draft: Identifiable, Codable {
    var id = UUID()
    var title: String
    var start: Date
    var end: Date?
    var location: String
    var notes: String
    var createdAt = Date()
    var startConfirmed: Bool? = nil
    var endConfirmed: Bool? = nil
    var calendarEventIdentifier: String? = nil
    var calendarName: String? = nil
    var sourceImageHash: String? = nil

    static func example() -> Draft {
        let start = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        return Draft(title: "和朋友吃饭", start: start, end: start.addingTimeInterval(3600), location: "西溪天街", notes: "这是模拟识别结果，请按实际情况修改。")
    }
}

enum DraftValidationIssue: Equatable {
    case alreadyAdded
    case missingTitle
    case unconfirmedStart
    case invalidStart
    case endNotAfterStart
}

enum DraftValidation {
    static func confirmedEnd(for draft: Draft) -> Date? {
        draft.endConfirmed == false ? nil : draft.end
    }

    static func issue(for draft: Draft) -> DraftValidationIssue? {
        if draft.calendarEventIdentifier != nil { return .alreadyAdded }
        if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .missingTitle }
        if draft.startConfirmed == false { return .unconfirmedStart }
        guard draft.start.timeIntervalSince1970.isFinite else { return .invalidStart }
        if let end = confirmedEnd(for: draft), end <= draft.start { return .endNotAfterStart }
        return nil
    }
}
