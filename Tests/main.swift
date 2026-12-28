import Foundation

func check(_ value: Bool, _ text: String) {
    print(value ? "goed: \(text)" : "FOUT: \(text)")
    if !value { exit(1) }
}

let camera = [1.05, 0.08, 0.02, -0.05, 0.62, -0.04, 0.03, -0.28]

func photo(_ ids: [Int], turn: Double, offsetX: Double, order: [Int], noise: Double) -> [MarkerSample] {
    let radians = turn * Double.pi / 180
    return ids.map { id in
        let points = TurntableTracker.sheetCorners(id).map { p -> PlanePoint in
            let x = p.x + offsetX
            let turned = PlanePoint(x: x * cos(radians) - p.y * sin(radians), y: x * sin(radians) + p.y * cos(radians))
            let seen = TurntableTracker.apply(camera, turned)
            return PlanePoint(x: seen.x * 0.35 + Double.random(in: -noise...noise), y: seen.y * 0.45 + Double.random(in: -noise...noise))
        }
        return MarkerSample(id: id, corners: order.map { points[$0] })
    }
}

for order in TurntableTracker.orders {
    let tracker = TurntableTracker()
    var time = 0.0
    var worst = 0.0
    for _ in 0..<8 {
        tracker.add(photo([4, 5, 6, 7, 0], turn: 0, offsetX: 0.03, order: order, noise: 0.0002), time: time, tracking: true)
        time += 0.05
    }
    for turn in stride(from: 0.0, to: 720.0, by: 7.0) {
        let first = Int((270 - turn) / 45) + 32
        for _ in 0..<24 {
            tracker.add(photo([first % 8, (first + 1) % 8, (first + 7) % 8], turn: turn, offsetX: 0.03, order: order, noise: 0.0002), time: time, tracking: true)
            time += 0.05
        }
        guard let angle = tracker.angle else {
            check(false, "hoek gemeten")
            break
        }
        worst = max(worst, abs(TurntableTracker.signed(angle - turn)))
        if !tracker.isStill(at: time) { check(false, "stilstand herkend") }
    }
    check(worst < 1, "hoekfout hoogstens \(worst) graden")
}

let moving = TurntableTracker()
var clock = 0.0
for index in 0..<60 {
    moving.add(photo([5, 6, 7], turn: index < 10 ? 0 : Double(index - 10), offsetX: 0, order: [0, 1, 2, 3], noise: 0), time: clock, tracking: true)
    clock += 0.05
}
check(!moving.isStill(at: clock), "beweging herkend")

check(TurntableTracker.guide(angle: 0.4, filled: [], count: 72, direction: 0) == .hold(segment: 0), "eerste foto")
check(TurntableTracker.guide(angle: 0, filled: [0], count: 72, direction: 0) == .forward(degrees: 5), "draai verder")
check(TurntableTracker.guide(angle: 3, filled: [0], count: 72, direction: 1) == .forward(degrees: 2), "bijna goed")
check(TurntableTracker.guide(angle: 357, filled: [0], count: 72, direction: -1) == .forward(degrees: 2), "andere draairichting")
check(TurntableTracker.guide(angle: 5.5, filled: [0], count: 72, direction: 1) == .hold(segment: 1), "stop")
check(TurntableTracker.guide(angle: 9, filled: [0], count: 72, direction: 1) == .back(degrees: 4), "te ver")
check(TurntableTracker.guide(angle: 20, filled: [0], count: 72, direction: 1) == .hold(segment: 4), "doorgaan na sprong")
check(TurntableTracker.guide(angle: 0, filled: Set(0..<72).subtracting([3]), count: 72, direction: 1) == .forward(degrees: 15), "gat vullen")
check(TurntableTracker.guide(angle: 0, filled: Set(0..<72).subtracting([69]), count: 72, direction: 1) == .back(degrees: 15), "gat achteraf vullen")
check(TurntableTracker.guide(angle: 0, filled: Set(0..<72), count: 72, direction: 1) == .complete, "rond")

for count in [36, 72, 120] {
    for way in [1, -1] {
        var filled: Set<Int> = []
        var angle = 0.0
        var direction = 0
        var moves = 0
        while filled.count < count, moves < 5000 {
            moves += 1
            switch TurntableTracker.guide(angle: angle, filled: filled, count: count, direction: direction) {
            case .hold(let segment): filled.insert(segment)
            case .forward(let degrees): angle += Double(way) * degrees * Double.random(in: 0.6...1.5)
            case .back(let degrees): angle -= Double(way) * degrees * Double.random(in: 0.6...1.4)
            case .complete: break
            }
            if !filled.isEmpty, abs(angle) > 0.1 { direction = way }
        }
        check(filled.count == count, "volle ronde met de hand, \(count) foto's in \(moves) stappen")
    }
}
