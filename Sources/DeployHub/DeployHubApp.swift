import SwiftUI

@main
struct DeployHubApp: App {
    @State private var store = ConnectionStore()
    @State private var browser = RemoteBrowser()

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
        }
    }
}
