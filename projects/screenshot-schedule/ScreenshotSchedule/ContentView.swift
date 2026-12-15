import SwiftUI
import PhotosUI
import EventKit
import EventKitUI
import UIKit

private enum Palette {
    static let teal = Color(red: 0.06, green: 0.39, blue: 0.35)
    static let pale = Color(red: 0.91, green: 0.96, blue: 0.93)
}

@MainActor
final class DraftStore: ObservableObject {
    @Published private(set) var drafts: [Draft] = []
    private let key = "screenshot_schedule_drafts_v1"
    init() {
        if let data = UserDefaults.standard.data(forKey: key), let saved = try? JSONDecoder().decode([Draft].self, from: data) { drafts = saved }
        for sharedDraft in SharedDraftRepository.takePending() where !drafts.contains(where: { $0.id == sharedDraft.id }) {
            drafts.insert(sharedDraft, at: 0)
        }
        persist()
    }
    func save(_ draft: Draft) {
        if let index = drafts.firstIndex(where: { $0.id == draft.id }) { drafts[index] = draft }
        else { drafts.insert(draft, at: 0) }
        persist()
    }
    func delete(_ draft: Draft) { drafts.removeAll { $0.id == draft.id }; persist() }
    func importSharedDrafts() {
        for sharedDraft in SharedDraftRepository.takePending() {
            if let index = drafts.firstIndex(where: { $0.id == sharedDraft.id }) { drafts[index] = sharedDraft }
            else { drafts.insert(sharedDraft, at: 0) }
        }
        persist()
    }
    private func persist() {
        if let data = try? JSONEncoder().encode(drafts) { UserDefaults.standard.set(data, forKey: key) }
    }
}

struct MainView: View {
    @EnvironmentObject private var store: DraftStore
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        TabView {
            NavigationStack { HomeView() }.tabItem { Label("开始", systemImage: "square.and.arrow.down") }
            NavigationStack { RecordsView() }.tabItem { Label("记录", systemImage: "tray.full") }
        }.tint(Palette.teal)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { store.importSharedDrafts() }
            }
    }
}

