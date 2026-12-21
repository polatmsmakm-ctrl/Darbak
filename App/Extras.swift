import CoreLocation
import CryptoKit
import DarbakCore
import Foundation
import MapKit
import SwiftUI
import UserNotifications

// MARK: سجل السواقة

/// سجل نصي بالجوال نفسه: الأوامر والتنبيهات ونقاط الـGPS، عشان نعرف وين غلط التطبيق بسواقة حقيقية
enum DriveLog {
    static let url = URL.documentsDirectory.appending(path: "nav.log")
    private static let queue = DispatchQueue(label: "drivelog")

    static func write(_ line: String) {
        queue.async {
            let d = Data(line.utf8)
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile(); h.write(d); try? h.close()
                // ما نخليه يكبر أكثر من 4 ميقا: نشيل النص الأقدم
                if let s = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, s > 4_000_000,
                   let all = try? Data(contentsOf: url) { try? all.suffix(2_000_000).write(to: url) }
            } else { try? d.write(to: url) }
        }
    }

    static var size: Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
    static func clear() { queue.async { try? FileManager.default.removeItem(at: url) } }
}

// MARK: التنبيهات

enum Notes {
    static func allow() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func now(_ id: String, _ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }
}

// MARK: تنبيه النسخة الجديدة

enum Updates {
    static let ipa = URL(string: "https://github.com/polatmsmakm-ctrl/Darbak/raw/ipa-build/Darbak.ipa")!
    private static let info = URL(string: "https://raw.githubusercontent.com/polatmsmakm-ctrl/Darbak/ipa-build/version.json")!

    /// يرجع رقم النسخة الجديدة إذا فيه وحدة أحدث من اللي مركبة
    static func check() async -> String? {
        let d = UserDefaults.standard
        if let t = d.object(forKey: "updateChecked") as? Date, Date().timeIntervalSince(t) < 4 * 3600 { return d.string(forKey: "updateFound") }
        var r = URLRequest(url: info, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        r.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        guard let (data, _) = try? await URLSession.shared.data(for: r),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let b = j["build"] as? Int else { return nil }
        let mine = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
        let found = b > mine ? (j["version"] as? String ?? "\(b)") : nil
        d.set(Date(), forKey: "updateChecked")
        d.set(found, forKey: "updateFound")
        return found
    }
}

// MARK: وقت الطلعة

struct DeparturePlan: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var to: Coord
    var from: Coord
    var hour = 7, minute = 30
    /// 1 = الأحد ... 7 = السبت
    var weekdays: Set<Int> = [1, 2, 3, 4, 5]
    var buffer = 5
    /// المدة المتوقعة بالدقايق لكل يوم (من خرائط أبل حسب زحمة ذاك الوقت)
    var minutes: [Int: Int] = [:]

    var arrival: String { String(format: "%d:%02d", hour > 12 ? hour - 12 : hour, minute) + (hour < 12 ? " ص" : " م") }

    func leave(_ wd: Int) -> (h: Int, m: Int)? {
        guard let t = minutes[wd] else { return nil }
        let x = ((hour * 60 + minute - t - buffer) % 1440 + 1440) % 1440
        return (x / 60, x % 60)
    }

    static func clock(_ h: Int, _ m: Int) -> String { String(format: "%d:%02d", h % 12 == 0 ? 12 : h % 12, m) + (h < 12 ? " ص" : " م") }
}

enum Departures {
    static let days = ["الأحد", "الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت"]

    /// المرة الجاية اللي يكون فيها هاليوم والساعة
    static func next(_ wd: Int, _ h: Int, _ m: Int, after: Date = Date()) -> Date {
        Calendar.current.nextDate(after: after, matching: DateComponents(hour: h, minute: m, weekday: wd), matchingPolicy: .nextTime) ?? after
    }

