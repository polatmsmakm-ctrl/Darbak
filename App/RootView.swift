import DarbakCore
import MapKit
import SwiftUI

extension Color {
    static var route: Color { Palette.ui(UserDefaults.standard.string(forKey: "routeColor") ?? "").map(Color.init(uiColor:)) ?? Color(red: 0.12, green: 0.44, blue: 0.84) }
    static let navy = Color(red: 0.06, green: 0.15, blue: 0.27)
}

enum Sheet: String, Identifiable {
    case search, origin, stop, settings, steps, home, work, saved, marks, satellite, traffic, along, report, radar, trips, depart, remind, practice, share
    var id: String { rawValue }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Prefs
    @EnvironmentObject var saved: SavedPlaces
    @Environment(\.colorScheme) private var scheme
    @State private var sheet: Sheet?
    @State private var radarKey = ""

    var body: some View {
        ZStack {
            MapContainer(controller: model.map).ignoresSafeArea()
            switch model.phase {
            case .browse: BrowseOverlay(sheet: $sheet)
            case .preview: PreviewOverlay(sheet: $sheet)
            case .navigating: NavOverlay(sheet: $sheet)
            case .driving: DriveOverlay(sheet: $sheet)
            }
            if model.loading || model.busy {
                ProgressView(model.loading ? "نجهّز شوارع الكويت…" : "نحسب الطريق…")
                    .padding(.horizontal, 22).padding(.vertical, 16)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
            if let t = model.toast {
                Label(t, systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).padding(.horizontal, 18).frame(minHeight: 44)
                    .background(.regularMaterial, in: Capsule()).transition(.opacity)
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .search: SearchView(title: "وين تبي تروح؟") { model.show(category: nil); model.select($0) }
            case .origin: SearchView(title: "من وين تبدأ؟", offersMyLocation: true) { model.setOrigin($0.kind == "me" ? nil : $0) }
            case .stop: SearchView(title: "أضف محطة بالنص") { model.addStop($0) }
            case .home: SearchView(title: "حدد مكان البيت") { saved.home = $0 }
            case .work: SearchView(title: "حدد مكان الدوام") { saved.work = $0 }
            case .settings: SettingsView(sheet: $sheet)
            case .steps: StepsView()
            case .saved: SavedView()
            case .marks: if let p = model.selected { SaveSheet(place: p) }
            case .satellite: AppleMapView(center: model.selected?.coord ?? model.map.center, pin: model.selected, style: 0)
            case .traffic: AppleMapView(center: model.selected?.coord ?? model.map.center, pin: model.selected, style: 1)
            case .along: AlongView()
            case .report: ReportView()
            case .radar: NavigationStack { RadarSettings() }.environment(\.layoutDirection, .rightToLeft)
            case .trips: NavigationStack { TripsView() }.environment(\.layoutDirection, .rightToLeft)
            case .depart: if let p = model.selected { DepartureView(place: p) }
            case .remind: if let p = model.selected { ReminderView(place: p) }
            case .practice: PracticeView()
            case .share: ShareLiveView(share: model.share)
            }
        }
        .alert("تنبيه", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("تمام", role: .cancel) {}
        } message: { Text(model.message ?? "") }
        #if targetEnvironment(simulator)
        .task {
            guard let s = ProcessInfo.processInfo.environment["DARBAK_SHEET"] else { return }
            try? await Task.sleep(for: .seconds(6))
            sheet = Sheet(rawValue: s)
        }
        #endif
        .onAppear { model.map.setDark(scheme == .dark); radarKey = prefs.radarKey }
        .onReceive(saved.objectWillChange) { _ in DispatchQueue.main.async { model.refreshSaved(); model.showHazards() } }
        .onChange(of: scheme) { _, s in model.map.setDark(s == .dark) }
        .onChange(of: prefs.lineWidth) { _, w in model.map.apply(lineWidth: w, branches: prefs.showBranches) }
        .onChange(of: prefs.showBranches) { _, b in model.map.apply(lineWidth: prefs.lineWidth, branches: b) }
        .onReceive(prefs.objectWillChange.debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)) { _ in
            let k = prefs.radarKey
            if k != radarKey { radarKey = k; model.radarSettingsChanged() }
        }
        .fullScreenCover(isPresented: $model.hud) { HudView().environmentObject(model) }
        .confirmationDialog(model.tappedHazard.map { $0.name + ($0.limit > 0 ? "، الحد \($0.limit)" : "") + ($0.approx == true ? "، المكان تقريبي" : "") } ?? "", isPresented: Binding(get: { model.tappedHazard != nil }, set: { if !$0 { model.tappedHazard = nil } }), titleVisibility: .visible) {
            if let h = model.tappedHazard {
                Button(model.isReport(h) ? "احذف بلاغي" : "مو موجود، اخفه", role: .destructive) { model.removeHazard(h) }
            }
        }
        .onChange(of: prefs.avoidHighways) { _, _ in if model.phase == .preview { model.preview() } }
    }
}

