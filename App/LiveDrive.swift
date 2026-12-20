import ActivityKit
import DarbakCore
import Foundation

/// يحدّث النشاط المباشر: شاشة القفل، الجزيرة، ولوحة كاربلاي
@MainActor
final class LiveDrive {
    private var activity: Activity<DriveActivity>?
    private var last = DriveActivity.ContentState()
    private var sent = Date.distantPast

    var running: Bool { activity != nil }

    func start(_ destination: String) {
        stop()
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        last = .init()
        last.title = destination.isEmpty ? "سواقة حرة" : destination
        activity = try? Activity.request(attributes: DriveActivity(destination: destination), content: .init(state: last, staleDate: nil))
    }

    func update(_ s: DriveActivity.ContentState) {
        guard let a = activity, s != last else { return }
        // تغيّر مهم (لفة أو رادار جديد) يوصل فوراً، والمسافات كل ثانيتين
        let major = s.symbol != last.symbol || s.title != last.title || s.hazard != last.hazard
        guard major || Date().timeIntervalSince(sent) > 2 else { return }
        last = s
        sent = Date()
        Task { await a.update(.init(state: s, staleDate: Date().addingTimeInterval(90))) }
    }

    func stop() {
        guard let a = activity else { return }
        activity = nil
        Task { await a.end(nil, dismissalPolicy: .immediate) }
    }

    /// لو التطبيق سكّر فجأة بالنص، ننظف القديم
    static func clean() { for a in Activity<DriveActivity>.activities { Task { await a.end(nil, dismissalPolicy: .immediate) } } }
}
