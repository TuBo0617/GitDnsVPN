import SwiftUI

@main
struct GitDnsVPNApp: App {
    @StateObject private var model = AppModel.shared
    @StateObject private var vpn = VPNController.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(vpn)
        }
    }
}