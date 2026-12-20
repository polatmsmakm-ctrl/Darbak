import CarPlay
import Combine
import DarbakCore
import MapLibre

/// شاشة السيارة. تشتغل لما أبل توافق على صلاحية com.apple.developer.carplay-maps (شوف CarPlay/README.md)
final class CarScene: UIResponder, CPTemplateApplicationSceneDelegate {
    private var car: CarController?

    func templateApplicationScene(_ s: CPTemplateApplicationScene, didConnect c: CPInterfaceController, to window: CPWindow) {
        MainActor.assumeIsolated {
            AppModel.shared.start()
            car = CarController(c, window)
        }
    }

    func templateApplicationScene(_ s: CPTemplateApplicationScene, didDisconnect c: CPInterfaceController, from window: CPWindow) {
        MainActor.assumeIsolated {
            car?.close()
            car = nil
        }
    }
}

private final class CarMapController: UIViewController {
    let map: MapController
    init(_ m: MapController) { map = m; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }
    override func loadView() { view = map.view }
    override func viewSafeAreaInsetsDidChange() { super.viewSafeAreaInsetsDidChange(); map.carInsets = view.safeAreaInsets }
}

@MainActor
final class CarController: NSObject {
    private let ui: CPInterfaceController, window: CPWindow
    private let model = AppModel.shared
    private let root = CPMapTemplate()
    private let map: MapController
    private var bag: Set<AnyCancellable> = []
    private var session: CPNavigationSession?
    private var trip: CPTrip?
    private var maneuvers: [(at: Double, item: CPManeuver)] = []
    private var sentRoute = -1.0
    private var alerted = ""
    private var found: [Place] = []

    init(_ c: CPInterfaceController, _ w: CPWindow) {
        ui = c; window = w
        map = MapController(frame: w.bounds, dark: w.traitCollection.userInterfaceStyle == .dark)
        super.init()
        w.rootViewController = CarMapController(map)
        map.view.attributionButtonPosition = .bottomLeft
        model.map.mirror = map
        map.showUser(true)
        if let p = model.location.coord { map.fly(to: p, zoom: 14) }
        root.mapDelegate = self
        root.automaticallyHidesNavigationBar = true
        root.mapButtons = mapButtons()
        buttons()
        ui.setRootTemplate(root, animated: false, completion: nil)
        model.$phase.combineLatest(model.$legs).receive(on: RunLoop.main).sink { [weak self] _ in self?.phaseChanged() }.store(in: &bag)
        model.$snap.receive(on: RunLoop.main).sink { [weak self] s in if let s { self?.update(s) } }.store(in: &bag)
    }

    func close() {
        session?.cancelTrip()
        model.map.mirror = nil
        bag = []
    }

    // MARK: الأزرار

    private func button(_ t: String, _ go: @escaping () -> Void) -> CPBarButton { CPBarButton(title: t) { _ in go() } }

    private func buttons() {
        switch model.phase {
        case .navigating, .driving:
            root.leadingNavigationBarButtons = [button("إنهاء") { [weak self] in self?.model.stop() }]
            root.trailingNavigationBarButtons = [button("بلّغ") { [weak self] in self?.reportSheet() }]
        default:
            root.leadingNavigationBarButtons = [button("وين؟") { [weak self] in self?.placesList() }]
            root.trailingNavigationBarButtons = [button("سواقة حرة") { [weak self] in self?.model.startDriving() }]
        }
    }

    private func mapButtons() -> [CPMapButton] {
        func b(_ icon: String, _ go: @escaping () -> Void) -> CPMapButton {
            let x = CPMapButton { _ in go() }
            x.image = UIImage(systemName: icon)
            return x
        }
        return [b("location.fill") { [weak self] in
                    guard let self else { return }
                    self.model.recenter()
                    if self.model.phase == .browse, let p = self.model.location.coord { self.map.fly(to: p, zoom: 15) }
                },
                b("plus.magnifyingglass") { [weak self] in self?.zoom(1) }, b("minus.magnifyingglass") { [weak self] in self?.zoom(-1) }]
    }

    private func zoom(_ d: Double) { map.view.setZoomLevel(map.view.zoomLevel + d, animated: true) }

    private func reportSheet() {
        let l = ReportView.kinds.map { k, n in
            let i = CPListItem(text: n, detailText: nil, image: UIImage(systemName: k.symbol))
            i.handler = { [weak self] _, done in
                self?.model.report(k)
                self?.ui.popToRootTemplate(animated: true, completion: nil)
                done()
            }
            return i
        }
        ui.pushTemplate(CPListTemplate(title: "وش شفت؟", sections: [CPListSection(items: l)]), animated: true, completion: nil)
    }

