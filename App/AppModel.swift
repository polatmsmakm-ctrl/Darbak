import UserNotifications
import Combine
import AVFoundation
import CoreLocation
import DarbakCore
import MapKit
import SwiftUI

@MainActor
final class AppModel: NSObject, ObservableObject {
    /// واحد للجوال ولشاشة السيارة
    static let shared = AppModel()

    enum Phase: Equatable { case browse, preview, navigating, driving }

    @Published private(set) var phase = Phase.browse { didSet { if phase != oldValue { applyDim() } } }
    @Published private(set) var loading = true
    @Published private(set) var busy = false
    @Published var selected: Place?
    @Published var origin: Place?
    /// محطات بالنص قبل الوجهة
    @Published private(set) var stops: [Place] = []
    @Published private(set) var choices: [RouteChoice] = []
    @Published private(set) var choice = 0
    /// مراحل الرحلة: لكل محطة مسار
    @Published private(set) var legs: [Route] = []
    @Published private(set) var leg = 0
    /// وقت الوصول مع الزحمة من خرائط أبل، بالثواني
    @Published private(set) var trafficTime: Double?
    @Published private(set) var snap: NavSnapshot?
    @Published private(set) var speed = 0.0
    @Published private(set) var simulating = false
    @Published private(set) var following = true
    @Published private(set) var finished = false
    @Published private(set) var toast: String?
    @Published var message: String?
    @Published var fastSim = false
    @Published var hud = false
    @Published private(set) var category: String?
    @Published private(set) var categoryPlaces: [Place] = []

    let map = MapController()
    let prefs = Prefs()
    let saved = SavedPlaces()
    let location = LocationService()
    private let speaker = Speaker()

    private(set) var index: PlaceIndex?
    private(set) var hazards: [Hazard] = []
    private var driver: FreeDriver?
    private var driveRoute: Route?
    private var overCount = 0
    private var lastOver = Date.distantPast
    @Published var tappedHazard: Hazard?
    /// رادار مرينا عليه توّنا ونسأل عنه
    @Published private(set) var asking: Hazard?
    private var asked: Set<String> = []
    /// متوسط السرعة على طريق فيه كاميرات من نقطة لنقطة
    @Published private(set) var average: Int?
    private var averageSpeed = AverageSpeed()
    private var trip: Trip?
    private var tripPoint: (d: Double, at: Date, hazard: String?)?
    private let live = LiveDrive()
    private var speedFilter = SpeedFilter()
    /// بعد المغرب
    @Published private(set) var night = Sun.isNight()
    /// نسخة جديدة موجودة
    @Published var update: String?
    @Published private(set) var plans: [DeparturePlan] = AppModel.loadList("plans")
    @Published private(set) var reminders: [PlaceReminder] = Reminders.load()
    @Published var openOnly = false
    let share = LiveShare()
    private var dimmed: CGFloat?
    private var pendingAction: String?
    private var driveFromCar = false
    private var plansRefreshed = Date.distantPast
    private var ticker: Timer?
    private var prefsWatch: AnyCancellable?

    var scheme: ColorScheme? {
        switch prefs.theme {
        case 1: return .light
        case 2: return .dark
        case 3: return night ? .dark : .light
        default: return nil
        }
    }
    /// متصل بكاربلاي (أو سماعة سيارة)
    @Published private(set) var inCar = false
    /// السرعة اللي تنعرض: الحقيقية، أو معدّلة تطابق عداد السيارة
    var shownKmh: Int { Int((speed * 3.6 * (1 + Double(prefs.speedOffset) / 100)).rounded()) }
    /// طرق فيها كاميرات من نقطة إلى نقطة (إعلان الإدارة العامة للمرور، مارس 2025)
    private let averageRoads: Set<String> = ["جسر الشيخ جابر الأحمد الصباح", "شارع التعاون", "طريق الفحيحيل السريع", "طريق المقوع"]
    private var router: Router?
    private var navigator: Navigator?
    private var started = false
    private var centeredOnce = false
    private var request = 0

    // حركة سلسة بين قراءات الـGPS
    private var link: CADisplayLink?
    private var shown = 0.0, fromD = 0.0, toD = 0.0, fixTime = 0.0, frame = 0
    private var cam = (zoom: 16.0, pitch: 40.0, heading: 0.0)
    private var simTimer: Timer?
    private var simD = 0.0
    private var rerouting = false
    private var lastReroute = Date.distantPast

    /// المسار اللي نمشي عليه الحين (أو المختار بالمعاينة)
    var route: Route? { phase == .driving ? driveRoute : legs.indices.contains(leg) ? legs[leg] : legs.first }
    var totalDistance: Double { legs.reduce(0) { $0 + $1.distance } }
    var totalDuration: Double { legs.reduce(0) { $0 + $1.duration } }
    var totalForks: Int { legs.reduce(0) { $0 + $1.decisions } }
    private var laterLegs: ArraySlice<Route> { leg + 1 < legs.count ? legs[(leg + 1)...] : [] }
    var remaining: Double { (snap?.remaining ?? 0) + laterLegs.reduce(0) { $0 + $1.distance } }
    var remainingTime: Double { (snap?.remainingTime ?? 0) + laterLegs.reduce(0) { $0 + $1.duration } }
    var destination: Place? { leg < stops.count ? stops[leg] : selected }

