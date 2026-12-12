import SwiftUI

@main
struct ScreenshotScheduleApp: App {
    @StateObject private var store = DraftStore()
    var body: some Scene { WindowGroup { MainView().environmentObject(store) } }
}