    static func eta(_ a: Coord, _ b: Coord, arrive: Date? = nil) async -> Double? {
        let q = MKDirections.Request()
        q.source = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: a.lat, longitude: a.lon)))
        q.destination = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: b.lat, longitude: b.lon)))
        q.transportType = .automobile
        if let arrive { q.arrivalDate = arrive } else { q.departureDate = Date() }
        return try? await MKDirections(request: q).calculateETA().expectedTravelTime
    }

    /// يحسب المدة لكل يوم ويجدول التنبيهات. يرجع الخطة بعد التحديث
    static func refresh(_ p: DeparturePlan) async -> DeparturePlan {
        var p = p
        for wd in p.weekdays.sorted() {
            if let t = await eta(p.from, p.to, arrive: next(wd, p.hour, p.minute)) { p.minutes[wd] = Int((t / 60).rounded(.up)) }
        }
        schedule(p)
        // اليوم: إذا الزحمة الحين أكثر من المعتاد ننبهه بدري
        let wd = Calendar.current.component(.weekday, from: Date())
        if p.weekdays.contains(wd), let usual = p.minutes[wd] {
            let arrive = next(wd, p.hour, p.minute, after: Calendar.current.startOfDay(for: Date()))
            let left = arrive.timeIntervalSinceNow / 60
            if left > 0, left < Double(usual + p.buffer + 90), let live = await eta(p.from, p.to) {
                let m = Int((live / 60).rounded(.up))
                if m > usual + 4 {
                    let at = arrive.addingTimeInterval(-Double(m + p.buffer) * 60)
                    let c = content(p, m, busier: m - usual)
                    let trig = UNTimeIntervalNotificationTrigger(timeInterval: max(5, at.timeIntervalSinceNow), repeats: false)
                    try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "dep-\(p.id)-today", content: c, trigger: trig))
                }
            }
        }
        return p
    }

    private static func content(_ p: DeparturePlan, _ m: Int, busier: Int = 0) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = busier > 0 ? "الزحمة اليوم أكثر بـ\(busier) دقيقة" : "اطلع الحين"
        c.body = "عشان توصل \(p.name) الساعة \(p.arrival). الطريق تقريباً \(m) دقيقة."
        c.sound = .default
        c.userInfo = ["lat": p.to.lat, "lon": p.to.lon, "name": p.name]
        return c
    }

    static func schedule(_ p: DeparturePlan) {
        cancel(p)
        for wd in p.weekdays {
            guard let l = p.leave(wd), let m = p.minutes[wd] else { continue }
            var d = DateComponents(); d.weekday = wd; d.hour = l.h; d.minute = l.m
            let r = UNNotificationRequest(identifier: "dep-\(p.id)-\(wd)", content: content(p, m), trigger: UNCalendarNotificationTrigger(dateMatching: d, repeats: true))
            UNUserNotificationCenter.current().add(r)
        }
    }

    static func cancel(_ p: DeparturePlan) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: (1...7).map { "dep-\(p.id)-\($0)" } + ["dep-\(p.id)-today"])
    }
}

// MARK: تذكير لما تقرب من مكان

struct PlaceReminder: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var at: Coord
    var note: String
    /// فاضي = كل يوم
    var weekdays: Set<Int> = []
}

/// يراقب الأماكن حتى والتطبيق مسكّر (يحتاج إذن الموقع «دائماً»)
actor Reminders {
    static let shared = Reminders()
    private var monitor: CLMonitor?
    private var running = false

    /// يبدأ المراقبة مرة وحدة، وبس إذا فيه تذكيرات
    func start(_ list: [PlaceReminder]) async {
        guard !list.isEmpty || monitor != nil else { return }
        await sync(list)
        guard !running else { return }
        running = true
        Task { await self.run() }
    }

    private func get() async -> CLMonitor {
        if let m = monitor { return m }
        let m = await CLMonitor("DarbakReminders")
        monitor = m
        return m
    }

    static func load() -> [PlaceReminder] {
        guard let d = UserDefaults.standard.data(forKey: "reminders") else { return [] }
        return (try? JSONDecoder().decode([PlaceReminder].self, from: d)) ?? []
    }

    /// يطابق المراقبة مع القائمة المحفوظة
    func sync(_ list: [PlaceReminder]) async {
        let m = await get()
        let want = Set(list.map(\.id.uuidString))
        for id in await m.identifiers where !want.contains(id) { await m.remove(id) }
        let have = Set(await m.identifiers)
        for r in list where !have.contains(r.id.uuidString) {
            await m.add(CLMonitor.CircularGeographicCondition(center: CLLocationCoordinate2D(latitude: r.at.lat, longitude: r.at.lon), radius: 300),
                        identifier: r.id.uuidString, assuming: .unsatisfied)
        }
    }

    /// يشتغل من أول ما يفتح التطبيق، حتى لو فتحه النظام بالخلفية
    func run() async {
        let m = await get()
        do {
            for try await e in await m.events where e.state == .satisfied {
                guard let r = Self.load().first(where: { $0.id.uuidString == e.identifier }) else { continue }
                let wd = Calendar.current.component(.weekday, from: Date())
                guard r.weekdays.isEmpty || r.weekdays.contains(wd) else { continue }
                let key = "remind-" + r.id.uuidString, d = UserDefaults.standard
                if let t = d.object(forKey: key) as? Date, Date().timeIntervalSince(t) < 6 * 3600 { continue }
                d.set(Date(), forKey: key)
                Notes.now(key, "قريب من \(r.name)", r.note.isEmpty ? "ذكّرتني لما توصل هني" : r.note)
            }
        } catch {}
    }
}