struct RoundButton: View {
    let icon: String, label: String
    var tint: Color = .primary
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 48, height: 48).background(.regularMaterial, in: Circle())
        }
        .accessibilityLabel(label)
    }
}

// MARK: الصفحة الرئيسية

struct BrowseOverlay: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var saved: SavedPlaces
    @Binding var sheet: Sheet?

    static let categories = [("restaurant", "مطاعم"), ("cafe", "كوفي"), ("fuel", "بنزين"), ("coop", "جمعيات"), ("mosque", "مساجد"), ("pharmacy", "صيدليات"), ("parking", "مواقف"),
                             ("hospital", "مستشفيات"), ("clinic", "عيادات"), ("mall", "مجمعات"), ("market", "بقالات"), ("bank", "بنوك"), ("car", "كراجات"), ("shop", "محلات"),
                             ("hotel", "فنادق"), ("park", "حدايق"), ("beach", "شواطئ"), ("sport", "رياضة"), ("gov", "حكومية"), ("police", "مخافر")]

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button { sheet = .search } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                        Text("دوّر مكان أو عنوان").foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 16).frame(height: 50)
                    .background(.regularMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                RoundButton(icon: "gearshape", label: "الإعدادات") { sheet = .settings }
            }
            .padding(.horizontal, 14)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.categories, id: \.0) { k, name in
                        let on = model.category == k
                        Button { model.show(category: on ? nil : k) } label: {
                            Label(name, systemImage: on ? "xmark" : (Place.icons[k] ?? "mappin")).font(.subheadline.weight(.medium)).foregroundStyle(on ? .white : .primary)
                                .padding(.horizontal, 13).frame(height: 40).background(on ? AnyShapeStyle(Color.route) : AnyShapeStyle(.regularMaterial), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
            }
            if let v = model.update {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.app.fill").font(.title2).foregroundStyle(Color.route)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("نسخة جديدة \(v) جاهزة").font(.subheadline.weight(.semibold))
                        Text("نزّلها وركّبها بـSideloadly").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Link("تنزيل", destination: Updates.ipa).font(.subheadline.weight(.semibold))
                    Button { model.update = nil } label: { Image(systemName: "xmark").frame(width: 30, height: 36) }.buttonStyle(.plain).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14).padding(.vertical, 8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)).padding(.horizontal, 14)
            }
            Spacer()
            HStack(alignment: .bottom) {
                if model.category != nil, model.selected == nil {
                    Button { model.searchHere() } label: {
                        Label("دوّر هني", systemImage: "arrow.clockwise").font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 44).background(.regularMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                VStack(spacing: 10) {
                    Menu {
                        Button("قمر صناعي", systemImage: "globe.asia.australia") { sheet = .satellite }
                        Button("الزحمة الحين", systemImage: "car.2") { sheet = .traffic }
                    } label: {
                        Image(systemName: "square.3.layers.3d").font(.system(size: 18, weight: .semibold)).foregroundStyle(Color.primary).frame(width: 48, height: 48).background(.regularMaterial, in: Circle())
                    }
                    .accessibilityLabel("طبقات الخريطة")
                    RoundButton(icon: "location.fill", label: "موقعي", tint: .route) { model.recenter() }
                    if model.selected == nil, model.category == nil {
                        Button { model.startDriving() } label: {
                            VStack(spacing: 1) { Image(systemName: "gauge.with.needle.fill").font(.system(size: 19, weight: .semibold)); Text("سواقة").font(.system(size: 11, weight: .semibold)) }
                                .foregroundStyle(.white).frame(width: 56, height: 56).background(Color.route, in: Circle())
                        }
                        .accessibilityLabel("وضع السواقة: رادارات وسرعة بدون وجهة")
                    }
                }
            }
            .padding(.horizontal, 14)
            if let p = model.selected { PlaceCard(place: p, sheet: $sheet).padding(.horizontal, 14) }
            else if model.category != nil { categoryList }
            else { shortcuts }
        }
        .padding(.top, 6).padding(.bottom, 10)
    }

    private var categoryList: some View {
        let all = model.categoryPlaces
        let list = model.openOnly ? all.filter { $0.openStatus?.open == true } : all
        return ScrollView {
            LazyVStack(spacing: 0) {
                Toggle(isOn: $model.openOnly) { Label("المفتوح الحين بس", systemImage: "clock") }
                    .font(.subheadline.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 8)
                if model.openOnly, list.isEmpty {
                    Text(all.contains { $0.openStatus != nil } ? "كلها مسكّرة الحين." : "ما عندنا أوقات دوام لهالأماكن.").font(.subheadline).foregroundStyle(.secondary).padding(16)
                }
                ForEach(list) { p in
                    Button { model.select(p) } label: { PlaceRow(place: p, from: model.location.coord ?? model.map.center).padding(.horizontal, 16).padding(.vertical, 6) }.buttonStyle(.plain)
                    Divider().padding(.leading, 58)
                }
            }
        }
        .frame(height: 220).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20)).padding(.horizontal, 14)
    }

    private var shortcuts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { sheet = .saved } label: {
                    Label("أماكني", systemImage: "heart.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 16).frame(height: 44)
                        .background(Mark.defaults[0].tint, in: Capsule())
                }
                .buttonStyle(.plain)
                chip("البيت", "house.fill", saved.home, .home)
                chip("الدوام", "briefcase.fill", saved.work, .work)
                if saved.car != nil { Button { model.showCar() } label: { chipLabel("سيارتي", "car.fill") }.buttonStyle(.plain) }
                Button { model.parkHere() } label: { chipLabel(saved.car == nil ? "صفّطت هني" : "صفّطت هني الحين", "parkingsign") }.buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
        }
    }

    private func chip(_ t: String, _ icon: String, _ p: Place?, _ setter: Sheet) -> some View {
        Button { if let p { model.select(p, remember: false) } else { sheet = setter } } label: { chipLabel(p == nil ? "أضف \(t)" : t, icon) }.buttonStyle(.plain)
    }

    private func chipLabel(_ t: String, _ icon: String) -> some View {
        Label(t, systemImage: icon).font(.subheadline.weight(.medium)).lineLimit(1)
            .padding(.horizontal, 14).frame(height: 44).background(.regularMaterial, in: Capsule())
    }
}

