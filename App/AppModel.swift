import CoreLocation
import DarbakCore
import SwiftUI

@MainActor
final class AppModel: NSObject, ObservableObject {
    enum Phase: Equatable { case browse, preview, navigating }

    @Published private(set) var phase = Phase.browse
    @Published private(set) var loading = true
    @Published private(set) var busy = false
    @Published var selected: Place?
    @Published var origin: Place?
    @Published private(set) var route: Route?
    @Published private(set) var snap: NavSnapshot?
    @Published private(set) var speed = 0.0
    @Published private(set) var simulating = false
    @Published private(set) var following = true
    @Published private(set) var finished = false
    @Published var message: String?
    @Published var fastSim = false

    let map = MapController()
    let prefs = Prefs()
    let saved = SavedPlaces()
    let location = LocationService()
    private let speaker = Speaker()

    private(set) var index: PlaceIndex?
    private var router: Router?
    private var navigator: Navigator?
    private var started = false
    private var centeredOnce = false

    // حركة سلسة بين قراءات الـGPS
    private var link: CADisplayLink?
    private var shown = 0.0, fromD = 0.0, toD = 0.0, fixTime = 0.0, frame = 0
    private var cam = (zoom: 16.0, pitch: 40.0, heading: 0.0)
    private var simTimer: Timer?
    private var simD = 0.0
    private var rerouting = false
    private var lastReroute = Date.distantPast

    // MARK: التشغيل

    func start() {
        guard !started else { return }
        started = true
        map.onLongPress = { [weak self] c in self?.dropPin(c) }
        map.onTap = { [weak self] i in
            guard let self, self.phase == .browse else { return }
            if let i, let ix = self.index, ix.places.indices.contains(i) { self.select(ix.places[i], fly: false) }
            else if self.selected != nil { self.deselect() }
        }
        map.onUserMoved = { [weak self] in if self?.phase == .navigating { self?.following = false } }
        map.apply(lineWidth: prefs.lineWidth, branches: prefs.showBranches)
        map.setBottomMargin(96)
        location.onUpdate = { [weak self] l in self?.moved(l) }
        #if targetEnvironment(simulator)
        if ["nil", "drive"].contains(ProcessInfo.processInfo.environment["DARBAK_DEMO"] ?? "nil") { location.start(); map.showUser(true) }
        #else
        location.start()
        map.showUser(true)
        #endif
        Task { await load() }
    }

    private func load() async {
        let b = Bundle.main
        let r = await Task.detached(priority: .userInitiated) { () -> (Router, PlaceIndex)? in
            guard let g = b.url(forResource: "kuwait", withExtension: "graph"), let t = b.url(forResource: "places", withExtension: "tsv"),
                  let graph = try? RoadGraph(contentsOf: g), let tsv = try? String(contentsOf: t, encoding: .utf8) else { return nil }
            return (Router(graph: graph), PlaceIndex(tsv: tsv))
        }.value
        loading = false
        guard let r else { message = "ملف الشوارع ناقص. ثبّت التطبيق من جديد."; return }
        router = r.0
        index = r.1
        #if targetEnvironment(simulator)
        await demo()
        #endif
    }

    private func moved(_ l: CLLocation) {
        if !simulating { speed = max(0, l.speed) }
        let c = Coord(l.coordinate.latitude, l.coordinate.longitude)
        if phase == .navigating, !simulating, let nav = navigator {
            let s = nav.update(c, speed: max(0, l.speed), heading: l.course, accuracy: l.horizontalAccuracy)
            if s.offRoute { reroute(c, heading: l.speed > 2 ? l.course : -1) } else { show(s, speed: max(0, l.speed)) }
        } else if !centeredOnce, phase == .browse, selected == nil, inKuwait(c) {
            centeredOnce = true
            map.fly(to: c, zoom: 14.5)
        }
    }

    func inKuwait(_ c: Coord) -> Bool {
        let k = MapController.kuwait
        return c.lat > k.minLat && c.lat < k.maxLat && c.lon > k.minLon && c.lon < k.maxLon
    }

