import DarbakCore
import SwiftUI

/// علامة يميّز فيها المستخدم أماكنه: قلب، نجمة، أو أي علامة يسويها
struct Mark: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var icon: String
    var color: Int

    static let heart = "heart"
    static let palette: [UIColor] = [
        UIColor(red: 0.89, green: 0.20, blue: 0.29, alpha: 1), UIColor(red: 0.91, green: 0.58, blue: 0.08, alpha: 1), UIColor(red: 0.16, green: 0.60, blue: 0.35, alpha: 1),
        UIColor(red: 0.12, green: 0.44, blue: 0.84, alpha: 1), UIColor(red: 0.50, green: 0.31, blue: 0.77, alpha: 1), UIColor(red: 0.84, green: 0.31, blue: 0.60, alpha: 1),
        UIColor(red: 0.55, green: 0.38, blue: 0.22, alpha: 1), UIColor(red: 0.29, green: 0.33, blue: 0.39, alpha: 1),
    ]
    static let paletteNames = ["أحمر", "برتقالي", "أخضر", "أزرق", "بنفسجي", "وردي", "بني", "رمادي"]
    static let icons = ["heart.fill", "star.fill", "flag.fill", "bookmark.fill", "tent.fill", "cup.and.saucer.fill", "fork.knife", "bag.fill", "cart.fill", "person.2.fill", "house.fill",
                        "briefcase.fill", "graduationcap.fill", "book.fill", "cross.case.fill", "pills.fill", "car.fill", "fuelpump.fill", "wrench.fill", "airplane", "beach.umbrella.fill",
                        "fish.fill", "leaf.fill", "pawprint.fill", "soccerball", "dumbbell.fill", "gamecontroller.fill", "camera.fill", "gift.fill", "birthday.cake.fill", "moon.stars.fill",
                        "exclamationmark.triangle.fill", "key.fill", "creditcard.fill", "scissors", "bolt.fill"]
    static let defaults = [
        Mark(id: heart, name: "أحبها", icon: "heart.fill", color: 0), Mark(id: "star", name: "مفضلة", icon: "star.fill", color: 1),
        Mark(id: "flag", name: "أبي أزورها", icon: "flag.fill", color: 2), Mark(id: "camp", name: "بر ومخيمات", icon: "tent.fill", color: 6),
        Mark(id: "coffee", name: "كوفيهات", icon: "cup.and.saucer.fill", color: 6), Mark(id: "food", name: "مطاعم", icon: "fork.knife", color: 1),
        Mark(id: "people", name: "أهل وربع", icon: "person.2.fill", color: 4), Mark(id: "work", name: "شغل", icon: "briefcase.fill", color: 3),
    ]
    var uiColor: UIColor { Self.palette[min(max(0, color), Self.palette.count - 1)] }
    var tint: Color { Color(uiColor: uiColor) }
}

struct SavedItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var place: Place
    var title: String
    var note = ""
    var marks: [String]
    var date = Date()
}

/// رحلة سابقة للإحصائيات
struct Trip: Codable, Identifiable {
    var id = UUID()
    var date: Date, to: String
    var meters = 0.0, seconds = 0.0, top = 0.0
    /// ثواني فوق الحد المسجل
    var over = 0.0
    var cameras = 0
    var average: Double { seconds > 0 ? meters / seconds * 3.6 : 0 }
}

struct ParkedCar: Codable { var coord: Coord; var date: Date; var area: String }

/// الأماكن المحفوظة والبيت والدوام وآخر البحث
@MainActor
final class SavedPlaces: ObservableObject {
    @Published var home: Place? { didSet { save(home, "home") } }
    @Published var work: Place? { didSet { save(work, "work") } }
    @Published var car: ParkedCar? { didSet { save(car, "car") } }
    @Published var recents: [Place] { didSet { save(recents, "recents") } }
    @Published private(set) var items: [SavedItem] { didSet { save(items, "items") } }
    @Published private(set) var marks: [Mark] { didSet { save(marks, "marks") } }
    /// بلاغات المستخدم: رادار، مطب، حفرة
    @Published var reports: [Hazard] { didSet { save(reports, "reports") } }
    /// رادارات من الخريطة قال المستخدم إنها مو موجودة
    @Published var dismissed: Set<String> { didSet { save(Array(dismissed), "dismissed") } }
    /// رادارات من ملف جابه المستخدم
    @Published var imported: [Hazard] { didSet { save(imported, "imported") } }
    @Published var trips: [Trip] { didSet { save(trips, "trips") } }
    /// علامات مخفية عن الخريطة
    @Published var hidden: Set<String> { didSet { save(Array(hidden), "hidden") } }

