import ArgumentParser
import Dependencies
import Foundation
import PackLib
import XCLIUtils
import XKit
import XUtils

public struct BuiltArtifact: Codable, Sendable, Equatable {
    public var name: String
    public var path: String
    public var kind: String
    public var sizeBytes: Int64
    public var formattedSize: String
    public var modifiedAt: String?

    public init(
        name: String,
        path: String,
        kind: String,
        sizeBytes: Int64,
        formattedSize: String,
        modifiedAt: String? = nil
    ) {
        self.name = name
        self.path = path
        self.kind = kind
        self.sizeBytes = sizeBytes
        self.formattedSize = formattedSize
        self.modifiedAt = modifiedAt
    }
}

public struct ProjectSummary: Codable, Sendable, Equatable {
    public var path: String
    public var hasPackageSwift: Bool
    public var hasXToolConfig: Bool
    public var packageName: String?
    public var bundleID: String?
    public var orgID: String?
    public var product: String?
    public var iconPath: String?
    public var infoPath: String?
    public var entitlementsPath: String?
    public var skipLSP: Bool
    public var lspStatus: String
    public var configError: String?
    public var extensionCount: Int
    public var artifacts: [BuiltArtifact]

    public init(
        path: String,
        hasPackageSwift: Bool,
        hasXToolConfig: Bool,
        packageName: String? = nil,
        bundleID: String? = nil,
        orgID: String? = nil,
        product: String? = nil,
        iconPath: String? = nil,
        infoPath: String? = nil,
        entitlementsPath: String? = nil,
        skipLSP: Bool = false,
        lspStatus: String = "Not configured",
        configError: String? = nil,
        extensionCount: Int = 0,
        artifacts: [BuiltArtifact] = []
    ) {
        self.path = path
        self.hasPackageSwift = hasPackageSwift
        self.hasXToolConfig = hasXToolConfig
        self.packageName = packageName
        self.bundleID = bundleID
        self.orgID = orgID
        self.product = product
        self.iconPath = iconPath
        self.infoPath = infoPath
        self.entitlementsPath = entitlementsPath
        self.skipLSP = skipLSP
        self.lspStatus = lspStatus
        self.configError = configError
        self.extensionCount = extensionCount
        self.artifacts = artifacts
    }
}

public struct ProvisioningSummary: Codable, Sendable, Equatable {
    public var uuid: String
    public var teamIdentifiers: [String]
    public var expirationDate: String?
    public var deviceCount: Int

    public init(uuid: String, teamIdentifiers: [String], expirationDate: String?, deviceCount: Int) {
        self.uuid = uuid
        self.teamIdentifiers = teamIdentifiers
        self.expirationDate = expirationDate
        self.deviceCount = deviceCount
    }
}

public struct BundleSummary: Codable, Sendable, Equatable {
    public var path: String
    public var kind: String
    public var name: String?
    public var displayName: String?
    public var bundleID: String?
    public var version: String?
    public var buildVersion: String?
    public var minimumOSVersion: String?
    public var executable: String?
    public var supportedPlatforms: [String]
    public var frameworks: [String]
    public var extensions: [String]
    public var sizeBytes: Int64
    public var formattedSize: String
    public var provisioning: ProvisioningSummary?

    public init(
        path: String,
        kind: String,
        name: String? = nil,
        displayName: String? = nil,
        bundleID: String? = nil,
        version: String? = nil,
        buildVersion: String? = nil,
        minimumOSVersion: String? = nil,
        executable: String? = nil,
        supportedPlatforms: [String] = [],
        frameworks: [String] = [],
        extensions: [String] = [],
        sizeBytes: Int64 = 0,
        formattedSize: String = "0 B",
        provisioning: ProvisioningSummary? = nil
    ) {
        self.path = path
        self.kind = kind
        self.name = name
        self.displayName = displayName
        self.bundleID = bundleID
        self.version = version
        self.buildVersion = buildVersion
        self.minimumOSVersion = minimumOSVersion
        self.executable = executable
        self.supportedPlatforms = supportedPlatforms
        self.frameworks = frameworks
        self.extensions = extensions
        self.sizeBytes = sizeBytes
        self.formattedSize = formattedSize
        self.provisioning = provisioning
    }
}

public struct InspectionReport: Codable, Sendable, Equatable {
    public var kind: String
    public var project: ProjectSummary?
    public var bundle: BundleSummary?

    public init(kind: String, project: ProjectSummary? = nil, bundle: BundleSummary? = nil) {
        self.kind = kind
        self.project = project
        self.bundle = bundle
    }
}

