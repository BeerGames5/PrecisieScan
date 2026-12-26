import Foundation

enum ScanKind: String, Codable, CaseIterable, Identifiable {
    case precision
    case object
    case lidar

    var id: String { rawValue }

    var title: String {
        switch self {
        case .precision: return "Precisiescan"
        case .object: return "Snelle objectscan"
        case .lidar: return "LiDAR en sensoren"
        }
    }

    var detail: String {
        switch self {
        case .precision: return "48MP-foto's in meerdere rondes, voor het fijnste model op je pc"
        case .object: return "Begeleide scan met direct een model op de iPhone"
        case .lidar: return "Puntenwolk, dieptebeelden en ruwe sensordata"
        }
    }

    var icon: String {
        switch self {
        case .precision: return "camera.aperture"
        case .object: return "cube.transparent"
        case .lidar: return "sensor.tag.radiowaves.forward"
        }
    }

    var prefix: String {
        switch self {
        case .precision: return "Precisie"
        case .object: return "Object"
        case .lidar: return "Lidar"
        }
    }
}

struct ScanProject: Identifiable, Codable, Hashable {
    var id: String { folder }
    let folder: String
    let kind: ScanKind
    let created: Date

    var url: URL {
        ScanStore.root.appendingPathComponent(folder, isDirectory: true)
    }

    var images: URL {
        url.appendingPathComponent("images", isDirectory: true)
    }

    var rejected: URL {
        url.appendingPathComponent("afgekeurd", isDirectory: true)
    }

    var checkpoints: URL {
        url.appendingPathComponent("checkpoints", isDirectory: true)
    }

    var model: URL {
        url.appendingPathComponent("model.usdz")
    }
}

final class ScanStore: ObservableObject {
    static let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    @Published private(set) var projects: [ScanProject] = []
    @Published private(set) var revision = 0

    init() {
        reload()
    }

    func reload() {
        let decoder = JSONDecoder()
        let folders = (try? FileManager.default.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? []
        projects = folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("project.json")) else { return nil }
            guard let stored = try? decoder.decode(ScanProject.self, from: data) else { return nil }
            return ScanProject(folder: folder.lastPathComponent, kind: stored.kind, created: stored.created)
        }
        .sorted { $0.created > $1.created }
        revision += 1
    }

    func removeEmpty() {
        for project in projects {
            let cloud = project.url.appendingPathComponent("puntenwolk.ply").path
            let empty = project.kind == .lidar
                ? !FileManager.default.fileExists(atPath: cloud) && FileTools.count(in: project.url) <= 1
                : FileTools.count(in: project.images) == 0
            if empty { try? FileManager.default.removeItem(at: project.url) }
        }
        reload()
    }

    func create(_ kind: ScanKind) throws -> ScanProject {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let project = ScanProject(folder: "\(kind.prefix)_\(formatter.string(from: Date()))", kind: kind, created: Date())
        let manager = FileManager.default
        try manager.createDirectory(at: project.url, withIntermediateDirectories: true)
        if kind != .lidar {
            try manager.createDirectory(at: project.images, withIntermediateDirectories: true)
        }
        if kind == .object {
            try manager.createDirectory(at: project.checkpoints, withIntermediateDirectories: true)
        }
        try JSONEncoder().encode(project).write(to: project.url.appendingPathComponent("project.json"))
        reload()
        return project
    }

    func delete(_ project: ScanProject) {
        try? FileManager.default.removeItem(at: project.url)
        reload()
    }
}

enum FileTools {
    static func size(of folder: URL) -> Int64 {
        let keys: [URLResourceKey] = [.fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            total += Int64((try? file.resourceValues(forKeys: Set(keys)))?.fileSize ?? 0)
        }
        return total
    }

    static func count(in folder: URL) -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).count
    }

    static func freeSpace() -> Int64 {
        let values = try? ScanStore.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    static func zip(_ folder: URL) throws -> URL {
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(folder.lastPathComponent + ".zip")
        try? FileManager.default.removeItem(at: target)
        var coordinationError: NSError?
        var moveError: Error?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinationError) { temporary in
            do {
                try FileManager.default.copyItem(at: temporary, to: target)
            } catch {
                moveError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let moveError { throw moveError }
        return target
    }

    static func append(_ text: String, to url: URL) {
        let data = Data(text.utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}