struct PlaceRow: View {
    let place: Place
    let from: Coord?
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: place.icon).foregroundStyle(Color.route).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name).lineLimit(1)
                Text(place.subtitle(from: from)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let s = place.openStatus { Text(s.open ? "مفتوح" : "مسكّر").font(.caption.weight(.semibold)).foregroundStyle(s.open ? .green : .red) }
        }
        .contentShape(Rectangle()).frame(minHeight: 44)
    }
}

struct PlaceCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var saved: SavedPlaces
    @Environment(\.openURL) private var openURL
    let place: Place
    @Binding var sheet: Sheet?

    var body: some View {
        let item = saved.item(for: place)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item?.title ?? place.name).font(.title3.weight(.semibold)).lineLimit(2)
                    Text(place.subtitle(from: model.location.coord)).font(.subheadline).foregroundStyle(.secondary)
                    if let s = place.openStatus { Text(s.text).font(.subheadline.weight(.medium)).foregroundStyle(s.open ? .green : .red) }
                    if place.kind == "car_spot", let c = saved.car { Text("من \(c.date.formatted(.relative(presentation: .named)))").font(.subheadline).foregroundStyle(.secondary) }
                    if let n = item?.note, !n.isEmpty { Label(n, systemImage: "note.text").font(.subheadline).lineLimit(2) }
                }
                Spacer()
                if place.kind != "car_spot" {
                    let on = saved.has(place, Mark.heart)
                    Button { saved.toggle(Mark.heart, place); UIImpactFeedbackGenerator(style: .light).impactOccurred() } label: {
                        Image(systemName: on ? "heart.fill" : "heart").font(.title2).foregroundStyle(on ? Mark.defaults[0].tint : .primary).frame(width: 44, height: 44)
                            .symbolEffect(.bounce, value: on)
                    }
                    .buttonStyle(.plain).accessibilityLabel(on ? "شيل القلب" : "حط قلب")
                }
                Button { model.deselect() } label: { Image(systemName: "xmark").frame(width: 40, height: 44) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("إغلاق")
            }
            if let m = item?.marks, !m.isEmpty {
                HStack(spacing: 6) {
                    ForEach(m.compactMap(saved.mark)) { k in
                        Label(k.name, systemImage: k.icon).font(.caption.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 10).frame(height: 26).background(k.tint, in: Capsule())
                    }
                }
            }
            HStack(spacing: 8) {
                Button { model.preview() } label: {
                    Label("الطريق", systemImage: "arrow.triangle.turn.up.right.diamond.fill").font(.headline).lineLimit(1).frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.borderedProminent).tint(.route)
                if place.kind == "car_spot" {
                    Button { open("https://maps.apple.com/?daddr=\(ll)&dirflg=w") } label: { Image(systemName: "figure.walk").font(.headline).frame(width: 34, height: 46) }
                        .buttonStyle(.bordered).accessibilityLabel("مشي")
                    Button(role: .destructive) { saved.car = nil; model.deselect() } label: { Image(systemName: "trash").font(.headline).frame(width: 34, height: 46) }
                        .buttonStyle(.bordered).accessibilityLabel("احذف مكان السيارة")
                } else {
                    Button { sheet = .marks } label: { Label("علامات", systemImage: "tag").font(.subheadline.weight(.semibold)).lineLimit(1).frame(minHeight: 46) }.buttonStyle(.bordered)
                    if let p = place.phone {
                        Button { open("tel:\(p)") } label: { Image(systemName: "phone.fill").font(.headline).frame(width: 30, height: 46) }.buttonStyle(.bordered).accessibilityLabel("اتصال")
                    }
                    more
                }
            }
        }
        .padding(16).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var ll: String { String(format: "%.6f,%.6f", place.coord.lat, place.coord.lon) }
    private func open(_ s: String) { if let u = URL(string: s) { openURL(u) } }

    private var more: some View {
        Menu {
            if let l = place.link { Button("الموقع أو الحساب", systemImage: "safari") { open(l) } }
            Button("صور وتقييمات بقوقل", systemImage: "star.bubble") {
                let q = place.kind == "pin" ? ll : "\(place.name) \(place.area.isEmpty ? "الكويت" : place.area)"
                open("https://www.google.com/maps/search/?api=1&query=" + (q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ll))
            }
            Button("صورة الشارع بقوقل", systemImage: "binoculars") { open("https://www.google.com/maps/@?api=1&map_action=pano&viewpoint=\(ll)") }
            Menu("بلّغ هني عن…", systemImage: "exclamationmark.bubble") {
                ForEach(ReportView.kinds, id: \.0) { k, n in Button(n, systemImage: k.symbol) { model.report(k, at: place.coord) } }
            }
            Button("شوفه من القمر الصناعي", systemImage: "globe.asia.australia") { sheet = .satellite }
            ShareLink("مشاركة الموقع", item: URL(string: "https://maps.apple.com/?ll=\(ll)")!)
            Divider()
            Button("متى أطلع؟", systemImage: "alarm") { sheet = .depart }
            Button("ذكّرني لما أقرب", systemImage: "bell.badge") { sheet = .remind }
            Divider()
            Button("خله البيت", systemImage: "house") { saved.home = place }
            Button("خله الدوام", systemImage: "briefcase") { saved.work = place }
        } label: { Image(systemName: "ellipsis").font(.headline).frame(width: 30, height: 46) }
            .buttonStyle(.bordered).accessibilityLabel("المزيد")
    }
}