public struct ProjectConfigUpdate: Codable, Sendable {
    public var bundleID: String?
    public var orgID: String?
    public var product: String?
    public var iconPath: String?
    public var infoPath: String?
    public var entitlementsPath: String?
    public var skipLSP: Bool?

    public init(
        bundleID: String? = nil,
        orgID: String? = nil,
        product: String? = nil,
        iconPath: String? = nil,
        infoPath: String? = nil,
        entitlementsPath: String? = nil,
        skipLSP: Bool? = nil
    ) {
        self.bundleID = bundleID
        self.orgID = orgID
        self.product = product
        self.iconPath = iconPath
        self.infoPath = infoPath
        self.entitlementsPath = entitlementsPath
        self.skipLSP = skipLSP
    }
}

public enum ProjectInspector {
    public static func inspect(target: URL) async throws -> InspectionReport {
        let resolved = target.standardizedFileURL
        guard FileManager.default.fileExists(atPath: resolved.path) else {
            throw Console.Error("Target does not exist: \(resolved.path)")
        }

        switch resolved.pathExtension.lowercased() {
        case "app":
            let summary = try inspectAppBundle(at: resolved, originalPath: resolved.path, kind: "app")
            return InspectionReport(kind: "app", bundle: summary)
        case "ipa":
            let summary = try await inspectIPA(at: resolved)
            return InspectionReport(kind: "ipa", bundle: summary)
        default:
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir),
                  isDir.boolValue else {
                throw Console.Error("Unsupported target '\(resolved.lastPathComponent)'. Pass a project directory, .app, or .ipa.")
            }
            let summary = await inspectProjectDirectory(resolved)
            return InspectionReport(kind: "project", project: summary)
        }
    }

    public static func inspectProjectDirectory(_ directory: URL) async -> ProjectSummary {
        let resolved = directory.standardizedFileURL
        let fm = FileManager.default
        let entries = (try? fm.contentsOfDirectory(atPath: resolved.path)) ?? []

        let hasPackageSwift = entries.contains("Package.swift")
            || entries.contains(where: { $0.hasPrefix("Package@") && $0.hasSuffix(".swift") })
        let packageName = parsePackageName(in: resolved)

        let configURL = resolved.appendingPathComponent("xtool.yml")
        let hasXToolConfig = fm.fileExists(atPath: configURL.path)

        var bundleID: String?
        var orgID: String?
        var product: String?
        var iconPath: String?
        var infoPath: String?
        var entitlementsPath: String?
        var skipLSP = false
        var extensionCount = 0
        var configError: String?

        if hasXToolConfig {
            do {
                let schema = try await PackSchema(url: configURL)
                bundleID = schema.bundleID
                orgID = schema.orgID
                product = schema.product
                iconPath = schema.iconPath
                infoPath = schema.infoPath
                entitlementsPath = schema.entitlementsPath
                skipLSP = schema.skipLSP ?? false
                extensionCount = schema.extensions?.count ?? 0
            } catch {
                configError = String(describing: error)
            }
        }

        let lspStatus: String
        if fm.fileExists(atPath: resolved.appendingPathComponent(".bsp/xtool.json").path) {
            lspStatus = "BSP (.bsp/xtool.json)"
        } else if fm.fileExists(atPath: resolved.appendingPathComponent(".sourcekit-lsp/config.json").path) {
            lspStatus = "SourceKit-LSP (.sourcekit-lsp/config.json)"
        } else {
            lspStatus = "Not configured"
        }

        let artifacts = scanBuiltArtifacts(in: resolved)

        return ProjectSummary(
            path: resolved.path,
            hasPackageSwift: hasPackageSwift,
            hasXToolConfig: hasXToolConfig,
            packageName: packageName,
            bundleID: bundleID,
            orgID: orgID,
            product: product,
            iconPath: iconPath,
            infoPath: infoPath,
            entitlementsPath: entitlementsPath,
            skipLSP: skipLSP,
            lspStatus: lspStatus,
            configError: configError,
            extensionCount: extensionCount,
            artifacts: artifacts
        )
    }

    public static func saveConfig(_ update: ProjectConfigUpdate, in directory: URL) async throws -> ProjectSummary {
        let resolved = directory.standardizedFileURL
        let configURL = resolved.appendingPathComponent("xtool.yml")

        var base: PackSchemaBase
        if FileManager.default.fileExists(atPath: configURL.path),
           let existingSchema = try? await PackSchema(url: configURL) {
            base = existingSchema.base
        } else {
            base = PackSchemaBase(version: .v1)
        }

        let trimmedBundleID = update.bundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedOrgID = update.orgID?.trimmingCharacters(in: .whitespacesAndNewlines)
        base.bundleID = trimmedBundleID?.isEmpty == true ? nil : trimmedBundleID
        base.orgID = trimmedOrgID?.isEmpty == true ? nil : trimmedOrgID

        let trimmedProduct = update.product?.trimmingCharacters(in: .whitespacesAndNewlines)
        base.product = trimmedProduct?.isEmpty == true ? nil : trimmedProduct

        let trimmedIcon = update.iconPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        base.iconPath = trimmedIcon?.isEmpty == true ? nil : trimmedIcon

        let trimmedInfo = update.infoPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        base.infoPath = trimmedInfo?.isEmpty == true ? nil : trimmedInfo

        let trimmedEnt = update.entitlementsPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        base.entitlementsPath = trimmedEnt?.isEmpty == true ? nil : trimmedEnt

        if let skipLSP = update.skipLSP {
            base.skipLSP = skipLSP ? true : nil
        }

        let validated = try PackSchema(validating: base)
        try validated.write(to: configURL)
        return await inspectProjectDirectory(resolved)
    }

    private static func inspectIPA(at ipaURL: URL) async throws -> BundleSummary {
        @Dependency(\.zipCompressor) var compressor
        let tempDir = try TemporaryDirectory(name: "inspect-ipa")
        defer { withExtendedLifetime(tempDir) {} }

        try await compressor.decompress(file: ipaURL, in: tempDir.url, progress: { _ in })
        let payloadDir = tempDir.url.appendingPathComponent("Payload")
        guard let appBundle = payloadDir.implicitContents.first(where: { $0.pathExtension == "app" }) else {
            throw Console.Error("No .app bundle found inside IPA Payload directory.")
        }

        var summary = try inspectAppBundle(at: appBundle, originalPath: ipaURL.path, kind: "ipa")
        let ipaSize = CleanService.directorySize(at: ipaURL)
        summary.sizeBytes = ipaSize
        summary.formattedSize = CleanService.formatByteCount(ipaSize)
        return summary
    }

    private static func inspectAppBundle(
        at bundleURL: URL,
        originalPath: String,
        kind: String
    ) throws -> BundleSummary {
        let infoURL = bundleURL.appendingPathComponent("Info.plist")
        guard FileManager.default.fileExists(atPath: infoURL.path) else {
            throw Console.Error("Missing Info.plist in '\(bundleURL.lastPathComponent)'.")
        }

        let data = try Data(contentsOf: infoURL)
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] ?? [:]

        let frameworksDir = bundleURL.appendingPathComponent("Frameworks")
        let frameworks = ((try? FileManager.default.contentsOfDirectory(atPath: frameworksDir.path)) ?? []).sorted()

        let pluginsDir = bundleURL.appendingPathComponent("PlugIns")
        let extensions = ((try? FileManager.default.contentsOfDirectory(atPath: pluginsDir.path)) ?? []).sorted()

        var provisioning: ProvisioningSummary?
        let profileURL = bundleURL.appendingPathComponent("embedded.mobileprovision")
        if let profileData = try? Data(contentsOf: profileURL),
           let profile = try? Mobileprovision(data: profileData),
           let digest = try? profile.digest() {
            let formatter = ISO8601DateFormatter()
            provisioning = ProvisioningSummary(
                uuid: digest.uuid,
                teamIdentifiers: digest.teamIdentifiers.map(\.rawValue),
                expirationDate: formatter.string(from: digest.expirationDate),
                deviceCount: digest.devices.count
            )
        }

        let sizeBytes = CleanService.directorySize(at: bundleURL)
        return BundleSummary(
            path: originalPath,
            kind: kind,
            name: plist["CFBundleName"] as? String,
            displayName: plist["CFBundleDisplayName"] as? String,
            bundleID: plist["CFBundleIdentifier"] as? String,
            version: plist["CFBundleShortVersionString"] as? String,
            buildVersion: plist["CFBundleVersion"] as? String,
            minimumOSVersion: plist["MinimumOSVersion"] as? String,
            executable: plist["CFBundleExecutable"] as? String,
            supportedPlatforms: plist["CFBundleSupportedPlatforms"] as? [String] ?? [],
            frameworks: frameworks,
            extensions: extensions,
            sizeBytes: sizeBytes,
            formattedSize: CleanService.formatByteCount(sizeBytes),
            provisioning: provisioning
        )
    }

    private static func parsePackageName(in directory: URL) -> String? {
        let packageURL = directory.appendingPathComponent("Package.swift")
        guard let content = try? String(contentsOf: packageURL, encoding: .utf8) else {
            return nil
        }
        guard let regex = try? NSRegularExpression(pattern: #"Package\s*\([\s\S]*?name\s*:\s*"([^"]+)""#),
              let match = regex.firstMatch(in: content, range: NSRange(content.startIndex..., in: content)),
              let range = Range(match.range(at: 1), in: content) else {
            return nil
        }
        return String(content[range])
    }

    private static func scanBuiltArtifacts(in directory: URL) -> [BuiltArtifact] {
        let outputDir = directory.appendingPathComponent("xtool")
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: outputDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let formatter = ISO8601DateFormatter()
        return urls
            .filter { ["app", "ipa", "xcodeproj"].contains($0.pathExtension.lowercased()) }
            .map { url in
                let size = CleanService.directorySize(at: url)
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                    .map { formatter.string(from: $0) }
                return BuiltArtifact(
                    name: url.lastPathComponent,
                    path: url.path,
                    kind: url.pathExtension.lowercased(),
                    sizeBytes: size,
                    formattedSize: CleanService.formatByteCount(size),
                    modifiedAt: modified
                )
            }
            .sorted { $0.name < $1.name }
    }
}

