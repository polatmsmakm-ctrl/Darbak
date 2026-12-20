import DarbakCore
import SwiftUI

/// إعدادات المستخدم
@MainActor
final class Prefs: ObservableObject {
    private let d = UserDefaults.standard
    @Published var lineWidth: Double { didSet { d.set(lineWidth, forKey: "lineWidth") } }
    @Published var showBranches: Bool { didSet { d.set(showBranches, forKey: "showBranches") } }
    @Published var voice: Bool { didSet { d.set(voice, forKey: "voice") } }
    @Published var junctionCard: Bool { didSet { d.set(junctionCard, forKey: "junctionCard") } }
    @Published var autoZoom: Bool { didSet { d.set(autoZoom, forKey: "autoZoom") } }
    @Published var cameras: Bool { didSet { d.set(cameras, forKey: "cameras") } }
    @Published var bumps: Bool { didSet { d.set(bumps, forKey: "bumps") } }
    @Published var limitSigns: Bool { didSet { d.set(limitSigns, forKey: "limitSigns") } }
    /// ينبه إذا زدت عن الحد بهالمقدار، -1 = مطفي
    @Published var speedMargin: Int { didSet { d.set(speedMargin, forKey: "speedMargin") } }
    @Published var avoidHighways: Bool { didSet { d.set(avoidHighways, forKey: "avoidHighways") } }
    /// الطريق الأسهل هو المختار تلقائياً
    @Published var preferEasy: Bool { didSet { d.set(preferEasy, forKey: "preferEasy") } }
    /// 0 تلقائي، 1 نهاري، 2 ليلي
    @Published var theme: Int { didSet { d.set(theme, forKey: "theme") } }

    init() {
        d.register(defaults: ["lineWidth": 5.0, "showBranches": true, "voice": true, "junctionCard": true, "autoZoom": true, "cameras": true, "bumps": true, "limitSigns": true, "speedMargin": 10, "theme": 0])
        lineWidth = d.double(forKey: "lineWidth")
        showBranches = d.bool(forKey: "showBranches")
        voice = d.bool(forKey: "voice")
        junctionCard = d.bool(forKey: "junctionCard")
        autoZoom = d.bool(forKey: "autoZoom")
        bumps = d.bool(forKey: "bumps")
        limitSigns = d.bool(forKey: "limitSigns")
        speedMargin = d.integer(forKey: "speedMargin")
        cameras = d.bool(forKey: "cameras")
        avoidHighways = d.bool(forKey: "avoidHighways")
        preferEasy = d.bool(forKey: "preferEasy")
        theme = d.integer(forKey: "theme")
    }

    var scheme: ColorScheme? { theme == 1 ? .light : (theme == 2 ? .dark : nil) }
}