// MARK: مشاركة المكان المباشر

/// يرسل مكانك مشفّر لخدمة ntfy.sh، والرابط فيه المفتاح بعد # فما يوصل للخادم.
/// الصفحة اللي يفتحها الربع: docs/live/index.html (GitHub Pages)
@MainActor
final class LiveShare: ObservableObject {
    @Published private(set) var link: URL?
    @Published private(set) var sent = 0
    private var topic = "", key = SymmetricKey(size: .bits256)
    private var last: (t: Date, c: Coord)?
    private var started = Date()
    private var routeSentFor = -1.0

    static let page = "https://polatmsmakm-ctrl.github.io/Darbak/live/"

    var active: Bool { link != nil }

    func start(name: String, to dest: String) -> URL {
        if let link { return link }
        var b = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, b.count, &b)
        topic = "darbak-" + Data(b).base64URL
        key = SymmetricKey(size: .bits256)
        let k = key.withUnsafeBytes { Data($0) }.base64URL
        let u = URL(string: Self.page + "#t=\(topic)&k=\(k)")!
        link = u; sent = 0; last = nil; started = Date(); routeSentFor = -1
        send(["kind": "start", "name": name, "dest": dest])
        return u
    }

    /// يُستدعى مع كل تحديث موقع. يرسل كل 30 ثانية أو إذا تحرك كثير (حد ntfy المجاني 250 رسالة باليوم)
    func update(_ c: Coord, speed: Double, heading: Double, eta: Date?, remaining: Double?, route: Route?, progress: Double) {
        guard active else { return }
        if Date().timeIntervalSince(started) > 4 * 3600 { stop(arrived: false); return }
        let now = Date()
        if let l = last {
            let dt = now.timeIntervalSince(l.t), moved = Geo.distance(l.c, c)
            guard dt >= 30 || (dt >= 15 && moved > 600) else { return }
        }
        last = (now, c)
        var m: [String: Any] = ["kind": "pos", "lat": c.lat, "lon": c.lon, "v": speed, "h": heading]
        if let eta { m["eta"] = eta.timeIntervalSince1970 }
        if let remaining { m["left"] = remaining }
        // المسار الباقي نرسله مرة، ومرة ثانية إذا تغيّر
        if let r = route, r.distance != routeSentFor {
            routeSentFor = r.distance
            let pts = Array(r.points)
            var tol = 25.0, enc = Polyline.encode(Polyline.simplify(pts, tolerance: tol))
            while enc.count > 2400, tol < 400 { tol *= 1.8; enc = Polyline.encode(Polyline.simplify(pts, tolerance: tol)) }
            m["route"] = enc
        }
        send(m)
    }

    func stop(arrived: Bool) {
        guard active else { return }
        send(["kind": arrived ? "arrived" : "stop"])
        link = nil
    }

    private func send(_ msg: [String: Any]) {
        var m = msg
        m["ts"] = Date().timeIntervalSince1970
        guard let json = try? JSONSerialization.data(withJSONObject: m),
              let box = try? AES.GCM.seal(json, using: key).combined else { return }
        var r = URLRequest(url: URL(string: "https://ntfy.sh/\(topic)")!)
        r.httpMethod = "POST"
        r.httpBody = Data(box.base64EncodedString().utf8)
        sent += 1
        Task.detached { _ = try? await URLSession.shared.data(for: r) }
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

// MARK: الألوان

enum Palette {
    static let options: [(name: String, hex: String)] = [
        ("أزرق", ""), ("سماوي", "00A6D6"), ("أخضر", "1E9E5A"), ("بنفسجي", "7A4CD9"), ("برتقالي", "F07A12"), ("أحمر", "D62F3A"), ("وردي", "E0458F"), ("أسود", "1C2430"),
    ]

    static func ui(_ hex: String) -> UIColor? {
        guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
        return UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}
