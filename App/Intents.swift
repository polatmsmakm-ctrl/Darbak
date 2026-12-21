import AppIntents

/// اختصارات تطلع بسيري وتطبيق الاختصارات وزر الأكشن
struct GoHomeIntent: AppIntent {
    static var title: LocalizedStringResource = "وديني البيت"
    static var description = IntentDescription("يبدأ الملاحة للبيت على طول")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { AppModel.shared.run("home"); return .result() }
}

struct GoWorkIntent: AppIntent {
    static var title: LocalizedStringResource = "وديني الدوام"
    static var description = IntentDescription("يبدأ الملاحة للدوام على طول")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { AppModel.shared.run("work"); return .result() }
}

struct FreeDriveIntent: AppIntent {
    static var title: LocalizedStringResource = "سواقة حرة"
    static var description = IntentDescription("رادارات وسرعة بدون وجهة")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { AppModel.shared.run("drive"); return .result() }
}

struct FindCarIntent: AppIntent {
    static var title: LocalizedStringResource = "وين سيارتي"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { AppModel.shared.run("car"); return .result() }
}

struct ParkHereIntent: AppIntent {
    static var title: LocalizedStringResource = "صفّطت هني"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { AppModel.shared.run("park"); return .result() }
}

struct DarbakShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: GoHomeIntent(), phrases: ["وديني البيت ب\(.applicationName)", "\(.applicationName) البيت", "Take me home with \(.applicationName)"],
                    shortTitle: "البيت", systemImageName: "house.fill")
        AppShortcut(intent: GoWorkIntent(), phrases: ["وديني الدوام ب\(.applicationName)", "\(.applicationName) الدوام"],
                    shortTitle: "الدوام", systemImageName: "briefcase.fill")
        AppShortcut(intent: FreeDriveIntent(), phrases: ["سواقة ب\(.applicationName)", "\(.applicationName) سواقة حرة"],
                    shortTitle: "سواقة حرة", systemImageName: "gauge.with.needle.fill")
        AppShortcut(intent: FindCarIntent(), phrases: ["وين سيارتي ب\(.applicationName)", "\(.applicationName) وين سيارتي"],
                    shortTitle: "وين سيارتي", systemImageName: "car.fill")
        AppShortcut(intent: ParkHereIntent(), phrases: ["صفطت هني ب\(.applicationName)", "\(.applicationName) احفظ مكان سيارتي"],
                    shortTitle: "صفّطت هني", systemImageName: "parkingsign")
    }
}