    // MARK: اختيار المكان

    private func item(_ p: Place, title: String? = nil, icon: String? = nil) -> CPListItem {
        let i = CPListItem(text: title ?? p.name, detailText: p.subtitle(from: model.location.coord), image: UIImage(systemName: icon ?? p.icon))
        i.handler = { [weak self] _, done in self?.go(p); done() }
        return i
    }

    private func placesList() {
        let s = model.saved
        var quick: [CPListItem] = []
        if let h = s.home { quick.append(item(h, title: "البيت", icon: "house.fill")) }
        if let w = s.work { quick.append(item(w, title: "الدوام", icon: "briefcase.fill")) }
        let find = CPListItem(text: "بحث", detailText: "بالعربي أو الإنجليزي", image: UIImage(systemName: "magnifyingglass"))
        find.handler = { [weak self] _, done in
            let t = CPSearchTemplate()
            t.delegate = self
            self?.ui.pushTemplate(t, animated: true, completion: nil)
            done()
        }
        let kinds = [("fuel", "بنزين"), ("parking", "مواقف"), ("restaurant", "مطاعم"), ("cafe", "كوفي"), ("hospital", "مستشفيات")].map { k, n in
            let i = CPListItem(text: n, detailText: nil, image: UIImage(systemName: Place.icons[k] ?? "mappin"))
            i.accessoryType = .disclosureIndicator
            i.handler = { [weak self] _, done in self?.kindList(k, n); done() }
            return i
        }
        let t = CPListTemplate(title: "وين تبي تروح؟", sections: [
            CPListSection(items: [find] + quick),
            CPListSection(items: s.items.prefix(12).map { item($0.place, title: $0.title, icon: $0.marks.first.flatMap(s.mark)?.icon) }, header: "أماكني", sectionIndexTitle: nil),
            CPListSection(items: s.recents.prefix(8).map { item($0) }, header: "آخر بحث", sectionIndexTitle: nil),
            CPListSection(items: kinds, header: "قريب منك", sectionIndexTitle: nil),
        ].filter { !$0.items.isEmpty })
        ui.pushTemplate(t, animated: true, completion: nil)
    }

    private func kindList(_ k: String, _ n: String) {
        let c = model.location.coord ?? model.map.center
        let l = (model.index?.nearest(kind: k, to: c, limit: 12) ?? []).map { item($0) }
        ui.pushTemplate(CPListTemplate(title: n, sections: [CPListSection(items: l)]), animated: true, completion: nil)
    }

    private func go(_ p: Place) {
        ui.popToRootTemplate(animated: true, completion: nil)
        if model.phase == .navigating || model.phase == .driving { model.stop() }
        model.select(p)
        model.preview()
    }

    // MARK: المسار والملاحة

    private func phaseChanged() {
        buttons()
        switch model.phase {
        case .preview:
            guard let d = model.selected, let r = model.route else { return }
            let list: [Route] = model.choices.isEmpty ? [r] : model.choices.map(\.route)
            let names = model.choices.isEmpty ? [""] : model.choices.map { c in c.tag == .fastest ? "الأسرع" : (c.tag == .easiest ? "الأسهل" : "طريق ثاني") }
            let rc = list.enumerated().map { i, x in
                let c = CPRouteChoice(summaryVariants: [names[i]], additionalInformationVariants: ["\(x.decisions) مفارق"], selectionSummaryVariants: [names[i]])
                c.userInfo = i
                return c
            }
            func stop(_ c: Coord, _ n: String) -> MKMapItem { let m = MKMapItem(placemark: MKPlacemark(coordinate: c.cl)); m.name = n; return m }
            let t = CPTrip(origin: stop(r.points.first ?? d.coord, "موقعي"), destination: stop(d.coord, d.name), routeChoices: rc)
            trip = t
            root.showTripPreviews([t], textConfiguration: CPTripPreviewTextConfiguration(startButtonTitle: "ابدأ", additionalRoutesButtonTitle: "طرق ثانية", overviewButtonTitle: "كل الطريق"))
            root.updateEstimates(estimates(r.distance, r.duration), for: t)
            map.fit(r.points, top: 60, bottom: 40)
        case .navigating:
            root.hideTripPreviews()
            if session == nil {
                let d = model.selected
                let t = trip ?? CPTrip(origin: MKMapItem.forCurrentLocation(), destination: MKMapItem(placemark: MKPlacemark(coordinate: (d?.coord ?? model.map.center).cl)), routeChoices: [])
                trip = t
                session = root.startNavigationSession(for: t)
                sentRoute = -1
            }
        default:
            root.hideTripPreviews()
            if let s = session { if model.phase == .browse { s.finishTrip() } else { s.cancelTrip() } }
            session = nil; trip = nil; maneuvers = []
        }
    }