    // MARK: التصفح

    func recenter() {
        if phase == .navigating { following = true; return }
        if let c = location.coord, inKuwait(c) { map.fly(to: c, zoom: 15.5) }
        else if location.denied { message = "فعّل الموقع: الإعدادات ← دربك ← الموقع." }
        else { message = location.coord == nil ? "لسه ما لقينا موقعك." : "موقعك الحالي خارج الكويت." }
    }

    func select(_ p: Place, remember: Bool = true, fly: Bool = true) {
        selected = p
        if remember { saved.remember(p) }
        map.setPin(p.coord)
        map.setBottomMargin(200)
        if fly { map.fly(to: p.coord, zoom: p.kind == "area" ? 13.5 : 16.5, bottom: 220) }
    }

    func dropPin(_ c: Coord) {
        guard phase == .browse else { return }
        let area = index?.areaName(near: c) ?? ""
        select(Place(name: area.isEmpty ? "موقع على الخريطة" : "موقع في \(area)", kind: "pin", area: "", coord: c), remember: false)
    }

    func deselect() {
        selected = nil
        origin = nil
        map.setPin(nil)
        map.setBottomMargin(96)
    }

    // MARK: المسار

    func preview() {
        guard let dest = selected, let router, !busy else { return }
        let here = location.coord
        guard let start = origin?.coord ?? here.flatMap({ inKuwait($0) ? $0 : nil }) else {
            message = location.denied ? "فعّل الموقع من إعدادات الآيفون، أو اختر نقطة البداية بنفسك." : "ما لقينا موقعك داخل الكويت. اختر نقطة البداية بنفسك."
            route = nil
            phase = .preview
            map.setBottomMargin(270)
            return
        }
        busy = true
        Task {
            let r = await Task.detached(priority: .userInitiated) { try? router.route(from: start, to: dest.coord) }.value
            busy = false
            guard let r else { message = "ما لقينا طريق سيارات لهالمكان."; return }
            route = r
            phase = .preview
            map.setBottomMargin(270)
            map.setRoute(r.points)
            map.setTraveled([])
            map.setJunctions(r.maneuvers.filter { !$0.silent })
            map.fit(r.points, top: 110, bottom: 300)
        }
    }

    func setOrigin(_ p: Place?) {
        origin = p
        preview()
    }

    func cancelPreview() {
        phase = .browse
        route = nil
        origin = nil
        map.clear()
        map.setBottomMargin(96)
        if let s = selected { map.setPin(s.coord); map.fly(to: s.coord, zoom: 15, bottom: 220) }
    }

    // MARK: الملاحة

