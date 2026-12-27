import Foundation

enum ScanMath {
    static func azimuth(m31: Double, m32: Double) -> Double? {
        let x = -m31
        let y = -m32
        guard (x * x + y * y).squareRoot() > 0.15 else { return nil }
        let degrees = atan2(y, x) * 180 / Double.pi
        return degrees < 0 ? degrees + 360 : degrees
    }

    static func elevation(m33: Double) -> Double {
        asin(max(-1, min(1, -m33))) * 180 / Double.pi
    }

    static func segment(azimuth: Double, count: Int) -> Int {
        let index = Int(azimuth / 360 * Double(count))
        return max(0, min(count - 1, index))
    }

    static func focalPixels(width: Double, fieldOfView: Double) -> Double {
        width / 2 / tan(fieldOfView * Double.pi / 360)
    }

    static func blurPixels(rotationRate: Double, exposure: Double, focalPixels: Double) -> Double {
        rotationRate * exposure * focalPixels
    }

    static func exposure(duration: Double, iso: Double, minISO: Double, maxISO: Double, maxDuration: Double, tripod: Bool) -> (duration: Double, iso: Double) {
        let light = duration * iso
        if tripod {
            let longest = min(0.25, maxDuration)
            let newDuration = min(longest, light / minISO)
            return (newDuration, min(maxISO, max(minISO, light / newDuration)))
        }
        let highest = min(maxISO, max(400, iso))
        let newISO = min(highest, max(minISO, max(iso, light * 250)))
        return (light / newISO, newISO)
    }

    static func turntableShutter(secondsPerTurn: Double, focalPixels: Double) -> Double {
        let pixelsPerSecond = 2 * Double.pi / secondsPerTurn * 0.25 * focalPixels
        return min(1.0 / 30, max(1.0 / 1000, 1 / pixelsPerSecond))
    }

    static func turntableExposure(duration: Double, iso: Double, minISO: Double, maxISO: Double, target: Double) -> (duration: Double, iso: Double) {
        let light = duration * iso
        let newISO = min(min(maxISO, 800), max(minISO, light / target))
        return (min(target, light / newISO), newISO)
    }

    static func turntableSegment(elapsed: Double, secondsPerTurn: Double, count: Int) -> Int {
        let turns = max(0, elapsed) / secondsPerTurn
        return min(count - 1, Int((turns - turns.rounded(.down)) * Double(count)))
    }

    static func sharpness(pixels: [UInt8], width: Int, height: Int) -> Double {
        guard width > 4, height > 4, pixels.count >= width * height else { return 0 }
        var sum = 0.0
        var squares = 0.0
        var count = 0.0
        for y in (height / 5)..<(height * 4 / 5) {
            for x in (width / 5)..<(width * 4 / 5) {
                let i = y * width + x
                let value = 4 * Int(pixels[i]) - Int(pixels[i - 1]) - Int(pixels[i + 1]) - Int(pixels[i - width]) - Int(pixels[i + width])
                let number = Double(value)
                sum += number
                squares += number * number
                count += 1
            }
        }
        let mean = sum / count
        return squares / count - mean * mean
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }
}

struct VoxelKey: Hashable {
    let x: Int32
    let y: Int32
    let z: Int32
}

struct Voxel {
    var x: Float = 0
    var y: Float = 0
    var z: Float = 0
    var r: Float = 0
    var g: Float = 0
    var b: Float = 0
    var weight: Float = 0
    var hits: Int32 = 0
}

struct VoxelGrid {
    let size: Float
    let limit: Int
    private(set) var cells: [VoxelKey: Voxel] = [:]

    init(size: Float, limit: Int = 3_000_000) {
        self.size = size
        self.limit = limit
    }

    var isFull: Bool { cells.count >= limit }

    mutating func add(x: Float, y: Float, z: Float, r: Float, g: Float, b: Float, distance: Float) {
        let key = VoxelKey(x: Int32((x / size).rounded(.down)), y: Int32((y / size).rounded(.down)), z: Int32((z / size).rounded(.down)))
        if isFull && cells[key] == nil { return }
        let weight = 1 / max(0.04, distance * distance)
        let baseX = Float(key.x) * size
        let baseY = Float(key.y) * size
        let baseZ = Float(key.z) * size
        cells[key, default: Voxel()].merge(x: x - baseX, y: y - baseY, z: z - baseZ, r: r, g: g, b: b, weight: weight)
    }

    func ply(minimumHits: Int32) -> (data: Data, points: Int) {
        let kept = cells.filter { $0.value.hits >= minimumHits }
        let header = "ply\nformat binary_little_endian 1.0\nelement vertex \(kept.count)\nproperty float x\nproperty float y\nproperty float z\nproperty uchar red\nproperty uchar green\nproperty uchar blue\nproperty int hits\nend_header\n"
        var data = Data(header.utf8)
        data.reserveCapacity(data.count + kept.count * 19)
        for (key, cell) in kept {
            let px = Float(key.x) * size + cell.x / cell.weight
            let py = Float(key.y) * size + cell.y / cell.weight
            let pz = Float(key.z) * size + cell.z / cell.weight
            for value in [px, py, pz] {
                withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) }
            }
            for value in [cell.r, cell.g, cell.b] {
                data.append(UInt8(max(0, min(255, value / cell.weight))))
            }
            withUnsafeBytes(of: cell.hits.littleEndian) { data.append(contentsOf: $0) }
        }
        return (data, kept.count)
    }
}

extension Voxel {
    mutating func merge(x: Float, y: Float, z: Float, r: Float, g: Float, b: Float, weight: Float) {
        self.x += x * weight
        self.y += y * weight
        self.z += z * weight
        self.r += r * weight
        self.g += g * weight
        self.b += b * weight
        self.weight += weight
        hits += 1
    }
}
