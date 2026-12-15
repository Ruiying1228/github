import SwiftUI
import UIKit
import UniformTypeIdentifiers
import CryptoKit
import EventKit

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        Task { await loadSharedImage() }
    }

    private func loadSharedImage() async {
        guard let provider = extensionContext?.inputItems
            .compactMap({ $0 as? NSExtensionItem })
            .flatMap({ $0.attachments ?? [] })
            .first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) else {
            show(image: nil, message: "没有收到可读取的图片，请从截图或照片的分享菜单重新选择。")
            return
        }

        do {
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data {
                        continuation.resume(returning: data)
                    } else {
                        continuation.resume(throwing: CocoaError(.fileReadUnknown))
                    }
                }
            }
            guard let image = UIImage(data: data) else {
                show(image: nil, message: "无法读取这张图片，请换一张图片后重试。")
                return
            }
            let imageHash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard !SharedDraftRepository.containsSourceImage(hash: imageHash) else {
                show(image: image, message: "这张截图已经分享并保存过，未创建重复草稿。可以在主 App 的“记录”中查看。")
                return
            }
            let text = try await ScreenshotRecognition.recognize(image)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                show(image: image, message: "图片中没有识别到文字。你可以保存为空草稿，或取消后选择更清晰的截图。")
                return
            }
            let result = EventParser.parse(text)
            var draft = result.draft
            draft.sourceImageHash = imageHash
            show(image: image, result: RecognitionResult(draft: draft, text: result.text, warnings: result.warnings))
        } catch {
            show(image: nil, message: "图片读取或本地文字识别失败，请重新分享该截图。")
        }
    }

    private func show(image: UIImage?, result: RecognitionResult? = nil, message: String? = nil) {
        let controller = UIHostingController(rootView: ShareDraftView(
            image: image,
            result: result,
            errorMessage: message,
            finish: { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) },
            cancel: { [weak self] in self?.extensionContext?.cancelRequest(withError: NSError(domain: "ScreenshotScheduleShare", code: 1)) }
        ))
        addChild(controller)
        controller.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(controller.view)
        NSLayoutConstraint.activate([
            controller.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            controller.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            controller.view.topAnchor.constraint(equalTo: view.topAnchor),
            controller.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        controller.didMove(toParent: self)
    }
}

private struct ShareDraftView: View {
    let image: UIImage?
    let result: RecognitionResult?
    let errorMessage: String?
    let finish: () -> Void
    let cancel: () -> Void

    @State private var draft: Draft
    @State private var service = CalendarEventService()
    @State private var calendars: [EKCalendar] = []
    @State private var selectedCalendarID = ""
    @State private var showCalendars = false
    @State private var showFinalConfirmation = false
    @State private var showResult = false
    @State private var showError = false
    @State private var message = ""
    @State private var busy = false
    @State private var endTimePickerPresented = false
    @State private var endTimeCandidate = Date()

    init(image: UIImage?, result: RecognitionResult?, errorMessage: String?, finish: @escaping () -> Void, cancel: @escaping () -> Void) {
        self.image = image
        self.result = result
        self.errorMessage = errorMessage
        self.finish = finish
        self.cancel = cancel
        _draft = State(initialValue: result?.draft ?? Draft(title: "", start: Date(), end: nil, location: "", notes: "", startConfirmed: false, endConfirmed: false))
    }

    private var confirmedEnd: Date? { DraftValidation.confirmedEnd(for: draft) }
    private var validationIssue: DraftValidationIssue? { DraftValidation.issue(for: draft) }
    private var valid: Bool { validationIssue == nil }

