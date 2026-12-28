import Foundation

struct PlanePoint {
    var x: Double
    var y: Double
}

struct MarkerSample {
    let id: Int
    let corners: [PlanePoint]
}

enum TurnStep: Equatable {
    case hold(segment: Int)
    case forward(degrees: Double)
    case back(degrees: Double)
    case complete
}

final class TurntableTracker {
    static let markerCount = 8

    private(set) var angle: Double?
    private(set) var visible = 0
    private(set) var lastSeen: TimeInterval = -100
    private var transform: [Double]?
    private var order = [0, 1, 2, 3]
    private var gathered: [[MarkerSample]] = []
    private var raw: [Double] = []
    private var history: [(time: TimeInterval, angle: Double)] = []

    static let orders: [[Int]] = [
        [0, 1, 2, 3], [1, 2, 3, 0], [2, 3, 0, 1], [3, 0, 1, 2],
        [0, 3, 2, 1], [3, 2, 1, 0], [2, 1, 0, 3], [1, 0, 3, 2]
    ]

    func reset() {
        angle = nil
        transform = nil
        gathered = []
        raw = []
        history = []
    }

    static func sheetCorners(_ id: Int) -> [PlanePoint] {
        let turn = (45 * Double(id) - 90) * Double.pi / 180
        let local = [(-0.15, 0.95), (-0.15, 0.65), (0.15, 0.65), (0.15, 0.95)]
        return local.map { PlanePoint(x: $0.0 * cos(turn) - $0.1 * sin(turn), y: $0.0 * sin(turn) + $0.1 * cos(turn)) }
    }

    static func normalize(_ degrees: Double) -> Double {
        let value = degrees.truncatingRemainder(dividingBy: 360)
        return value < 0 ? value + 360 : value
    }

    static func signed(_ degrees: Double) -> Double {
        let value = normalize(degrees)
        return value > 180 ? value - 360 : value
    }

    func add(_ samples: [MarkerSample], time: TimeInterval, tracking: Bool) {
        let valid = samples.filter { (0..<Self.markerCount).contains($0.id) && $0.corners.count == 4 }
        visible = valid.count
        guard !valid.isEmpty else { return }
        lastSeen = time
        guard tracking else { return }
        guard let transform else {
            gather(valid)
            return
        }
        guard let measured = measure(valid, transform: transform) else { return }
        raw.append(measured)
        if raw.count > 5 { raw.removeFirst() }
        let base = raw[raw.count - 1]
        let offsets = raw.map { Self.signed($0 - base) }.sorted()
        let smooth = Self.normalize(base + offsets[offsets.count / 2])
        angle = smooth
        history.append((time, smooth))
        history.removeAll { time - $0.time > 0.7 }
    }

    func isStill(at time: TimeInterval) -> Bool {
        guard let first = history.first, let last = history.last, history.count >= 4 else { return false }
        guard time - last.time < 0.4, last.time - first.time >= 0.45 else { return false }
        let offsets = history.map { Self.signed($0.angle - last.angle) }
        return (offsets.max() ?? 0) - (offsets.min() ?? 0) < 0.8
    }

    private func gather(_ samples: [MarkerSample]) {
        guard samples.count >= 2 else { return }
        if let previous = gathered.last {
            for sample in samples {
                guard let match = previous.first(where: { $0.id == sample.id }) else { continue }
                let moved = zip(match.corners, sample.corners).map { hypot($0.x - $1.x, $0.y - $1.y) }.max() ?? 0
                if moved > 0.004 {
                    gathered = []
                    break
                }
            }
        }
        gathered.append(samples)
        guard gathered.count >= 8 else { return }
        let all = gathered.flatMap { $0 }
        var best: (error: Double, transform: [Double], order: [Int])?
        for candidate in Self.orders {
            var image: [PlanePoint] = []
            var sheet: [PlanePoint] = []
            for sample in all {
                image += candidate.map { sample.corners[$0] }
                sheet += Self.sheetCorners(sample.id)
            }
            guard let solution = Self.homography(from: image, to: sheet) else { continue }
            var error = 0.0
            for (point, target) in zip(image, sheet) {
                let mapped = Self.apply(solution, point)
                error += hypot(mapped.x - target.x, mapped.y - target.y)
            }
            error /= Double(image.count)
            if error < best?.error ?? Double.infinity { best = (error, solution, candidate) }
        }
        gathered = []
        guard let best, best.error < 0.05 else { return }
        order = best.order
        transform = best.transform
    }