    init() {
        home = Self.load("home"); work = Self.load("work"); car = Self.load("car")
        recents = Self.load("recents") ?? []
        marks = Self.load("marks") ?? Mark.defaults
        reports = (Self.load("reports") ?? [Hazard]()).filter { !$0.expired() }
        imported = Self.load("imported") ?? []
        trips = Self.load("trips") ?? []
        dismissed = Set(Self.load("dismissed") ?? [String]())
        hidden = Set(Self.load("hidden") ?? [String]())
        if let saved: [SavedItem] = Self.load("items") { items = saved }
        else { items = (Self.load("favorites") ?? [Place]()).map { SavedItem(place: $0, title: $0.name, marks: ["star"]) } }  // من النسخة الأولى
    }

    private func save<T: Encodable>(_ v: T?, _ k: String) {
        guard let v, let data = try? JSONEncoder().encode(v) else { UserDefaults.standard.removeObject(forKey: "saved." + k); return }
        UserDefaults.standard.set(data, forKey: "saved." + k)
    }

    private static func load<T: Decodable>(_ k: String) -> T? {
        UserDefaults.standard.data(forKey: "saved." + k).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    func remember(_ p: Place) { recents = [p] + recents.filter { $0.id != p.id }.prefix(14) }
    func mark(_ id: String) -> Mark? { marks.first { $0.id == id } }
    func item(for p: Place) -> SavedItem? { items.first { $0.place.id == p.id } }
    func has(_ p: Place, _ m: String) -> Bool { item(for: p)?.marks.contains(m) ?? false }

    func toggle(_ m: String, _ p: Place) {
        if let i = items.firstIndex(where: { $0.place.id == p.id }) {
            if let k = items[i].marks.firstIndex(of: m) { items[i].marks.remove(at: k) } else { items[i].marks.insert(m, at: 0) }
            if items[i].marks.isEmpty && items[i].note.isEmpty { items.remove(at: i) }
        } else { items.insert(SavedItem(place: p, title: p.name, marks: [m]), at: 0) }
    }

    func put(_ x: SavedItem) {
        if let i = items.firstIndex(where: { $0.place.id == x.place.id }) { items[i] = x } else { items.insert(x, at: 0) }
    }

    func remove(_ x: SavedItem) { items.removeAll { $0.id == x.id } }

    func putMark(_ m: Mark) {
        if let i = marks.firstIndex(where: { $0.id == m.id }) { marks[i] = m } else { marks.append(m) }
    }

    func removeMark(_ m: Mark) {
        marks.removeAll { $0.id == m.id }
        for i in items.indices { items[i].marks.removeAll { $0 == m.id } }
        items.removeAll { $0.marks.isEmpty && $0.note.isEmpty }
    }

    func search(_ q: String) -> [SavedItem] {
        let n = PlaceIndex.normalize(q).split(separator: " ")
        guard !n.isEmpty else { return [] }
        return items.filter { x in
            let t = PlaceIndex.normalize("\(x.title) \(x.place.name) \(x.note) \(x.place.area) " + x.marks.compactMap { mark($0)?.name }.joined(separator: " "))
            return n.allSatisfy { t.contains($0) }
        }
    }

    // MARK: مشاركة ونسخة احتياطية

    struct Bundle: Codable { var marks: [Mark]; var items: [SavedItem]; var reports: [Hazard]? }

    func export(_ list: [SavedItem], reports: [Hazard]? = nil) -> URL? {
        let used = Set(list.flatMap(\.marks))
        let u = FileManager.default.temporaryDirectory.appending(path: "أماكن دربك.json")
        guard let d = try? JSONEncoder().encode(Bundle(marks: marks.filter { used.contains($0.id) }, items: list, reports: reports)) else { return nil }
        try? d.write(to: u)
        return u
    }

    /// ملف رادارات CSV أو GPX. يرجع كم رادار جديد داخل الكويت، nil = ما قدرنا نقراه
    func importHazards(_ u: URL, known: [Hazard]) -> (new: Int, had: Int)? {
        let ok = u.startAccessingSecurityScopedResource()
        defer { if ok { u.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: u), d.count < 30_000_000 else { return nil }
        guard let t = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) else { return nil }
        // اللي مسجل بالتطبيق من قبل (نفس النوع وأقرب من 30 متر) ما نكرره
        let all = Hazard.parse(file: t)
        var have = known + imported + reports, new: [Hazard] = []
        for h in all where !have.contains(where: { $0.kind == h.kind && abs($0.coord.lat - h.coord.lat) < 0.0004 && Geo.distance($0.coord, h.coord) < 30 }) {
            new.append(h); have.append(h)
        }
        imported += new
        return (new.count, all.count - new.count)
    }

    func importFile(_ u: URL) -> Int? {
        let ok = u.startAccessingSecurityScopedResource()
        defer { if ok { u.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: u), d.count < 20_000_000, let b = try? JSONDecoder().decode(Bundle.self, from: d) else { return nil }
        for m in b.marks where mark(m.id) == nil { marks.append(m) }
        let known = Set(marks.map(\.id))
        var n = 0
        for var x in b.items where item(for: x.place) == nil && (28...31).contains(x.place.coord.lat) && (46...49).contains(x.place.coord.lon) {
            x.marks = x.marks.filter { known.contains($0) }
            if x.marks.isEmpty { x.marks = ["star"] }
            x.id = UUID()
            items.append(x); n += 1
        }
        for h in b.reports ?? [] where (28...31).contains(h.coord.lat) && (46...49).contains(h.coord.lon) && !reports.contains(where: { $0.kind == h.kind && Geo.distance($0.coord, h.coord) < 25 }) {
            reports.append(h); n += 1
        }
        return n
    }
}

struct MarkBadge: View {
    let mark: Mark
    var size: CGFloat = 34
    var body: some View {
        Image(systemName: mark.icon).font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size).background(mark.tint, in: Circle())
    }
}

/// حفظ مكان: الاسم والعلامات والملاحظة. ونفسها لإضافة مكان ناقص من الخريطة.
struct SaveSheet: View {
    @EnvironmentObject var saved: SavedPlaces
    @Environment(\.dismiss) private var dismiss
    let place: Place
    @State private var title = ""
    @State private var note = ""
    @State private var picked: [String] = []
    @State private var editing: Mark?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section("الاسم") { TextField(place.kind == "pin" ? "مثل: ديوانية بوفهد" : place.name, text: $title) }
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 12) {
                        ForEach(saved.marks) { m in
                            let on = picked.contains(m.id)
                            Button { if on { picked.removeAll { $0 == m.id } } else { picked.insert(m.id, at: 0) } } label: {
                                VStack(spacing: 6) {
                                    MarkBadge(mark: m, size: 40).overlay(alignment: .topTrailing) {
                                        if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, Color.route).font(.system(size: 17)).offset(x: 5, y: -5) }
                                    }
                                    Text(m.name).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                                }
                                .frame(maxWidth: .infinity, minHeight: 76)
                                .background(on ? m.tint.opacity(0.14) : Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                            .contextMenu { Button("تعديل العلامة", systemImage: "pencil") { editing = m } }
                        }
                        Button { editing = Mark(id: UUID().uuidString, name: "", icon: "bookmark.fill", color: 3) } label: {
                            VStack(spacing: 6) {
                                Image(systemName: "plus").font(.title3.weight(.semibold)).frame(width: 40, height: 40).background(Color.secondary.opacity(0.15), in: Circle())
                                Text("علامة جديدة").font(.caption)
                            }
                            .frame(maxWidth: .infinity, minHeight: 76)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 6)
                } header: { Text("العلامات") } footer: { Text("اختر أكثر من وحدة إذا تبي، وآخر علامة تختارها هي اللي تطلع على الخريطة.") }
                Section("ملاحظة") { TextField("مثل: الباب الخلفي، أو كود الدخول", text: $note, axis: .vertical).lineLimit(2...5) }
                if let x = saved.item(for: place) {
                    Button("احذفه من المحفوظة", role: .destructive) { saved.remove(x); dismiss() }
                }
            }
            .navigationTitle("حفظ المكان").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("حفظ", action: store).disabled(picked.isEmpty) }
            }
            .sheet(item: $editing) { MarkEditor(mark: $0) { m in saved.putMark(m); if !picked.contains(m.id) { picked.insert(m.id, at: 0) } } }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            let x = saved.item(for: place)
            title = x?.title ?? (place.kind == "pin" ? "" : place.name)
            note = x?.note ?? ""
            picked = x?.marks ?? [Mark.heart]
        }
    }

    private func store() {
        var x = saved.item(for: place) ?? SavedItem(place: place, title: place.name, marks: [])
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        x.title = t.isEmpty ? place.name : t
        x.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        x.marks = picked
        saved.put(x)
        dismiss()
    }
}

