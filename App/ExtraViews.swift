import AVFoundation
import DarbakCore
import SwiftUI

// MARK: متى أطلع؟

struct DepartureView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var saved: SavedPlaces
    @Environment(\.dismiss) private var dismiss
    let place: Place
    @State private var time = Calendar.current.date(bySettingHour: 7, minute: 30, second: 0, of: Date())!
    @State private var days: Set<Int> = [Calendar.current.component(.weekday, from: Date())]
    @State private var buffer = 5
    @State private var fromHome = true
    @State private var plan: DeparturePlan?
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("لازم أوصل الساعة", selection: $time, displayedComponents: .hourAndMinute)
                    if saved.home != nil, place.coord != saved.home?.coord { Toggle("من البيت", isOn: $fromHome) }
                    Stepper("وقت زيادة احتياط: \(buffer) دقايق", value: $buffer, in: 0...30, step: 5)
                } footer: { Text("نحسب المدة من خرائط أبل حسب الزحمة المعتادة لذاك اليوم وذيك الساعة.") }
                Section("الأيام") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(1...7, id: \.self) { d in
                                let on = days.contains(d)
                                Button { if on { days.remove(d) } else { days.insert(d) } } label: {
                                    Text(Departures.days[d - 1]).font(.subheadline.weight(.semibold)).padding(.horizontal, 12).frame(height: 36)
                                        .foregroundStyle(on ? .white : .primary).background(on ? Color.route : Color.secondary.opacity(0.15), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Button("أيام الدوام (الأحد إلى الخميس)") { days = [1, 2, 3, 4, 5] }
                }
                if let p = plan {
                    Section("النتيجة") {
                        ForEach(p.weekdays.sorted(), id: \.self) { d in
                            if let l = p.leave(d), let m = p.minutes[d] {
                                LabeledContent(Departures.days[d - 1], value: "اطلع \(DeparturePlan.clock(l.h, l.m)) · \(m) د")
                            }
                        }
                        Text("بيجيك تنبيه بوقت الطلعة. وإذا فتحت التطبيق قبلها والزحمة أكثر من العادة، نقدّم لك التنبيه.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("متى أطلع لـ\(place.name)؟").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if working { ProgressView() } else { Button(plan == nil ? "احسب" : "تم") { if plan == nil { save() } else { dismiss() } }.disabled(days.isEmpty) }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func save() {
        guard let from = (fromHome ? saved.home?.coord : nil) ?? model.myCoord ?? saved.home?.coord else {
            model.message = "ما لقينا موقعك. حدد البيت من الإعدادات."
            return
        }
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        var p = DeparturePlan(name: place.name, to: place.coord, from: from)
        p.hour = c.hour ?? 7; p.minute = c.minute ?? 30; p.weekdays = days; p.buffer = buffer
        working = true
        Task {
            await model.savePlan(p)
            plan = model.plans.first { $0.id == p.id }
            working = false
        }
    }
}

// MARK: ذكّرني لما أقرب

struct ReminderView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let place: Place
    @State private var note = ""
    @State private var days: Set<Int> = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("وش أذكرك فيه؟ (مثلاً: خذ خبز)", text: $note)
                } footer: { Text("يجيك تنبيه لما تصير على بعد 300 متر تقريباً من \(place.name)، حتى لو التطبيق مسكّر. لازم تختار «دائماً» لما يسألك عن الموقع.") }
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(1...7, id: \.self) { d in
                                let on = days.contains(d)
                                Button { if on { days.remove(d) } else { days.insert(d) } } label: {
                                    Text(Departures.days[d - 1]).font(.subheadline.weight(.semibold)).padding(.horizontal, 12).frame(height: 36)
                                        .foregroundStyle(on ? .white : .primary).background(on ? Color.route : Color.secondary.opacity(0.15), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                } header: { Text("الأيام") } footer: { Text(days.isEmpty ? "بدون اختيار = كل يوم." : "بس بالأيام اللي اخترتها.") }
            }
            .navigationTitle("ذكّرني عند \(place.name)").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") {
                        let r = PlaceReminder(name: place.name, at: place.coord, note: note, weekdays: days)
                        Task { await model.addReminder(r) }
                        dismiss()
                    }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}

// MARK: تدرّب على المفارق

struct PracticeView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    var body: some View {
        let items = model.legs.flatMap { r in r.maneuvers.filter { $0.isFork && !$0.silent }.map { (r, $0) } }
        NavigationStack {
            Group {
                if items.isEmpty {
                    ContentUnavailableView("ما فيه مفارق تلخبط", systemImage: "checkmark.circle", description: Text("الطريق واضح."))
                } else {
                    TabView(selection: $page) {
                        ForEach(items.indices, id: \.self) { i in
                            let r = items[i].0, m = items[i].1
                            VStack(spacing: 14) {
                                HStack(spacing: 12) {
                                    Image(systemName: m.symbol).font(.system(size: 30, weight: .bold)).frame(width: 44)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(m.text + (m.climbsBridge ? " واصعد الجسر" : "")).font(.title3.weight(.semibold))
                                        if !m.detail.isEmpty { Text(m.detail).font(.subheadline).opacity(0.85) }
                                        Text("بعد \(Phrases.distance(m.at)) من البداية").font(.caption).opacity(0.7)
                                    }
                                    Spacer()
                                }
                                .padding(16).foregroundStyle(.white).background(Color.navy, in: RoundedRectangle(cornerRadius: 20))
                                if !m.lanes.isEmpty { LaneStrip(lanes: m.lanes) }
                                JunctionView(maneuver: m, route: r, progress: max(0, m.at - 140))
                                    .frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 20))
                                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.navy, lineWidth: 2))
                                Text("\(i + 1) من \(items.count)").font(.subheadline).foregroundStyle(.secondary)
                                Spacer()
                            }
                            .padding(.horizontal, 16).padding(.top, 8).tag(i)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                }
            }
            .navigationTitle("المفارق اللي بطريقك").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}

