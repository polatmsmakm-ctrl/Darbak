import SwiftUI

@main
struct DarbakApp: App {
    @StateObject private var model = AppModel.shared

    init() {
        // التذكير بالأماكن يشتغل حتى لو النظام فتح التطبيق بالخلفية
        Task {
            await Reminders.shared.sync(Reminders.load())
            await Reminders.shared.run()
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.prefs)
                .environmentObject(model.saved)
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "ar@numbers=latn"))
                .preferredColorScheme(model.scheme)
                .onAppear { model.start() }
                .onOpenURL { model.openURL($0) }
        }
    }
}
