import DarbakCore
import MapLibre
import SwiftUI

extension Coord {
    var cl: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}

/// كل التعامل مع الخريطة يمر من هني
@MainActor
final class MapController: NSObject {
    static let kuwait = (minLat: 28.45, maxLat: 30.15, minLon: 46.45, maxLon: 48.85)

    let view: MLNMapView
    var onLongPress: ((Coord) -> Void)?
    /// رقم المكان المضغوط بالفهرس، أو nil إذا ضغط على فراغ
    var onTap: ((Int?) -> Void)?
    var onTapSaved: ((UUID) -> Void)?
    var onTapHazard: ((String) -> Void)?
    var onUserMoved: (() -> Void)?
    var onHeading: ((Double) -> Void)?

    private var ready = false
    private var dark = false
    private var shapes: [String: MLNShape] = [:]
    private var lineWidth = 5.0
    private var branchesVisible = true
    private var limitsVisible = true
    private var markList: [Mark] = []
    private var category: String?
    private var original: NSPredicate?

    /// خريطة ثانية تكرر نفس الرسم (شاشة السيارة)
    weak var mirror: MapController? { didSet { if let m = mirror { for (k, v) in shapes { m.set(k, v) }; m.apply(lineWidth: lineWidth, branches: branchesVisible) } } }
    /// الجزء المكشوف من شاشة السيارة
    var carInsets = UIEdgeInsets.zero