/// أسهم الحارات: الملونة هي اللي لازم تكون فيها
struct LaneStrip: View {
    let lanes: [Lane]
    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(lanes.enumerated()), id: \.offset) { _, l in
                Image(systemName: Self.symbol(l)).font(.system(size: 22, weight: .bold)).frame(width: 46, height: 46)
                    .foregroundStyle(l.isOurs ? Color.white : Color.white.opacity(0.4))
                    .background(l.isOurs ? Color.route : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(10).background(Color.navy, in: RoundedRectangle(cornerRadius: 16))
        .environment(\.layoutDirection, .leftToRight)
    }

    static func symbol(_ l: Lane) -> String {
        let d = l.directions.count > 1 ? "through" : (l.directions.first ?? "through")
        if d.contains("left") { return d.contains("slight") ? "arrow.up.left" : "arrow.turn.up.left" }
        if d.contains("right") { return d.contains("slight") ? "arrow.up.right" : "arrow.turn.up.right" }
        return d == "reverse" ? "arrow.uturn.down" : "arrow.up"
    }
}

// MARK: مشاركة المكان المباشر

struct ShareLiveView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var share: LiveShare
    @Environment(\.dismiss) private var dismiss
    @State private var link: URL?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Label("ربعك يشوفون وين وصلت ومتى توصل، من أي متصفح.", systemImage: "location.fill.viewfinder").font(.headline)
                Text("المشاركة توقف بروحها أول ما توصل أو تنهي السواقة. مكانك يمر مشفّر عن طريق خدمة ntfy.sh المجانية، ومفتاح فك التشفير بالرابط نفسه، فما يقدر يشوفه إلا اللي عنده الرابط.")
                    .font(.subheadline).foregroundStyle(.secondary)
                if let link {
                    ShareLink(item: link, message: Text(model.prefs.shareName.isEmpty ? "تابع مكاني:" : "\(model.prefs.shareName) يشاركك مكانه:")) {
                        Label("أرسل الرابط", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent).tint(.route)
                    Button(role: .destructive) { model.stopShare(); dismiss() } label: { Text("أوقف المشاركة").font(.headline).frame(maxWidth: .infinity, minHeight: 46) }
                        .buttonStyle(.bordered)
                }
                Spacer()
            }
            .padding(20)
            .navigationTitle("شارك مكانك").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .presentationDetents([.medium])
        .onAppear { link = model.startShare() }
    }
}