struct InspectCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "inspect",
        abstract: "Inspect a project directory, .app bundle, or .ipa archive"
    )

    @Argument(help: "Path to a project directory, .app bundle, or .ipa file (defaults to current directory)")
    var target: String = "."

    @Flag(help: "Output inspection report as JSON")
    var json = false

    func run() async throws {
        let report = try await ProjectInspector.inspect(target: URL(fileURLWithPath: target))

        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(report)
            d.out.print(String(decoding: data, as: UTF8.self))
            return
        }

        if let project = report.project {
            printProject(project)
        } else if let bundle = report.bundle {
            printBundle(bundle)
        }
    }

    private func printProject(_ project: ProjectSummary) {
        d.out.print("Project: \(project.packageName ?? URL(fileURLWithPath: project.path).lastPathComponent)")
        d.out.print("  Path: \(project.path)")
        d.out.print("  Package.swift: \(project.hasPackageSwift ? "Found" : "Missing")")
        d.out.print("  xtool.yml: \(project.hasXToolConfig ? "Found" : "Not present")")
        if let bundleID = project.bundleID {
            d.out.print("  Bundle ID: \(bundleID)")
        } else if let orgID = project.orgID {
            d.out.print("  Org ID: \(orgID)")
        }
        if let product = project.product {
            d.out.print("  Product: \(product)")
        }
        if let configError = project.configError {
            d.out.print("  Config Error: \(configError)")
        }
        d.out.print("  IDE / LSP: \(project.lspStatus)")
        if !project.artifacts.isEmpty {
            d.out.print("  Built Artifacts:")
            for artifact in project.artifacts {
                d.out.print("    - \(artifact.name) (\(artifact.formattedSize))")
            }
        }
    }

    private func printBundle(_ bundle: BundleSummary) {
        d.out.print("Bundle (\(bundle.kind.uppercased())): \(bundle.displayName ?? bundle.name ?? bundle.path)")
        d.out.print("  Path: \(bundle.path)")
        if let bundleID = bundle.bundleID { d.out.print("  Bundle ID: \(bundleID)") }
        if let version = bundle.version {
            let build = bundle.buildVersion.map { " (\($0))" } ?? ""
            d.out.print("  Version: \(version)\(build)")
        }
        if let minOS = bundle.minimumOSVersion { d.out.print("  Minimum OS: \(minOS)") }
        if !bundle.supportedPlatforms.isEmpty {
            d.out.print("  Platforms: \(bundle.supportedPlatforms.joined(separator: ", "))")
        }
        d.out.print("  Size: \(bundle.formattedSize)")
        if !bundle.frameworks.isEmpty {
            d.out.print("  Frameworks: \(bundle.frameworks.joined(separator: ", "))")
        }
        if !bundle.extensions.isEmpty {
            d.out.print("  Extensions: \(bundle.extensions.joined(separator: ", "))")
        }
        if let prov = bundle.provisioning {
            d.out.print("  Provisioning Profile: \(prov.uuid) (Teams: \(prov.teamIdentifiers.joined(separator: ", ")))")
        }
    }
}
