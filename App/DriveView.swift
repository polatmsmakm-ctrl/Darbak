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
                Text(hazard.approx == true ? "\(hazard.name) بهالمنطقة" : hazard.name).font(big ? .title2.weight(.bold) : .subheadline.weight(.bold))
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
            if let h = model.shownHazard { HazardBar(distance: h.distance, hazard: h.hazard, big: true) }
            StillThere()
            AverageBar()
            Spacer()
            HStack(alignment: .bottom) {
                if !model.following {
                    Button { model.recenter() } label: {
                        Label("رجّعني لموقعي", systemImage: "location.north.fill").font(.headline).padding(.horizontal, 18).frame(height: 48).background(Color.route, in: Capsule()).foregroundStyle(.white)
                    }
                }
                Spacer()
                RoundButton(icon: model.share.active ? "dot.radiowaves.left.and.right" : "person.2.wave.2", label: "شارك مكانك المباشر", tint: model.share.active ? .green : .primary) { sheet = .share }
                if prefs.hudButton { RoundButton(icon: "speedometer", label: "عرض على الزجاج") { model.hud = true } }
                RoundButton(icon: prefs.voice ? "speaker.wave.2.fill" : "speaker.slash.fill", label: prefs.voice ? "كتم الصوت" : "تشغيل الصوت") { prefs.voice.toggle() }
            }
            HStack(spacing: 14) {
                gauge
                if let l = model.snap?.limit, l.value > 0 {
                    VStack(spacing: 4) { LimitSign(value: l.value, exact: l.exact, size: 62); Text(l.exact ? "الحد" : "تقديري").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                VStack(spacing: 8) {
                    if prefs.radar, prefs.reportButton { Button { sheet = .report } label: { Label("بلّغ", systemImage: "exclamationmark.bubble.fill").font(.headline).frame(width: 104, height: 46) }.buttonStyle(.borderedProminent).tint(.orange) }
                    Button { model.stop() } label: { Text("إنهاء").font(.headline).frame(width: 104, height: 40) }.buttonStyle(.bordered).tint(.red)
                }
            }
            .padding(14).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        }
        .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 8)
    }

    private var gauge: some View {
        let v = model.shownKmh, top = Double(max(60, (model.snap?.limit.value ?? 0) + 40))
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
    static let kinds: [(Hazard.Kind, String)] = [(.camera, "رادار سرعة"), (.phone, "هاتف وحزام"), (.mobile, "رادار متنقل"), (.redlight, "كاميرا إشارة"), (.average, "متوسط سرعة"), (.tunnel, "كاميرا نفق"), (.likely, "مكان متنقل"), (.bump, "مطب"), (.hole, "حفرة"), (.school, "منطقة مدرسة"), (.black, "نقطة حوادث"), (.danger, "خطر ثاني")]

    var body: some View {
        VStack(spacing: 16) {
            Text("وش شفت؟").font(.title3.weight(.bold)).padding(.top, 22)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(Self.kinds, id: \.0) { k, n in
                    Button { model.report(k); dismiss() } label: {
                        VStack(spacing: 8) {
                            Image(systemName: k.symbol).font(.system(size: 26, weight: .bold)).foregroundStyle(k.isCamera ? .white : .black).frame(width: 58, height: 58)
                                .background(k.isCamera ? Color(red: 0.75, green: 0.18, blue: 0.2) : Color(red: 0.98, green: 0.78, blue: 0.18), in: RoundedRectangle(cornerRadius: 16))
                            Text(n).font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 106).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("ينحفظ بمكان سيارتك الحين واتجاهك. الرادار المتنقل يختفي بعد 4 ساعات، و«مكان متنقل» يبقى لأنه مكان يتكررون فيه. خل اللي جنبك يضغطه إذا انت تسوق.").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .environment(\.layoutDirection, .rightToLeft)
        .presentationDetents([.height(640), .large])
    }
}

/// بعد ما نمر على رادار: للحين موجود؟
struct StillThere: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let h = model.asking {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(h.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text("للحين موجود؟").font(.headline)
                }
                Spacer()
                Button { model.answer(true) } label: { Text("إي").font(.headline).frame(width: 58, height: 34) }.buttonStyle(.borderedProminent).tint(Color(red: 0.13, green: 0.5, blue: 0.3))
                Button { model.answer(false) } label: { Text("لا").font(.headline).frame(width: 58, height: 34) }.buttonStyle(.borderedProminent).tint(Color(red: 0.75, green: 0.18, blue: 0.2))
            }
            .padding(.horizontal, 16).frame(minHeight: 60).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        }
    }
}

