import AudioToolbox
import AVFoundation
import CoreLocation
import DarbakCore

@MainActor
final class LocationService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private(set) var last: CLLocation?
    var onUpdate: ((CLLocation) -> Void)?
    var onAuthorization: ((CLAuthorizationStatus) -> Void)?

    var coord: Coord? { last.map { Coord($0.coordinate.latitude, $0.coordinate.longitude) } }
    var denied: Bool { manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted }

    func start() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .automotiveNavigation
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
    }

    /// للتذكير بالأماكن حتى والتطبيق مسكّر
    func askAlways() { manager.requestAlwaysAuthorization() }

    func navigation(_ on: Bool) {
        manager.desiredAccuracy = on ? kCLLocationAccuracyBestForNavigation : kCLLocationAccuracyBest
        manager.pausesLocationUpdatesAutomatically = !on
        manager.allowsBackgroundLocationUpdates = on
        manager.showsBackgroundLocationIndicator = on
        if on, manager.accuracyAuthorization == .reducedAccuracy {
            manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "Navigation")
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        guard let l = locs.last, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 200 else { return }
        Task { @MainActor in
            self.last = l
            self.onUpdate?(l)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let s = m.authorizationStatus
        Task { @MainActor in
            if s == .authorizedWhenInUse || s == .authorizedAlways { self.manager.startUpdatingLocation() }
            self.onAuthorization?(s)
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}

@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var pending: Task<Void, Never>?
    private lazy var voice: AVSpeechSynthesisVoice? = {
        let ar = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("ar") }
        return ar.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: "ar-SA")
    }()

    override init() {
        super.init()
        synth.delegate = self
    }

    private func openSession() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? s.setActive(true)
    }

    enum Tone { case camera, over, bump }

    /// نغمة قصيرة نولّدها بنفسنا، وبعدها الكلام. urgent = فوق السرعة
    func alert(_ t: Tone, tone: Bool, vibrate: Bool, then text: String?) {
        if vibrate { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
        guard tone else { if let text { say(text) }; return }
        openSession()
        let beeps: [(Double, Double)]   // (التردد، المدة)
        switch t {
        case .camera: beeps = [(880, 0.11), (0, 0.05), (1175, 0.16)]
        case .over: beeps = [(1480, 0.09), (0, 0.05), (1480, 0.09), (0, 0.05), (1480, 0.09), (0, 0.05), (1480, 0.14)]
        case .bump: beeps = [(520, 0.1), (0, 0.04), (520, 0.12)]
        }
        player = try? AVAudioPlayer(data: Self.wave(beeps))
        player?.play()
        pending?.cancel()
        let wait = beeps.reduce(0) { $0 + $1.1 } + 0.08
        pending = Task {
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            if let text { say(text) } else if !synth.isSpeaking { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        }
    }

    /// ملف WAV بالذاكرة
    nonisolated static func wave(_ beeps: [(Double, Double)]) -> Data {
        let rate = 44_100.0
        var pcm: [Int16] = []
        for (f, sec) in beeps {
            let n = Int(sec * rate)
            for i in 0..<n {
                let t = Double(i) / rate, edge = min(1, min(Double(i), Double(n - i)) / (rate * 0.008))
                pcm.append(Int16(f == 0 ? 0 : (sin(2 * .pi * f * t) + 0.25 * sin(4 * .pi * f * t)) * 0.55 * edge * 32_000))
            }
        }
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        let bytes = pcm.count * 2
        d.append(Data("RIFF".utf8)); u32(36 + bytes); d.append(Data("WAVEfmt ".utf8)); u32(16); u16(1); u16(1); u32(Int(rate)); u32(Int(rate) * 2); u16(2); u16(16)
        d.append(Data("data".utf8)); u32(bytes)
        pcm.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }

    func say(_ text: String) {
        openSession()
        if synth.isSpeaking { synth.stopSpeaking(at: .word) }
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = 0.5
        synth.speak(u)
    }

    func stop() { pending?.cancel(); player?.stop(); synth.stopSpeaking(at: .immediate) }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in
            if !self.synth.isSpeaking { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        }
    }
}
