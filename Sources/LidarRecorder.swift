import ARKit
import CoreImage
import UIKit

final class LidarRecorder: NSObject, ObservableObject, ARSessionDelegate {
    let session = ARSession()

    @Published var voxelMillimeters = 4.0
    @Published var maximumDistance = 1.5
    @Published var saveFrames = true
    @Published private(set) var recording = false
    @Published private(set) var saving = false
    @Published private(set) var finished = false
    @Published private(set) var points = 0
    @Published private(set) var frames = 0
    @Published private(set) var status = "Richt op wat je wilt scannen"

    private let project: ScanProject
    private let queue = DispatchQueue(label: "precisie.lidar", qos: .userInitiated)
    private let sensors = SensorLogger()
    private let context = CIContext()
    private var active = false
    private var grid = VoxelGrid(size: 0.004)
    private var limit: Float = 1.5
    private var storesFrames = true
    private var lastTime = 0.0
    private var lastPose: simd_float4x4?
    private var lastSavedPose: simd_float4x4?
    private var frameNumber = 0

    init(project: ScanProject) {
        self.project = project
        super.init()
        session.delegate = self
        session.delegateQueue = queue
    }

    private var frameFolder: URL {
        project.url.appendingPathComponent("frames", isDirectory: true)
    }

    func open() {
        guard ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) else {
            status = "Dit toestel heeft geen LiDAR"
            return
        }
        UIApplication.shared.isIdleTimerDisabled = true
        let configuration = ARWorldTrackingConfiguration()
        configuration.frameSemantics = .sceneDepth
        session.run(configuration)
    }

    func close() {
        if recording { stop() }
        session.pause()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func start() {
        guard !recording, !finished else { return }
        try? FileManager.default.createDirectory(at: frameFolder, withIntermediateDirectories: true)
        let size = Float(voxelMillimeters / 1000)
        let distance = Float(maximumDistance)
        let store = saveFrames
        recording = true
        status = "Beweeg langzaam en scan elk deel meerdere keren"
        sensors.start(in: project.url)
        queue.async { [self] in
            grid = VoxelGrid(size: size)
            limit = distance
            storesFrames = store
            lastPose = nil
            lastSavedPose = nil
            active = true
        }
    }

    func stop() {
        guard recording else { return }
        recording = false
        saving = true
        status = "Puntenwolk opslaan"
        sensors.stop()
        queue.async { [self] in
            active = false
            let clean = grid.ply(minimumHits: 5)
            let all = grid.ply(minimumHits: 1)
            var text = "\(clean.points) betrouwbare punten opgeslagen"
            do {
                try clean.data.write(to: project.url.appendingPathComponent("puntenwolk.ply"))
                try all.data.write(to: project.url.appendingPathComponent("puntenwolk_alles.ply"))
            } catch {
                text = "Opslaan mislukt: \(error.localizedDescription)"
            }
            grid = VoxelGrid(size: grid.size)
            let result = text
            DispatchQueue.main.async {
                self.saving = false
                self.finished = true
                self.status = result
            }
        }
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard active, frame.timestamp - lastTime >= 0.1 else { return }
        let elapsed = Float(frame.timestamp - lastTime)
        lastTime = frame.timestamp
        guard case .normal = frame.camera.trackingState else {
            lastPose = nil
            publish("Positie zoeken, beweeg rustig")
            return
        }
        let pose = frame.camera.transform
        defer { lastPose = pose }
        guard let previous = lastPose else { return }
        let change = Self.difference(previous, pose)
        guard change.distance / elapsed < 0.25, change.angle / elapsed < 0.6 else {
            publish("Te snel, beweeg langzamer")
            return
        }
        guard let depth = frame.sceneDepth else { return }
        integrate(frame, depth: depth)
        if storesFrames {
            let moved = lastSavedPose.map { Self.difference($0, pose) }
            if moved == nil || moved!.distance > 0.04 || moved!.angle > 0.1 {
                if FileTools.freeSpace() > 1_000_000_000 {
                    save(frame, depth: depth)
                    lastSavedPose = pose
                } else {
                    storesFrames = false
                }
            }
        }
        publish(grid.isFull ? "Maximum aantal punten bereikt" : "Goed tempo")
    }

    private func publish(_ text: String) {
        let count = grid.cells.count
        let saved = frameNumber
        DispatchQueue.main.async {
            guard self.recording else { return }
            self.points = count
            self.frames = saved
            self.status = text
        }
    }

    private static func difference(_ a: simd_float4x4, _ b: simd_float4x4) -> (distance: Float, angle: Float) {
        let offset = b.columns.3 - a.columns.3
        let distance = simd_length(SIMD3<Float>(offset.x, offset.y, offset.z))
        let trace = simd_dot(a.columns.0, b.columns.0) + simd_dot(a.columns.1, b.columns.1) + simd_dot(a.columns.2, b.columns.2)
        return (distance, acos(max(-1, min(1, (trace - 1) / 2))))
    }

    private func integrate(_ frame: ARFrame, depth: ARDepthData) {
        guard let confidence = depth.confidenceMap else { return }
        let map = depth.depthMap
        let image = frame.capturedImage
        for buffer in [map, confidence, image] { CVPixelBufferLockBaseAddress(buffer, .readOnly) }
        defer {
            for buffer in [map, confidence, image] { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        }
        guard let depthBase = CVPixelBufferGetBaseAddress(map),
              let confidenceBase = CVPixelBufferGetBaseAddress(confidence),
              let lumaBase = CVPixelBufferGetBaseAddressOfPlane(image, 0),
              let chromaBase = CVPixelBufferGetBaseAddressOfPlane(image, 1) else { return }
        let width = CVPixelBufferGetWidth(map)
        let height = CVPixelBufferGetHeight(map)
        let depthRow = CVPixelBufferGetBytesPerRow(map)
        let confidenceRow = CVPixelBufferGetBytesPerRow(confidence)
        let lumaRow = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        let chromaRow = CVPixelBufferGetBytesPerRowOfPlane(image, 1)
        let imageWidth = CVPixelBufferGetWidth(image)
        let imageHeight = CVPixelBufferGetHeight(image)
        let scaleX = Float(imageWidth) / Float(width)
        let scaleY = Float(imageHeight) / Float(height)
        let intrinsics = frame.camera.intrinsics
        let fx = intrinsics.columns.0.x
        let fy = intrinsics.columns.1.y
        let cx = intrinsics.columns.2.x
        let cy = intrinsics.columns.2.y
        let pose = frame.camera.transform
        for row in 0..<height {
            let depthLine = (depthBase + row * depthRow).assumingMemoryBound(to: Float32.self)
            let confidenceLine = (confidenceBase + row * confidenceRow).assumingMemoryBound(to: UInt8.self)
            let v = (Float(row) + 0.5) * scaleY
            let imageY = min(imageHeight - 1, Int(v))
            let luma = (lumaBase + imageY * lumaRow).assumingMemoryBound(to: UInt8.self)
            let chroma = (chromaBase + (imageY / 2) * chromaRow).assumingMemoryBound(to: UInt8.self)
            for column in 0..<width {
                let distance = depthLine[column]
                guard distance > 0.1, distance <= limit, confidenceLine[column] == 2 else { continue }
                let u = (Float(column) + 0.5) * scaleX
                let local = SIMD4<Float>((u - cx) * distance / fx, -(v - cy) * distance / fy, -distance, 1)
                let world = pose * local
                let imageX = min(imageWidth - 1, Int(u))
                let brightness = Float(luma[imageX])
                let cb = Float(chroma[(imageX / 2) * 2]) - 128
                let cr = Float(chroma[(imageX / 2) * 2 + 1]) - 128
                let red = max(0, min(255, brightness + 1.402 * cr))
                let green = max(0, min(255, brightness - 0.344 * cb - 0.714 * cr))
                let blue = max(0, min(255, brightness + 1.772 * cb))
                grid.add(x: world.x, y: world.y, z: world.z, r: red, g: green, b: blue, distance: distance)
            }
        }
    }

    private func save(_ frame: ARFrame, depth: ARDepthData) {
        frameNumber += 1
        let name = String(format: "%05d", frameNumber)
        let picture = CIImage(cvPixelBuffer: frame.capturedImage)
        if let space = CGColorSpace(name: CGColorSpace.sRGB),
           let jpeg = context.jpegRepresentation(of: picture, colorSpace: space, options: [:]) {
            try? jpeg.write(to: frameFolder.appendingPathComponent(name + ".jpg"))
        }
        try? Self.bytes(depth.depthMap, pixelSize: 4).write(to: frameFolder.appendingPathComponent(name + "_diepte.f32"))
        if let confidence = depth.confidenceMap {
            try? Self.bytes(confidence, pixelSize: 1).write(to: frameFolder.appendingPathComponent(name + "_zekerheid.u8"))
        }
        let pose = frame.camera.transform
        let intrinsics = frame.camera.intrinsics
        let info: [String: Any] = [
            "tijd": frame.timestamp,
            "foto_breedte": CVPixelBufferGetWidth(frame.capturedImage),
            "foto_hoogte": CVPixelBufferGetHeight(frame.capturedImage),
            "diepte_breedte": CVPixelBufferGetWidth(depth.depthMap),
            "diepte_hoogte": CVPixelBufferGetHeight(depth.depthMap),
            "fx": Double(intrinsics.columns.0.x),
            "fy": Double(intrinsics.columns.1.y),
            "cx": Double(intrinsics.columns.2.x),
            "cy": Double(intrinsics.columns.2.y),
            "camera_naar_wereld_kolommen": [pose.columns.0, pose.columns.1, pose.columns.2, pose.columns.3].map { column in
                [Double(column.x), Double(column.y), Double(column.z), Double(column.w)]
            }
        ]
        if let json = try? JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys]) {
            try? json.write(to: frameFolder.appendingPathComponent(name + ".json"))
        }
    }

    private static func bytes(_ buffer: CVPixelBuffer, pixelSize: Int) -> Data {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return Data() }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let used = CVPixelBufferGetWidth(buffer) * pixelSize
        var data = Data(capacity: used * CVPixelBufferGetHeight(buffer))
        for row in 0..<CVPixelBufferGetHeight(buffer) {
            data.append((base + row * rowBytes).assumingMemoryBound(to: UInt8.self), count: used)
        }
        return data
    }
}
