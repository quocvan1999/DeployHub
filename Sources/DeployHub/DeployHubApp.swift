import Sparkle
import SwiftUI

@main
struct DeployHubApp: App {
    @State private var store = ConnectionStore()
    @State private var browser = RemoteBrowser()
    /// Cập nhật tự động qua Sparkle: kiểm tra appcast, tải và cài bản mới.
    private let updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .environment(browser)
                .frame(minWidth: 760, minHeight: 480)
                .task { AppPermissions.requestAll(store: store) }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 920, height: 600)
        .restorationBehavior(.disabled)
        .commands {
            SidebarCommands()
            CommandGroup(after: .appInfo) {
                Button("Kiểm tra cập nhật…") {
                    updater.checkForUpdates(nil)
                }
            }
        }
    }
}
