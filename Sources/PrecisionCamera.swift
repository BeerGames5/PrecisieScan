import AVFoundation
import CoreMotion
import ImageIO
import UIKit

enum LensChoice: String, CaseIterable, Identifiable {
    case wide = "1x"
    case macro = "0,5x macro"
    case tele = "4x"

    var id: String { rawValue }

    var deviceType: AVCaptureDevice.DeviceType {
        switch self {
        case .wide: return .builtInWideAngleCamera
        case .macro: return .builtInUltraWideCamera
        case .tele: return .builtInTelephotoCamera
        }
    }
}

enum TriggerMode: String, CaseIterable, Identifiable {
    case orbit = "Zelf rondlopen"
    case turntable = "Draaiplateau"

    var id: String { rawValue }
}

enum TurnMode: String, CaseIterable, Identifiable {
    case guided = "Met de hand, begeleid"
    case continuous = "Blijft vanzelf draaien"
    case timed = "Met de hand, op tijd"

    var id: String { rawValue }
}

enum TurnSignal: Equatable {
    case waiting
    case good
    case forward
    case back
}

final class TurnVoice {
    private let speaker = AVSpeechSynthesizer()

    func say(_ text: String) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        speaker.stopSpeaking(at: .immediate)
        let line = AVSpeechUtterance(string: text)
        line.voice = AVSpeechSynthesisVoice(language: "nl-NL")
        speaker.speak(line)
    }
}

enum StillnessLevel: String, CaseIterable, Identifiable {
    case strict = "Streng"
    case normal = "Normaal"

    var id: String { rawValue }

    var maximumBlur: Double {
        self == .strict ? 1.0 : 2.5
    }

    var maximumAcceleration: Double {
        self == .strict ? 0.02 : 0.04
    }
}

final class PrecisionCamera: NSObject, ObservableObject {
    let session = AVCaptureSession()

    @Published var lens: LensChoice = .wide
    @Published var trigger: TriggerMode = .orbit
    @Published var stillness: StillnessLevel = .strict
    @Published var segmentCount = 72
    @Published var interval = 4.0
    @Published var turnMode: TurnMode = .guided
    @Published var voiceEnabled = true
    @Published private(set) var turnText = ""
    @Published private(set) var turnSignal: TurnSignal = .waiting
    @Published private(set) var turnAngle: Double?
    @Published private(set) var visibleCodes = 0
    @Published var secondsPerTurn = 180.0
    @Published private(set) var ready = false
    @Published private(set) var running = false
    @Published private(set) var busy = false
    @Published private(set) var completed = false
    @Published private(set) var round = 1
    @Published private(set) var roundPhotos = 0
    @Published private(set) var totalPhotos = 0
    @Published private(set) var rejectedPhotos = 0
    @Published private(set) var filled: Set<Int> = []
    @Published private(set) var currentSegment: Int?
    @Published private(set) var elevation = 0.0
    @Published private(set) var blur = 0.0
    @Published private(set) var still = false
    @Published private(set) var megapixels = 0.0
    @Published private(set) var status = "Camera starten"

    private let project: ScanProject
    private let output = AVCapturePhotoOutput()
    private let codeOutput = AVCaptureMetadataOutput()
    private let tracker = TurntableTracker()
    private let voice = TurnVoice()
    private var turnDirection = 0
    private var shotAngle: Double?
    private var spoken = ""
    private var lostSince: TimeInterval?
    private let motion = CMMotionManager()
    private let cameraQueue = DispatchQueue(label: "precisie.camera")
    private let fileQueue = DispatchQueue(label: "precisie.bestanden", qos: .userInitiated)
    private var device: AVCaptureDevice?
    private var focal = 5000.0
    private var stillSince: TimeInterval?
    private var lastShot: TimeInterval = 0
    private var scores: [Double] = []
    private var pending: Pending?
    private var closed = false
    private var prepared = false
    private var retried: Set<Int> = []
    private var turnStart: TimeInterval = 0

    private struct Pending {
        let round: Int
        let number: Int
        let segment: Int?
        let elevation: Double
        let blur: Double
        let rowPrefix: String
    }

