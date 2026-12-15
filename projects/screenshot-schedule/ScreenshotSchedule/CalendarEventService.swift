import EventKit
import Foundation

@MainActor
final class CalendarEventService {
    private let eventStore = EKEventStore()
    private let lastCalendarKey = "screenshot_schedule_last_calendar_id"

    var lastCalendarIdentifier: String? {
        UserDefaults(suiteName: SharedDraftRepository.appGroupIdentifier)?.string(forKey: lastCalendarKey)
            ?? UserDefaults.standard.string(forKey: lastCalendarKey)
    }

    func requestAccessAndLoadCalendars() async throws -> [EKCalendar] {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .fullAccess, .authorized:
            break
        case .notDetermined:
            let granted = try await eventStore.requestFullAccessToEvents()
            guard granted else { throw CalendarAccessIssue.denied }
        case .writeOnly:
            throw CalendarAccessIssue.fullAccessRequired
        case .denied:
            throw CalendarAccessIssue.denied
        case .restricted:
            throw CalendarAccessIssue.restricted
        @unknown default:
            throw CalendarAccessIssue.unavailable
        }

        let calendars = eventStore.calendars(for: .event)
        guard !calendars.isEmpty else { throw CalendarAccessIssue.noCalendars }
        return calendars.sorted {
            if $0.isImmutable != $1.isImmutable { return !$0.isImmutable }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    func remember(calendar: EKCalendar) {
        UserDefaults.standard.set(calendar.calendarIdentifier, forKey: lastCalendarKey)
        UserDefaults(suiteName: SharedDraftRepository.appGroupIdentifier)?.set(calendar.calendarIdentifier, forKey: lastCalendarKey)
    }

    func save(_ draft: Draft, to calendar: EKCalendar) throws -> CalendarWriteReceipt {
        if let validationIssue = DraftValidation.issue(for: draft) {
            switch validationIssue {
            case .alreadyAdded: throw CalendarAccessIssue.alreadyAdded
            default: throw CalendarAccessIssue.invalidDraft
            }
        }
        let event = EKEvent(eventStore: eventStore)
        event.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        event.startDate = draft.start
        event.endDate = DraftValidation.confirmedEnd(for: draft) ?? draft.start
        event.location = draft.location.isEmpty ? nil : draft.location
        event.notes = draft.notes.isEmpty ? nil : draft.notes
        event.calendar = calendar
        event.addAlarm(EKAlarm(relativeOffset: -60 * 60))
        try eventStore.save(event, span: .thisEvent)
        guard let identifier = event.eventIdentifier else {
            throw CalendarAccessIssue.savedWithoutIdentifier
        }
        remember(calendar: calendar)
        let savedEvent = eventStore.event(withIdentifier: identifier)
        let expectedEnd = DraftValidation.confirmedEnd(for: draft) ?? draft.start
        let endDateVerified = savedEvent.map { abs($0.endDate.timeIntervalSince(expectedEnd)) < 1 }
        let oneHourAlarmVerified = savedEvent.map { saved in
            saved.alarms?.contains { abs($0.relativeOffset + 3600) < 1 } ?? false
        }
        return CalendarWriteReceipt(
            eventIdentifier: identifier,
            endDateVerified: endDateVerified,
            oneHourAlarmVerified: oneHourAlarmVerified
        )
    }

    static func issueMessage(for error: Error) -> String {
        guard let issue = error as? CalendarAccessIssue else {
            return "系统日历没有接受这次写入。你的草稿仍保存在 App 记录中。请稍后重试。"
        }
        switch issue {
        case .denied:
            return "你拒绝了日历访问。草稿仍保存在 App 记录中。如需添加，请在 iPhone“设置 > 隐私与安全性 > 日历”中允许“截图日程”访问日历。"
        case .restricted:
            return "此设备限制了日历访问。草稿仍保存在 App 记录中，请检查设备的屏幕使用时间或管理策略。"
        case .fullAccessRequired:
            return "当前只有有限日历权限，无法读取日历列表。请在系统设置中为“截图日程”开启完整日历访问。草稿已保留。"
        case .noCalendars:
            return "没有可用的日历可以保存事件。请先在 iPhone“日历”App 中创建或启用一个日历，然后重试。草稿已保留。"
        case .alreadyAdded:
            return "这条日程已经添加过，未再次创建。"
        case .invalidDraft:
            return "请补齐标题和开始时间；如已设置结束时间，结束时间必须晚于开始时间。草稿仍保存在 App 记录中。"
        case .savedWithoutIdentifier:
            return "系统日历已保存事件，但未返回可用于防重的事件标识。请先检查日历，避免重复添加。"
        case .unavailable:
            return "当前无法访问系统日历。草稿仍保存在 App 记录中。"
        }
    }
}

struct CalendarWriteReceipt {
    let eventIdentifier: String
    let endDateVerified: Bool?
    let oneHourAlarmVerified: Bool?
}

enum CalendarAccessIssue: Error {
    case denied
    case restricted
    case fullAccessRequired
    case noCalendars
    case alreadyAdded
    case invalidDraft
    case savedWithoutIdentifier
    case unavailable
}