struct HomeView: View {
    @State private var selectedItem: PhotosPickerItem?
    @State private var selectedImage: UIImage?
    @State private var loading = false
    @State private var result: RecognitionResult?
    @State private var recognizing = false
    @State private var errorMessage: String?
    @State private var isBrowserPresented = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Label("让想记住的事，有个去处", systemImage: "sparkle")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Palette.teal)
                VStack(alignment: .leading, spacing: 10) {
                    Text("截图，变成\n下一件日程。")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    Text("在 App 内打开聊天或活动网页，截取当前页面并生成待确认的日程草稿。")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Button { isBrowserPresented = true } label: {
                    HStack(spacing: 16) {
                        Image(systemName: "camera.viewfinder")
                            .font(.system(size: 28, weight: .medium))
                            .frame(width: 54, height: 54)
                            .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 15))
                        VStack(alignment: .leading, spacing: 5) {
                            Text("打开页面并截图").font(.headline)
                            Text("在 App 内浏览，截取当前页面识别日程").font(.footnote).opacity(0.9)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.right").font(.headline)
                    }
                    .foregroundStyle(.white)
                    .padding(18)
                    .frame(maxWidth: .infinity, minHeight: 92)
                    .background(Palette.teal, in: RoundedRectangle(cornerRadius: 20))
                }
                .buttonStyle(.plain)
                .disabled(recognizing)

                VStack(alignment: .leading, spacing: 14) {
                    Label("备用：识别已有截图", systemImage: "photo.on.rectangle.angled").font(.headline)
                    if let selectedImage {
                        Image(uiImage: selectedImage).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 250)
                            .clipShape(RoundedRectangle(cornerRadius: 16)).accessibilityLabel("已选择的截图")
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "viewfinder").font(.system(size: 36, weight: .light)).foregroundStyle(Palette.teal)
                            Text("聊天、活动或票据信息").font(.subheadline).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, minHeight: 150)
                            .background(Palette.pale, in: RoundedRectangle(cornerRadius: 16))
                    }
                    PhotosPicker(selection: $selectedItem, matching: .images) {
                        Label(selectedImage == nil ? "从照片中选择（备用）" : "更换图片", systemImage: "photo")
                            .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).frame(minHeight: 44)
                    }.buttonStyle(.bordered).disabled(loading || recognizing)
                    if loading { ProgressView("正在加载图片") }
                    if let errorMessage { Text(errorMessage).font(.footnote).foregroundStyle(.red) }
                }.padding(20).background(.background, in: RoundedRectangle(cornerRadius: 24))
                if selectedImage != nil {
                    Button { Task { await recognizeImage() } } label: {
                        HStack { Text(recognizing ? "正在识别…" : "识别这张图片"); Spacer(); Image(systemName: "arrow.right") }
                            .font(.headline).foregroundStyle(.white).padding(.horizontal, 20).frame(minHeight: 52)
                            .background(Palette.teal, in: RoundedRectangle(cornerRadius: 16))
                    }.disabled(loading || recognizing).opacity(loading || recognizing ? 0.45 : 1)
                }
                Label("截图仅截取本 App 内打开的网页内容，不会读取其他 App 的屏幕。文字由 Apple Vision 在设备上识别。", systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(24)
        }.background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("截图日程").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) { if let result { DraftEditor(draft: result.draft, recognizedText: result.text, warnings: result.warnings) } }
            .onChange(of: selectedItem) { _, item in Task { await loadImage(item) } }
            .fullScreenCover(isPresented: $isBrowserPresented) {
                InAppScreenshotBrowser { image in
                    isBrowserPresented = false
                    Task { await recognizeImage(image) }
                }
            }
    }
    @MainActor private func recognizeImage() async {
        guard let selectedImage else { return }
        await recognizeImage(selectedImage)
    }
    @MainActor private func recognizeImage(_ image: UIImage) async {
        recognizing = true; errorMessage = nil
        defer { recognizing = false }
        do {
            let text = try await ScreenshotRecognition.recognize(image)
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errorMessage = "没有识别到文字，请选择清晰的截图。"; return
            }
            result = EventParser.parse(text)
        } catch { errorMessage = "识别失败，请换一张图片重试。" }
    }
    @MainActor private func loadImage(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        loading = true; errorMessage = nil; selectedImage = nil
        defer { loading = false }
        do {
            guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                errorMessage = "无法读取这张图片，请重新选择。"; return
            }
            selectedImage = image
        } catch { errorMessage = "图片加载失败，请重新选择。" }
    }
}

