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
    /// أنواع الرادارات والمطبات المطفية
    @Published var offKinds: Set<String> { didSet { d.set(Array(offKinds), forKey: "offKinds") } }
    /// مسافة التنبيه: 0 قريب، 1 عادي، 2 بعيد
    @Published var alertRange: Int { didSet { d.set(alertRange, forKey: "alertRange") } }
    /// كم بالمية نزيد على السرعة عشان تطابق عداد السيارة (0 = الحقيقية)
    @Published var speedOffset: Int { didSet { d.set(speedOffset, forKey: "speedOffset") } }
    @Published var carAutoDrive: Bool { didSet { d.set(carAutoDrive, forKey: "carAutoDrive") } }
    @Published var autoPark: Bool { didSet { d.set(autoPark, forKey: "autoPark") } }
    @Published var nightDim: Bool { didSet { d.set(nightDim, forKey: "nightDim") } }
    /// لون خط المسار والسهم، فاضي = الافتراضي
    @Published var routeColor: String { didSet { d.set(routeColor, forKey: "routeColor") } }
    @Published var puckColor: String { didSet { d.set(puckColor, forKey: "puckColor") } }
    @Published var shareName: String { didSet { d.set(shareName, forKey: "shareName") } }
    @Published var updateCheck: Bool { didSet { d.set(updateCheck, forKey: "updateCheck") } }
    @Published var keepLog: Bool { didSet { d.set(keepLog, forKey: "keepLog") } }
    @Published var tones: Bool { didSet { d.set(tones, forKey: "tones") } }
    @Published var vibrate: Bool { didSet { d.set(vibrate, forKey: "vibrate") } }
    /// الزر الرئيسي: يطفي كل التنبيهات مرة وحدة
    @Published var radar: Bool { didSet { d.set(radar, forKey: "radar") } }
    @Published var averageMeter: Bool { didSet { d.set(averageMeter, forKey: "averageMeter") } }
    @Published var tripStats: Bool { didSet { d.set(tripStats, forKey: "tripStats") } }
    @Published var hudButton: Bool { didSet { d.set(hudButton, forKey: "hudButton") } }
    @Published var reportButton: Bool { didSet { d.set(reportButton, forKey: "reportButton") } }
    /// يسأل بعد كل رادار: للحين موجود؟
    @Published var askStill: Bool { didSet { d.set(askStill, forKey: "askStill") } }
    /// التنبيه على شاشة القفل والجزيرة وكاربلاي
    @Published var liveActivity: Bool { didSet { d.set(liveActivity, forKey: "liveActivity") } }
    @Published var limitSigns: Bool { didSet { d.set(limitSigns, forKey: "limitSigns") } }
    /// ينبه إذا زدت عن الحد بهالمقدار، -1 = مطفي
    @Published var speedMargin: Int { didSet { d.set(speedMargin, forKey: "speedMargin") } }
    @Published var avoidHighways: Bool { didSet { d.set(avoidHighways, forKey: "avoidHighways") } }
    /// الطريق الأسهل هو المختار تلقائياً
    @Published var preferEasy: Bool { didSet { d.set(preferEasy, forKey: "preferEasy") } }
    /// 0 تلقائي، 1 نهاري، 2 ليلي
    @Published var theme: Int { didSet { d.set(theme, forKey: "theme") } }

    init() {
        d.register(defaults: ["lineWidth": 5.0, "showBranches": true, "voice": true, "junctionCard": true, "autoZoom": true, "alertRange": 1, "autoPark": true, "nightDim": false, "routeColor": "", "puckColor": "", "shareName": "", "updateCheck": true, "keepLog": true, "speedOffset": 0, "carAutoDrive": true, "radar": true, "averageMeter": true, "tripStats": true, "hudButton": true, "reportButton": true, "tones": true, "vibrate": true, "askStill": true, "liveActivity": true, "limitSigns": true, "speedMargin": 10, "theme": 0])
        lineWidth = d.double(forKey: "lineWidth")
        showBranches = d.bool(forKey: "showBranches")
        voice = d.bool(forKey: "voice")
        junctionCard = d.bool(forKey: "junctionCard")
        autoZoom = d.bool(forKey: "autoZoom")
        alertRange = d.integer(forKey: "alertRange")
        speedOffset = d.integer(forKey: "speedOffset")
        autoPark = d.bool(forKey: "autoPark")
        nightDim = d.bool(forKey: "nightDim")
        routeColor = d.string(forKey: "routeColor") ?? ""
        puckColor = d.string(forKey: "puckColor") ?? ""
        shareName = d.string(forKey: "shareName") ?? ""
        updateCheck = d.bool(forKey: "updateCheck")
        keepLog = d.bool(forKey: "keepLog")
        carAutoDrive = d.bool(forKey: "carAutoDrive")
        tones = d.bool(forKey: "tones")
        vibrate = d.bool(forKey: "vibrate")
        radar = d.bool(forKey: "radar")
        averageMeter = d.bool(forKey: "averageMeter")
        tripStats = d.bool(forKey: "tripStats")
        hudButton = d.bool(forKey: "hudButton")
        reportButton = d.bool(forKey: "reportButton")
        askStill = d.bool(forKey: "askStill")
        liveActivity = d.bool(forKey: "liveActivity")
        // من النسخة 1.1: كان فيه زرين بس، للرادارات وللمطبات
        var off = Set(d.stringArray(forKey: "offKinds") ?? [])
        if d.object(forKey: "offKinds") == nil {
            if d.object(forKey: "cameras") as? Bool == false { off.formUnion(["camera", "phone", "redlight", "mobile"]) }
            if d.object(forKey: "bumps") as? Bool == false { off.formUnion(["bump", "hole", "danger"]) }
        }
        offKinds = off
        limitSigns = d.bool(forKey: "limitSigns")
        speedMargin = d.integer(forKey: "speedMargin")
        avoidHighways = d.bool(forKey: "avoidHighways")
        preferEasy = d.bool(forKey: "preferEasy")
        theme = d.integer(forKey: "theme")
    }

    /// يتغير إذا تغير أي إعداد يأثر على الرادارات
    var radarKey: String { "\(radar) \(offKinds.sorted()) \(alertRange) \(averageMeter) \(limitSigns) \(liveActivity)" }
    var reach: Double { [0.5, 1, 1.5][min(2, max(0, alertRange))] }

    var scheme: ColorScheme? { theme == 1 ? .light : (theme == 2 ? .dark : nil) }
}
