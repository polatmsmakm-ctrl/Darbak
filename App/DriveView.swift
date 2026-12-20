import DarbakCore
import SwiftUI

/// لوحة حد السرعة. المتقطعة مع ≈ تقديرية.
struct LimitSign: View {
    let value: Int, exact: Bool
    var size: CGFloat = 44
    var body: some View {
        Text(exact ? "\(value)" : "≈\(value)").font(.system(size: size * (exact ? 0.4 : 0.32), weight: .heavy, design: .rounded)).foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: size, height: size).background(.white, in: Circle())
            .overlay(Circle().strokeBorder(Color(red: 0.82, green: 0.12, blue: 0.15).opacity(exact ? 1 : 0.55), style: StrokeStyle(lineWidth: size * 0.11, dash: exact ? [] : [size * 0.16, size * 0.08])))
            .accessibilityLabel("حد السرعة \(value)\(exact ? "" : " تقديري")")
    }
}

/// شريط التنبيه: رادار أو مطب قدامك
struct HazardBar: View {
    let distance: Double, hazard: Hazard
    var big = false

    var body: some View {
        let cam = hazard.isCamera
        HStack(spacing: 12) {
            Image(systemName: hazard.kind.symbol).font(big ? .title.weight(.bold) : .headline)
            VStack(alignment: .leading, spacing: 1) {
                Text(hazard.name).font(big ? .title2.weight(.bold) : .subheadline.weight(.bold))
                if big { Text("بعد \(Phrases.distance(distance))").font(.title3.weight(.semibold)).contentTransition(.numericText()) }
            }
            Spacer()
            if !big { Text(Phrases.distance(distance)).font(.headline).contentTransition(.numericText()) }
            if hazard.limit > 0 { LimitSign(value: hazard.limit, exact: true, size: big ? 54 : 32) }
        }
        .foregroundStyle(cam ? .white : .black).padding(.horizontal, 16).padding(.vertical, big ? 14 : 6).frame(minHeight: 44)
        .background(cam ? Color(red: 0.75, green: 0.18, blue: 0.2) : Color(red: 0.98, green: 0.78, blue: 0.18), in: RoundedRectangle(cornerRadius: big ? 20 : 22))
        .accessibilityElement(children: .combine)
    }
}

/// سواقة بدون وجهة: سرعتك، حد الشارع، والرادارات والمطبات قدامك
struct DriveOverlay: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Prefs
    @Binding var sheet: Sheet?

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Image(systemName: "road.lanes")
                Text(model.snap.map { $0.road.isEmpty ? "شارع بدون اسم" : $0.road } ?? "نحدد الشارع…").font(.headline).lineLimit(1)
                Spacer()
            }
            .foregroundStyle(.white).padding(.horizontal, 18).frame(height: 50).background(Color.navy, in: RoundedRectangle(cornerRadius: 18))
            if let h = model.snap?.hazard, h.distance < (h.hazard.isCamera ? 1000 : 200) { HazardBar(distance: h.distance, hazard: h.hazard, big: true) }
            Spacer()
            HStack(alignment: .bottom) {
                if !model.following {
                    Button { model.recenter() } label: {
                        Label("رجّعني لموقعي", systemImage: "location.north.fill").font(.headline).padding(.horizontal, 18).frame(height: 48).background(Color.route, in: Capsule()).foregroundStyle(.white)
                    }
                }
                Spacer()
                RoundButton(icon: prefs.voice ? "speaker.wave.2.fill" : "speaker.slash.fill", label: prefs.voice ? "كتم الصوت" : "تشغيل الصوت") { prefs.voice.toggle() }
            }
            HStack(spacing: 14) {
                gauge
                if let l = model.snap?.limit, l.value > 0 {
                    VStack(spacing: 4) { LimitSign(value: l.value, exact: l.exact, size: 62); Text(l.exact ? "الحد" : "تقديري").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                VStack(spacing: 8) {
                    Button { sheet = .report } label: { Label("بلّغ", systemImage: "exclamationmark.bubble.fill").font(.headline).frame(width: 104, height: 46) }.buttonStyle(.borderedProminent).tint(.orange)
                    Button { model.stop() } label: { Text("إنهاء").font(.headline).frame(width: 104, height: 40) }.buttonStyle(.bordered).tint(.red)
                }
            }
            .padding(14).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        }
        .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 8)
    }

    private var gauge: some View {
        let v = Int((model.speed * 3.6).rounded()), top = Double(max(60, (model.snap?.limit.value ?? 0) + 40))
        return ZStack {
            Circle().trim(from: 0.12, to: 0.88).stroke(Color.secondary.opacity(0.2), style: StrokeStyle(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(90))
            Circle().trim(from: 0.12, to: 0.12 + 0.76 * min(1, Double(v) / top)).stroke(model.isOver ? Color.red : Color.route, style: StrokeStyle(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(90))
            VStack(spacing: -2) {
                Text("\(v)").font(.system(size: 36, weight: .heavy, design: .rounded)).monospacedDigit().foregroundStyle(model.isOver ? .red : .primary)
                Text("كم/س").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(width: 98, height: 98)
        .accessibilityElement(children: .ignore).accessibilityLabel("سرعتك \(v) كيلومتر بالساعة")
    }
}

/// بلاغ بضغطة وحدة
struct ReportView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    static let kinds: [(Hazard.Kind, String)] = [(.camera, "رادار سرعة"), (.redlight, "كاميرا إشارة"), (.bump, "مطب"), (.hole, "حفرة"), (.danger, "خطر ثاني")]

    var body: some View {
        VStack(spacing: 16) {
            Text("وش شفت؟").font(.title3.weight(.bold)).padding(.top, 22)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(Self.kinds, id: \.0) { k, n in
                    Button { model.report(k); dismiss() } label: {
                        VStack(spacing: 8) {
                            Image(systemName: k.symbol).font(.system(size: 26, weight: .bold)).foregroundStyle(k == .camera || k == .redlight ? .white : .black).frame(width: 58, height: 58)
                                .background(k == .camera || k == .redlight ? Color(red: 0.75, green: 0.18, blue: 0.2) : Color(red: 0.98, green: 0.78, blue: 0.18), in: RoundedRectangle(cornerRadius: 16))
                            Text(n).font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 100).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("ينحفظ بمكان سيارتك الحين واتجاهك. خل اللي جنبك يضغطه إذا انت تسوق.").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .environment(\.layoutDirection, .rightToLeft)
        .presentationDetents([.height(370)])
    }
}