    private func measure(_ samples: [MarkerSample], transform: [Double]) -> Double? {
        var before: [PlanePoint] = []
        var after: [PlanePoint] = []
        for sample in samples {
            before += Self.sheetCorners(sample.id)
            after += order.map { Self.apply(transform, sample.corners[$0]) }
        }
        let count = Double(before.count)
        let centerA = PlanePoint(x: before.map(\.x).reduce(0, +) / count, y: before.map(\.y).reduce(0, +) / count)
        let centerB = PlanePoint(x: after.map(\.x).reduce(0, +) / count, y: after.map(\.y).reduce(0, +) / count)
        var dot = 0.0
        var cross = 0.0
        var size = 0.0
        for (a, b) in zip(before, after) {
            let ax = a.x - centerA.x
            let ay = a.y - centerA.y
            let bx = b.x - centerB.x
            let by = b.y - centerB.y
            dot += ax * bx + ay * by
            cross += ax * by - ay * bx
            size += ax * ax + ay * ay
        }
        let scale = hypot(dot, cross) / size
        guard scale > 0.75, scale < 1.33 else { return nil }
        return Self.normalize(atan2(cross, dot) * 180 / Double.pi)
    }

    static func apply(_ h: [Double], _ p: PlanePoint) -> PlanePoint {
        let w = h[6] * p.x + h[7] * p.y + 1
        return PlanePoint(x: (h[0] * p.x + h[1] * p.y + h[2]) / w, y: (h[3] * p.x + h[4] * p.y + h[5]) / w)
    }

    static func homography(from source: [PlanePoint], to target: [PlanePoint]) -> [Double]? {
        guard source.count == target.count, source.count >= 4 else { return nil }
        var matrix = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 8)
        for (s, t) in zip(source, target) {
            let rows: [([Double], Double)] = [
                ([s.x, s.y, 1, 0, 0, 0, -t.x * s.x, -t.x * s.y], t.x),
                ([0, 0, 0, s.x, s.y, 1, -t.y * s.x, -t.y * s.y], t.y)
            ]
            for (row, value) in rows {
                for i in 0..<8 {
                    for j in 0..<8 { matrix[i][j] += row[i] * row[j] }
                    matrix[i][8] += row[i] * value
                }
            }
        }
        for column in 0..<8 {
            guard let pivot = (column..<8).max(by: { abs(matrix[$0][column]) < abs(matrix[$1][column]) }) else { return nil }
            guard abs(matrix[pivot][column]) > 1e-12 else { return nil }
            matrix.swapAt(column, pivot)
            for row in 0..<8 where row != column {
                let factor = matrix[row][column] / matrix[column][column]
                for index in column..<9 { matrix[row][index] -= factor * matrix[column][index] }
            }
        }
        return (0..<8).map { matrix[$0][8] / matrix[$0][$0] }
    }

    static func nearest(angle: Double, count: Int) -> Int {
        Int((normalize(angle) / 360 * Double(count)).rounded()) % count
    }

    static func guide(angle: Double, filled: Set<Int>, count: Int, direction: Int) -> TurnStep {
        guard filled.count < count else { return .complete }
        let step = 360 / Double(count)
        let way = direction < 0 ? -1 : 1
        let near = nearest(angle: angle, count: count)
        let offset = signed(Double(near) * step - angle)
        func index(_ value: Int) -> Int { ((value % count) + count) % count }
        func instruct(_ degrees: Double) -> TurnStep {
            if direction == 0 { return .forward(degrees: abs(degrees)) }
            return degrees * Double(way) >= 0 ? .forward(degrees: abs(degrees)) : .back(degrees: abs(degrees))
        }
        if direction != 0 {
            let previous = index(near - way)
            if !filled.contains(near), !filled.contains(previous), filled.contains(index(near - 2 * way)) {
                return instruct(offset - Double(way) * step)
            }
        }
        if !filled.contains(near) {
            return abs(offset) <= step * 0.3 ? .hold(segment: near) : instruct(offset)
        }
        guard let ahead = (1..<count).first(where: { !filled.contains(index(near + $0 * way)) }),
              let behind = (1..<count).first(where: { !filled.contains(index(near - $0 * way)) }) else { return .complete }
        let useAhead = Double(ahead) * step <= 180 || ahead <= behind
        return instruct(offset + Double(useAhead ? ahead : -behind) * Double(way) * step)
    }
}