extension Place {
    static let icons: [String: String] = [
        "area": "map", "block": "square.grid.2x2", "street": "road.lanes", "mosque": "moon.stars", "fuel": "fuelpump", "hospital": "cross.case", "clinic": "stethoscope",
        "pharmacy": "pills", "restaurant": "fork.knife", "cafe": "cup.and.saucer", "school": "graduationcap", "university": "building.columns",
        "bank": "creditcard", "police": "shield", "parking": "parkingsign", "mall": "bag", "market": "cart", "coop": "basket", "car": "wrench.and.screwdriver",
        "shop": "storefront", "hotel": "bed.double", "park": "tree", "sport": "sportscourt", "beach": "beach.umbrella", "airport": "airplane",
        "fun": "ticket", "gov": "building.2", "pin": "mappin", "me": "location.fill", "car_spot": "car.fill",
    ]
    var icon: String { Self.icons[kind] ?? "mappin" }

    static let labels: [String: String] = ["university": "جامعة", "cafe": "كوفي", "fuel": "محطة بنزين", "clinic": "عيادة", "mall": "مجمع", "market": "بقالة وسوبرماركت", "coop": "جمعية تعاونية",
                                           "car": "سيارات", "police": "أمن وطوارئ", "sport": "رياضة", "beach": "شاطئ", "pin": "", "car_spot": "هني صفّطت"]