    init(project: ScanProject) {
        self.project = project
        super.init()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: project.images.path)) ?? []
        let rounds = names.compactMap { name -> Int? in
            guard name.hasPrefix("r") else { return nil }
            return Int(name.dropFirst().prefix(2))
        }
        round = (rounds.max() ?? 0) + 1
        totalPhotos = names.count
        rejectedPhotos = FileTools.count(in: project.rejected)
    }

    func open() {
        closed = false
        UIApplication.shared.isIdleTimerDisabled = true
        AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
            guard let self else { return }
            if allowed {
                self.configure(.wide)
                DispatchQueue.main.async { self.startMotion() }
            } else {
                DispatchQueue.main.async { self.status = "Geef cameratoegang via Instellingen" }
            }
        }
    }

    func close() {
        closed = true
        running = false
        motion.stopDeviceMotionUpdates()
        UIApplication.shared.isIdleTimerDisabled = false
        cameraQueue.async { [session] in session.stopRunning() }
    }

    func select(_ choice: LensChoice) {
        guard !running, !busy else { return }
        lens = choice
        ready = false
        prepared = false
        configure(choice)
    }

    private func configure(_ choice: LensChoice) {
        cameraQueue.async { [weak self] in
            guard let self else { return }
            guard let camera = AVCaptureDevice.default(choice.deviceType, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: camera) else {
                DispatchQueue.main.async { self.status = "Deze lens is niet beschikbaar" }
                return
            }
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo
            self.session.inputs.forEach { self.session.removeInput($0) }
            if self.session.canAddInput(input) { self.session.addInput(input) }
            if !self.session.outputs.contains(self.output), self.session.canAddOutput(self.output) { self.session.addOutput(self.output) }
            if !self.session.outputs.contains(self.codeOutput), self.session.canAddOutput(self.codeOutput) {
                self.session.addOutput(self.codeOutput)
                self.codeOutput.setMetadataObjectsDelegate(self, queue: .main)
            }
            if self.codeOutput.availableMetadataObjectTypes.contains(.qr) { self.codeOutput.metadataObjectTypes = [.qr] }
            self.session.commitConfiguration()
            let sizes = camera.activeFormat.supportedMaxPhotoDimensions
            let largest = sizes.max { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }
            self.output.maxPhotoQualityPrioritization = .quality
            if let largest { self.output.maxPhotoDimensions = largest }
            if !self.session.isRunning { self.session.startRunning() }
            self.automatic(camera, point: CGPoint(x: 0.5, y: 0.5))
            let width = Double(largest?.width ?? 4032)
            let focal = ScanMath.focalPixels(width: width, fieldOfView: Double(camera.activeFormat.videoFieldOfView))
            DispatchQueue.main.async {
                if self.closed {
                    self.cameraQueue.async { self.session.stopRunning() }
                    return
                }
                self.device = camera
                self.focal = focal
                self.ready = true
                self.status = "Tik op het object om scherp te stellen"
            }
        }
    }

    func focus(at point: CGPoint) {
        guard !running, !busy, let device else { return }
        prepared = false
        cameraQueue.async { [weak self] in self?.automatic(device, point: point) }
        status = "Scherpgesteld, start de ronde als het beeld goed is"
    }

    private func automatic(_ device: AVCaptureDevice, point: CGPoint) {
        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = point }
        if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = point }
        if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
        if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
        if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
    }

    private func lock(_ device: AVCaptureDevice, tripod: Bool, turnShutter: Double?) {
        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if device.isFocusModeSupported(.locked) { device.focusMode = .locked }
        if device.isWhiteBalanceModeSupported(.locked) { device.whiteBalanceMode = .locked }
        guard device.isExposureModeSupported(.custom) else {
            if device.isExposureModeSupported(.locked) { device.exposureMode = .locked }
            return
        }
        let format = device.activeFormat
        let shortest = CMTimeGetSeconds(format.minExposureDuration)
        let longest = CMTimeGetSeconds(format.maxExposureDuration)
        let choice = turnShutter.map {
            ScanMath.turntableExposure(
                duration: CMTimeGetSeconds(device.exposureDuration),
                iso: Double(device.iso),
                minISO: Double(format.minISO),
                maxISO: Double(format.maxISO),
                target: $0
            )
        } ?? ScanMath.exposure(
            duration: CMTimeGetSeconds(device.exposureDuration),
            iso: Double(device.iso),
            minISO: Double(format.minISO),
            maxISO: Double(format.maxISO),
            maxDuration: longest,
            tripod: tripod
        )
        let seconds = min(longest, max(shortest, choice.duration))
        let iso = min(format.maxISO, max(format.minISO, Float(choice.iso)))
        device.setExposureModeCustom(duration: CMTime(seconds: seconds, preferredTimescale: 1_000_000), iso: iso, completionHandler: nil)
    }

    func startRound() {
        guard ready, !running, !busy, let device else { return }
        let tripod = trigger == .turntable
        completed = false
        stillSince = nil
        if prepared {
            lastShot = ProcessInfo.processInfo.systemUptime
            running = true
            status = "Ronde hervat"
            spoken = ""
            return
        }
        prepared = true
        scores = []
        let turning = tripod && turnMode == .continuous
        let guided = tripod && turnMode == .guided
        if guided && filled.isEmpty {
            tracker.reset()
            turnDirection = 0
            shotAngle = nil
        }
        spoken = ""
        let turnShutter = turning ? ScanMath.turntableShutter(secondsPerTurn: secondsPerTurn, focalPixels: focal) : (guided ? 1.0 / 15 : nil)
        cameraQueue.async { [weak self] in
            guard let self else { return }
            let light = CMTimeGetSeconds(device.exposureDuration) * Double(device.iso)
            let tooDark = turnShutter.map { light / $0 > 1200 } ?? false
            self.lock(device, tripod: tripod, turnShutter: turnShutter)
            DispatchQueue.main.async {
                self.lastShot = ProcessInfo.processInfo.systemUptime
                self.turnStart = self.lastShot
                self.running = !self.closed
                if tooDark {
                    self.status = "Te weinig licht, foto's worden donker"
                } else if turning {
                    self.status = "Laat het plateau rustig doordraaien"
                } else if guided {
                    self.status = "Volg de aanwijzingen onder in beeld"
                } else if tripod {
                    self.status = "Draai het plateau tussen de foto's"
                } else {
                    self.status = "Beweeg heel langzaam rond het object"
                }
            }
        }
    }

    func pause() {
        running = false
        status = "Gepauzeerd"
    }

    func nextRound() {
        guard !busy else { return }
        running = false
        completed = false
        prepared = false
        retried = []
        if roundPhotos > 0 { round += 1 }
        roundPhotos = 0
        filled = []
        scores = []
        if let device {
            cameraQueue.async { [weak self] in self?.automatic(device, point: CGPoint(x: 0.5, y: 0.5)) }
        }
        status = "Kies een andere hoogte en tik op het object"
    }

    private func startMotion() {
        guard !closed, motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 30.0
        motion.startDeviceMotionUpdates(using: .xArbitraryCorrectedZVertical, to: .main) { [weak self] data, _ in
            guard let self, let data else { return }
            self.update(data)
        }
    }

    private func update(_ data: CMDeviceMotion) {
        let now = ProcessInfo.processInfo.systemUptime
        let rotation = data.attitude.rotationMatrix
        let rate = data.rotationRate
        let force = data.userAcceleration
        let speed = (rate.x * rate.x + rate.y * rate.y + rate.z * rate.z).squareRoot()
        let acceleration = (force.x * force.x + force.y * force.y + force.z * force.z).squareRoot()
        let exposure = device.map { CMTimeGetSeconds($0.exposureDuration) } ?? 0.01
        blur = ScanMath.blurPixels(rotationRate: speed, exposure: exposure, focalPixels: focal)
        elevation = ScanMath.elevation(m33: rotation.m33)
        if trigger == .orbit {
            currentSegment = ScanMath.azimuth(m31: rotation.m31, m32: rotation.m32).map {
                ScanMath.segment(azimuth: $0, count: segmentCount)
            }
        } else if turnMode == .guided {
            updateGuide(now)
        } else if turnMode == .timed {
            currentSegment = filled.count
        } else if prepared {
            currentSegment = ScanMath.turntableSegment(elapsed: now - turnStart, secondsPerTurn: secondsPerTurn, count: segmentCount)
        } else {
            currentSegment = nil
        }
        if blur <= stillness.maximumBlur && acceleration <= stillness.maximumAcceleration {
            if stillSince == nil { stillSince = now }
        } else {
            stillSince = nil
        }
        still = stillSince.map { now - $0 >= 0.35 } ?? false
        guard running, still, !busy, now - lastShot >= 0.8 else { return }
        switch trigger {
        case .orbit:
            guard let segment = currentSegment, !filled.contains(segment) else { return }
            capture(segment: segment)
        case .turntable:
            switch turnMode {
            case .guided:
                guard case .hold(let segment) = turnStep, tracker.isStill(at: now) else { return }
                shotAngle = tracker.angle
                capture(segment: segment)
            case .continuous:
                guard let segment = currentSegment, !filled.contains(segment) else { return }
                capture(segment: segment)
            case .timed:
                guard now - lastShot >= interval else { return }
                capture(segment: filled.count)
            }
        }
    }

    private var turnStep: TurnStep? {
        guard let angle = tracker.angle, ProcessInfo.processInfo.systemUptime - tracker.lastSeen < 0.5 else { return nil }
        return TurntableTracker.guide(angle: angle, filled: filled, count: segmentCount, direction: turnDirection)
    }

    private func speak(_ text: String) {
        guard voiceEnabled, running, spoken != text else { return }
        spoken = text
        voice.say(text)
    }

    private func updateGuide(_ now: TimeInterval) {
        let fresh = now - tracker.lastSeen < 0.5
        visibleCodes = fresh ? tracker.visible : 0
        turnAngle = tracker.angle
        currentSegment = tracker.angle.map { TurntableTracker.nearest(angle: $0, count: segmentCount) }
        guard running else {
            turnSignal = visibleCodes >= 2 ? .good : .waiting
            turnText = visibleCodes >= 2 ? "\(visibleCodes) codes zichtbaar, klaar om te starten" : "Leg het draaivel op het plateau en zet de camera schuin erboven"
            return
        }
        if busy {
            turnSignal = .good
            turnText = "Niet aanraken, foto wordt gemaakt"
            return
        }
        guard fresh else {
            turnSignal = .waiting
            turnText = "Ik zie geen codes. Haal je hand weg of zet de camera hoger"
            if lostSince == nil { lostSince = now }
            if let lostSince, now - lostSince > 3 { speak("Ik zie de codes niet") }
            return
        }
        lostSince = nil
        guard let angle = tracker.angle, let step = turnStep else {
            turnSignal = .waiting
            turnText = visibleCodes < 2 ? "Er zijn minstens 2 codes nodig, zet de camera iets hoger" : "Niet draaien, ik bepaal de beginstand"
            return
        }
        if turnDirection == 0, let shotAngle, !filled.isEmpty {
            let moved = TurntableTracker.signed(angle - shotAngle)
            if abs(moved) > max(1.2, 120 / Double(segmentCount)) { turnDirection = moved > 0 ? 1 : -1 }
        }
        switch step {
        case .hold:
            turnSignal = .good
            turnText = "Stop, handen weg"
            speak("Stop")
        case .forward(let degrees):
            turnSignal = .forward
            turnText = "Draai nog \(max(1, Int(degrees.rounded())))° verder"
            speak("Verder")
        case .back(let degrees):
            turnSignal = .back
            turnText = "Te ver, draai \(max(1, Int(degrees.rounded())))° terug"
            speak("Te ver, iets terug")
        case .complete:
            turnSignal = .good
            turnText = "Helemaal rond"
        }
    }

    func captureManually() {
        guard ready, !busy else { return }
        capture(segment: nil)
    }

    private func capture(segment: Int?) {
        guard !busy, session.isRunning, let device else { return }
        guard FileTools.freeSpace() > 1_000_000_000 else {
            running = false
            status = "Minder dan 1 GB opslag vrij, maak eerst ruimte"
            return
        }
        busy = true
        lastShot = ProcessInfo.processInfo.systemUptime
        let number = nextNumber()
        let prefix = "\(round),\(number),\(lens.rawValue.replacingOccurrences(of: ",", with: ".")),\(CMTimeGetSeconds(device.exposureDuration)),\(device.iso),\(device.lensPosition)"
        pending = Pending(round: round, number: number, segment: segment, elevation: elevation, blur: blur, rowPrefix: prefix)
        let settings = AVCapturePhotoSettings(format: [
            AVVideoCodecKey: AVVideoCodecType.jpeg,
            AVVideoCompressionPropertiesKey: [AVVideoQualityKey: 0.97]
        ])
        settings.maxPhotoDimensions = output.maxPhotoDimensions
        settings.photoQualityPrioritization = .quality
        settings.flashMode = .off
        output.capturePhoto(with: settings, delegate: self)
    }

    private func nextNumber() -> Int {
        let start = String(format: "r%02d_", round)
        let folders = [project.images, project.rejected]
        let names = folders.flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) ?? [] }
        let numbers = names.compactMap { name -> Int? in
            guard name.hasPrefix(start) else { return nil }
            return Int(name.dropFirst(start.count).prefix(4))
        }
        return (numbers.max() ?? 0) + 1
    }

    private func finish(_ shot: Pending, accepted: Bool, score: Double, pixels: Double) {
        megapixels = pixels
        if accepted {
            scores.append(score)
            roundPhotos += 1
            totalPhotos += 1
            if let segment = shot.segment { filled.insert(segment) }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if running { status = "Foto \(roundPhotos) is scherp" }
            if filled.count >= segmentCount {
                running = false
                completed = true
                status = "Ronde \(round) is compleet"
                if trigger == .turntable, voiceEnabled { voice.say("Ronde klaar") }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        } else {
            rejectedPhotos += 1
            if let segment = shot.segment { retried.insert(segment) }
            status = "Foto was onscherp en wordt opnieuw gemaakt"
            spoken = ""
        }
        stillSince = nil
        busy = false
    }

    private func fail(_ text: String) {
        DispatchQueue.main.async {
            self.running = false
            self.busy = false
            self.pending = nil
            self.status = text
        }
    }

    private static func measure(_ data: Data) -> Double {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 2016
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return 0 }
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? ScanMath.sharpness(pixels: pixels, width: width, height: height) : 0
    }
}