    // MARK: التشغيل

    func start() {
        guard !started else { return }
        started = true
        LiveDrive.clean()
        map.onLongPress = { [weak self] c in self?.dropPin(c) }
        map.onTap = { [weak self] i in
            guard let self, self.phase == .browse else { return }
            if let i, let ix = self.index, ix.places.indices.contains(i) { self.select(ix.places[i], fly: false) }
            else if self.selected != nil { self.deselect() }
        }
        map.onTapSaved = { [weak self] id in
            guard let self, self.phase == .browse, let x = self.saved.items.first(where: { $0.id == id }) else { return }
            self.select(x.place, remember: false, fly: false)
        }
        map.onTapHazard = { [weak self] k in
            guard let self else { return }
            self.tappedHazard = self.allHazards.first { $0.key == k }
        }
        map.onUserMoved = { [weak self] in if self?.phase == .navigating || self?.phase == .driving { self?.following = false } }
        map.apply(lineWidth: prefs.lineWidth, branches: prefs.showBranches)
        map.setBottomMargin(96)
        refreshSaved()
        location.onUpdate = { [weak self] l in self?.moved(l) }
        #if targetEnvironment(simulator)
        if ["nil", "drive"].contains(ProcessInfo.processInfo.environment["DARBAK_DEMO"] ?? "nil") { location.start(); map.showUser(true) }
        #else
        location.start()
        map.showUser(true)
        #endif
        Task { await load() }
        UNUserNotificationCenter.current().delegate = self
        map.setColors(route: Palette.ui(prefs.routeColor), puck: Palette.ui(prefs.puckColor))
        prefsWatch = prefs.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.objectWillChange.send()
                self.map.setColors(route: Palette.ui(self.prefs.routeColor), puck: Palette.ui(self.prefs.puckColor))
                self.applyDim()
            }
        }
        ticker = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in self?.nightTick() } }
        let n = NotificationCenter.default
        n.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.refreshPlans() } }
        n.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.checkCar() } }
        n.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.checkCar() } }
    }

    /// ركبت السيارة واتصل كاربلاي: نبدأ السواقة الحرة عشان الرادار والسرعة يطلعون على شاشة السيارة
    func checkCar() {
        let car = AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .carAudio }
        let was = inCar
        inCar = car
        if car, !was, prefs.carAutoDrive, phase == .browse, router != nil, UIApplication.shared.applicationState == .active {
            trace("carplay connected")
            startDriving()
            driveFromCar = phase == .driving
        }
        // نزلت من السيارة: نحفظ مكانها
        if !car, was {
            trace("carplay disconnected")
            if prefs.autoPark, let l = location.last, Date().timeIntervalSince(l.timestamp) < 180, l.horizontalAccuracy < 80 {
                let c = Coord(l.coordinate.latitude, l.coordinate.longitude)
                saved.car = ParkedCar(coord: c, date: Date(), area: index?.areaName(near: c) ?? "")
                if UIApplication.shared.applicationState == .active { flash("حفظنا مكان سيارتك") }
                else { Notes.now("parked", "حفظنا مكان سيارتك", saved.car?.area ?? "") }
            }
            if driveFromCar, phase == .driving { stop() }
            driveFromCar = false
        }
    }

    // MARK: الليل، الاختصارات، المواعيد، التذكير

    private func nightTick() {
        let n = Sun.isNight(Date(), at: here ?? Coord(29.37, 47.98))
        if n != night { night = n; applyDim() }
    }

    private var screen: UIScreen? { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first }

    /// بالليل وانت تسوق نخفف الإضاءة، ونرجعها لما توقف
    private func applyDim() {
        guard let scr = screen else { return }
        let want = prefs.nightDim && night && (phase == .navigating || phase == .driving)
        if want, dimmed == nil { dimmed = scr.brightness; scr.brightness = min(scr.brightness, 0.3) }
        else if !want, let d = dimmed { scr.brightness = d; dimmed = nil }
    }

    /// من سيري، زر الأكشن، الودجت أو رابط darbak://
    func run(_ action: String) {
        guard router != nil else { pendingAction = action; return }
        switch action {
        case "home": go(saved.home, "البيت")
        case "work": go(saved.work, "الدوام")
        case "drive": if phase != .driving { if phase != .browse { stop() }; startDriving() }
        case "car": if phase == .browse { if saved.car != nil { showCar() } else { flash("ما حفظت مكان سيارتك") } }
        case "park": parkHere()
        default: break
        }
    }

    private func go(_ p: Place?, _ what: String) {
        guard let p else { message = "حدد مكان \(what) من الإعدادات أول."; return }
        if phase != .browse { stop() }
        select(p, remember: false)
        preview()
        Task {
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(150))
                if phase == .preview, !legs.isEmpty, !busy { navigate(simulate: false); return }
            }
        }
    }

    func openURL(_ u: URL) {
        guard u.scheme == "darbak" else { return }
        run(u.host() ?? "")
    }

    static func loadList<T: Decodable>(_ key: String) -> [T] {
        guard let d = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([T].self, from: d)) ?? []
    }

    private func saveList<T: Encodable>(_ v: [T], _ key: String) { UserDefaults.standard.set(try? JSONEncoder().encode(v), forKey: key) }

    var myCoord: Coord? { here }

    func savePlan(_ p: DeparturePlan) async {
        _ = await Notes.allow()
        let n = await Departures.refresh(p)
        if let i = plans.firstIndex(where: { $0.id == n.id }) { plans[i] = n } else { plans.append(n) }
        saveList(plans, "plans")
        if n.minutes.isEmpty { message = "ما قدرت أحسب الطريق من خرائط أبل الحين. تأكد من النت وجرب مرة ثانية." }
    }

    func deletePlan(_ p: DeparturePlan) {
        Departures.cancel(p)
        plans.removeAll { $0.id == p.id }
        saveList(plans, "plans")
    }

    func refreshPlans() {
        guard !plans.isEmpty, Date().timeIntervalSince(plansRefreshed) > 20 * 60 else { return }
        plansRefreshed = Date()
        Task {
            for p in plans {
                let n = await Departures.refresh(p)
                if let i = plans.firstIndex(where: { $0.id == n.id }) { plans[i] = n }
            }
            saveList(plans, "plans")
        }
    }

    func addReminder(_ r: PlaceReminder) async {
        _ = await Notes.allow()
        location.askAlways()
        reminders.removeAll { $0.id == r.id }
        reminders.append(r)
        saveList(reminders, "reminders")
        await Reminders.shared.start(reminders)
        flash("بذكرك لما تقرب من \(r.name)")
    }

    func deleteReminder(_ r: PlaceReminder) {
        reminders.removeAll { $0.id == r.id }
        saveList(reminders, "reminders")
        let l = reminders
        Task { await Reminders.shared.start(l) }
    }

    /// يبدأ مشاركة المكان ويرجع الرابط
    func startShare() -> URL {
        share.start(name: prefs.shareName, to: phase == .navigating ? (selected?.name ?? "") : "")
    }

    func stopShare() { share.stop(arrived: false) }

    private func load() async {
        let b = Bundle.main
        let r = await Task.detached(priority: .userInitiated) { () -> (Router, PlaceIndex, [Hazard])? in
            guard let g = b.url(forResource: "kuwait", withExtension: "graph"), let t = b.url(forResource: "places", withExtension: "tsv"),
                  let graph = try? RoadGraph(contentsOf: g), let tsv = try? String(contentsOf: t, encoding: .utf8) else { return nil }
            let c = b.url(forResource: "hazards", withExtension: "tsv").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
            return (Router(graph: graph), PlaceIndex(tsv: tsv), Hazard.load(tsv: c))
        }.value
        loading = false
        guard let r else { message = "ملف الشوارع ناقص. ثبّت التطبيق من جديد."; return }
        router = r.0
        index = r.1
        hazards = r.2
        showHazards()
        if let a = pendingAction { pendingAction = nil; run(a) }
        refreshPlans()
        if prefs.updateCheck { update = await Updates.check() }
        #if targetEnvironment(simulator)
        await demo()
        #endif
    }

    /// المستخدم غيّر إعدادات الرادار وهو يسوق: نطبقها فوراً
    func radarSettingsChanged() {
        showHazards()
        if phase == .driving, let router {
            driver = FreeDriver(router: router, hazards: allHazards, averageRoads: watchedRoads)
            driver?.reach = prefs.reach
        } else if phase == .navigating, let r = route, let old = navigator {
            let n = Navigator(route: r, hazards: allHazards, graph: router?.graph, averageRoads: watchedRoads, after: old)
            n.reach = prefs.reach
            n.resume(old)
            navigator = n
        }
        if phase == .navigating || phase == .driving {
            if prefs.liveActivity { if !live.running, let m = live.start(phase == .driving ? "" : selected?.name ?? "") { flash(m) } } else { live.stop() }
        }
    }

    private var watchedRoads: Set<String> { prefs.radar && prefs.averageMeter ? averageRoads : [] }

    func showHazards() { map.setHazards(allHazards); map.showLimits(prefs.limitSigns) }

    func refreshSaved() {
        map.setSaved(saved.items, marks: saved.marks, hidden: saved.hidden, home: saved.home, work: saved.work, car: saved.car)
    }

    /// المسجلة بالخريطة (إلا اللي خفاها المستخدم) + بلاغاته
    private var allHazards: [Hazard] {
        guard prefs.radar else { return [] }
        return (hazards + saved.imported + saved.reports).filter { !saved.dismissed.contains($0.key) && !prefs.offKinds.contains($0.kind.rawValue) && !$0.expired() }
    }

    func isReport(_ h: Hazard) -> Bool { saved.reports.contains { $0.key == h.key } }

    /// بلاغ من السايق. بالسواقة ناخذ مكان السيارة واتجاهها.
    func report(_ kind: Hazard.Kind, at c: Coord? = nil) {
        let driving = phase == .navigating || phase == .driving
        guard let p = c ?? (driving ? snap?.point : nil) ?? here else { message = "ما لقينا موقعك الحين."; return }
        let l: (value: Int, exact: Bool) = driving && c == nil ? (snap?.limit ?? (0, false)) : (0, false)
        saved.dismissed.remove(String(format: "%.5f,%.5f", p.lat, p.lon))
        saved.reports.append(Hazard(coord: p, kind: kind, limit: kind.isCamera && l.exact ? l.value : 0, heading: driving && c == nil ? snap?.bearing : nil, date: Date()))
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        flash(kind == .mobile ? "انحفظ 4 ساعات" : "انحفظ، وبينبهك المرة الجاية")
    }

    func undoReport() { if !saved.reports.isEmpty { saved.reports.removeLast() } }

    func removeHazard(_ h: Hazard) {
        if isReport(h) { saved.reports.removeAll { $0.key == h.key } } else { saved.dismissed.insert(h.key) }
    }

    /// جواب «للحين موجود؟»
    func answer(_ still: Bool) {
        guard let h = asking else { return }
        asking = nil
        if !still { removeHazard(h); flash("خفيناه عندك"); return }
        if let i = saved.reports.firstIndex(where: { $0.key == h.key }) { saved.reports[i].date = Date() }
        flash("شكراً، خليناه")
    }

    private func askAbout(_ s: NavSnapshot) {
        // المعلنة بالتقريب ما نسأل عنها لأن نقطتها مو دقيقة
        guard prefs.askStill, !simulating || askInSim, let h = s.passed, h.approx != true, asked.insert(h.key).inserted else { return }
        asking = h
        Task {
            try? await Task.sleep(for: .seconds(12))
            if asking?.key == h.key { asking = nil }
        }
    }
    private var askInSim = false

    // MARK: إحصائيات الرحلة

    private func track(_ s: NavSnapshot, speed v: Double) {
        guard !simulating || askInSim, trip != nil else { return }
        let now = Date()
        defer { tripPoint = (s.progress, now, s.passed?.key ?? tripPoint?.hazard) }
        guard let p = tripPoint else { return }
        let t = now.timeIntervalSince(p.at)
        guard t > 0, t < 30 else { return }
        trip!.meters += v * t
        trip!.seconds += t
        trip!.top = max(trip!.top, v * 3.6)
        if s.limit.exact, v * 3.6 > Double(s.limit.value) + 3 { trip!.over += t }
        if let k = s.passed?.key, k != p.hazard { trip!.cameras += 1 }
    }

    private func beginDrive(to name: String) {
        trip = Trip(date: Date(), to: name)
        tripPoint = nil
        averageSpeed = AverageSpeed(); average = nil
        asked = []; asking = nil
        if prefs.liveActivity, let m = live.start(name) { flash(m) }
    }

    private func endDrive() {
        if prefs.tripStats, let t = trip, t.meters > 400 { saved.trips = [t] + saved.trips.prefix(199) }
        trip = nil; average = nil; asking = nil
        live.stop()
    }

    /// أقرب شي يستاهل ينعرض: رادار قبل كيلو، ومطب قبل 200 متر
    var shownHazard: (distance: Double, hazard: Hazard)? {
        guard let h = snap?.hazard, snap?.arrived != true, h.distance < (h.hazard.isCamera ? 1000 * prefs.reach + 60 : 200) else { return nil }
        return h
    }

    private func updateLive(_ s: NavSnapshot) {
        var x = DriveActivity.ContentState()
        if phase == .navigating {
            if s.arrived { x.symbol = "mappin.circle.fill"; x.title = "وصلت" }
            else if let m = s.nextSpoken {
                x.symbol = m.symbol; x.title = m.text; x.detail = m.detail; x.distance = Phrases.distance(s.distanceToSpoken)
            }
            x.left = Phrases.duration(remainingTime); x.eta = Self.clock(remainingTime)
        } else { x.title = s.road.isEmpty ? "شارع بدون اسم" : s.road; x.detail = "سواقة حرة" }
        if let h = shownHazard { x.hazard = h.hazard.name; x.hazardSymbol = h.hazard.kind.symbol; x.hazardDistance = Phrases.distance(h.distance); x.hazardIsCamera = h.hazard.isCamera }
        x.limit = s.limit.value; x.limitExact = s.limit.exact; x.over = isOver
        live.update(x)
    }

    static func clock(_ s: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.amSymbol = "ص"; f.pmSymbol = "م"
        f.dateFormat = "h:mm a"
        return f.string(from: Date().addingTimeInterval(s))
    }

    private func moved(_ l: CLLocation) {
        let c = Coord(l.coordinate.latitude, l.coordinate.longitude)
        let v = speedFilter.update(t: l.timestamp.timeIntervalSince1970, at: c, accuracy: l.horizontalAccuracy, speed: l.speed, speedAccuracy: l.speedAccuracy)
        if !simulating { speed = v }
        if !simulating, prefs.keepLog, phase == .navigating || phase == .driving {
            trace(String(format: "fix %.6f,%.6f acc=%.0f gps=%.1f sacc=%.1f crs=%.0f", c.lat, c.lon, l.horizontalAccuracy, l.speed * 3.6, l.speedAccuracy * 3.6, l.course))
        }
        if phase == .navigating, !simulating, !finished, let nav = navigator {
            let s = nav.update(c, speed: v, heading: l.course, accuracy: l.horizontalAccuracy)
            if s.offRoute { reroute(c, heading: v > 2 ? l.course : -1) } else { show(s, speed: v) }
        } else if phase == .driving {
            drive(c, speed: v, heading: l.course, accuracy: l.horizontalAccuracy)
        } else if !centeredOnce, phase == .browse, selected == nil, inKuwait(c) {
            centeredOnce = true
            map.fly(to: c, zoom: 14.5)
        }
    }

    func inKuwait(_ c: Coord) -> Bool {
        let k = MapController.kuwait
        return c.lat > k.minLat && c.lat < k.maxLat && c.lon > k.minLon && c.lon < k.maxLon
    }

    private var here: Coord? { location.coord.flatMap { inKuwait($0) ? $0 : nil } }

    // MARK: التصفح

    func recenter() {
        if phase == .navigating || phase == .driving { following = true; return }
        if let c = here { map.fly(to: c, zoom: 15.5) }
        else if location.denied { message = "فعّل الموقع: الإعدادات ← دربك ← الموقع." }
        else { message = location.coord == nil ? "لسه ما لقينا موقعك." : "موقعك الحالي خارج الكويت." }
    }

    func select(_ p: Place, remember: Bool = true, fly: Bool = true) {
        selected = p
        if remember { saved.remember(p) }
        map.setPin(p.coord)
        map.setBottomMargin(250)
        if fly { map.fly(to: p.coord, zoom: p.kind == "area" ? 13.5 : 16.5, bottom: 260) }
    }

    func dropPin(_ c: Coord) {
        guard phase == .browse else { return }
        let area = index?.areaName(near: c) ?? ""
        select(Place(name: area.isEmpty ? "موقع على الخريطة" : "موقع في \(area)", kind: "pin", area: "", coord: c), remember: false)
    }

    func deselect() {
        selected = nil
        origin = nil
        stops = []
        map.setPin(nil)
        map.setBottomMargin(category == nil ? 96 : 270)
    }

    func show(category k: String?) {
        category = k
        map.filter(k)
        if selected != nil { deselect() }
        map.setBottomMargin(k == nil ? 96 : 270)
        guard let k else { categoryPlaces = []; return }
        let c = here.flatMap { Geo.distance($0, map.center) < 25_000 ? $0 : nil } ?? map.center
        categoryPlaces = index?.nearest(kind: k, to: c, limit: 40) ?? []
        if let f = categoryPlaces.prefix(8).last { map.fit(categoryPlaces.prefix(8).map(\.coord) + [f.coord], top: 150, bottom: 300) }
    }

    func searchHere() {
        guard let k = category else { return }
        categoryPlaces = index?.nearest(kind: k, to: map.center, limit: 40) ?? []
    }

    func parkHere() {
        guard let c = here ?? (simulating ? snap?.point : nil) else { message = "ما لقينا موقعك الحين. جرّب برا المبنى."; return }
        saved.car = ParkedCar(coord: c, date: Date(), area: index?.areaName(near: c) ?? "")
        flash("حفظنا مكان سيارتك")
    }

    func showCar() {
        guard let car = saved.car else { return }
        select(Place(name: "سيارتي", kind: "car_spot", area: car.area, coord: car.coord), remember: false)
    }

    func flash(_ t: String) {
        toast = t
        Task {
            try? await Task.sleep(for: .seconds(3))
            if toast == t { toast = nil }
        }
    }

    // MARK: المسار

    func preview() {
        guard let dest = selected, let router else { return }
        phase = .preview
        map.setBottomMargin(330)
        guard let start = origin?.coord ?? here else {
            message = location.denied ? "فعّل الموقع من إعدادات الآيفون، أو اختر نقطة البداية بنفسك." : "ما لقينا موقعك داخل الكويت. اختر نقطة البداية بنفسك."
            legs = []; choices = []
            return
        }
        busy = true
        request += 1
        let id = request, mid = stops, easy = prefs.preferEasy
        let opt = RouteOptions(avoidHighways: prefs.avoidHighways)
        trafficTime = nil
        Task {
            let r = await Task.detached(priority: .userInitiated) { () -> ([RouteChoice], [Route])? in
                if mid.isEmpty {
                    guard let c = try? router.choices(from: start, to: dest.coord, options: opt) else { return nil }
                    return (c, [])
                }
                var at = start, out: [Route] = []
                for p in mid.map(\.coord) + [dest.coord] {
                    guard let x = try? router.route(from: at, to: p, options: RouteOptions(avoidHighways: opt.avoidHighways, easy: easy)) else { return nil }
                    out.append(x); at = p
                }
                return ([], out)
            }.value
            guard id == request, phase == .preview else { return }
            busy = false
            guard let r else {
                legs = []; choices = []
                message = "ما لقينا طريق سيارات لهالمكان."
                return
            }
            choices = r.0
            leg = 0
            if r.0.isEmpty { legs = r.1 } else {
                choice = easy ? (r.0.firstIndex { $0.tag == .easiest } ?? 0) : 0
                legs = [r.0[choice].route]
            }
            drawPreview(fit: true)
            if mid.isEmpty { askTraffic(start, dest.coord, id) }
        }
    }

    func choose(_ i: Int) {
        guard choices.indices.contains(i) else { return }
        choice = i
        legs = [choices[i].route]
        drawPreview(fit: false)
    }

    private func drawPreview(fit: Bool) {
        let pts = legs.flatMap(\.points)
        map.setAlternates(choices.enumerated().filter { $0.offset != choice }.map(\.element.route.points))
        map.setRoute(pts)
        map.setTraveled([])
        map.setJunctions(legs.flatMap(\.maneuvers).filter { !$0.silent })
        if fit { map.fit(pts + choices.flatMap { $0.route.points }, top: 110, bottom: 370) }
    }

    private func askTraffic(_ a: Coord, _ b: Coord, _ id: Int) {
        let q = MKDirections.Request()
        q.source = MKMapItem(placemark: MKPlacemark(coordinate: a.cl))
        q.destination = MKMapItem(placemark: MKPlacemark(coordinate: b.cl))
        q.transportType = .automobile
        Task {
            let r = try? await MKDirections(request: q).calculateETA()
            trace("apple eta \(r.map { "\(Int($0.expectedTravelTime)) s" } ?? "none")")
            if id == request, phase == .preview { trafficTime = r?.expectedTravelTime }
        }
    }

    func setOrigin(_ p: Place?) { origin = p; preview() }

    func addStop(_ p: Place) {
        guard phase == .navigating else {
            stops.append(p)
            preview()
            return
        }
        // أثناء السواقة: المحطة تصير أول وجهة، والباقي بعدها
        guard let router, let dest = selected, let from = snap?.point ?? here else { return }
        let rest = Array(stops.dropFirst(leg)), h = snap?.bearing
        busy = true
        Task {
            let r = await Task.detached(priority: .userInitiated) { () -> [Route]? in
                var at = from, out: [Route] = []
                for (i, q) in ([p] + rest + [dest]).enumerated() {
                    guard let x = try? router.route(from: at, to: q.coord, heading: i == 0 ? h : nil) else { return nil }
                    out.append(x); at = q.coord
                }
                return out
            }.value
            busy = false
            guard phase == .navigating, let r else { message = "ما لقينا طريق لـ \(p.name)."; return }
            stops = [p] + rest
            legs = r
            leg = 0
            simD = 0
            begin()
            flash("أضفنا \(p.name)")
        }
    }

    func removeStop(_ i: Int) {
        guard stops.indices.contains(i), phase == .preview else { return }
        stops.remove(at: i)
        preview()
    }

    func along(kind: String) -> [(place: Place, at: Double, off: Double)] {
        guard let r = route, let index else { return [] }
        return index.along(r, from: phase == .navigating ? (snap?.progress ?? 0) : 0, kind: kind)
    }

    func cancelPreview() {
        request += 1
        busy = false
        phase = .browse
        legs = []; choices = []; leg = 0
        origin = nil
        stops = []
        map.clear()
        map.setBottomMargin(96)
        if let s = selected { map.setPin(s.coord); map.setBottomMargin(250); map.fly(to: s.coord, zoom: 15, bottom: 260) }
    }

    // MARK: الملاحة

    func navigate(simulate: Bool) {
        guard let r = route else { return }
        simulating = simulate
        finished = false
        following = true
        phase = .navigating
        leg = 0
        map.filter(nil); category = nil; categoryPlaces = []
        map.setAlternates([])
        UIApplication.shared.isIdleTimerDisabled = true
        map.setBottomMargin(118)
        map.showUser(false)
        beginDrive(to: selected?.name ?? "")
        begin()
        cam = (16.3, 40, r.bearing(at: 0))
        if simulate {
            simD = 0
            simTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.simStep() } }
            simStep()
        } else {
            location.navigation(true)
            if let l = location.last { moved(l) }
        }
        startLink()
    }

    private func startLink() {
        guard link == nil else { return }
        let k = CADisplayLink(target: self, selector: #selector(tick))
        k.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 60, preferred: 30)
        k.add(to: .main, forMode: .common)
        link = k
    }

    // MARK: وضع السواقة بدون وجهة

    func startDriving() {
        guard let router else { return }
        guard let c = here else { recenter(); return }
        deselect()
        show(category: nil)
        driver = FreeDriver(router: router, hazards: allHazards, averageRoads: watchedRoads)
        driveRoute = nil
        snap = nil
        following = true
        phase = .driving
        UIApplication.shared.isIdleTimerDisabled = true
        map.setBottomMargin(150)
        location.navigation(true)
        cam = (16, 40, location.last.map { max(0, $0.course) } ?? 0)
        map.fly(to: c, zoom: 16)
        trace("drive")
        driver?.reach = prefs.reach
        beginDrive(to: "")
        if let l = location.last { moved(l) }
        startLink()
    }

    private func drive(_ c: Coord, speed v: Double, heading: Double, accuracy: Double) {
        guard let d = driver, let s = d.update(c, speed: v, heading: heading, accuracy: accuracy), let r = d.nav?.route else {
            snap = nil; driveRoute = nil
            map.setPuck(nil); map.showUser(true)
            if following { map.fly(to: c, zoom: 16.5) }
            return
        }
        map.showUser(false)
        if r.legs != driveRoute?.legs || r.distance != driveRoute?.distance { driveRoute = r; shown = s.progress; fromD = shown }
        show(s, speed: v)
    }

    /// تنبيه تعدي السرعة: بس إذا الحد مسجل فعلاً، ومرة كل 45 ثانية
    private func checkSpeed(_ s: NavSnapshot) {
        guard prefs.radar, prefs.speedMargin >= 0, s.limit.exact, speed * 3.6 > Double(s.limit.value + prefs.speedMargin) + 1 else { overCount = 0; return }
        overCount += 1
        guard overCount >= 3, s.say == nil, Date().timeIntervalSince(lastOver) > 45 else { return }
        lastOver = Date()
        trace("over \(Int(speed * 3.6)) limit \(s.limit.value)")
        speaker.alert(.over, tone: prefs.tones, vibrate: prefs.vibrate, then: prefs.voice ? "خفف السرعة، الحد \(s.limit.value)" : nil)
    }

    private func begin() {
        guard let r = route else { return }
        navigator = Navigator(route: r, hazards: allHazards, graph: router?.graph, averageRoads: watchedRoads)
        navigator?.reach = prefs.reach
        shown = 0; fromD = 0; toD = 0; fixTime = CACurrentMediaTime(); frame = 0
        map.setPin(destination?.coord)
        show(navigator!.advance(to: 0, speed: 0), speed: 0)
    }

    private func show(_ s: NavSnapshot, speed v: Double) {
        if s.arrived, leg + 1 < legs.count {
            let name = destination?.name ?? ""
            trace("stop reached \(name)")
            if prefs.voice { speaker.say("وصلت \(name)، وبعدها نكمّل") }
            flash("وصلت \(name)")
            leg += 1
            simD = 0
            begin()
            return
        }
        snap = s
        if share.active, !simulating {
            if s.arrived, phase == .navigating { share.stop(arrived: true) }
            else if let c = location.last {
                share.update(Coord(c.coordinate.latitude, c.coordinate.longitude), speed: v, heading: c.course,
                             eta: phase == .navigating ? Date().addingTimeInterval(remainingTime) : nil,
                             remaining: phase == .navigating ? remaining : nil, route: phase == .navigating ? route : nil, progress: s.progress)
            }
        }
        if abs(s.progress - shown) > 60 { shown = s.progress }
        fromD = shown
        // نتوقع موقع السيارة لين القراءة الجاية، عشان السهم ما يتأخر عند المفرق
        toD = max(shown, min(route?.distance ?? 0, s.progress + v))
        fixTime = CACurrentMediaTime()
        if phase == .navigating, let r = route {
            let ahead = r.maneuvers.filter { $0.at > s.progress - 60 && $0.at < s.progress + 2500 }.prefix(4)
            map.setJunctions(Array(ahead))
        }
        if !simulating { checkSpeed(s) }
        track(s, speed: v)
        askAbout(s)
        average = averageSpeed.update(road: s.road, watched: prefs.radar && prefs.averageMeter && averageRoads.contains(s.road) && !s.offRoute, speed: v)
        updateLive(s)
        if let t = s.say {
            trace("say: \(t)\(s.alert.map { " [\($0.hazard.kind.rawValue)\($0.over ? " over" : "")]" } ?? "")")
            if let a = s.alert { speaker.alert(a.over ? .over : (a.hazard.isCamera ? .camera : .bump), tone: prefs.tones, vibrate: prefs.vibrate, then: prefs.voice ? t : nil) }
            else if prefs.voice { speaker.say(t) }
        }
        if s.arrived, !finished {
            finished = true
            simTimer?.invalidate(); simTimer = nil
        }
    }

    /// مسافة بداية عرض تكبير المفرق
    var junctionRange: Double { max(260, min(650, speed * 17)) }

    var isOver: Bool {
        guard let l = snap?.limit, l.value > 0 else { return false }
        return speed * 3.6 > Double(l.value) + 3
    }

    @objc private func tick() {
        guard phase == .navigating || phase == .driving, let r = route else { return }
        let t = min(1.15, CACurrentMediaTime() - fixTime)
        shown = fromD + (toD - fromD) * t
        let p = r.coord(at: shown), h = r.bearing(at: shown + 4)
        map.setPuck(p, bearing: h)
        if frame % 6 == 0, phase == .navigating {
            map.setRoute(r.slice(shown, r.distance) + laterLegs.flatMap(\.points))
            map.setTraveled(r.slice(max(0, shown - 1500), shown))
        }
        frame += 1
        guard following else { return }
        var zoom = speed > 22 ? 15.7 : 16.4, pitch = 45.0
        if prefs.autoZoom, let s = snap, let n = s.nextSpoken, !n.branches.isEmpty, n.at - shown < junctionRange, n.at - shown > -30 {
            zoom = n.at - shown < 140 ? 17.2 : 16.7
            pitch = 20
        }
        cam.zoom += (zoom - cam.zoom) * 0.035
        cam.pitch += (pitch - cam.pitch) * 0.05
        cam.heading += Geo.turn(from: cam.heading, to: h) * 0.12
        if cam.heading < 0 { cam.heading += 360 } else if cam.heading >= 360 { cam.heading -= 360 }
        let height = map.view.bounds.height
        map.follow(p, zoom: cam.zoom, pitch: cam.pitch, heading: cam.heading, top: height * (phase == .driving ? 0.45 : 0.6), bottom: phase == .driving ? 190 : 110)
    }

    private func simStep() {
        guard simulating, let nav = navigator, let r = route else { return }
        let cap = r.remainingTime(from: simD) - r.remainingTime(from: min(r.distance, simD + 10))
        var v = cap > 0 ? min(33, 10 / cap) : 10
        if let n = snap?.nextSpoken, n.at - simD < 60, n.at > simD { v = min(v, 14) }
        if fastSim { v *= 4 }
        speed = min(v, 33)
        simD = min(r.distance, simD + v)
        show(nav.advance(to: simD, speed: v), speed: v)
    }

    private func reroute(_ c: Coord, heading: Double) {
        guard !rerouting, Date().timeIntervalSince(lastReroute) > 4, let router, let dest = destination else { return }
        rerouting = true
        lastReroute = Date()
        let leaving = navigator?.abandoned ?? [], opt = RouteOptions(avoidHighways: prefs.avoidHighways)
        Task {
            let r = await Task.detached(priority: .userInitiated) {
                try? router.route(from: c, to: dest.coord, heading: heading >= 0 ? heading : nil, leaving: leaving, options: opt)
            }.value
            rerouting = false
            guard phase == .navigating, let r, legs.indices.contains(leg) else { return }
            trace("reroute -> \(r.maneuvers.first { !$0.silent }?.text ?? "")")
            if prefs.voice { speaker.say("غيّرت لك الطريق") }
            legs[leg] = r
            begin()
        }
    }

    /// نص مشاركة الرحلة مع الأهل أو الربع
    var shareText: String {
        let c = snap?.point ?? selected?.coord ?? Coord(29.37, 47.98)
        return "أنا بالطريق إلى \(selected?.name ?? "")، وأوصل تقريباً \(Self.clock(remainingTime)).\nموقعي الحين: https://maps.apple.com/?ll=\(String(format: "%.5f,%.5f", c.lat, c.lon))"
    }

    func stop() {
        hud = false
        share.stop(arrived: finished)
        endDrive()
        link?.invalidate(); link = nil
        simTimer?.invalidate(); simTimer = nil
        speaker.stop()
        location.navigation(false)
        UIApplication.shared.isIdleTimerDisabled = false
        navigator = nil
        driver = nil
        driveRoute = nil
        snap = nil
        simulating = false
        finished = false
        fastSim = false
        map.showUser(true)
        cancelPreview()
        deselect()
    }

    private func trace(_ s: String) {
        #if !targetEnvironment(simulator)
        guard prefs.keepLog else { return }
        #endif
        DriveLog.write(String(format: "%@ d=%.0f v=%.0f ", Date().ISO8601Format(), snap?.progress ?? 0, speed) + s + "\n")
    }

    // MARK: للفحص بالمحاكي فقط

    #if targetEnvironment(simulator)
    private func demo() async {
        let e = ProcessInfo.processInfo.environment
        guard let mode = e["DARBAK_DEMO"], let index else { return }
        prefs.voice = false; prefs.tones = false; askInSim = true
        func find(_ q: String) -> Place? { index.search(q, near: nil).first }
        if mode == "saved" {
            for (q, m) in [("ستاربكس السالمية", "coffee"), ("مجمع 360", "star"), ("جمعية السرة", Mark.heart), ("مستشفى جابر", "people"), ("الافنيوز", "flag"), ("سوق المباركية", Mark.heart)] {
                if let p = find(q), !saved.has(p, m) { saved.toggle(m, p) }
            }
            refreshSaved()
            return
        }
        if mode == "free" {
            location.start()
            while location.coord == nil { try? await Task.sleep(for: .milliseconds(100)) }
            startDriving()
            return
        }
        if mode == "stats" {
            saved.trips = [Trip(date: Date(), to: "Starbucks", meters: 14_200, seconds: 1150, top: 118, over: 42, cameras: 2), Trip(date: Date() - 86_400, to: "", meters: 31_800, seconds: 2100, top: 124, over: 95, cameras: 4)]
            return
        }
        if mode == "zoom", let p = e["DARBAK_TO"].flatMap(PlaceIndex.parseCoordinate) { map.fly(to: p, zoom: Double(e["DARBAK_ZOOM"] ?? "15") ?? 15); return }
        if mode == "category" { show(category: e["DARBAK_KIND"] ?? "restaurant"); return }
        guard mode != "home", let to = e["DARBAK_TO"], let dest = find(to) else { return }
        select(dest)
        if mode == "place" { return }
        origin = e["DARBAK_FROM"].flatMap(find)
        if mode == "drive" { while location.coord == nil { try? await Task.sleep(for: .milliseconds(100)) } }
        if let s = e["DARBAK_STOP"].flatMap(find) { stops = [s] }
        prefs.preferEasy = e["DARBAK_EASY"] == "1"
        preview()
        while busy { try? await Task.sleep(for: .milliseconds(50)) }
        if mode == "drive" { trace("start"); navigate(simulate: false); return }
        if mode == "trip" { trace("trip legs \(legs.count)"); navigate(simulate: true); fastSim = true; return }
        guard mode == "nav", let r = route else { return }
        navigate(simulate: true)
        simTimer?.invalidate()
        let at = Double(e["DARBAK_AT"] ?? "0") ?? 0
        speed = 20
        simD = min(at, r.distance)
        show(navigator!.advance(to: simD, speed: 20), speed: 0)
        shown = simD; fromD = simD; toD = simD
        cam.heading = r.bearing(at: simD)
        if e["DARBAK_HUD"] == "1" { try? await Task.sleep(for: .seconds(2)); hud = true }
    }
    #endif
}

extension AppModel: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }

    /// ضغط على تنبيه وقت الطلعة: نجهز الطريق
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let i = r.notification.request.content.userInfo
        guard let la = i["lat"] as? Double, let lo = i["lon"] as? Double else { return }
        let name = i["name"] as? String ?? ""
        await MainActor.run {
            if self.phase != .browse { return }
            self.select(Place(name: name, kind: "pin", area: "", coord: Coord(la, lo)), remember: false)
            self.preview()
        }
    }
}