    var openStatus: (open: Bool, text: String)? { hours.flatMap(OpeningHours.init)?.status() }

    func subtitle(from c: Coord?) -> String {
        var s = [Self.labels[kind] ?? PlaceIndex.kindNames[kind] ?? "", area].filter { !$0.isEmpty }
        if kind == "pin" { s = [String(format: "%.5f, %.5f", coord.lat, coord.lon)] }
        if let c, Geo.distance(c, coord) < 250_000 { s.append(Phrases.distance(Geo.distance(c, coord))) }
        return s.joined(separator: " · ")
    }
}

// MARK: معاينة الطريق

struct PreviewOverlay: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Prefs
    @Binding var sheet: Sheet?

    var body: some View {
        VStack {
            HStack {
                RoundButton(icon: "chevron.right", label: "رجوع") { model.cancelPreview() }
                Spacer()
            }
            Spacer()
            VStack(alignment: .leading, spacing: 10) {
                if model.choices.count > 1 { choiceCards } else if !model.legs.isEmpty { summary }
                if let t = model.trafficTime {
                    Label("مع الزحمة حسب خرائط أبل: \(Phrases.duration(t))", systemImage: "car.2.fill").font(.subheadline.weight(.medium))
                        .foregroundStyle(t > model.totalDuration * 1.35 ? .red : .secondary)
                }
                VStack(spacing: 0) {
                    line(model.origin == nil ? "location.fill" : "circle.circle", "من: \(model.origin?.name ?? "موقعي")", "تغيير") { sheet = .origin }
                    ForEach(Array(model.stops.enumerated()), id: \.offset) { i, p in
                        line("\(i + 1).circle.fill", p.name, "حذف") { model.removeStop(i) }
                    }
                    line("plus.circle", "محطة بالنص", "إضافة") { sheet = .stop }
                    if !model.legs.isEmpty {
                        line("arrow.triangle.branch", model.totalForks == 0 ? "بدون مفارق تلخبط" : "\(model.totalForks) مفارق لازم تنتبه لها", "الخطوات") { sheet = .steps }
                        if model.totalForks > 0 { line("binoculars", "شوف المفارق قبل لا تطلع", "تدرّب") { sheet = .practice } }
                    }
                }
                if !model.legs.isEmpty {
                    HStack(spacing: 8) {
                        if model.origin == nil {
                            Button { model.navigate(simulate: false) } label: { Label("ابدأ", systemImage: "location.north.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 46) }
                                .buttonStyle(.borderedProminent).tint(.route)
                            Button { model.navigate(simulate: true) } label: { Label("جرّبه", systemImage: "play.fill").font(.headline).frame(minHeight: 46) }.buttonStyle(.bordered)
                        } else {
                            Button { model.navigate(simulate: true) } label: { Label("جرّب المشوار", systemImage: "play.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 46) }
                                .buttonStyle(.borderedProminent).tint(.route)
                        }
                        Menu {
                            Button("على الطريق: بنزين، كوفي…", systemImage: "fuelpump") { sheet = .along }
                            Toggle("تجنّب الطرق السريعة", isOn: $prefs.avoidHighways)
                        } label: { Image(systemName: "slider.horizontal.3").font(.headline).frame(width: 30, height: 46) }
                            .buttonStyle(.bordered).accessibilityLabel("خيارات الطريق")
                    }
                }
            }
            .padding(16).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 10)
    }

    private var summary: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(Phrases.duration(model.totalDuration)).font(.system(size: 28, weight: .bold, design: .rounded))
            Text(Phrases.distance(model.totalDistance)).font(.title3).foregroundStyle(.secondary)
            Spacer()
            Text("بدون حساب الزحمة").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var choiceCards: some View {
        HStack(spacing: 8) {
            ForEach(model.choices) { c in
                let on = c.id == model.choice
                Button { model.choose(c.id) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title(c)).font(.caption.weight(.bold)).foregroundStyle(c.tag == .easiest ? .green : .secondary)
                        Text(Phrases.duration(c.route.duration)).font(.system(size: 19, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
                        Text(Phrases.distance(c.route.distance)).font(.caption).foregroundStyle(.secondary)
                        Label(c.forks == 0 ? "بدون مفارق" : "\(c.forks) مفارق", systemImage: "arrow.triangle.branch").font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                        Text(c.via).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(on ? Color.route.opacity(0.14) : Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(on ? Color.route : .clear, lineWidth: 2))
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func title(_ c: RouteChoice) -> String {
        switch c.tag {
        case .fastest: return "الأسرع"
        case .easiest: return "الأسهل"
        case .other: return "بديل"
        }
    }

    private func line(_ icon: String, _ t: String, _ action: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack {
                Image(systemName: icon).foregroundStyle(Color.route).frame(width: 24)
                Text(t).lineLimit(1)
                Spacer()
                Text(action).foregroundStyle(Color.route)
            }
            .frame(minHeight: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct StepsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(model.legs.enumerated()), id: \.offset) { k, r in
                    Section(model.legs.count > 1 ? "إلى \(k < model.stops.count ? model.stops[k].name : model.selected?.name ?? "")" : "") {
                        ForEach(Array(r.maneuvers.filter { !$0.silent }.enumerated()), id: \.offset) { _, m in row(m, r) }
                    }
                }
            }
            .navigationTitle("الخطوات").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func row(_ m: Maneuver, _ r: Route) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(systemName: m.symbol).font(.title2.weight(.semibold)).foregroundStyle(Color.route).frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.text + (m.climbsBridge ? " واصعد الجسر" : "")).font(.headline)
                    if !m.detail.isEmpty { Text(m.detail).font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer()
                Text(Phrases.distance(m.at)).font(.subheadline).foregroundStyle(.secondary)
            }
            if m.isFork { JunctionView(maneuver: m, route: r, progress: m.at - 60).frame(height: 170).clipShape(RoundedRectangle(cornerRadius: 12)) }
        }
        .padding(.vertical, 4)
    }
}

// MARK: على الطريق

struct AlongView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var kind = "fuel"
    private let kinds = [("fuel", "بنزين"), ("cafe", "كوفي"), ("restaurant", "مطاعم"), ("mosque", "مساجد"), ("coop", "جمعيات"), ("market", "بقالات"), ("pharmacy", "صيدليات"), ("bank", "بنوك")]

    var body: some View {
        let list = model.along(kind: kind)
        NavigationStack {
            List {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(kinds, id: \.0) { k, n in
                            Button { kind = k } label: {
                                Label(n, systemImage: Place.icons[k] ?? "mappin").font(.subheadline.weight(.medium)).foregroundStyle(kind == k ? .white : .primary).padding(.horizontal, 13).frame(height: 44)
                                    .background(kind == k ? Color.route : Color.secondary.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                ForEach(list, id: \.place.id) { x in
                    Button { dismiss(); model.addStop(x.place) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(x.place.name).lineLimit(1)
                                Text("بعد \(Phrases.distance(x.at - (model.snap?.progress ?? 0)))" + (x.off > 120 ? " · يبعد \(Phrases.distance(x.off)) عن الطريق" : "")).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let s = x.place.openStatus { Text(s.open ? "مفتوح" : "مسكّر").font(.caption.weight(.semibold)).foregroundStyle(s.open ? .green : .red) }
                            Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(Color.route)
                        }
                        .contentShape(Rectangle()).frame(minHeight: 48)
                    }
                    .buttonStyle(.plain)
                }
                if list.isEmpty { Text("ما لقينا شي من هالنوع على باقي الطريق.").foregroundStyle(.secondary).padding(.vertical, 8) }
            }
            .listStyle(.plain)
            .navigationTitle("على الطريق").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .presentationDetents([.medium, .large])
    }
}

// MARK: القمر الصناعي والزحمة (من خرائط أبل)

struct AppleMapView: View {
    @Environment(\.dismiss) private var dismiss
    let center: Coord
    let pin: Place?
    @State var style: Int

    var body: some View {
        NavigationStack {
            Map(initialPosition: .region(MKCoordinateRegion(center: center.cl, latitudinalMeters: style == 0 ? 700 : 9000, longitudinalMeters: style == 0 ? 700 : 9000))) {
                if let pin { Marker(pin.name, coordinate: pin.coord.cl) }
                UserAnnotation()
            }
            .mapStyle(style == 0 ? .hybrid(elevation: .flat, pointsOfInterest: .excludingAll) : .standard(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: true))
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Picker("العرض", selection: $style) { Text("قمر صناعي").tag(0); Text("الزحمة").tag(1) }.pickerStyle(.segmented)
                    Text("من خرائط أبل، وتحتاج نت").font(.caption).foregroundStyle(.secondary)
                }
                .padding(14).background(.regularMaterial)
            }
            .navigationTitle(pin?.name ?? "الكويت").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}