struct DraftEditor: View {
    @EnvironmentObject private var store: DraftStore
    @Environment(\.dismiss) private var dismiss
    @State var draft: Draft
    var recognizedText: String = ""
    var warnings: [String] = []
    @State private var showSaved = false
    @State private var calendarService = CalendarEventService()
    @State private var calendars: [EKCalendar] = []
    @State private var selectedCalendarIdentifier = ""
    @State private var calendarPickerPresented = false
    @State private var finalConfirmationPresented = false
    @State private var calendarResultPresented = false
    @State private var calendarErrorPresented = false
    @State private var calendarErrorMessage = ""
    @State private var calendarResultMessage = ""
    @State private var isPreparingCalendar = false
    @State private var isSavingCalendar = false
    @State private var startTimePickerPresented = false
    @State private var startTimeCandidate = Date()
    @State private var endTimePickerPresented = false
    @State private var endTimeCandidate = Date()
    private var confirmedEnd: Date? { DraftValidation.confirmedEnd(for: draft) }
    private var validationIssue: DraftValidationIssue? { DraftValidation.issue(for: draft) }
    private var isValid: Bool { validationIssue == nil }
    var body: some View {
        Form {
            Section {
                Label("请核对并修改日程", systemImage: "checklist").foregroundStyle(Palette.teal)
                Text(draft.calendarEventIdentifier == nil
                     ? "识别可能有误，请核对后保存。保存到记录与添加到系统日历是两个独立操作。"
                     : "这条日程已添加到系统日历。").font(.footnote).foregroundStyle(.secondary)
                ForEach(warnings.filter { warning in
                    !(warning.contains("结束时间") && confirmedEnd != nil)
                }, id: \.self) { warning in
                    Text(warning).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section("日程信息") {
                TextField("标题", text: $draft.title).disabled(draft.calendarEventIdentifier != nil)
                if draft.startConfirmed == false {
                    Button("设置开始日期和时间") { presentStartTimePicker() }
                        .disabled(draft.calendarEventIdentifier != nil)
                } else { DatePicker("开始", selection: $draft.start).disabled(draft.calendarEventIdentifier != nil) }
                if confirmedEnd == nil {
                    Button("添加结束日期和时间（可选）") { presentEndTimePicker() }
                        .disabled(draft.calendarEventIdentifier != nil)
                    Text("未设置结束时间。可以只保存开始时间。")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if let end = confirmedEnd {
                    DatePicker("结束", selection: Binding(get: { end }, set: { draft.end = $0 }), displayedComponents: [.date, .hourAndMinute])
                        .disabled(draft.calendarEventIdentifier != nil)
                    Button("移除结束时间") {
                        draft.end = nil
                        draft.endConfirmed = false
                    }
                    .disabled(draft.calendarEventIdentifier != nil)
                }
                if let end = confirmedEnd, end <= draft.start { Text("结束时间需要晚于开始时间。").font(.footnote).foregroundStyle(.red) }
                TextField("地点（可选）", text: $draft.location).disabled(draft.calendarEventIdentifier != nil)
                TextField("备注（可选）", text: $draft.notes, axis: .vertical).lineLimit(3...6).disabled(draft.calendarEventIdentifier != nil)
            }
            if !recognizedText.isEmpty {
                Section("截图识别原文") { Text(recognizedText).font(.footnote).textSelection(.enabled) }
            }
            Section {
                if draft.calendarEventIdentifier == nil {
                    Button("保存到记录") { store.save(draft); showSaved = true }
                        .fontWeight(.semibold).disabled(!isValid)
                } else {
                    Button { openSystemCalendar() } label: {
                        Label("在系统日历中查看", systemImage: "calendar")
                    }
                    Button("更新本地记录") { store.save(draft); showSaved = true }
                }
            } footer: { Text(draft.calendarEventIdentifier == nil
                             ? "点击“添加到系统日历”后才会请求日历访问权限；App 不会自动创建事件。"
                             : "此记录已关联系统日历事件。") }
        }.navigationTitle("确认日程").navigationBarTitleDisplayMode(.inline)
            .alert("已保存到记录", isPresented: $showSaved) {
                Button("完成") { dismiss() }
            } message: { Text("这是本地草稿，尚未写入系统日历。") }
            .sheet(isPresented: $calendarPickerPresented) {
                calendarPicker
            }
            .sheet(isPresented: $endTimePickerPresented) {
                endTimePicker
            }
            .sheet(isPresented: $startTimePickerPresented) {
                startTimePicker
            }
            .confirmationDialog("确认添加到系统日历？", isPresented: $finalConfirmationPresented, titleVisibility: .visible) {
                Button("确认添加") { Task { await saveToSystemCalendar() } }
                Button("取消", role: .cancel) {}
            } message: { Text(finalConfirmationMessage) }
            .alert("日历写入结果", isPresented: $calendarResultPresented) {
                Button("在日历中查看") { openSystemCalendar() }
                Button("完成", role: .cancel) {}
            } message: { Text(calendarResultMessage) }
            .alert("无法添加到系统日历", isPresented: $calendarErrorPresented) {
                if calendarErrorMessage.contains("系统设置") || calendarErrorMessage.contains("隐私与安全性") {
                    Button("打开设置") { openAppSettings() }
                }
                Button("知道了", role: .cancel) {}
            } message: { Text(calendarErrorMessage) }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if draft.calendarEventIdentifier == nil {
                    VStack(spacing: 8) {
                        if !isValid {
                            Text(calendarValidationMessage)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if draft.startConfirmed == false {
                                Button {
                                    presentStartTimePicker()
                                } label: {
                                    Label("设置开始时间", systemImage: "calendar")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity, minHeight: 42)
                                }
                                .buttonStyle(.bordered)
                                .tint(Palette.teal)
                            }
                        }
                        Button {
                            Task { await prepareCalendarSelection() }
                        } label: {
                            HStack {
                                if isPreparingCalendar || isSavingCalendar { ProgressView().tint(.white) }
                                Text(isPreparingCalendar ? "正在检查日历…" : "添加到系统日历")
                                    .font(.headline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .foregroundStyle(.white)
                            .background(isValid ? Color.green : Color.gray, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(!isValid || isPreparingCalendar || isSavingCalendar)
                        .accessibilityHint(isValid ? "检查目标日历并确认后添加" : calendarValidationMessage)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 8)
                    .background(.bar)
                }
            }
    }

    private var calendarPicker: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(calendars, id: \.calendarIdentifier) { calendar in
                        Button {
                            selectedCalendarIdentifier = calendar.calendarIdentifier
                        } label: {
                            HStack(spacing: 12) {
                                Circle().fill(Color(cgColor: calendar.cgColor)).frame(width: 12, height: 12)
                                Text(calendar.title).foregroundStyle(.primary)
                                Spacer()
                                if calendar.calendarIdentifier == selectedCalendarIdentifier {
                                    Image(systemName: "checkmark").foregroundStyle(Palette.teal)
                                }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                } footer: {
                    Text("上次选择的日历会自动预选；你可以在每次添加前更改。")
                }
            }
            .navigationTitle("选择目标日历")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { calendarPickerPresented = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("继续") {
                        calendarPickerPresented = false
                        finalConfirmationPresented = true
                    }.disabled(selectedCalendarIdentifier.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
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

    private var startTimePicker: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("开始日期和时间", selection: $startTimeCandidate, displayedComponents: [.date, .hourAndMinute])
                } footer: {
                    Text("截图中没有识别到明确开始时间。请选择实际开始日期和时间后确认。")
                }
            }
            .navigationTitle("确认开始时间")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { startTimePickerPresented = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认") {
                        draft.start = startTimeCandidate
                        draft.startConfirmed = true
                        startTimePickerPresented = false
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func presentStartTimePicker() {
        startTimeCandidate = draft.start
        startTimePickerPresented = true
    }

    private func presentEndTimePicker() {
        endTimeCandidate = confirmedEnd ?? draft.start
        endTimePickerPresented = true
    }

    private var finalConfirmationMessage: String {
        let calendarName = calendars.first(where: { $0.calendarIdentifier == selectedCalendarIdentifier })?.title ?? "所选日历"
        let location = draft.location.isEmpty ? "未填写" : draft.location
        let notes = draft.notes.isEmpty ? "无" : draft.notes
        return """
        标题：\(draft.title)
        开始：\(draft.start.formatted(date: .long, time: .shortened))
        结束：\(confirmedEnd?.formatted(date: .long, time: .shortened) ?? "未设置")
        提醒：开始前 1 小时（若系统通知设置允许）
        地点：\(location)
        备注：\(notes)
        日历：\(calendarName)
        """
    }

    private var calendarValidationMessage: String {
        switch validationIssue {
        case .missingTitle: return "请填写日程标题。"
        case .unconfirmedStart: return "请确认开始日期和时间。"
        case .invalidStart: return "开始日期和时间无效，请重新选择。"
        case .endNotAfterStart: return "结束时间必须晚于开始时间。"
        case .alreadyAdded: return "这条日程已经添加到系统日历。"
        case nil: return "请检查日程信息。"
        }
    }

    @MainActor
    private func prepareCalendarSelection() async {
        guard isValid else {
            calendarErrorMessage = CalendarEventService.issueMessage(for: CalendarAccessIssue.invalidDraft)
            calendarErrorPresented = true
            return
        }
        store.save(draft)
        isPreparingCalendar = true
        defer { isPreparingCalendar = false }
        do {
            calendars = try await calendarService.requestAccessAndLoadCalendars()
            let preferredID = calendarService.lastCalendarIdentifier
                ?? EKEventStore().defaultCalendarForNewEvents?.calendarIdentifier
            selectedCalendarIdentifier = calendars.first(where: { $0.calendarIdentifier == preferredID })?.calendarIdentifier
                ?? calendars.first?.calendarIdentifier
                ?? ""
            calendarPickerPresented = true
        } catch {
            calendarErrorMessage = CalendarEventService.issueMessage(for: error)
            calendarErrorPresented = true
        }
    }

    @MainActor
    private func saveToSystemCalendar() async {
        guard let calendar = calendars.first(where: { $0.calendarIdentifier == selectedCalendarIdentifier }) else {
            calendarErrorMessage = CalendarEventService.issueMessage(for: CalendarAccessIssue.noCalendars)
            calendarErrorPresented = true
            return
        }
        guard draft.calendarEventIdentifier == nil else { return }
        isSavingCalendar = true
        defer { isSavingCalendar = false }
        do {
            let receipt = try calendarService.save(draft, to: calendar)
            draft.calendarEventIdentifier = receipt.eventIdentifier
            draft.calendarName = calendar.title
            store.save(draft)
            calendarResultMessage = calendarWriteMessage(receipt, calendarName: calendar.title)
            calendarResultPresented = true
        } catch {
            calendarErrorMessage = CalendarEventService.issueMessage(for: error)
            calendarErrorPresented = true
        }
    }

    private func calendarWriteMessage(_ receipt: CalendarWriteReceipt, calendarName: String) -> String {
        var message = "已添加到“\(calendarName)”。"
        if receipt.endDateVerified == false { message += "系统日历未保留预期结束时间，请打开事件检查。" }
        if receipt.oneHourAlarmVerified == false { message += "系统日历未保留提前一小时提醒，请在事件详情中检查或补设提醒。" }
        if receipt.endDateVerified == nil || receipt.oneHourAlarmVerified == nil {
            message += "系统事件已写入，但无法立即读取完整事件详情；请在系统日历中核对结束时间和提醒。"
        }
        return message
    }

    private func openSystemCalendar() {
        let timestamp = draft.start.timeIntervalSinceReferenceDate
        guard let url = URL(string: "calshow:\(timestamp)") else { return }
        UIApplication.shared.open(url)
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

struct RecordsView: View {
    @EnvironmentObject private var store: DraftStore
    @State private var draftToDelete: Draft?
    var body: some View {
        Group {
            if store.drafts.isEmpty {
                ContentUnavailableView("还没有记录", systemImage: "tray", description: Text("选择一张截图，创建你的第一条日程草稿。"))
            } else {
                List {
                    Section {
                        ForEach(store.drafts) { draft in
                            NavigationLink { DraftEditor(draft: draft) } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    HStack {
                                        Text(draft.title).font(.headline); Spacer()
                                        Text(draft.calendarEventIdentifier == nil ? "草稿" : "已添加")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(draft.calendarEventIdentifier == nil ? Palette.teal : .green)
                                            .padding(.horizontal, 8).padding(.vertical, 4).background(Palette.pale, in: Capsule())
                                    }
                                    Text(draft.start, format: .dateTime.year().month().day().hour().minute()).font(.subheadline).foregroundStyle(.secondary)
                                    Text("结束：\(draft.endConfirmed == false ? "未设置" : (draft.end?.formatted(date: .abbreviated, time: .shortened) ?? "未设置"))")
                                        .font(.footnote).foregroundStyle(.secondary)
                                    if !draft.location.isEmpty { Label(draft.location, systemImage: "mappin").font(.footnote).foregroundStyle(.secondary) }
                                    if let calendarName = draft.calendarName {
                                        Label("已添加到\(calendarName)", systemImage: "calendar.badge.checkmark")
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                }.padding(.vertical, 5)
                            }.swipeActions { Button("删除", role: .destructive) { draftToDelete = draft } }
                                .contextMenu { Button("删除记录", role: .destructive) { draftToDelete = draft } }
                        }
                    } header: { Text("保存在这台设备上的草稿") }
                }
            }
        }.navigationTitle("我的记录")
            .alert("删除这条记录？", isPresented: Binding(get: { draftToDelete != nil }, set: { if !$0 { draftToDelete = nil } })) {
                Button("取消", role: .cancel) { draftToDelete = nil }
                Button("删除", role: .destructive) { if let draftToDelete { store.delete(draftToDelete) }; draftToDelete = nil }
            } message: { Text("删除后无法恢复。") }
    }
}