    func navigate(simulate: Bool) {
        guard let r = route else { return }
        simulating = simulate
        finished = false
        following = true
        phase = .navigating
        UIApplication.shared.isIdleTimerDisabled = true
        map.setBottomMargin(118)
        map.showUser(false)
        begin(r)
        cam = (16.3, 40, r.bearing(at: 0))
        if simulate {
            simD = 0
            simTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.simStep() } }
            simStep()
        } else {
            location.navigation(true)
            if let l = location.last { moved(l) }
        }
        if link == nil {
            let k = CADisplayLink(target: self, selector: #selector(tick))
            k.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 60, preferred: 30)
            k.add(to: .main, forMode: .common)
            link = k
        }
    }

    private func begin(_ r: Route) {
        route = r
        navigator = Navigator(route: r)
        shown = 0; fromD = 0; toD = 0; fixTime = CACurrentMediaTime(); frame = 0
        show(navigator!.advance(to: 0, speed: 0), speed: 0)
    }

    private func show(_ s: NavSnapshot, speed v: Double) {
        snap = s
        let now = CACurrentMediaTime()
        if abs(s.progress - shown) > 60 { shown = s.progress }
        fromD = shown
        // نتوقع موقع السيارة لين القراءة الجاية، عشان السهم ما يتأخر عند المفرق
        toD = max(shown, min(route?.distance ?? 0, s.progress + v))
        fixTime = now
        if let r = route {
            let ahead = r.maneuvers.filter { $0.at > s.progress - 60 && $0.at < s.progress + 2500 }.prefix(4)
            map.setJunctions(Array(ahead))
        }
        if let t = s.say { trace("say: \(t)"); if prefs.voice { speaker.say(t) } }
        if s.arrived, !finished {
            finished = true
            simTimer?.invalidate(); simTimer = nil
        }
    }

    /// مسافة بداية عرض تكبير المفرق
    var junctionRange: Double { max(260, min(650, speed * 17)) }

    @objc private func tick() {
        guard phase == .navigating, let r = route else { return }
        let t = min(1.15, CACurrentMediaTime() - fixTime)
        shown = fromD + (toD - fromD) * t
        let p = r.coord(at: shown), h = r.bearing(at: shown + 4)
        map.setPuck(p, bearing: h)
        if frame % 6 == 0 {
            map.setRoute(r.slice(shown, r.distance))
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
        map.follow(p, zoom: cam.zoom, pitch: cam.pitch, heading: cam.heading, top: view(height: 0.6), bottom: 110)
    }

    private func view(height f: CGFloat) -> CGFloat { map.view.bounds.height * f }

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
        guard !rerouting, Date().timeIntervalSince(lastReroute) > 4, let router, let dest = selected else { return }
        rerouting = true
        lastReroute = Date()
        let leaving = navigator?.abandoned ?? []
        Task {
            let r = await Task.detached(priority: .userInitiated) {
                try? router.route(from: c, to: dest.coord, heading: heading >= 0 ? heading : nil, leaving: leaving)
            }.value
            rerouting = false
            guard phase == .navigating, let r else { return }
            trace("reroute -> \(r.maneuvers.first { !$0.silent }?.text ?? "")")
            if prefs.voice { speaker.say("غيّرت لك الطريق") }
            begin(r)
        }
    }

    func stop() {
        link?.invalidate(); link = nil
        simTimer?.invalidate(); simTimer = nil
        speaker.stop()
        location.navigation(false)
        UIApplication.shared.isIdleTimerDisabled = false
        navigator = nil
        snap = nil
        simulating = false
        finished = false
        fastSim = false
        map.showUser(true)
        cancelPreview()
        deselect()
    }

    private func trace(_ s: String) {
        #if targetEnvironment(simulator)
        let u = URL.documentsDirectory.appending(path: "nav.log")
        let l = String(format: "%@ d=%.0f v=%.0f ", Date().ISO8601Format(), snap?.progress ?? 0, speed) + s + "\n"
        if let h = try? FileHandle(forWritingTo: u) { h.seekToEndOfFile(); h.write(Data(l.utf8)); try? h.close() } else { try? l.write(to: u, atomically: true, encoding: .utf8) }
        #endif
    }

    // MARK: للفحص بالمحاكي فقط

    #if targetEnvironment(simulator)
    private func demo() async {
        let e = ProcessInfo.processInfo.environment
        guard let mode = e["DARBAK_DEMO"], let index else { return }
        prefs.voice = false
        guard mode != "home", let to = e["DARBAK_TO"], let dest = index.search(to, near: nil).first else { return }
        select(dest)
        if mode == "place" { return }
        origin = e["DARBAK_FROM"].flatMap { index.search($0, near: nil).first }
        if mode == "drive" { while location.coord == nil { try? await Task.sleep(for: .milliseconds(100)) } }
        preview()
        while busy { try? await Task.sleep(for: .milliseconds(50)) }
        if mode == "drive" { trace("start"); navigate(simulate: false); return }
        guard mode == "nav", let r = route else { return }
        navigate(simulate: true)
        simTimer?.invalidate()
        let at = Double(e["DARBAK_AT"] ?? "0") ?? 0
        speed = 20
        simD = min(at, r.distance)
        show(navigator!.advance(to: simD, speed: 20), speed: 0)
        shown = simD; fromD = simD; toD = simD
        cam.heading = r.bearing(at: simD)
    }
    #endif
}