struct MarkEditor: View {
    @EnvironmentObject var saved: SavedPlaces
    @Environment(\.dismiss) private var dismiss
    @State var mark: Mark
    let onSave: (Mark) -> Void

    var body: some View {
        NavigationStack {
            Form {
                HStack(spacing: 14) {
                    MarkBadge(mark: mark, size: 52)
                    TextField("اسم العلامة", text: $mark.name).font(.title3)
                }
                Section("اللون") {
                    HStack {
                        ForEach(Mark.palette.indices, id: \.self) { i in
                            Button { mark.color = i } label: {
                                Circle().fill(Color(uiColor: Mark.palette[i])).frame(width: 30, height: 30)
                                    .overlay { if mark.color == i { Circle().strokeBorder(.primary, lineWidth: 3).frame(width: 38, height: 38) } }
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.plain).accessibilityLabel(Mark.paletteNames[i]).accessibilityAddTraits(mark.color == i ? .isSelected : [])
                        }
                    }
                }
                Section("الرمز") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 46))], spacing: 10) {
                        ForEach(Mark.icons, id: \.self) { i in
                            Button { mark.icon = i } label: {
                                Image(systemName: i).font(.system(size: 19)).frame(width: 46, height: 46)
                                    .foregroundStyle(mark.icon == i ? .white : .primary)
                                    .background(mark.icon == i ? mark.tint : Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if saved.mark(mark.id) != nil, mark.id != Mark.heart {
                    Button("احذف العلامة", role: .destructive) { saved.removeMark(mark); dismiss() }
                }
            }
            .navigationTitle("علامة").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") { onSave(mark); dismiss() }.disabled(mark.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}

/// كل الأماكن المحفوظة
struct SavedView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var saved: SavedPlaces
    @Environment(\.dismiss) private var dismiss
    @State private var filter: String?
    @State private var editing: SavedItem?
    @State private var editMark: Mark?
    @State private var importing = false
    @State private var note: String?

    private var list: [SavedItem] { filter == nil ? saved.items : saved.items.filter { $0.marks.contains(filter!) } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            chip("الكل", nil, saved.items.count, on: filter == nil) { filter = nil }
                            ForEach(saved.marks) { m in
                                let n = saved.items.filter { $0.marks.contains(m.id) }.count
                                if n > 0 { chip(m.name, m, n, on: filter == m.id) { filter = m.id } }
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    if let f = filter, let m = saved.mark(f) {
                        Toggle("إظهارها على الخريطة", isOn: Binding(get: { !saved.hidden.contains(f) }, set: { if $0 { saved.hidden.remove(f) } else { saved.hidden.insert(f) } }))
                        Button("تعديل «\(m.name)»", systemImage: "pencil") { editMark = m }
                    }
                }
                Section {
                    ForEach(list) { x in
                        Button { dismiss(); model.select(x.place, remember: false) } label: { row(x) }.buttonStyle(.plain)
                            .swipeActions {
                                Button("حذف", role: .destructive) { saved.remove(x) }
                                Button("تعديل") { editing = x }.tint(.route)
                            }
                    }
                    if list.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("ما حفظت شي لين الحين").font(.headline)
                            Text("افتح أي مكان واضغط القلب. وإذا المكان مو موجود، اضغط مطوّل على الخريطة، وبعدها «علامات» وسمّه باسمك.").font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
            .navigationTitle("أماكني").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } }
                ToolbarItem(placement: .cancellationAction) {
                    Menu {
                        if !list.isEmpty, let u = saved.export(list) { ShareLink(filter == nil ? "شارك كل الأماكن" : "شارك هالقائمة", item: u) }
                        if !saved.reports.isEmpty, let u = saved.export([], reports: saved.reports) { ShareLink("شارك راداراتي ومطباتي (\(saved.reports.count))", item: u) }
                        Button("استيراد من ملف", systemImage: "square.and.arrow.down") { importing = true }
                        Button("علامة جديدة", systemImage: "plus") { editMark = Mark(id: UUID().uuidString, name: "", icon: "bookmark.fill", color: 3) }
                    } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("خيارات")
                }
            }
            .sheet(item: $editing) { SaveSheet(place: $0.place) }
            .sheet(item: $editMark) { MarkEditor(mark: $0) { saved.putMark($0) } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { r in
                guard case .success(let u) = r else { return }
                note = saved.importFile(u).map { $0 == 0 ? "كل اللي بالملف عندك من قبل." : "انضاف \($0)." } ?? "الملف مو من تطبيق دربك."
            }
            .alert("استيراد", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) { Button("تمام") {} } message: { Text(note ?? "") }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func chip(_ t: String, _ m: Mark?, _ n: Int, on: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack(spacing: 6) {
                if let m { Image(systemName: m.icon).foregroundStyle(on ? .white : m.tint) }
                Text("\(t) \(n)")
            }
            .font(.subheadline.weight(.medium)).padding(.horizontal, 14).frame(height: 44).foregroundStyle(on ? .white : .primary)
            .background(on ? (m?.tint ?? .route) : Color.secondary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func row(_ x: SavedItem) -> some View {
        HStack(spacing: 14) {
            MarkBadge(mark: x.marks.first.flatMap(saved.mark) ?? Mark.defaults[1], size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(x.title).lineLimit(1)
                Text(x.note.isEmpty ? x.place.subtitle(from: model.location.coord) : x.note).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) { ForEach(x.marks.dropFirst().prefix(3), id: \.self) { id in if let m = saved.mark(id) { Image(systemName: m.icon).font(.caption).foregroundStyle(m.tint) } } }
        }
        .contentShape(Rectangle()).frame(minHeight: 48)
    }
}