    init(frame: CGRect = UIScreen.main.bounds, dark: Bool = false) {
        view = MLNMapView(frame: frame, styleURL: Self.url(dark: dark))
        super.init()
        self.dark = dark
        view.delegate = self
        view.minimumZoomLevel = 6.5
        view.maximumZoomLevel = 19
        view.logoView.isHidden = true
        view.compassViewPosition = .topLeft
        view.compassViewMargins = CGPoint(x: 14, y: 76)
        view.attributionButtonPosition = .bottomLeft
        view.attributionButton.tintColor = .secondaryLabel
        view.setCenter(CLLocationCoordinate2D(latitude: 29.335, longitude: 47.99), zoomLevel: 10.2, animated: false)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(longPress))
        press.minimumPressDuration = 0.45
        view.addGestureRecognizer(press)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        for g in view.gestureRecognizers ?? [] {
            if let t = g as? UITapGestureRecognizer, t.numberOfTapsRequired == 2 { tap.require(toFail: t) }
        }
        view.addGestureRecognizer(tap)
    }

    /// النمط والخريطة والخطوط كلها داخل التطبيق، فنكتب مسارها الفعلي بالملف
    private static func url(dark: Bool) -> URL {
        let name = dark ? "style-dark" : "style-light"
        let src = Bundle.main.url(forResource: name, withExtension: "json")!
        let base = Bundle.main.resourceURL!.absoluteString
        let out = FileManager.default.temporaryDirectory.appending(path: name + ".json")
        guard let t = try? String(contentsOf: src, encoding: .utf8) else { return src }
        let s = t.replacingOccurrences(of: "__BUNDLE__", with: base.hasSuffix("/") ? String(base.dropLast()) : base)
        try? s.write(to: out, atomically: true, encoding: .utf8)
        return out
    }

    private(set) var routeTint: UIColor?, puckTint: UIColor?

    /// ألوان المستخدم لخط المسار والسهم (nil = الافتراضي)
    func setColors(route: UIColor?, puck: UIColor?) {
        routeTint = route; puckTint = puck
        mirror?.setColors(route: route, puck: puck)
        guard ready, let st = view.style else { return }
        let c = route ?? (dark ? UIColor(red: 0.3, green: 0.61, blue: 1, alpha: 1) : UIColor(red: 0.12, green: 0.44, blue: 0.84, alpha: 1))
        (st.layer(withIdentifier: "route") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: c)
        (st.layer(withIdentifier: "forks") as? MLNCircleStyleLayer)?.circleStrokeColor = NSExpression(forConstantValue: c)
        st.setImage(puckImage(), forName: "puck")
    }

    func setDark(_ on: Bool) {
        guard on != dark else { return }
        dark = on
        ready = false
        view.styleURL = Self.url(dark: on)
    }

    func setBottomMargin(_ y: CGFloat) { view.attributionButtonMargins = CGPoint(x: 10, y: y) }

    func showUser(_ on: Bool) {
        if view.showsUserLocation != on { view.showsUserLocation = on }
    }

    var center: Coord { Coord(view.centerCoordinate.latitude, view.centerCoordinate.longitude) }

    // MARK: الرسم

    private func set(_ id: String, _ shape: MLNShape) {
        shapes[id] = shape
        mirror?.set(id, shape)
        guard ready, let s = view.style?.source(withIdentifier: id) as? MLNShapeSource else { return }
        s.shape = shape
    }

    private func line(_ c: [Coord]) -> MLNPolylineFeature {
        var p = c.map(\.cl)
        return MLNPolylineFeature(coordinates: &p, count: UInt(p.count))
    }

    private var empty: MLNShape { MLNShapeCollectionFeature(shapes: []) }

    func setRoute(_ c: [Coord]) { set("route", c.count > 1 ? line(c) : empty) }
    func setTraveled(_ c: [Coord]) { set("traveled", c.count > 1 ? line(c) : empty) }

    func setJunctions(_ ms: [Maneuver]) {
        let b = ms.flatMap { m in m.branches.filter { !$0.isOurs }.map { line(Geo.prefix($0.points, 260)) } }
        set("branches", MLNShapeCollectionFeature(shapes: b))
        let dots = ms.filter { !$0.silent && !$0.branches.isEmpty }.map { m -> MLNPointFeature in
            let f = MLNPointFeature()
            f.coordinate = m.coord.cl
            return f
        }
        set("forks", MLNShapeCollectionFeature(shapes: dots))
    }

    func setAlternates(_ l: [[Coord]]) { set("alternates", MLNShapeCollectionFeature(shapes: l.filter { $0.count > 1 }.map(line))) }

    /// الرادارات والمطبات، id = مفتاح المكان
    func setHazards(_ l: [Hazard]) {
        set("hazards", MLNShapeCollectionFeature(shapes: l.map { h in
            let f = MLNPointFeature()
            f.coordinate = h.coord.cl
            f.attributes = ["k": h.kind.rawValue, "id": h.key]
            return f
        }))
    }

    func showLimits(_ on: Bool) {
        limitsVisible = on
        if ready { view.style?.layer(withIdentifier: "limits")?.isVisible = on }
    }

    func setSaved(_ items: [SavedItem], marks: [Mark], hidden: Set<String>, home: Place?, work: Place?, car: ParkedCar?) {
        markList = marks
        registerMarks()
        func point(_ c: Coord, _ n: String, _ icon: String, _ id: String) -> MLNPointFeature {
            let f = MLNPointFeature()
            f.coordinate = c.cl
            f.attributes = ["n": n, "icon": icon, "id": id]
            return f
        }
        let known = Set(marks.map(\.id))
        var l: [MLNPointFeature] = items.compactMap { x in
            guard let m = x.marks.first(where: { known.contains($0) && !hidden.contains($0) }) else { return nil }
            return point(x.place.coord, x.title, "mark-" + m, x.id.uuidString)
        }
        if let home { l.append(point(home.coord, "البيت", "mark-_home", "")) }
        if let work { l.append(point(work.coord, "الدوام", "mark-_work", "")) }
        if let car { l.append(point(car.coord, "سيارتي", "mark-_car", "")) }
        set("saved", MLNShapeCollectionFeature(shapes: l))
    }

    private func registerMarks() {
        guard ready, let st = view.style else { return }
        let extra = [Mark(id: "_home", name: "", icon: "house.fill", color: 3), Mark(id: "_work", name: "", icon: "briefcase.fill", color: 3), Mark(id: "_car", name: "", icon: "car.fill", color: 7)]
        for m in markList + extra { st.setImage(markImage(m), forName: "mark-" + m.id) }
    }

    /// عرض تصنيف واحد بس على الخريطة، nil = الكل
    func filter(_ kind: String?) {
        category = kind
        guard ready, let st = view.style, let a = st.layer(withIdentifier: "poi-a") as? MLNSymbolStyleLayer, let b = st.layer(withIdentifier: "poi-b") as? MLNSymbolStyleLayer else { return }
        if original == nil { original = a.predicate }
        if let kind {
            a.predicate = NSPredicate(format: "k == %@", kind)
            a.minimumZoomLevel = 9
            b.isVisible = false
        } else {
            a.predicate = original
            a.minimumZoomLevel = 14.5
            b.isVisible = true
        }
    }

    func setPin(_ c: Coord?) {
        guard let c else { set("pin", empty); return }
        let f = MLNPointFeature()
        f.coordinate = c.cl
        set("pin", f)
    }

    func setPuck(_ c: Coord?, bearing: Double = 0) {
        guard let c else { set("puck", empty); return }
        let f = MLNPointFeature()
        f.coordinate = c.cl
        f.attributes = ["bearing": bearing]
        set("puck", f)
    }

    func clear() {
        setRoute([]); setAlternates([]); setTraveled([]); setJunctions([]); setPuck(nil)
    }

    func apply(lineWidth w: Double, branches: Bool) {
        lineWidth = w
        branchesVisible = branches
        guard ready, let st = view.style else { return }
        (st.layer(withIdentifier: "route") as? MLNLineStyleLayer)?.lineWidth = NSExpression(forConstantValue: w)
        (st.layer(withIdentifier: "route-case") as? MLNLineStyleLayer)?.lineWidth = NSExpression(forConstantValue: w + 3)
        (st.layer(withIdentifier: "traveled") as? MLNLineStyleLayer)?.lineWidth = NSExpression(forConstantValue: max(2, w * 0.7))
        let b = st.layer(withIdentifier: "branches") as? MLNLineStyleLayer
        b?.lineWidth = NSExpression(forConstantValue: min(4, max(2, w * 0.55)))
        b?.isVisible = branches
    }

    // MARK: الكاميرا

    func fly(to c: Coord, zoom: Double, bottom: CGFloat = 0) {
        let cam = camera(c, zoom: zoom, pitch: 0, heading: 0)
        view.setCamera(cam, withDuration: 0.6, animationTimingFunction: CAMediaTimingFunction(name: .easeInEaseOut),
                       edgePadding: UIEdgeInsets(top: 0, left: 0, bottom: bottom, right: 0), completionHandler: nil)
    }

    func fit(_ c: [Coord], top: CGFloat, bottom: CGFloat) {
        guard !c.isEmpty else { return }
        view.setCamera(camera(center, zoom: view.zoomLevel, pitch: 0, heading: 0), animated: false)
        var p = c.map(\.cl)
        view.setVisibleCoordinates(&p, count: UInt(p.count), edgePadding: UIEdgeInsets(top: top, left: 40, bottom: bottom, right: 40), animated: true)
    }

    private func camera(_ c: Coord, zoom: Double, pitch: Double, heading: Double) -> MLNMapCamera {
        let alt = MLNAltitudeForZoomLevel(zoom, CGFloat(pitch), c.lat, view.bounds.size)
        return MLNMapCamera(lookingAtCenter: c.cl, altitude: alt, pitch: CGFloat(pitch), heading: heading)
    }

    /// كاميرا الملاحة: السيارة بالثلث الأسفل
    func follow(_ c: Coord, zoom: Double, pitch: Double, heading: Double, top: CGFloat, bottom: CGFloat) {
        view.setCamera(camera(c, zoom: zoom, pitch: pitch, heading: heading), withDuration: 0, animationTimingFunction: nil,
                       edgePadding: UIEdgeInsets(top: top, left: 0, bottom: bottom, right: 0), completionHandler: nil)
        if let m = mirror {
            let h = m.view.bounds.height, e = m.carInsets
            m.view.setCamera(m.camera(c, zoom: zoom - 0.6, pitch: pitch, heading: heading), withDuration: 0, animationTimingFunction: nil,
                             edgePadding: UIEdgeInsets(top: max(e.top, h * 0.35), left: e.left, bottom: e.bottom, right: e.right), completionHandler: nil)
        }
    }

    @objc private func longPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began else { return }
        let c = view.convert(g.location(in: view), toCoordinateFrom: view)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onLongPress?(Coord(c.latitude, c.longitude))
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: view), r = CGRect(x: p.x - 16, y: p.y - 16, width: 32, height: 32)
        let mine = view.visibleFeatures(in: r, styleLayerIdentifiers: ["saved"]).compactMap { ($0.attribute(forKey: "id") as? String).flatMap(UUID.init) }
        if let id = mine.first { onTapSaved?(id); return }
        if let h = view.visibleFeatures(in: r, styleLayerIdentifiers: ["cameras", "bumps"]).first?.attribute(forKey: "id") as? String { onTapHazard?(h); return }
        let hit = view.visibleFeatures(in: r, styleLayerIdentifiers: ["poi-a", "poi-b"]).min {
            let a = view.convert($0.coordinate, toPointTo: view), b = view.convert($1.coordinate, toPointTo: view)
            return hypot(a.x - p.x, a.y - p.y) < hypot(b.x - p.x, b.y - p.y)
        }
        onTap?((hit?.attribute(forKey: "i") as? NSNumber)?.intValue)
    }

    private func markImage(_ m: Mark) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 34, height: 42)).image { _ in
            let tip = UIBezierPath()
            tip.move(to: CGPoint(x: 10, y: 29)); tip.addLine(to: CGPoint(x: 17, y: 41)); tip.addLine(to: CGPoint(x: 24, y: 29)); tip.close()
            let o = UIBezierPath(ovalIn: CGRect(x: 2, y: 2, width: 30, height: 30))
            UIColor.white.setStroke(); tip.lineWidth = 3; tip.stroke(); o.lineWidth = 3; o.stroke()
            m.uiColor.setFill(); tip.fill(); o.fill()
            let cfg = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            if let s = UIImage(systemName: m.icon, withConfiguration: cfg)?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                let k = min(1, 18 / max(s.size.width, s.size.height)), w = s.size.width * k, h = s.size.height * k
                s.draw(in: CGRect(x: 17 - w / 2, y: 17 - h / 2, width: w, height: h))
            }
        }
    }

    private func hazardImage(_ k: Hazard.Kind) -> UIImage {
        let cam = k.isCamera, w: CGFloat = cam ? 28 : 24
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: w)).image { _ in
            let box = CGRect(x: 1.5, y: 1.5, width: w - 3, height: w - 3)
            let p: UIBezierPath, color: UIColor, ink: UIColor
            if cam { p = UIBezierPath(roundedRect: box, cornerRadius: 7); color = UIColor(red: 0.75, green: 0.18, blue: 0.2, alpha: 1); ink = .white }
            else {
                p = UIBezierPath()
                p.move(to: CGPoint(x: w / 2, y: 1)); p.addLine(to: CGPoint(x: w - 1, y: w / 2)); p.addLine(to: CGPoint(x: w / 2, y: w - 1)); p.addLine(to: CGPoint(x: 1, y: w / 2)); p.close()
                color = UIColor(red: 0.98, green: 0.78, blue: 0.18, alpha: 1); ink = .black
            }
            color.setFill(); p.fill()
            UIColor.white.setStroke(); p.lineWidth = 1.5; p.stroke()
            let s = UIImage(systemName: k.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: cam ? 12 : 9, weight: .bold))!.withTintColor(ink, renderingMode: .alwaysOriginal)
            s.draw(at: CGPoint(x: w / 2 - s.size.width / 2, y: w / 2 - s.size.height / 2))
        }
    }

    private func limitImage(_ v: Int) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 26, height: 26)).image { _ in
            let o = UIBezierPath(ovalIn: CGRect(x: 2, y: 2, width: 22, height: 22))
            UIColor.white.setFill(); o.fill()
            UIColor(red: 0.82, green: 0.12, blue: 0.15, alpha: 1).setStroke(); o.lineWidth = 3; o.stroke()
            let t = NSAttributedString(string: "\(v)", attributes: [.font: UIFont.systemFont(ofSize: v > 99 ? 8.5 : 10.5, weight: .heavy), .foregroundColor: UIColor.black])
            t.draw(at: CGPoint(x: 13 - t.size().width / 2, y: 13 - t.size().height / 2))
        }
    }

    private func poiImage(_ kind: String) -> UIImage {
        let color: UIColor
        switch kind {
        case "restaurant", "cafe": color = UIColor(red: 0.85, green: 0.47, blue: 0.17, alpha: 1)
        case "coop", "market", "mall", "shop": color = UIColor(red: 0.18, green: 0.5, blue: 0.82, alpha: 1)
        case "hospital", "clinic", "pharmacy": color = UIColor(red: 0.82, green: 0.29, blue: 0.36, alpha: 1)
        case "mosque": color = UIColor(red: 0.18, green: 0.55, blue: 0.34, alpha: 1)
        case "fuel", "car", "parking": color = UIColor(red: 0.42, green: 0.37, blue: 0.66, alpha: 1)
        case "park", "beach", "sport": color = UIColor(red: 0.29, green: 0.6, blue: 0.29, alpha: 1)
        default: color = UIColor(red: 0.48, green: 0.5, blue: 0.53, alpha: 1)
        }
        return UIGraphicsImageRenderer(size: CGSize(width: 22, height: 22)).image { _ in
            let o = UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 20, height: 20))
            color.setFill(); o.fill()
            UIColor.white.setStroke(); o.lineWidth = 1.2; o.stroke()
            let cfg = UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            if let s = UIImage(systemName: Place.icons[kind] ?? "mappin", withConfiguration: cfg)?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                let k = min(1, 13 / max(s.size.width, s.size.height)), w = s.size.width * k, h = s.size.height * k
                s.draw(in: CGRect(x: 11 - w / 2, y: 11 - h / 2, width: w, height: h))
            }
        }
    }

    // MARK: الصور

    private func puckImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 44, height: 44)).image { x in
            let c = x.cgContext
            c.setShadow(offset: .zero, blur: 4, color: UIColor.black.withAlphaComponent(0.35).cgColor)
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 22, y: 5)); p.addLine(to: CGPoint(x: 36, y: 38)); p.addLine(to: CGPoint(x: 22, y: 30)); p.addLine(to: CGPoint(x: 8, y: 38))
            p.close()
            p.lineJoinStyle = .round
            p.lineWidth = 5
            UIColor.white.setStroke(); p.stroke()
            c.setShadow(offset: .zero, blur: 0, color: nil)
            (puckTint ?? UIColor(red: 0.05, green: 0.27, blue: 0.6, alpha: 1)).setFill(); p.fill()
        }
    }

    private func pinImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 36, height: 46)).image { _ in
            let p = UIBezierPath(arcCenter: CGPoint(x: 18, y: 18), radius: 15, startAngle: .pi * 0.85, endAngle: .pi * 0.15, clockwise: true)
            p.addQuadCurve(to: CGPoint(x: 18, y: 44), controlPoint: CGPoint(x: 26, y: 34))
            p.addQuadCurve(to: CGPoint(x: 18 - 15 * cos(.pi * 0.15), y: 18 + 15 * sin(.pi * 0.15)), controlPoint: CGPoint(x: 10, y: 34))
            p.close()
            UIColor(red: 0.85, green: 0.2, blue: 0.22, alpha: 1).setFill(); p.fill()
            UIColor.white.setStroke(); p.lineWidth = 2; p.stroke()
            UIColor.white.setFill(); UIBezierPath(ovalIn: CGRect(x: 12.5, y: 12.5, width: 11, height: 11)).fill()
        }
    }
}

