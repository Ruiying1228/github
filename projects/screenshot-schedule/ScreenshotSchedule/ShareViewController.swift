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

    init(image: UIImage?, result: RecognitionResult?, errorMessage: String?, finish: @escaping () -> Void, cancel: @escaping () -> Void) {
        self.image = image
        self.result = result
        self.errorMessage = errorMessage
        self.finish = finish
        self.cancel = cancel
        _draft = State(initialValue: result?.draft ?? Draft(title: "", start: Date(), end: Date().addingTimeInterval(3600), location: "", notes: "", startConfirmed: false, endConfirmed: false))
    }

    private var valid: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && draft.startConfirmed != false && draft.endConfirmed != false && draft.end > draft.start
    }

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
                    ForEach(result?.warnings ?? [], id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                    if let errorMessage { Text(errorMessage).font(.footnote).foregroundStyle(.red) }
                }
                Section("日程信息") {
                    TextField("标题", text: $draft.title)
                    DatePicker("开始", selection: $draft.start)
                        .onChange(of: draft.start) { _, _ in draft.startConfirmed = true }
                    if draft.startConfirmed == false {
                        Button("确认开始日期和时间") { draft.startConfirmed = true }
                    }
                    DatePicker("结束", selection: $draft.end)
                        .onChange(of: draft.end) { _, _ in draft.endConfirmed = true }
                    if draft.endConfirmed == false {
                        Button("确认结束日期和时间") { draft.endConfirmed = true }
                    }
                    if draft.end <= draft.start { Text("结束时间需要晚于开始时间。").font(.footnote).foregroundStyle(.red) }
                    TextField("地点（可选）", text: $draft.location)
                    TextField("备注（可选）", text: $draft.notes, axis: .vertical).lineLimit(2...5)
                }
                if let text = result?.text {
                    Section("截图识别原文") { Text(text).font(.footnote).textSelection(.enabled) }
                }
                Section {
                    Button("保存草稿到记录") {
                        SharedDraftRepository.save(draft)
                        finish()
                    }.disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: { Text("保存草稿不会请求日历权限。你可以稍后在主 App 的记录中继续处理。") }
            }
            .navigationTitle("确认日程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", action: cancel) }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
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
            .sheet(isPresented: $showCalendars) { calendarSheet }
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
        if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "请填写日程标题。" }
        if draft.startConfirmed == false { return "请确认开始日期和时间。" }
        if draft.endConfirmed == false { return "请确认结束日期和时间。" }
        return "结束时间必须晚于开始时间。"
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

    private var finalMessage: String {
        let calendarName = calendars.first(where: { $0.calendarIdentifier == selectedCalendarID })?.title ?? "所选日历"
        return "标题：\(draft.title)\n开始：\(draft.start.formatted(date: .long, time: .shortened))\n结束：\(draft.end.formatted(date: .long, time: .shortened))\n地点：\(draft.location.isEmpty ? "未填写" : draft.location)\n备注：\(draft.notes.isEmpty ? "无" : draft.notes)\n日历：\(calendarName)"
    }

    @MainActor
    private func prepareCalendarWrite() async {
        guard valid else { return }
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
        guard let calendar = calendars.first(where: { $0.calendarIdentifier == selectedCalendarID }), valid else { return }
        do {
            let id = try service.save(draft, to: calendar)
            draft.calendarEventIdentifier = id
            draft.calendarName = calendar.title
            SharedDraftRepository.save(draft)
            message = "已添加到“\(calendar.title)”。这条草稿已保存到主 App 记录。"
            showResult = true
        } catch {
            SharedDraftRepository.save(draft)
            message = CalendarEventService.issueMessage(for: error)
            showError = true
        }
    }
}
