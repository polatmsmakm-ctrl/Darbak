import DarbakCore
import SwiftUI

struct SearchView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var saved: SavedPlaces
    @Environment(\.dismiss) private var dismiss
    let title: String
    var offersMyLocation = false
    let onPick: (Place) -> Void

    @State private var query = ""
    @State private var results: [Place] = []
    @State private var searched = false
    @FocusState private var focused: Bool

    private var near: Coord { model.location.coord.flatMap { model.inKuwait($0) ? $0 : nil } ?? model.map.center }

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty && results.isEmpty {
                    if offersMyLocation {
                        Button { pick(Place(name: "موقعي", kind: "me", coord: near)) } label: { Label("موقعي الحالي", systemImage: "location.fill") }
                    }
                    let quick = [saved.home, saved.work].compactMap { $0 }
                    if !quick.isEmpty || !saved.items.isEmpty {
                        Section("أماكني") {
                            ForEach(quick) { row($0) }
                            ForEach(saved.items.prefix(6)) { mine($0) }
                        }
                    }
                    if !saved.recents.isEmpty {
                        Section("آخر بحث") {
                            ForEach(saved.recents) { row($0) }.onDelete { saved.recents.remove(atOffsets: $0) }
                        }
                    }
                } else {
                    let own = saved.search(query)
                    if !own.isEmpty { Section("من أماكني") { ForEach(own) { mine($0) } } }
                    ForEach(results) { row($0) }
                    if searched && results.isEmpty && own.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("ما لقينا «\(query)»").font(.headline)
                            Text("جرّب اسم ثاني، أو اكتب المنطقة والقطعة والشارع، مثل: الجابرية ق7 ش3. وتقدر تضغط مطوّل على الخريطة وتحدد المكان.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
            .listStyle(.plain)
            .safeAreaInset(edge: .top) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("مكان، أو مثل: الجابرية ق7 ش3", text: $query).focused($focused).submitLabel(.search).autocorrectionDisabled()
                        .onSubmit { if let f = results.first { pick(f) } }
                    if !query.isEmpty || !results.isEmpty {
                        Button { query = ""; results = [] } label: { Image(systemName: "xmark.circle.fill").frame(width: 32, height: 32) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("مسح")
                    }
                }
                .padding(.horizontal, 14).frame(height: 48).background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 14).padding(.vertical, 8).background(.bar)
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } } }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear {
            focused = true
            #if targetEnvironment(simulator)
            query = ProcessInfo.processInfo.environment["DARBAK_QUERY"] ?? ""
            #endif
        }
        .task(id: query) {
            searched = false
            guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { results = []; return }
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled, let ix = model.index else { return }
            let q = query, n = near
            let r = await Task.detached(priority: .userInitiated) { ix.search(q, near: n) }.value
            guard !Task.isCancelled else { return }
            results = r
            searched = true
        }
    }

    private func pick(_ p: Place) {
        dismiss()
        onPick(p)
    }

    private func mine(_ x: SavedItem) -> some View {
        Button { pick(x.place) } label: {
            HStack(spacing: 14) {
                MarkBadge(mark: x.marks.first.flatMap(saved.mark) ?? Mark.defaults[1], size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(x.title).lineLimit(1)
                    Text(x.place.subtitle(from: near)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle()).frame(minHeight: 44)
        }
        .buttonStyle(.plain)
    }

    private func row(_ p: Place) -> some View {
        Button { pick(p) } label: {
            PlaceRow(place: p, from: near)
        }
        .buttonStyle(.plain)
    }
}

struct SettingsView: View {
    @EnvironmentObject var prefs: Prefs
    @EnvironmentObject var saved: SavedPlaces
    @Environment(\.dismiss) private var dismiss
    @Binding var sheet: Sheet?

    var body: some View {
        NavigationStack {
            Form {
                Section("خط المسار") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("عرض الخط")
                        HStack {
                            Text("نحيل").font(.caption)
                            Slider(value: $prefs.lineWidth, in: 2...14, step: 1).accessibilityLabel("عرض الخط")
                            Text("عريض").font(.caption)
                        }
                        Capsule().fill(Color.route).frame(height: prefs.lineWidth).frame(height: 16)
                    }
                    Toggle("إظهار التفرعات الثانية", isOn: $prefs.showBranches)
                }
                Section("عند المفارق") {
                    Toggle("رسم مكبّر للمفرق", isOn: $prefs.junctionCard)
                    Toggle("تقريب الخريطة تلقائياً", isOn: $prefs.autoZoom)
                    Toggle("التنبيه الصوتي", isOn: $prefs.voice)
                }
                Section {
                    Toggle("اختر الطريق الأسهل تلقائياً", isOn: $prefs.preferEasy)
                    Toggle("تجنّب الطرق السريعة", isOn: $prefs.avoidHighways)
                } header: { Text("الطريق") } footer: { Text("الأسهل يعني أقل مفارق ومخارج حتى لو زاد الوقت شوي.") }
                Section {
                    Toggle("تنبيه الرادارات", isOn: $prefs.cameras)
                    Toggle("تنبيه المطبات والحفر", isOn: $prefs.bumps)
                    Toggle("لوحات السرعة على الخريطة", isOn: $prefs.limitSigns)
                    Picker("نبهني إذا زدت عن الحد", selection: $prefs.speedMargin) {
                        Text("مطفي").tag(-1); Text("مباشرة").tag(0); Text("بـ 5 كم/س").tag(5); Text("بـ 10 كم/س").tag(10); Text("بـ 20 كم/س").tag(20)
                    }
                    if !saved.dismissed.isEmpty { Button("رجّع الرادارات اللي خفيتها (\(saved.dismissed.count))") { saved.dismissed = [] } }
                } header: { Text("الرادارات والسرعة") } footer: { Text("الرادارات المسجلة قليلة ومو كلها. إذا مريت على رادار أو مطب ناقص اضغط «بلّغ» وبينبهك عليه المرة الجاية. حد السرعة اللي عليه ≈ تقديري، فاتبع اللوحات.") }
                Section("شكل الخريطة") {
                    Picker("المظهر", selection: $prefs.theme) { Text("تلقائي").tag(0); Text("نهاري").tag(1); Text("ليلي").tag(2) }.pickerStyle(.segmented)
                }
                Section("أماكني") {
                    place("البيت", saved.home, .home) { saved.home = nil }
                    place("الدوام", saved.work, .work) { saved.work = nil }
                }
                Section {
                    Text("الشوارع والأماكن من OpenStreetMap ومساهميه (ODbL)، ومحلات إضافية من Overture Maps Foundation: ميتا ومايكروسوفت (CDLA-Permissive-2.0) وFoursquare (Apache 2.0)، بعد تنظيفها ودمجها. تصميم بيانات الخريطة © OpenMapTiles. وفروع الشركات من All The Places (CC0). الخريطة والبحث والمسارات كلها داخل جهازك وتشتغل بدون نت. القمر الصناعي ووقت الزحمة بس يجون من خرائط أبل ويحتاجون نت.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("اتبع اللوحات والطريق قدامك دايماً، لأن بيانات الخريطة ممكن تكون قديمة ببعض الأماكن، وبعض المحلات ممكن تكون سكّرت أو انتقلت.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("الإعدادات").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func place(_ t: String, _ p: Place?, _ s: Sheet, clear: @escaping () -> Void) -> some View {
        HStack {
            Text(t)
            Spacer()
            Text(p?.name ?? "غير محدد").foregroundStyle(.secondary).lineLimit(1)
            Button(p == nil ? "تحديد" : "تغيير") { sheet = s }.buttonStyle(.borderless)
        }
        .swipeActions { if p != nil { Button("حذف", role: .destructive, action: clear) } }
    }
}
