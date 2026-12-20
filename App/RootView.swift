import DarbakCore
import SwiftUI

extension Color {
    static let route = Color(red: 0.12, green: 0.44, blue: 0.84)
    static let navy = Color(red: 0.06, green: 0.15, blue: 0.27)
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Prefs
    @Environment(\.colorScheme) private var scheme
    @State private var sheet: Sheet?

    enum Sheet: String, Identifiable {
        case search, origin, settings, steps, home, work
        var id: String { rawValue }
    }

    var body: some View {
        ZStack {
            MapContainer(controller: model.map).ignoresSafeArea()
            switch model.phase {
            case .browse: BrowseOverlay(sheet: $sheet)
            case .preview: PreviewOverlay(sheet: $sheet)
            case .navigating: NavOverlay()
            }
            if model.loading || model.busy {
                ProgressView(model.loading ? "نجهّز شوارع الكويت…" : "نحسب الطريق…")
                    .padding(.horizontal, 22).padding(.vertical, 16)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .search: SearchView(title: "وين تبي تروح؟") { model.select($0) }
            case .origin: SearchView(title: "من وين تبدأ؟", offersMyLocation: true) { model.setOrigin($0.kind == "me" ? nil : $0) }
            case .home: SearchView(title: "حدد مكان البيت") { model.saved.home = $0 }
            case .work: SearchView(title: "حدد مكان الدوام") { model.saved.work = $0 }
            case .settings: SettingsView(sheet: $sheet)
            case .steps: StepsView()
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
        .onAppear { model.map.setDark(scheme == .dark) }
        .onChange(of: scheme) { _, s in model.map.setDark(s == .dark) }
        .onChange(of: prefs.lineWidth) { _, w in model.map.apply(lineWidth: w, branches: prefs.showBranches) }
        .onChange(of: prefs.showBranches) { _, b in model.map.apply(lineWidth: prefs.lineWidth, branches: b) }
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
    @Binding var sheet: RootView.Sheet?

    var body: some View {
        VStack(spacing: 12) {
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
            Spacer()
            HStack { Spacer(); RoundButton(icon: "location.fill", label: "موقعي", tint: .route) { model.recenter() } }
            if let p = model.selected { PlaceCard(place: p) } else { shortcuts }
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 10)
    }

    private var shortcuts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("البيت", "house.fill", saved.home, .home)
                chip("الدوام", "briefcase.fill", saved.work, .work)
                ForEach(saved.favorites) { p in
                    Button { model.select(p) } label: { chipLabel(p.name, "star.fill") }.buttonStyle(.plain)
                }
            }
        }
    }

    private func chip(_ t: String, _ icon: String, _ p: Place?, _ setter: RootView.Sheet) -> some View {
        Button { if let p { model.select(p, remember: false) } else { sheet = setter } } label: {
            chipLabel(p == nil ? "أضف \(t)" : t, icon)
        }
        .buttonStyle(.plain)
    }

    private func chipLabel(_ t: String, _ icon: String) -> some View {
        Label(t, systemImage: icon).font(.subheadline.weight(.medium)).lineLimit(1)
            .padding(.horizontal, 14).frame(height: 44).background(.regularMaterial, in: Capsule())
    }
}

struct PlaceCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var saved: SavedPlaces
    let place: Place

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(place.name).font(.title3.weight(.semibold)).lineLimit(2)
                    Text(place.subtitle(from: model.location.coord)).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button { model.deselect() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("إغلاق")
            }
            HStack(spacing: 10) {
                Button { model.preview() } label: {
                    Label("الطريق", systemImage: "arrow.triangle.turn.up.right.diamond.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent).tint(.route)
                Button { saved.toggle(place) } label: {
                    Image(systemName: saved.isFavorite(place) ? "star.fill" : "star").font(.headline).frame(width: 40, height: 50)
                }
                .buttonStyle(.bordered).accessibilityLabel("المفضلة")
                Menu {
                    Button("خله البيت", systemImage: "house") { saved.home = place }
                    Button("خله الدوام", systemImage: "briefcase") { saved.work = place }
                    ShareLink("مشاركة الموقع", item: URL(string: "https://maps.apple.com/?ll=\(place.coord.lat),\(place.coord.lon)")!)
                } label: { Image(systemName: "ellipsis").font(.headline).frame(width: 40, height: 50) }
                    .buttonStyle(.bordered).accessibilityLabel("المزيد")
            }
        }
        .padding(16).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }
}