extension MapController: MLNMapViewDelegate {
    func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
        style.setImage(puckImage(), forName: "puck")
        style.setImage(pinImage(), forName: "pin")
        for k in PlaceIndex.kindNames.keys { style.setImage(poiImage(k), forName: "poi-" + k) }
        if let u = Bundle.main.url(forResource: "poi", withExtension: "geojson") { (style.source(withIdentifier: "places") as? MLNShapeSource)?.url = u }
        for k in Hazard.Kind.allCases { style.setImage(hazardImage(k), forName: "hz-" + k.rawValue) }
        for v in stride(from: 20, through: 140, by: 5) { style.setImage(limitImage(v), forName: "lim-\(v)") }
        if let u = Bundle.main.url(forResource: "limits", withExtension: "geojson") { (style.source(withIdentifier: "limits") as? MLNShapeSource)?.url = u }
        style.layer(withIdentifier: "limits")?.isVisible = limitsVisible
        ready = true
        registerMarks()
        original = nil
        filter(category)
        for (k, v) in shapes { (style.source(withIdentifier: k) as? MLNShapeSource)?.shape = v }
        apply(lineWidth: lineWidth, branches: branchesVisible)
        if routeTint != nil || puckTint != nil { setColors(route: routeTint, puck: puckTint) }
    }

    func mapView(_ mapView: MLNMapView, shouldChangeFrom oldCamera: MLNMapCamera, to newCamera: MLNMapCamera, reason: MLNCameraChangeReason) -> Bool {
        let c = newCamera.centerCoordinate, k = Self.kuwait
        return c.latitude >= k.minLat && c.latitude <= k.maxLat && c.longitude >= k.minLon && c.longitude <= k.maxLon
    }

    func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
        let user: MLNCameraChangeReason = [.gesturePan, .gesturePinch, .gestureRotate, .gestureZoomIn, .gestureZoomOut, .gestureOneFingerZoom, .gestureTilt]
        if !reason.isDisjoint(with: user) { onUserMoved?() }
    }
}

extension Hazard {
    var key: String { String(format: "%.5f,%.5f", coord.lat, coord.lon) }
}

extension Hazard.Kind {
    var symbol: String {
        switch self {
        case .camera: return "camera.fill"
        case .phone: return "iphone.gen3"
        case .redlight: return "light.beacon.max.fill"
        case .mobile: return "car.side.fill"
        case .average: return "arrow.left.and.right"
        case .tunnel: return "road.lanes"
        case .likely: return "questionmark.circle.fill"
        case .school: return "figure.and.child.holdinghands"
        case .black: return "exclamationmark.triangle.fill"
        case .bump: return "water.waves"
        case .hole: return "circle.dashed"
        case .danger: return "exclamationmark"
        }
    }
}

struct MapContainer: UIViewRepresentable {
    let controller: MapController
    func makeUIView(context: Context) -> MLNMapView { controller.view }
    func updateUIView(_ v: MLNMapView, context: Context) {}
}