/// متوسط سرعتك على طريق فيه كاميرات من نقطة إلى نقطة
struct AverageBar: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let a = model.average, let l = model.snap?.limit {
            HStack {
                Label("متوسط سرعتك", systemImage: "point.topleft.down.to.point.bottomright.curvepath").font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(a) كم/س").font(.headline).monospacedDigit().foregroundStyle(l.value > 0 && a > l.value ? .red : .primary)
            }
            .padding(.horizontal, 16).frame(height: 44).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        }
    }
}

/// عرض معكوس ينعكس على الزجاج الأمامي: الجوال نايم على الطبلون وراسه صوب الزجاج
struct HudView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("hudFlip") private var flip = true

    var body: some View {
        let v = model.shownKmh, s = model.snap
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 26) {
                if let m = s?.nextSpoken, model.phase == .navigating, s?.arrived != true {
                    VStack(spacing: 10) {
                        Image(systemName: m.symbol).font(.system(size: 96, weight: .heavy))
                        Text(Phrases.distance(s?.distanceToSpoken ?? 0)).font(.system(size: 52, weight: .heavy, design: .rounded)).monospacedDigit()
                        Text(m.text).font(.title.weight(.bold)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6)
                    }
                    .foregroundStyle(.cyan)
                }
                HStack(spacing: 28) {
                    VStack(spacing: 0) {
                        Text("\(v)").font(.system(size: 130, weight: .black, design: .rounded)).monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
                        Text("كم/س").font(.title3.weight(.bold))
                    }
                    .foregroundStyle(model.isOver ? .red : .green)
                    if let l = s?.limit, l.value > 0 { LimitSign(value: l.value, exact: l.exact, size: 92) }
                }
                if let h = model.shownHazard {
                    Label("\(h.hazard.name) \(Phrases.distance(h.distance))", systemImage: h.hazard.kind.symbol).font(.title.weight(.heavy)).minimumScaleFactor(0.6).lineLimit(1)
                        .foregroundStyle(h.hazard.isCamera ? .red : .yellow)
                }
            }
            .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            .scaleEffect(x: 1, y: flip ? -1 : 1)
        }
        .overlay(alignment: .bottom) {
            HStack {
                Button("إغلاق") { model.hud = false }.frame(minWidth: 90, minHeight: 48)
                Spacer()
                Button(flip ? "عرض عادي" : "اعكس") { flip.toggle() }.frame(minWidth: 90, minHeight: 48)
            }
            .font(.headline).foregroundStyle(.gray).padding(.horizontal, 24).padding(.bottom, 8)
        }
        .environment(\.layoutDirection, .rightToLeft)
        .statusBarHidden().persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
    }
}

/// إحصائيات السواقة
struct TripsView: View {
    @EnvironmentObject var saved: SavedPlaces
    @State private var confirm = false