    var body: some View {
        NavigationStack {
            Form {
                if let image {
                    Section {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 150).frame(maxWidth: .infinity)
                    }
                }
                Section {
                    Label("请核对分享的截图", systemImage: "checklist").foregroundStyle(.teal)
                    if let warnings = result?.warnings, !warnings.isEmpty {
                        DisclosureGroup("需要检查的识别提示（\(warnings.count)）") {
                            ForEach(warnings, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                        }
                    }
                    if let errorMessage { Text(errorMessage).font(.footnote).foregroundStyle(.red) }
                }
                if result != nil {
                    Section("日程信息") {
                        TextField("标题", text: $draft.title)
                        DatePicker("开始", selection: $draft.start)
                            .onChange(of: draft.start) { _, _ in draft.startConfirmed = true }
                        if draft.startConfirmed == false {
                            Button("确认开始日期和时间") { draft.startConfirmed = true }
                        }
                        if confirmedEnd == nil {
                            Button("添加结束日期和时间（可选）") { presentEndTimePicker() }
                            Text("未设置结束时间。可以只保存开始时间。")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else if let end = confirmedEnd {
                            DatePicker("结束", selection: Binding(get: { end }, set: { draft.end = $0 }), displayedComponents: [.date, .hourAndMinute])
                            Button("移除结束时间") { draft.end = nil; draft.endConfirmed = false }
                        }
                        if let end = confirmedEnd, end <= draft.start { Text("结束时间需要晚于开始时间。").font(.footnote).foregroundStyle(.red) }
                        Label("提醒：活动开始前 1 小时", systemImage: "bell")
                            .font(.footnote).foregroundStyle(.secondary)
                        TextField("地点（可选）", text: $draft.location)
                        TextField("备注（可选）", text: $draft.notes, axis: .vertical).lineLimit(2...5)
                    }
                    Section {
                        Button("保存草稿到记录") {
                            SharedDraftRepository.save(draft)
                            finish()
                        }.disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } footer: { Text("保存草稿不会请求日历权限。你可以稍后在主 App 的记录中继续处理。") }

                    if let text = result?.text {
                        Section {
                            DisclosureGroup("查看截图识别原文") {
                                Text(text).font(.footnote).textSelection(.enabled)
                            }
                        }
                    }
                } else {
                    Section {
                        Button("关闭", action: finish)
                    }
                }
            }
            .navigationTitle("确认日程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", action: cancel) }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if result != nil {
                VStack(spacing: 8) {
                    if !valid {
                        Text(validationMessage).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button {
                        Task { await prepareCalendarWrite() }
                    } label: {
                        HStack {
                            if busy { ProgressView().tint(.white) }
                            Text(busy ? "正在准备日历…" : "添加到系统日历").fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(.white)
                        .background(valid && !busy ? Color.green : Color.gray, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(!valid || busy)
                    .accessibilityHint(valid ? "检查目标日历并确认后添加" : validationMessage)
                }
                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8)
                .background(.bar)
                }
            }
            .sheet(isPresented: $showCalendars) { calendarSheet }
            .sheet(isPresented: $endTimePickerPresented) { endTimePicker }
            .confirmationDialog("确认添加到系统日历？", isPresented: $showFinalConfirmation, titleVisibility: .visible) {
                Button("确认添加") { Task { await writeToCalendar() } }
                Button("取消", role: .cancel) {}
            } message: { Text(finalMessage) }
            .alert("日历写入结果", isPresented: $showResult) {
                Button("完成", action: finish)
            } message: { Text(message) }
            .alert("无法添加到日历", isPresented: $showError) {
                Button("知道了", role: .cancel) {}
            } message: { Text(message) }
        }
    }

    private var validationMessage: String {
        switch validationIssue {
        case .missingTitle: return "请填写日程标题。"
        case .unconfirmedStart: return "请确认开始日期和时间。"
        case .invalidStart: return "开始日期和时间无效，请重新选择。"
        case .endNotAfterStart: return "结束时间必须晚于开始时间。"
        case .alreadyAdded: return "这条日程已经添加到系统日历。"
        case nil: return "请检查日程信息。"
        }
    }

    private var calendarSheet: some View {
        NavigationStack {
            List(calendars, id: \.calendarIdentifier) { calendar in
                Button {
                    selectedCalendarID = calendar.calendarIdentifier
                } label: {
                    HStack {
                        Circle().fill(Color(cgColor: calendar.cgColor)).frame(width: 12, height: 12)
                        Text(calendar.title).foregroundStyle(.primary)
                        Spacer()
                        if selectedCalendarID == calendar.calendarIdentifier { Image(systemName: "checkmark") }
                    }
                }
            }
            .navigationTitle("选择目标日历")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { showCalendars = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("继续") { showCalendars = false; showFinalConfirmation = true }
                        .disabled(selectedCalendarID.isEmpty)
                }
            }
        }
    }

    private var endTimePicker: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("结束日期和时间", selection: $endTimeCandidate, displayedComponents: [.date, .hourAndMinute])
                    if endTimeCandidate <= draft.start {
                        Text("结束时间必须晚于开始时间（\(draft.start.formatted(date: .abbreviated, time: .shortened))）。")
                            .font(.footnote).foregroundStyle(.red)
                    }
                } footer: {
                    Text("结束时间为可选项。请选择实际结束时间；不设置时可直接保存，不会自动猜测时长。")
                }
            }
            .navigationTitle("确认结束时间")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { endTimePickerPresented = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认") {
                        draft.end = endTimeCandidate
                        draft.endConfirmed = true
                        endTimePickerPresented = false
                    }
                    .disabled(endTimeCandidate <= draft.start)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func presentEndTimePicker() {
        endTimeCandidate = confirmedEnd ?? draft.start
        endTimePickerPresented = true
    }

    private var finalMessage: String {
        let calendarName = calendars.first(where: { $0.calendarIdentifier == selectedCalendarID })?.title ?? "所选日历"
        return "标题：\(draft.title)\n开始：\(draft.start.formatted(date: .long, time: .shortened))\n结束：\(confirmedEnd?.formatted(date: .long, time: .shortened) ?? "未设置")\n地点：\(draft.location.isEmpty ? "未填写" : draft.location)\n备注：\(draft.notes.isEmpty ? "无" : draft.notes)\n提醒：开始前 1 小时（若系统通知设置允许）\n日历：\(calendarName)"
    }

    @MainActor
    private func prepareCalendarWrite() async {
        guard !busy, valid else { return }
        SharedDraftRepository.save(draft)
        busy = true
        defer { busy = false }
        do {
            calendars = try await service.requestAccessAndLoadCalendars()
            selectedCalendarID = calendars.first(where: { $0.calendarIdentifier == service.lastCalendarIdentifier })?.calendarIdentifier
                ?? calendars.first(where: { $0.calendarIdentifier == EKEventStore().defaultCalendarForNewEvents?.calendarIdentifier })?.calendarIdentifier
                ?? calendars.first?.calendarIdentifier ?? ""
            showCalendars = true
        } catch {
            message = CalendarEventService.issueMessage(for: error)
            showError = true
        }
    }

    @MainActor
    private func writeToCalendar() async {
        guard !busy,
              let calendar = calendars.first(where: { $0.calendarIdentifier == selectedCalendarID }),
              valid else { return }
        busy = true
        defer { busy = false }
        do {
            let receipt = try service.save(draft, to: calendar)
            draft.calendarEventIdentifier = receipt.eventIdentifier
            draft.calendarName = calendar.title
            SharedDraftRepository.save(draft)
            message = calendarWriteMessage(receipt, calendarName: calendar.title)
            message += "这条草稿已保存到主 App 记录。"
            showResult = true
        } catch {
            SharedDraftRepository.save(draft)
            message = CalendarEventService.issueMessage(for: error)
            showError = true
        }
    }

    private func calendarWriteMessage(_ receipt: CalendarWriteReceipt, calendarName: String) -> String {
        var result = "已添加到“\(calendarName)”。"
        if receipt.endDateVerified == false { result += "系统日历未保留预期结束时间，请打开事件检查。" }
        if receipt.oneHourAlarmVerified == false { result += "系统日历未保留提前一小时提醒，请在事件详情中检查或补设提醒。" }
        if receipt.endDateVerified == nil || receipt.oneHourAlarmVerified == nil {
            result += "系统事件已写入，但无法立即读取完整事件详情；请在系统日历中核对结束时间和提醒。"
        }
        return result
    }
}