/// شريط صغير يبين إن المكان مشارك
struct SharingBadge: View {
    @ObservedObject var share: LiveShare
    var onTap: () -> Void
    var body: some View {
        if share.active {
            Button(action: onTap) {
                Label("مكانك مشارك", systemImage: "dot.radiowaves.left.and.right").font(.caption.weight(.semibold))
                    .padding(.horizontal, 12).frame(height: 30).foregroundStyle(.white).background(Color.green.opacity(0.9), in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: الإعدادات الإضافية

struct MoreSettings: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prefs: Prefs
    @State private var logSize = DriveLog.size

    private var voice: AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("ar") }.max { $0.quality.rawValue < $1.quality.rawValue }
    }

    var body: some View {
        Group {
            Section {
                Picker("لون خط المسار", selection: $prefs.routeColor) { ForEach(Palette.options, id: \.hex) { o in swatch(o) } }
                Picker("لون سهم السيارة", selection: $prefs.puckColor) { ForEach(Palette.options, id: \.hex) { o in swatch(o) } }
                Toggle("خفف إضاءة الشاشة بالليل وانت تسوق", isOn: $prefs.nightDim)
            } header: { Text("الألوان والليل") } footer: { Text("«بعد المغرب» بالمظهر فوق: الخريطة تصير ليلية من المغرب للشروق.") }

            Section {
                let v = voice
                LabeledContent("الصوت الحالي", value: v.map { "\($0.name) · " + ($0.quality == .default ? "عادي" : "محسّن") } ?? "ما فيه صوت عربي")
                if v?.quality == .default || v == nil {
                    Text("لصوت أوضح: إعدادات الآيفون ← تسهيلات الاستخدام ← المحتوى المنطوق ← الأصوات ← العربية، ونزّل «ماجد (محسّن)». دربك يستخدمه بروحه بعدها.").font(.footnote).foregroundStyle(.secondary)
                }
            } header: { Text("الصوت") }

            Section {
                Toggle("احفظ مكان السيارة لما ينفصل كاربلاي", isOn: $prefs.autoPark)
                TextField("اسمك اللي يشوفه ربعك لما تشارك مكانك", text: $prefs.shareName)
            } header: { Text("السيارة والمشاركة") }

            Section {
                if model.plans.isEmpty { Text("من بطاقة أي مكان: ⋯ ← متى أطلع؟").foregroundStyle(.secondary) }
                ForEach(model.plans) { p in
                    let wd = Calendar.current.component(.weekday, from: Date())
                    let l = p.leave(wd) ?? p.weekdays.sorted().first.flatMap { p.leave($0) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name).lineLimit(1)
                        Text("توصل \(p.arrival)" + (l.map { " · اطلع \(DeparturePlan.clock($0.h, $0.m))" } ?? "") + " · " + p.weekdays.sorted().map { Departures.days[$0 - 1] }.joined(separator: "، "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .swipeActions { Button("حذف", role: .destructive) { model.deletePlan(p) } }
                }
            } header: { Text("مواعيد الطلعة") }

            Section {
                if model.reminders.isEmpty { Text("من بطاقة أي مكان: ⋯ ← ذكّرني لما أقرب").foregroundStyle(.secondary) }
                ForEach(model.reminders) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.name).lineLimit(1)
                        Text((r.note.isEmpty ? "تذكير" : r.note) + " · " + (r.weekdays.isEmpty ? "كل يوم" : r.weekdays.sorted().map { Departures.days[$0 - 1] }.joined(separator: "، ")))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .swipeActions { Button("حذف", role: .destructive) { model.deleteReminder(r) } }
                }
            } header: { Text("التذكير بالأماكن") }

            Section {
                Toggle("نبهني إذا فيه نسخة جديدة", isOn: $prefs.updateCheck)
                Toggle("سجل السواقة", isOn: $prefs.keepLog)
                if logSize > 0 {
                    ShareLink(item: DriveLog.url) { Label("أرسل سجل السواقة (\(logSize / 1024) KB)", systemImage: "doc.text") }
                    Button("امسح السجل", role: .destructive) { DriveLog.clear(); logSize = 0 }
                }
            } header: { Text("التطبيق") } footer: { Text("السجل يبقى بجوالك: الأوامر والتنبيهات ومكانك وانت تسوق. أرسله لي بعد مشوار عشان أصلّح الأغلاط.") }
        }
        .onAppear { logSize = DriveLog.size }
    }

    private func swatch(_ o: (name: String, hex: String)) -> some View {
        Label { Text(o.name) } icon: { Image(systemName: "circle.fill").foregroundStyle(Palette.ui(o.hex).map(Color.init(uiColor:)) ?? Color(red: 0.12, green: 0.44, blue: 0.84)) }
            .tag(o.hex)
    }
}
