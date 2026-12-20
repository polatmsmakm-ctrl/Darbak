import DarbakCore
import SwiftUI

extension Maneuver {
    var symbol: String {
        switch kind {
        case .fork(let i, let n): return i == 0 ? "arrow.up.left" : (i == n - 1 ? "arrow.up.right" : "arrow.up")
        case .exit(let s): return s == .left ? "arrow.up.left" : "arrow.up.right"
        case .keepStraight: return "arrow.up"
        case .turn(let s, _, let slight): return s == .left ? (slight ? "arrow.up.left" : "arrow.turn.up.left") : (slight ? "arrow.up.right" : "arrow.turn.up.right")
        case .uTurn: return "arrow.uturn.down"
        case .roundabout: return "arrow.counterclockwise"
        case .arrive: return "mappin.circle.fill"
        }
    }

    /// سهم كل فرع حسب مكانه بالنسبة لفرعنا، عشان يطابق الكلام المنطوق
    func symbol(branch i: Int) -> String {
        let me = branches.firstIndex(where: \.isOurs) ?? 0
        let a = branches[i].angle
        if i == me { return symbol }
        if a < -60 { return "arrow.turn.up.left" }
        if a > 60 { return "arrow.turn.up.right" }
        switch kind {
        case .exit: return abs(a) < 18 ? "arrow.up" : (a < 0 ? "arrow.up.left" : "arrow.up.right")
        case .fork(_, let n): return i == 0 ? "arrow.up.left" : (i == n - 1 ? "arrow.up.right" : "arrow.up")
        default: return i < me ? "arrow.up.left" : "arrow.up.right"
        }
    }
}

