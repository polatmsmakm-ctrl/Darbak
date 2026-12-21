import Foundation

/// سرعة دقيقة من الـGPS: سرعة دوبلر من القمر الصناعي إذا دقتها زينة،
/// وإلا من المسافة بين النقاط. ويشيل الرجفة بدون ما يتأخر عن السرعة الحقيقية.
public struct SpeedFilter: Sendable {
    private var points: [(t: Double, c: Coord, acc: Double)] = []
    private var value = 0.0, lastT = -1.0
    private var pending: Double?
    public init() {}

    /// t بالثواني، speed وspeedAccuracy بالمتر/ثانية (سالب = مو متوفر). يرجع المتر/ثانية
    public mutating func update(t: Double, at c: Coord, accuracy: Double, speed: Double, speedAccuracy: Double) -> Double {
        guard t > lastT else { return value }
        let dt = lastT < 0 ? 1 : t - lastT
        lastT = t
        points.append((t, c, accuracy))
        points.removeAll { t - $0.t > 4 }

        var raw: Double?
        if speed >= 0, speedAccuracy >= 0, speedAccuracy < 2.5 {
            raw = speed
        } else if let a = points.first, t - a.t >= 1.5, accuracy < 25, a.acc < 25 {
            raw = Geo.distance(a.c, c) / (t - a.t)
        } else if speed >= 0 {
            raw = speed
        }
        guard var v = raw else { return value }
        // قفزة مفاجئة: ننتظر القراءة الجاية تأكدها قبل ما نصدقها
        if abs(v - value) > 4, value > 0 || v > 8 {
            if let p = pending, abs(v - p) < 3 { pending = nil } else { pending = v; return value }
        } else { pending = nil }
        // تسارع السيارة نادراً يتعدى 4 م/ث²، والفرامل القوية ~9
        let s = max(0.2, min(dt, 3))
        v = min(value + 4.5 * s, max(value - 9 * s, v))
        // نتبع بسرعة إذا التغير حقيقي، ونهدّي الرجفة الصغيرة
        let k = abs(v - value) > 1.2 ? 0.8 : 0.5
        value += (v - value) * k
        if value < 0.6 { value = 0 }   // واقف: لا تطلع 2 كم/س من الرجفة
        return value
    }
}
