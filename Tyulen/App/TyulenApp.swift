import Foundation
import SwiftUI

@main
struct TyulenApp: App {
    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(app.library)
                .environmentObject(app.downloads)
        }
    }
}
