import Foundation

enum SharedDraftRepository {
    static let appGroupIdentifier = "group.com.example.screenshotschedule"
    private static let draftsKey = "screenshot_schedule_shared_drafts_v1"
    private static let importedImageHashesKey = "screenshot_schedule_imported_image_hashes_v1"

    static func load() -> [Draft] {
        guard let defaults = UserDefaults(suiteName: appGroupIdentifier),
              let data = defaults.data(forKey: draftsKey),
              let drafts = try? JSONDecoder().decode([Draft].self, from: data) else { return [] }
        return drafts
    }

    static func takePending() -> [Draft] {
        let defaults = UserDefaults(suiteName: appGroupIdentifier)
        let pending = load()
        defaults?.removeObject(forKey: draftsKey)
        return pending
    }

    static func save(_ draft: Draft) {
        var drafts = load()
        if let index = drafts.firstIndex(where: { $0.id == draft.id }) {
            drafts[index] = draft
        } else {
            drafts.insert(draft, at: 0)
        }
        guard let data = try? JSONEncoder().encode(drafts),
              let defaults = UserDefaults(suiteName: appGroupIdentifier) else { return }
        defaults.set(data, forKey: draftsKey)
        if let hash = draft.sourceImageHash {
            var hashes = Set(defaults.stringArray(forKey: importedImageHashesKey) ?? [])
            hashes.insert(hash)
            defaults.set(Array(hashes), forKey: importedImageHashesKey)
        }
    }

    static func containsSourceImage(hash: String) -> Bool {
        guard let defaults = UserDefaults(suiteName: appGroupIdentifier) else { return false }
        return Set(defaults.stringArray(forKey: importedImageHashesKey) ?? []).contains(hash)
    }
}