extension Place {
    static let icons: [String: String] = [
        "area": "map", "block": "square.grid.2x2", "street": "road.lanes", "mosque": "moon.stars", "fuel": "fuelpump", "hospital": "cross.case", "clinic": "stethoscope",
        "pharmacy": "pills", "restaurant": "fork.knife", "cafe": "cup.and.saucer", "school": "graduationcap", "university": "building.columns",
        "bank": "creditcard", "police": "shield", "parking": "parkingsign", "mall": "bag", "market": "cart", "coop": "basket", "car": "wrench.and.screwdriver",
        "shop": "storefront", "hotel": "bed.double", "park": "tree", "sport": "sportscourt", "beach": "beach.umbrella", "airport": "airplane",
        "fun": "ticket", "gov": "building.2", "pin": "mappin", "me": "location.fill",
    ]
    var icon: String { Self.icons[kind] ?? "mappin" }

    static let labels: [String: String] = ["university": "جامعة", "cafe": "كوفي", "fuel": "محطة بنزين", "clinic": "عيادة", "mall": "مجمع", "market": "بقالة وسوبرماركت", "coop": "جمعية تعاونية",
                                           "car": "سيارات", "police": "أمن وطوارئ", "sport": "رياضة", "beach": "شاطئ", "pin": ""]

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
    @Binding var sheet: RootView.Sheet?

    var body: some View {
        VStack {
            HStack {
                RoundButton(icon: "chevron.right", label: "رجوع") { model.cancelPreview() }
                Spacer()
            }
            Spacer()
            VStack(alignment: .leading, spacing: 14) {
                if let r = model.route {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(Phrases.duration(r.duration)).font(.system(size: 30, weight: .bold, design: .rounded))
                        Text(Phrases.distance(r.distance)).font(.title3).foregroundStyle(.secondary)
                        Spacer()
                        Text("بدون حساب الزحمة").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button { sheet = .origin } label: {
                    HStack {
                        Image(systemName: model.origin == nil ? "location.fill" : "circle.circle").foregroundStyle(Color.route)
                        Text("من: \(model.origin?.name ?? "موقعي")").lineLimit(1)
                        Spacer()
                        Text("تغيير").foregroundStyle(Color.route)
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                if let r = model.route {
                    Button { sheet = .steps } label: {
                        HStack {
                            Image(systemName: "arrow.triangle.branch").foregroundStyle(Color.route)
                            Text("\(r.maneuvers.filter { $0.isFork && !$0.silent }.count) مفارق لازم تنتبه لها").lineLimit(1)
                            Spacer()
                            Text("الخطوات").foregroundStyle(Color.route)
                        }
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    HStack(spacing: 10) {
                        if model.origin == nil {
                            Button { model.navigate(simulate: false) } label: {
                                Label("ابدأ", systemImage: "location.north.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                            }
                            .buttonStyle(.borderedProminent).tint(.route)
                            Button { model.navigate(simulate: true) } label: {
                                Label("جرّبه", systemImage: "play.fill").font(.headline).frame(minHeight: 50)
                            }
                            .buttonStyle(.bordered)
                        } else {
                            Button { model.navigate(simulate: true) } label: {
                                Label("جرّب المشوار", systemImage: "play.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                            }
                            .buttonStyle(.borderedProminent).tint(.route)
                        }
                    }
                }
            }
            .padding(18).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 10)
    }
}

struct StepsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(Array((model.route?.maneuvers ?? []).filter { !$0.silent }.enumerated()), id: \.offset) { _, m in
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
                    if m.isFork, let r = model.route {
                        JunctionView(maneuver: m, route: r, progress: m.at - 60).frame(height: 170).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(.vertical, 4)
            }
            .navigationTitle("الخطوات").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}