extension PrecisionCamera: AVCaptureMetadataOutputObjectsDelegate {
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard trigger == .turntable, turnMode == .guided else { return }
        let samples = metadataObjects.compactMap { object -> MarkerSample? in
            guard let code = object as? AVMetadataMachineReadableCodeObject, let text = code.stringValue else { return nil }
            guard text.count == 3, text.hasPrefix("PS"), let id = Int(text.dropFirst(2)) else { return nil }
            return MarkerSample(id: id, corners: code.corners.map { PlanePoint(x: Double($0.x) - 0.5, y: Double($0.y) - 0.5) })
        }
        tracker.add(samples, time: ProcessInfo.processInfo.systemUptime, tracking: running)
    }
}

extension PrecisionCamera: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            fail("Foto mislukt: \(error.localizedDescription)")
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            fail("Foto kon niet worden gelezen")
            return
        }
        let dimensions = photo.resolvedSettings.photoDimensions
        let pixels = Double(dimensions.width) * Double(dimensions.height) / 1_000_000
        DispatchQueue.main.async {
            guard let shot = self.pending else { return }
            self.pending = nil
            let reference = self.scores.count >= 5 ? ScanMath.median(Array(self.scores.suffix(9))) : 0
            let secondTry = shot.segment.map { self.retried.contains($0) } ?? true
            let project = self.project
            self.fileQueue.async {
                let score = Self.measure(data)
                let accepted = secondTry || score >= reference * 0.4
                let folder = accepted ? project.images : project.rejected
                let name = String(format: "r%02d_%04d.jpg", shot.round, shot.number)
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try data.write(to: folder.appendingPathComponent(name), options: .atomic)
                } catch {
                    self.fail("Opslaan mislukt: \(error.localizedDescription)")
                    return
                }
                let log = project.url.appendingPathComponent("fotos.csv")
                if !FileManager.default.fileExists(atPath: log.path) {
                    FileTools.append("ronde,nummer,lens,sluitertijd_s,iso,lensstand,hoek_verticaal,onscherpte_px,scherpte,megapixels,goedgekeurd\n", to: log)
                }
                FileTools.append("\(shot.rowPrefix),\(shot.elevation),\(shot.blur),\(score),\(pixels),\(accepted ? 1 : 0)\n", to: log)
                DispatchQueue.main.async {
                    self.finish(shot, accepted: accepted, score: score, pixels: pixels)
                }
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let error { fail("Foto mislukt: \(error.localizedDescription)") }
    }
}
