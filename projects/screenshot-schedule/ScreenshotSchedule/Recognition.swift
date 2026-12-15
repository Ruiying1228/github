import Foundation

struct RecognitionResult: Identifiable {
    let id = UUID()
    let draft: Draft
    let text: String
    let warnings: [String]
}

#if canImport(UIKit) && canImport(Vision)
import UIKit
import Vision

enum ScreenshotRecognition {
    static func recognize(_ image: UIImage) async throws -> String {
        guard let data = image.pngData() else { throw RecognitionError.invalidImage }
        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.usesLanguageCorrection = true
            try VNImageRequestHandler(data: data, options: [:]).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }.value
    }
    enum RecognitionError: Error { case invalidImage }
}
#endif

enum EventParser {
    private struct TimeCandidate {
        let lineIndex: Int
        let hour: Int
        let minute: Int
        let source: String
        let inheritedPeriod: Bool
    }

    static func parse(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> RecognitionResult {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var warnings: [String] = []
        func captures(_ pattern: String, in value: String) -> [String]? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]), let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { return nil }
            return (0..<match.numberOfRanges).map { index in Range(match.range(at: index), in: value).map { String(value[$0]) } ?? "" }
        }
        func labeled(_ labels: String) -> String? {
            for line in lines {
                if let match = captures("^(?:" + labels + ")\\s*[:：]\\s*(.+)$", in: line) { return match[1].trimmingCharacters(in: .whitespaces) }
            }
            return nil
        }
        let labeledTitle = labeled("日程|标题|活动|会议主题|主题|事项")
        let title = labeledTitle ?? inferredTitle(from: text)
        let labeledLocation = labeled("地点|地址|位置|会场")
        let location = labeledLocation ?? inferredLocation(from: lines)
        if title.isEmpty { warnings.append("未识别到明确的标题，请填写。") }
        else if labeledTitle == nil { warnings.append("标题由聊天内容推测为“\(title)”，请核对。") }
        if location.isEmpty { warnings.append("未识别到明确的地点，请检查或留空。") }
        else if labeledLocation == nil { warnings.append("地点由聊天上下文推测为“\(location)”，请核对。") }
        var date: Date?
        var dateUncertain = false
        if let m = captures("(?<![0-9])(20[0-9]{2})\\s*[年./-]\\s*([0-9]{1,2})\\s*[月./-]\\s*([0-9]{1,2})\\s*日?", in: text), let y = Int(m[1]), let mo = Int(m[2]), let d = Int(m[3]) {
            if let candidate = calendar.date(from: DateComponents(year: y, month: mo, day: d)), calendar.component(.year, from: candidate) == y, calendar.component(.month, from: candidate) == mo, calendar.component(.day, from: candidate) == d { date = candidate }
        } else if let m = captures("(?<![0-9])([0-9]{1,2})\\s*月\\s*([0-9]{1,2})\\s*[日号]", in: text), let mo = Int(m[1]), let d = Int(m[2]) {
            let year = calendar.component(.year, from: now)
            if let candidate = calendar.date(from: DateComponents(year: year, month: mo, day: d)), calendar.component(.month, from: candidate) == mo, calendar.component(.day, from: candidate) == d { date = candidate; dateUncertain = true }
        } else if text.contains("今天") { date = calendar.startOfDay(for: now); dateUncertain = true }
        else if text.contains("明天") { date = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)); dateUncertain = true }
        else if text.contains("后天") { date = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now)); dateUncertain = true }
        if date == nil { warnings.append("未识别到明确日期，请选择。") }
        if dateUncertain { warnings.append("日期缺少年份或使用相对日期，已按当前日期推测，请核对。") }
        let timeCandidates = conversationalTimeCandidates(in: lines)
        let selectedTime = timeCandidates.last
        if timeCandidates.count > 1, let selectedTime {
            warnings.append("聊天中出现多个候选时间，已采用最后确认的\(formattedTime(hour: selectedTime.hour, minute: selectedTime.minute))作为开始时间，请核对。")
        }
        if let selectedTime, selectedTime.inheritedPeriod {
            warnings.append("“\(selectedTime.source)”没有重复说明上午或下午，已沿用前文语境推测，请核对。")
        }
        if selectedTime == nil { warnings.append("未识别到明确时间，请选择。") }
        var start = now
        var hasStart = false
        if let date, let selectedTime, let combined = calendar.date(bySettingHour: selectedTime.hour, minute: selectedTime.minute, second: 0, of: date) {
            start = combined
            hasStart = true
        }
        warnings.append("未识别到结束时间；这是可选项，可留空或手动填写。")
        let draft = Draft(title: title, start: start, end: nil, location: location, notes: "", startConfirmed: hasStart, endConfirmed: false)
        return RecognitionResult(draft: draft, text: text, warnings: warnings)
    }

    private static func inferredTitle(from text: String) -> String {
        let compactText = text.components(separatedBy: .whitespacesAndNewlines).joined()
        if compactText.contains("约会") && (compactText.contains("餐厅") || compactText.contains("菜馆") || compactText.contains("吃饭")) { return "餐厅约会" }
        if compactText.contains("约会") { return "约会" }
        if compactText.contains("会议") || compactText.contains("开会") { return "会议" }
        if compactText.contains("面试") { return "面试" }
        if compactText.contains("看电影") || compactText.contains("影院") || compactText.contains("影城") { return "看电影" }
        if compactText.contains("吃饭") || compactText.contains("餐厅") || compactText.contains("菜馆") { return "用餐" }
        if compactText.contains("上课") || compactText.contains("课程") { return "上课" }
        if compactText.contains("航班") || compactText.contains("登机") { return "乘坐航班" }
        return ""
    }

    private static func inferredLocation(from lines: [String]) -> String {
        let suffix = "(?:餐厅|菜馆|饭店|酒店|咖啡店|咖啡馆|会议室|教室|影院|影城|商场|公园|车站|机场|公司|办公室|中心|广场|大厦|馆|店)"
        let patterns = [
            "(?:还是去|改去|换到|换去|去|在|到)\\s*([^，。！？?]{1,18}?" + suffix + ")",
            "^\\s*([^，。！？?]{1,18}?" + suffix + ")\\s*(?:吧|呀|呢)?\\s*$"
        ]
        var candidates: [String] = []
        for line in lines {
            for pattern in patterns {
                guard let regex = try? NSRegularExpression(pattern: pattern),
                      let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                      let range = Range(match.range(at: 1), in: line) else { continue }
                let value = cleanLocation(String(line[range]))
                if !value.isEmpty && !value.contains("哪家") && !value.contains("什么") { candidates.append(value) }
            }
        }
        return candidates.last ?? ""
    }

    private static func cleanLocation(_ value: String) -> String {
        var result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["要不还是", "还是", "改成", "改到", "改去", "换到", "换去"] where result.hasPrefix(prefix) {
            result.removeFirst(prefix.count)
        }
        if result.hasPrefix("去") { result.removeFirst() }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: " ，。！？?吧呀呢"))
    }

    private static func conversationalTimeCandidates(in lines: [String]) -> [TimeCandidate] {
        let number = "[0-9零〇一二两三四五六七八九十]{1,3}"
        let pattern = "(?:(凌晨|早上|上午|中午|下午|傍晚|晚上|今晚)\\s*)?(" + number + ")\\s*([:：点时])\\s*(半|" + number + ")?\\s*分?"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var result: [TimeCandidate] = []
        var mostRecentPeriod: String?

        for (lineIndex, line) in lines.enumerated() {
            let nsLine = line as NSString
            let matches = regex.matches(in: line, range: NSRange(location: 0, length: nsLine.length))
            for match in matches {
                func group(_ index: Int) -> String {
                    match.range(at: index).location == NSNotFound ? "" : nsLine.substring(with: match.range(at: index))
                }
                let period = group(1)
                let separator = group(3)
                let source = nsLine.substring(with: match.range)
                let isBareClockMetadata = separator != "点" && separator != "时"
                    && line.range(of: "^(?:凌晨|早上|上午|中午|下午|傍晚|晚上|今晚)?\\s*[0-9]{1,2}[:：][0-9]{2}$", options: .regularExpression) != nil
                if isBareClockMetadata { continue }
                guard let rawHour = chineseNumber(group(2)), rawHour <= 23 else { continue }
                let minuteToken = group(4)
                let minute = minuteToken == "半" ? 30 : (minuteToken.isEmpty ? 0 : chineseNumber(minuteToken) ?? -1)
                guard (0...59).contains(minute) else { continue }

                let inheritedPeriod = period.isEmpty && mostRecentPeriod != nil && rawHour <= 12
                let effectivePeriod = period.isEmpty ? mostRecentPeriod : period
                var hour = rawHour
                if ["中午", "下午", "傍晚", "晚上", "今晚"].contains(effectivePeriod), hour < 12 { hour += 12 }
                if effectivePeriod == "凌晨" && hour == 12 { hour = 0 }
                guard (0...23).contains(hour) else { continue }
                result.append(TimeCandidate(lineIndex: lineIndex, hour: hour, minute: minute, source: source, inheritedPeriod: inheritedPeriod))
                if !period.isEmpty { mostRecentPeriod = period }
            }
        }
        return result
    }

    private static func chineseNumber(_ value: String) -> Int? {
        if let number = Int(value) { return number }
        let digits: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        if value == "十" { return 10 }
        if let tenIndex = value.firstIndex(of: "十") {
            let before = value[..<tenIndex].first.flatMap { digits[$0] } ?? 1
            let afterIndex = value.index(after: tenIndex)
            let after = afterIndex < value.endIndex ? digits[value[afterIndex]] ?? 0 : 0
            return before * 10 + after
        }
        guard !value.isEmpty else { return nil }
        return value.reduce(0) { partial, character in
            guard let digit = digits[character] else { return partial * 100 }
            return partial * 10 + digit
        }
    }

    private static func formattedTime(hour: Int, minute: Int) -> String {
        String(format: "%02d:%02d", hour, minute)
    }
}