    var body: some View {
        let month = saved.trips.filter { Calendar.current.isDate($0.date, equalTo: Date(), toGranularity: .month) }
        List {
            if saved.trips.isEmpty { Text("أول ما تخلص رحلة أو سواقة بيطلع ملخصها هني.").foregroundStyle(.secondary) }
            else {
                Section("هالشهر") {
                    LabeledContent("المسافة", value: Phrases.distance(month.reduce(0) { $0 + $1.meters }))
                    LabeledContent("وقت السواقة", value: Phrases.duration(month.reduce(0) { $0 + $1.seconds }))
                    LabeledContent("أعلى سرعة", value: "\(Int(month.map(\.top).max() ?? 0)) كم/س")
                    LabeledContent("رادارات مريت عليها", value: "\(month.reduce(0) { $0 + $1.cameras })")
                    LabeledContent("وقت فوق الحد", value: short(month.reduce(0) { $0 + $1.over }))
                }
                Section("الرحلات") {
                    ForEach(saved.trips) { t in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack { Text(t.to.isEmpty ? "سواقة حرة" : t.to).font(.headline).lineLimit(1); Spacer(); Text(t.date, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(.secondary) }
                            Text("\(Phrases.distance(t.meters)) · \(Phrases.duration(t.seconds)) · المتوسط \(Int(t.average)) · الأعلى \(Int(t.top))").font(.subheadline).foregroundStyle(.secondary)
                            if t.cameras > 0 || t.over >= 5 { Text("\(t.cameras) رادار · \(short(t.over)) فوق الحد").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    .onDelete { saved.trips.remove(atOffsets: $0) }
                }
                Button("مسح الكل", role: .destructive) { confirm = true }
            }
        }
        .navigationTitle("إحصائيات السواقة")
        .confirmationDialog("تمسح كل الرحلات؟", isPresented: $confirm, titleVisibility: .visible) { Button("امسح", role: .destructive) { saved.trips = [] } }
    }

    private func short(_ s: Double) -> String { s < 60 ? "\(Int(s)) ثانية" : Phrases.duration(s) }
}

/// كل إعدادات الرادار، كل ميزة لها زر
struct RadarSettings: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Prefs
    @EnvironmentObject var saved: SavedPlaces
    @State private var importing = false
    @State private var note: String?

    private func kind(_ k: Hazard.Kind, _ n: String) -> some View {
        Toggle(isOn: Binding(get: { !prefs.offKinds.contains(k.rawValue) }, set: { if $0 { prefs.offKinds.remove(k.rawValue) } else { prefs.offKinds.insert(k.rawValue) } })) { Label(n, systemImage: k.symbol) }
    }

    var body: some View {
        Form {
            Section {
                Toggle("تشغيل الرادارات والتنبيهات", isOn: $prefs.radar)
            } footer: { Text("إذا طفيته تصير الخريطة ملاحة بس، بدون أي رادار أو مطب.") }
            if prefs.radar {
                Section("شنو ننبهك عليه") {
                    ForEach(Hazard.Kind.allCases, id: \.self) { k in kind(k, k.name) }
                }
                Section {
                    Picker("مسافة التنبيه", selection: $prefs.alertRange) { Text("500 م").tag(0); Text("1 كم").tag(1); Text("1.5 كم").tag(2) }
                    Toggle("نغمة قبل الكلام", isOn: $prefs.tones)
                    Toggle("اهتزاز", isOn: $prefs.vibrate)
                    Picker("نبهني إذا زدت عن الحد", selection: $prefs.speedMargin) {
                        Text("مطفي").tag(-1); Text("مباشرة").tag(0); Text("بـ 5 كم/س").tag(5); Text("بـ 10 كم/س").tag(10); Text("بـ 20 كم/س").tag(20)
                    }
                } header: { Text("التنبيه") } footer: { Text("إذا كنت فوق السرعة تتغير النغمة.") }
                Section {
                    Toggle("سؤال «للحين موجود؟»", isOn: $prefs.askStill)
                    Toggle("متوسط السرعة بين نقطتين", isOn: $prefs.averageMeter)
                    Toggle("زر البلاغ", isOn: $prefs.reportButton)
                } header: { Text("أثناء السواقة") } footer: { Text("المتوسط يطلع على جسر جابر وطريق الفحيحيل وشارع التعاون وطريق المقوع.") }
                Section {
                    Button("استورد رادارات من ملف", systemImage: "square.and.arrow.down") { importing = true }
                    if !saved.imported.isEmpty { Button("احذف المستوردة (\(saved.imported.count))", role: .destructive) { saved.imported = [] } }
                    if !saved.dismissed.isEmpty { Button("رجّع اللي خفيتها (\(saved.dismissed.count))") { saved.dismissed = [] } }
                } header: { Text("رادارات زيادة") } footer: { Text("ملف CSV أو GPX فيه إحداثيات رادارات الكويت. الرادارات المسجلة بالتطبيق مو كلها، واللي عليها «بهالمنطقة» مكانها تقريبي.") }
            }
            Section {
                Picker("عداد السرعة", selection: $prefs.speedOffset) {
                    Text("السرعة الحقيقية").tag(0); Text("+2٪").tag(2); Text("+3٪").tag(3); Text("+4٪").tag(4); Text("+5٪").tag(5); Text("+7٪").tag(7)
                }
            } header: { Text("قياس السرعة") } footer: {
                Text("السرعة من الأقمار الصناعية مباشرة، دقتها تقريباً ±1 كم/س. عداد السيارة عادة يقرا أعلى من الحقيقي بشوي، فإذا تبي الرقم يطابق عدادك اختار الفرق. التنبيهات تحسب على الحقيقية لأن الرادار يقيس الحقيقية.")
            }
            Section("مميزات ثانية") {
                Toggle("لوحات السرعة على الخريطة", isOn: $prefs.limitSigns)
                Toggle("زر العرض على الزجاج", isOn: $prefs.hudButton)
                Toggle("شاشة القفل وكاربلاي", isOn: $prefs.liveActivity)
                if prefs.liveActivity { Toggle("ابدأ السواقة لما يتصل كاربلاي", isOn: $prefs.carAutoDrive) }
                Toggle("حفظ إحصائيات السواقة", isOn: $prefs.tripStats)
                if prefs.tripStats || !saved.trips.isEmpty { NavigationLink("إحصائيات السواقة") { TripsView() } }
            }
        }
        .navigationTitle("الرادارات والسرعة").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText, .xml, .data]) { r in
            guard case .success(let u) = r else { return }
            note = saved.importHazards(u, known: model.hazards).map { r in r.new + r.had == 0 ? "ما لقينا بالملف رادارات داخل الكويت." : r.new == 0 ? "كل الـ\(r.had) اللي بالملف موجودة بالتطبيق من قبل." : "انضاف \(r.new)" + (r.had > 0 ? "، و\(r.had) عندك من قبل." : ".") } ?? "ما قدرنا نقرا الملف."
        }
        .alert("استيراد", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) { Button("تمام") {} } message: { Text(note ?? "") }
    }
}