    private func estimates(_ m: Double, _ s: Double) -> CPTravelEstimates {
        let u: Measurement<UnitLength> = m >= 950 ? Measurement(value: (m / 100).rounded() / 10, unit: .kilometers) : Measurement(value: max(10, (m / 10).rounded() * 10), unit: .meters)
        return CPTravelEstimates(distanceRemaining: u, timeRemaining: s)
    }

    private func make(_ m: Maneuver) -> CPManeuver {
        let x = CPManeuver()
        x.symbolImage = UIImage(systemName: m.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 40, weight: .bold))?.withTintColor(.white, renderingMode: .alwaysOriginal)
        x.instructionVariants = [m.text + (m.detail.isEmpty ? "" : "، \(m.detail)"), m.text]
        return x
    }

    private func update(_ s: NavSnapshot) {
        alert(s)
        guard let session, let trip, model.phase == .navigating else { return }
        if let n = s.nextSpoken {
            if n.at != sentRoute {
                sentRoute = n.at
                maneuvers = [n, s.after].compactMap { $0 }.map { ($0.at, make($0)) }
                session.upcomingManeuvers = maneuvers.map(\.item)
            }
            for m in maneuvers { session.updateEstimates(estimates(max(0, m.at - s.progress), max(0, m.at - s.progress) / max(6, model.speed)), for: m.item) }
        }
        root.updateEstimates(estimates(model.remaining, model.remainingTime), for: trip)
    }

    /// رادار أو مطب: تنبيه يطلع فوق الخريطة
    private func alert(_ s: NavSnapshot) {
        guard let h = model.shownHazard else {
            if !alerted.isEmpty { alerted = ""; root.dismissNavigationAlert(animated: true) { _ in } }
            return
        }
        guard h.hazard.key != alerted else { return }
        alerted = h.hazard.key
        let ok = CPAlertAction(title: "تمام", style: .default) { _ in }
        let a = CPNavigationAlert(titleVariants: [h.hazard.name], subtitleVariants: ["بعد \(Phrases.distance(h.distance))" + (h.hazard.limit > 0 ? "، الحد \(h.hazard.limit)" : "")],
                                  image: UIImage(systemName: h.hazard.kind.symbol), primaryAction: ok, secondaryAction: nil, duration: 8)
        root.present(navigationAlert: a, animated: true)
    }
}

extension CarController: CPMapTemplateDelegate {
    nonisolated func mapTemplate(_ t: CPMapTemplate, selectedPreviewFor trip: CPTrip, using c: CPRouteChoice) {
        MainActor.assumeIsolated { if let i = c.userInfo as? Int, i != model.choice { model.choose(i) } }
    }

    nonisolated func mapTemplate(_ t: CPMapTemplate, startedTrip trip: CPTrip, using c: CPRouteChoice) {
        MainActor.assumeIsolated {
            if let i = c.userInfo as? Int, i != model.choice { model.choose(i) }
            model.navigate(simulate: false)
        }
    }

    nonisolated func mapTemplateDidCancelNavigation(_ t: CPMapTemplate) {
        MainActor.assumeIsolated { session = nil; model.stop() }
    }
}

extension CarController: CPSearchTemplateDelegate {
    nonisolated func searchTemplate(_ t: CPSearchTemplate, updatedSearchText q: String, completionHandler done: @escaping ([CPListItem]) -> Void) {
        MainActor.assumeIsolated {
            found = model.index?.search(q, near: model.location.coord) ?? []
            done(found.prefix(12).enumerated().map { i, p in
                let x = CPListItem(text: p.name, detailText: p.subtitle(from: model.location.coord), image: UIImage(systemName: p.icon))
                x.userInfo = i
                return x
            })
        }
    }

    nonisolated func searchTemplate(_ t: CPSearchTemplate, selectedResult item: CPListItem, completionHandler done: @escaping () -> Void) {
        MainActor.assumeIsolated {
            if let i = item.userInfo as? Int, found.indices.contains(i) { go(found[i]) }
            done()
        }
    }
}
