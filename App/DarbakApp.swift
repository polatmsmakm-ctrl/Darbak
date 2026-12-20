import SwiftUI

@main
struct DarbakApp: App {
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.prefs)
                .environmentObject(model.saved)
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "ar@numbers=latn"))
                .preferredColorScheme(model.prefs.scheme)
                .onAppear { model.start() }
        }
    }
}
