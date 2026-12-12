import Foundation

struct Draft: Identifiable, Codable {
    var id = UUID()
    var title: String
    var start: Date
    var end: Date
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