struct NavOverlay: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Prefs
    @Binding var sheet: Sheet?

    var body: some View {
        VStack(spacing: 8) {
            if let s = model.snap {
                if s.arrived { arrived } else { banner(s) }
            }
            if let c = model.snap?.camera, c.distance < 900, model.snap?.arrived != true {
                HStack(spacing: 10) {
                    Image(systemName: "camera.fill")
                    Text("كاميرا سرعة بعد \(Phrases.distance(c.distance))" + (c.limit > 0 ? "، الحد \(c.limit)" : ""))
                    Spacer()
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 16).frame(height: 42)
                .background(Color(red: 0.75, green: 0.18, blue: 0.2), in: Capsule())
            }
            Spacer()
            HStack(alignment: .bottom) {
                if !model.following {
                    Button { model.recenter() } label: {
                        Label("رجّعني للمسار", systemImage: "location.north.fill").font(.headline).padding(.horizontal, 18).frame(height: 48)
                            .background(Color.route, in: Capsule()).foregroundStyle(.white)
                    }
                }
                Spacer()
                VStack(spacing: 10) {
                    if model.snap?.arrived != true {
                        RoundButton(icon: "fuelpump", label: "أماكن على الطريق") { sheet = .along }
                        ShareLink(item: model.shareText) {
                            Image(systemName: "square.and.arrow.up").font(.system(size: 18, weight: .semibold)).foregroundStyle(Color.primary).frame(width: 48, height: 48).background(.regularMaterial, in: Circle())
                        }
                        .accessibilityLabel("شارك الرحلة")
                    }
                    if model.simulating {
                        RoundButton(icon: model.fastSim ? "forward.fill" : "forward", label: "تسريع التجربة", tint: model.fastSim ? .route : .primary) { model.fastSim.toggle() }
                    }
                    RoundButton(icon: prefs.voice ? "speaker.wave.2.fill" : "speaker.slash.fill", label: prefs.voice ? "كتم الصوت" : "تشغيل الصوت") { prefs.voice.toggle() }
                }
            }
            bottom
        }
        .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 8)
    }

    @ViewBuilder private func banner(_ s: NavSnapshot) -> some View {
        // المفرق الصامت (كمّل سيدا) يظهر بس لما نقرب منه
        let quiet = s.next.map { $0.silent && s.distanceToNext < 320 } ?? false
        if let m = quiet ? s.next : s.nextSpoken {
            let d = quiet ? s.distanceToNext : s.distanceToSpoken
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    Image(systemName: m.symbol).font(.system(size: 38, weight: .bold)).frame(width: 54)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Phrases.distance(d)).font(.system(size: 30, weight: .bold, design: .rounded)).contentTransition(.numericText())
                        Text(m.text + (m.climbsBridge ? " واصعد الجسر" : "")).font(.title3.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8)
                        if !m.detail.isEmpty { Text(m.detail).font(.subheadline).opacity(0.85).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                if d < model.junctionRange, !m.lanes.isEmpty || m.branches.count > 1, m.isFork || !m.lanes.isEmpty { strip(m).padding(.bottom, 12) }
                if !quiet, let a = s.after, a.at - m.at < 450 {
                    HStack(spacing: 8) {
                        Text("وبعدها")
                        Image(systemName: a.symbol).fontWeight(.bold)
                        Text(a.text)
                        Spacer()
                        Text(Phrases.distance(a.at - m.at)).opacity(0.85)
                    }
                    .font(.subheadline.weight(.medium)).padding(.horizontal, 16).frame(height: 40).background(.black.opacity(0.25))
                }
            }
            .foregroundStyle(.white).background(Color.navy).clipShape(RoundedRectangle(cornerRadius: 20))
            .accessibilityElement(children: .combine)

            if prefs.junctionCard, !quiet, m.isFork, d < model.junctionRange, let r = model.route {
                JunctionView(maneuver: m, route: r, progress: s.progress)
                    .frame(height: 214).clipShape(RoundedRectangle(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.navy, lineWidth: 2))
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    /// أسهم الحارات إذا متوفرة، وإلا سهم لكل فرع
    private func strip(_ m: Maneuver) -> some View {
        HStack(spacing: 8) {
            if !m.lanes.isEmpty {
                ForEach(Array(m.lanes.enumerated()), id: \.offset) { _, l in cell(laneSymbol(l), on: l.isOurs) }
            } else {
                ForEach(m.branches.indices, id: \.self) { i in cell(m.symbol(branch: i), on: m.branches[i].isOurs) }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private func cell(_ icon: String, on: Bool) -> some View {
        Image(systemName: icon).font(.system(size: 22, weight: .bold)).frame(width: 46, height: 46)
            .foregroundStyle(on ? Color.white : Color.white.opacity(0.4))
            .background(on ? Color.route : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private func laneSymbol(_ l: Lane) -> String {
        let d = l.directions.first ?? "through"
        if d.contains("left") { return d.contains("slight") ? "arrow.up.left" : "arrow.turn.up.left" }
        if d.contains("right") { return d.contains("slight") ? "arrow.up.right" : "arrow.turn.up.right" }
        return d == "reverse" ? "arrow.uturn.down" : "arrow.up"
    }

    private var arrived: some View {
        VStack(spacing: 14) {
            Label("وصلت", systemImage: "checkmark.circle.fill").font(.title.weight(.bold))
            Text(model.selected?.name ?? "").font(.headline).opacity(0.9)
            Button { model.parkHere() } label: { Label("احفظ مكان السيارة", systemImage: "parkingsign").font(.headline).frame(maxWidth: .infinity, minHeight: 46) }
                .buttonStyle(.bordered).tint(.white)
            Button { model.stop() } label: { Text("تم").font(.headline).frame(maxWidth: .infinity, minHeight: 50) }
                .buttonStyle(.borderedProminent).tint(.route)
        }
        .padding(20).foregroundStyle(.white).background(Color.navy, in: RoundedRectangle(cornerRadius: 20))
    }

    private var bottom: some View {
        HStack(spacing: 12) {
            if model.snap != nil {
                VStack(spacing: 0) {
                    Text("\(Int(model.speed * 3.6))").font(.system(size: 24, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("كم/س").font(.caption2).foregroundStyle(.secondary)
                }
                .frame(width: 54)
                .foregroundStyle(over ? Color.red : Color.primary)
                if model.speedLimit > 0 {
                    Text("\(model.speedLimit)").font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(.black).frame(width: 38, height: 38)
                        .background(.white, in: Circle()).overlay(Circle().strokeBorder(.red, lineWidth: 4)).accessibilityLabel("حد السرعة \(model.speedLimit)")
                }
                Divider().frame(height: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Phrases.duration(model.remainingTime)).font(.title3.weight(.bold))
                    Text("\(Phrases.distance(model.remaining)) · \(eta(model.remainingTime))").font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            Spacer()
            Button { model.stop() } label: { Text("إنهاء").font(.headline).frame(minWidth: 62, minHeight: 44) }
                .buttonStyle(.borderedProminent).tint(Color(red: 0.75, green: 0.18, blue: 0.2))
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var over: Bool { model.speedLimit > 0 && model.speed * 3.6 > Double(model.speedLimit) + 5 }

    private func eta(_ s: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.amSymbol = "ص"; f.pmSymbol = "م"
        f.dateFormat = "h:mm a"
        return f.string(from: Date().addingTimeInterval(s))
    }
}

/// رسم مكبّر للمفرق، اتجاه السيارة دايماً لفوق
struct JunctionView: View {
    @EnvironmentObject var prefs: Prefs
    @Environment(\.colorScheme) private var scheme
    let maneuver: Maneuver
    let route: Route
    let progress: Double

    private let ahead = 190.0, behind = 62.0

    private func local(_ c: Coord) -> CGPoint {
        let d = Geo.distance(maneuver.coord, c)
        guard d > 0.01 else { return .zero }
        let a = (Geo.bearing(maneuver.coord, c) - maneuver.heading) * .pi / 180
        return CGPoint(x: d * sin(a), y: -d * cos(a))
    }

    var body: some View {
        Canvas { g, size in
            let dark = scheme == .dark
            g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(dark ? Color(red: 0.11, green: 0.13, blue: 0.17) : Color(red: 0.93, green: 0.92, blue: 0.88)))
            let arms = maneuver.branches.map { b in Geo.prefix(b.points, ahead).map(local) }
            let tail = route.slice(maneuver.at - behind, maneuver.at).map(local)
            // نوسّع الرسم بالعرض إذا الفروع متقاربة، عشان يبان الفرق بينها
            let widest = max(24, arms.flatMap { $0 }.map { abs($0.x) }.max() ?? 24)
            let sy = size.height / (ahead + behind)
            let sx = min(sy * 4.2, max(sy * 0.75, (size.width * 0.40) / widest))
            let o = CGPoint(x: size.width / 2, y: size.height - behind * sy)
            func path(_ p: [CGPoint]) -> Path {
                var q = Path()
                for (i, c) in p.enumerated() {
                    let t = CGPoint(x: o.x + c.x * sx, y: o.y + c.y * sy)
                    if i == 0 { q.move(to: t) } else { q.addLine(to: t) }
                }
                return q
            }
            let roadW: CGFloat = 25
            let round = { (w: CGFloat) in StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round) }
            let edge = dark ? Color(white: 0.45) : Color(red: 0.55, green: 0.51, blue: 0.44)
            let road = dark ? Color(red: 0.24, green: 0.27, blue: 0.33) : Color.white
            let all = [tail] + arms
            for a in all { g.stroke(path(a), with: .color(edge), style: round(roadW + 4)) }
            for a in all { g.stroke(path(a), with: .color(road), style: round(roadW)) }
            for (i, a) in arms.enumerated() where !maneuver.branches[i].isOurs {
                g.stroke(path(a), with: .color(dark ? Color(white: 0.7) : Color(red: 0.4, green: 0.44, blue: 0.5)), style: StrokeStyle(lineWidth: 2.5, lineCap: .butt, dash: [8, 7]))
            }
            let blue = dark ? Color(red: 0.36, green: 0.65, blue: 1) : Color.route
            let w = max(4, min(8, prefs.lineWidth))
            if let i = maneuver.branches.firstIndex(where: \.isOurs) {
                // نقاط متقاربة عشان السهم يوصل لين حافة الرسم
                let full = route.slice(maneuver.at - behind, maneuver.at) + Geo.prefix(maneuver.branches[i].points, ahead).dropFirst()
                let len = Geo.length(full)
                let mine = stride(from: 0, through: len, by: 3).map { local(Geo.point(on: full, at: $0)) }
                // نوقف الخط قبل حافة الرسم ونحط راس السهم
                var pts = mine.map { CGPoint(x: o.x + $0.x * sx, y: o.y + $0.y * sy) }
                let box = CGRect(origin: .zero, size: size).insetBy(dx: 20, dy: 20)
                if let exit = pts.firstIndex(where: { $0.y < box.minY || $0.x < box.minX || $0.x > box.maxX }), exit > 3 { pts = Array(pts[..<exit]) }
                if pts.count >= 2 {
                    var q = Path(); q.addLines(pts)
                    g.stroke(q, with: .color(blue), style: round(w))
                    let e = pts[pts.count - 1]
                    let b = pts.last { hypot($0.x - e.x, $0.y - e.y) > 12 } ?? pts[pts.count - 2]
                    let a = atan2(e.y - b.y, e.x - b.x), h: CGFloat = 17
                    var t = Path()
                    t.move(to: CGPoint(x: e.x + cos(a) * h * 0.7, y: e.y + sin(a) * h * 0.7))
                    t.addLine(to: CGPoint(x: e.x + cos(a + 2.35) * h, y: e.y + sin(a + 2.35) * h))
                    t.addLine(to: CGPoint(x: e.x + cos(a - 2.35) * h, y: e.y + sin(a - 2.35) * h))
                    t.closeSubpath()
                    g.fill(t, with: .color(blue))
                }
            }
            // السيارة
            let left = maneuver.at - progress
            let car = local(route.coord(at: max(progress, maneuver.at - behind + 10)))
            let c = CGPoint(x: o.x + car.x * sx, y: o.y + car.y * sy)
            var p = Path()
            p.move(to: CGPoint(x: c.x, y: c.y - 13)); p.addLine(to: CGPoint(x: c.x + 10, y: c.y + 10)); p.addLine(to: CGPoint(x: c.x, y: c.y + 5)); p.addLine(to: CGPoint(x: c.x - 10, y: c.y + 10))
            p.closeSubpath()
            g.stroke(p, with: .color(.white), style: round(4))
            g.fill(p, with: .color(left > behind ? Color.navy.opacity(0.65) : Color.navy))
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityLabel("رسم المفرق: \(maneuver.text)")
    }
}
