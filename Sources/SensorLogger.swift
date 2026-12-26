import CoreMotion
import Foundation

final class SensorLogger {
    private let motion = CMMotionManager()
    private let altimeter = CMAltimeter()
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    private var handle: FileHandle?
    private var pressureHandle: FileHandle?
    private var buffer = Data()

    func start(in folder: URL) {
        let motionFile = folder.appendingPathComponent("sensoren.csv")
        let pressureFile = folder.appendingPathComponent("luchtdruk.csv")
        try? Data("tijd_s,versnelling_x_g,versnelling_y_g,versnelling_z_g,zwaartekracht_x_g,zwaartekracht_y_g,zwaartekracht_z_g,gyro_x_rad_s,gyro_y_rad_s,gyro_z_rad_s,magneet_x_ut,magneet_y_ut,magneet_z_ut,quaternion_w,quaternion_x,quaternion_y,quaternion_z\n".utf8).write(to: motionFile)
        try? Data("tijd_s,druk_kpa,relatieve_hoogte_m\n".utf8).write(to: pressureFile)
        handle = try? FileHandle(forWritingTo: motionFile)
        pressureHandle = try? FileHandle(forWritingTo: pressureFile)
        _ = try? handle?.seekToEnd()
        _ = try? pressureHandle?.seekToEnd()
        motion.deviceMotionUpdateInterval = 0.01
        motion.startDeviceMotionUpdates(using: .xArbitraryCorrectedZVertical, to: queue) { [weak self] data, _ in
            guard let self, let data else { return }
            let force = data.userAcceleration
            let gravity = data.gravity
            let rate = data.rotationRate
            let field = data.magneticField.field
            let turn = data.attitude.quaternion
            let values: [Double] = [
                data.timestamp, force.x, force.y, force.z, gravity.x, gravity.y, gravity.z,
                rate.x, rate.y, rate.z, field.x, field.y, field.z, turn.w, turn.x, turn.y, turn.z
            ]
            self.buffer.append(Data((values.map { String($0) }.joined(separator: ",") + "\n").utf8))
            if self.buffer.count > 32_000 { self.flush() }
        }
        if CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.startRelativeAltitudeUpdates(to: queue) { [weak self] data, _ in
                guard let self, let data else { return }
                let row = "\(data.timestamp),\(data.pressure.doubleValue),\(data.relativeAltitude.doubleValue)\n"
                try? self.pressureHandle?.write(contentsOf: Data(row.utf8))
            }
        }
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        altimeter.stopRelativeAltitudeUpdates()
        queue.addOperation { [self] in
            flush()
            try? handle?.close()
            try? pressureHandle?.close()
            handle = nil
            pressureHandle = nil
        }
    }

    private func flush() {
        try? handle?.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }
}
