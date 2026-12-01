import ArgumentParser
import Foundation
import XUtils

public struct CleanTarget: Codable, Sendable, Equatable {
    public var name: String
    public var path: String
    public var sizeBytes: Int64
    public var formattedSize: String
    public var existed: Bool
    public var removed: Bool

    public init(
        name: String,
        path: String,
        sizeBytes: Int64,
        formattedSize: String,
        existed: Bool,
        removed: Bool
    ) {
        self.name = name
        self.path = path
        self.sizeBytes = sizeBytes
        self.formattedSize = formattedSize
        self.existed = existed
        self.removed = removed
    }
}

public struct CleanResult: Codable, Sendable, Equatable {
    public var dryRun: Bool
    public var targets: [CleanTarget]
    public var totalBytesFreed: Int64
    public var formattedTotal: String

    public init(
        dryRun: Bool,
        targets: [CleanTarget],
        totalBytesFreed: Int64,
        formattedTotal: String
    ) {
        self.dryRun = dryRun
        self.targets = targets
        self.totalBytesFreed = totalBytesFreed
        self.formattedTotal = formattedTotal
    }
}

public enum CleanService {
    public static func clean(
        projectDirectory: URL? = nil,
        includeProjectBuild: Bool = true,
        includeCache: Bool = false,
        dryRun: Bool = false,
        cacheDirectory: URL? = nil
    ) throws -> CleanResult {
        let projectDir = (projectDirectory ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
            .standardizedFileURL
        let resolvedCacheDir = (cacheDirectory ?? XToolCache.directory).standardizedFileURL

        var candidates: [(name: String, url: URL)] = []
        if includeProjectBuild {
            candidates.append(("xtool build output", projectDir.appendingPathComponent("xtool")))
            candidates.append(("SwiftPM .build directory", projectDir.appendingPathComponent(".build")))
        }
        if includeCache {
            candidates.append(("devxtool cache", resolvedCacheDir))
        }

        var targets: [CleanTarget] = []
        var totalFreed: Int64 = 0

        for candidate in candidates {
            let exists = FileManager.default.fileExists(atPath: candidate.url.path)
            let size = exists ? directorySize(at: candidate.url) : 0
            var removed = false

            if exists && !dryRun {
                try FileManager.default.removeItem(at: candidate.url)
                removed = true
            }

            if exists {
                totalFreed += size
            }

            targets.append(CleanTarget(
                name: candidate.name,
                path: candidate.url.path,
                sizeBytes: size,
                formattedSize: formatByteCount(size),
                existed: exists,
                removed: removed
            ))
        }

        return CleanResult(
            dryRun: dryRun,
            targets: targets,
            totalBytesFreed: totalFreed,
            formattedTotal: formatByteCount(totalFreed)
        )
    }

    public static func directorySize(at url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
            return 0
        }

        if !isDir.boolValue {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        }

        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: []
        ) else {
            return 0
        }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize else {
                continue
            }
            total += Int64(size)
        }
        return total
    }

    public static func formatByteCount(_ bytes: Int64) -> String {
        if bytes < 1024 {
            return "\(bytes) B"
        }
        let units = ["KB", "MB", "GB", "TB"]
        var value = Double(bytes) / 1024.0
        var unitIndex = 0
        while value >= 1024.0 && unitIndex < units.count - 1 {
            value /= 1024.0
            unitIndex += 1
        }
        return String(format: "%.1f %@", value, units[unitIndex])
    }
}

struct CleanCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "clean",
        abstract: "Clean project build outputs and devxtool cache artifacts"
    )

    @Option(
        name: .shortAndLong,
        help: "Project directory to clean (defaults to the current directory)"
    ) var path: String?

    @Flag(help: "Clean only the global devxtool cache directory")
    var cache = false

    @Flag(help: "Clean both project build artifacts and global devxtool cache")
    var all = false

    @Flag(name: .shortAndLong, help: "Preview what would be removed without deleting files")
    var dryRun = false

    @Flag(help: "Output result as JSON")
    var json = false

    func run() async throws {
        let projectDir = path.map { URL(fileURLWithPath: $0) }
        let includeProject = all || !cache
        let includeCache = all || cache

        let result = try CleanService.clean(
            projectDirectory: projectDir,
            includeProjectBuild: includeProject,
            includeCache: includeCache,
            dryRun: dryRun
        )

        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(result)
            d.out.print(String(decoding: data, as: UTF8.self))
            return
        }

        let existingTargets = result.targets.filter(\.existed)
        if existingTargets.isEmpty {
            d.out.print("Already clean — nothing to remove.")
            return
        }

        let verb = dryRun ? "Would remove" : "Removed"
        for target in existingTargets {
            d.out.print("\(verb) \(target.name) (\(target.formattedSize)): \(target.path)")
        }

        let summaryVerb = dryRun ? "Would reclaim" : "Reclaimed"
        d.out.print("\n\(summaryVerb) \(result.formattedTotal) total.")
    }
}
