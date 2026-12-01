import ArgumentParser
import Foundation
import PackLib
import XCLIUtils
import XKit
import XUtils

public enum DoctorStatus: String, Codable, Sendable, Equatable {
    case ok
    case warning
    case error

    var badge: String {
        switch self {
        case .ok: "[OK]"
        case .warning: "[WARN]"
        case .error: "[FAIL]"
        }
    }
}

public struct DoctorCheck: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var status: DoctorStatus
    public var summary: String
    public var detail: String?
    public var hint: String?

    public init(
        id: String,
        name: String,
        status: DoctorStatus,
        summary: String,
        detail: String? = nil,
        hint: String? = nil
    ) {
        self.id = id
        self.name = name
        self.status = status
        self.summary = summary
        self.detail = detail
        self.hint = hint
    }
}

public struct DoctorReport: Codable, Sendable, Equatable {
    public var toolName: String
    public var forkOf: String
    public var version: String
    public var platform: String
    public var workspacePath: String
    public var overallStatus: DoctorStatus
    public var checks: [DoctorCheck]

    public init(
        toolName: String = "devxtool",
        forkOf: String = "xtool",
        version: String,
        platform: String,
        workspacePath: String,
        overallStatus: DoctorStatus,
        checks: [DoctorCheck]
    ) {
        self.toolName = toolName
        self.forkOf = forkOf
        self.version = version
        self.platform = platform
        self.workspacePath = workspacePath
        self.overallStatus = overallStatus
        self.checks = checks
    }
}

public enum DoctorService {
    public static var platformDescription: String {
        let osName: String
        #if os(macOS)
        osName = "macOS"
        #elseif os(Linux)
        osName = "Linux"
        #else
        osName = "Unknown OS"
        #endif

        let archName: String
        #if arch(arm64)
        archName = "arm64"
        #elseif arch(x86_64)
        archName = "x86_64"
        #else
        archName = "unknown"
        #endif

        return "\(osName) (\(archName))"
    }

    public static func run(workspaceDirectory: URL? = nil) async -> DoctorReport {
        let resolvedWorkspace = (workspaceDirectory ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
            .standardizedFileURL

        let checks: [DoctorCheck] = [
            await checkSwiftToolchain(),
            checkDarwinSDK(),
            checkAuth(),
            await checkDevices(),
            await checkWorkspace(at: resolvedWorkspace),
            checkCache(),
        ]

        let overall: DoctorStatus
        if checks.contains(where: { $0.status == .error }) {
            overall = .error
        } else if checks.contains(where: { $0.status == .warning }) {
            overall = .warning
        } else {
            overall = .ok
        }

        return DoctorReport(
            version: XTool.version.description,
            platform: platformDescription,
            workspacePath: resolvedWorkspace.path,
            overallStatus: overall,
            checks: checks
        )
    }

    private static func checkSwiftToolchain() async -> DoctorCheck {
        do {
            let swiftPath = try await BuildSettings.swiftURL()
            let version = try await SwiftVersion.current
            let buildMode = version.supportsSwiftBuild ? "Swift Build enabled" : "SwiftPM native mode"
            return DoctorCheck(
                id: "swift",
                name: "Swift Toolchain",
                status: .ok,
                summary: "Swift \(version) (\(buildMode))",
                detail: swiftPath.string
            )
        } catch {
            return DoctorCheck(
                id: "swift",
                name: "Swift Toolchain",
                status: .error,
                summary: "Swift toolchain not detected",
                detail: String(describing: error),
                hint: "Install Swift 6.2+ (6.4+ recommended) and ensure `swift` is on your PATH."
            )
        }
    }

    private static func checkDarwinSDK() -> DoctorCheck {
        #if os(macOS)
        return DoctorCheck(
            id: "sdk",
            name: "Darwin Swift SDK",
            status: .ok,
            summary: "Managed by Xcode on macOS",
            detail: "macOS uses the iOS SDK bundled with Xcode."
        )
        #else
        do {
            guard let sdk = try DarwinSDK.current() else {
                return DoctorCheck(
                    id: "sdk",
                    name: "Darwin Swift SDK",
                    status: .warning,
                    summary: "Not installed",
                    hint: "Run `devxtool sdk install /path/to/Xcode.xip` or `devxtool setup`."
                )
            }

            if sdk.isUpToDate() {
                return DoctorCheck(
                    id: "sdk",
                    name: "Darwin Swift SDK",
                    status: .ok,
                    summary: "Installed (version \(sdk.version), \(sdk.flavor))",
                    detail: sdk.bundle.path
                )
            } else {
                let hint = sdk.flavor == .slim
                    ? "Slim SDKs cannot update in place. Re-install with `devxtool sdk install --slim <Xcode.xip>`."
                    : "Run `devxtool sdk update` to rebuild the SDK."
                return DoctorCheck(
                    id: "sdk",
                    name: "Darwin Swift SDK",
                    status: .warning,
                    summary: "Out of date (\(sdk.version), \(sdk.flavor))",
                    detail: sdk.bundle.path,
                    hint: hint
                )
            }
        } catch {
            return DoctorCheck(
                id: "sdk",
                name: "Darwin Swift SDK",
                status: .error,
                summary: "Failed to inspect SDK",
                detail: String(describing: error)
            )
        }
        #endif
    }

    private static func checkAuth() -> DoctorCheck {
        do {
            guard let token = try AuthToken.savedIfPresent() else {
                return DoctorCheck(
                    id: "auth",
                    name: "Apple Developer Auth",
                    status: .warning,
                    summary: "Not signed in",
                    hint: "Run `devxtool auth login` to sign apps and deploy to physical iOS devices."
                )
            }

            switch token {
            case .appStoreConnect(let key):
                return DoctorCheck(
                    id: "auth",
                    name: "Apple Developer Auth",
                    status: .ok,
                    summary: "Signed in with App Store Connect API Key",
                    detail: "Key ID: \(key.id) | Issuer ID: \(key.issuerID)"
                )
            case .xcode(let data):
                if data.expiry <= Date() {
                    return DoctorCheck(
                        id: "auth",
                        name: "Apple Developer Auth",
                        status: .warning,
                        summary: "Session expired for \(data.appleID)",
                        detail: "Team ID: \(data.teamID) | Expired: \(data.expiry.formatted(.dateTime))",
                        hint: "Run `devxtool auth login` to refresh your session."
                    )
                }
                return DoctorCheck(
                    id: "auth",
                    name: "Apple Developer Auth",
                    status: .ok,
                    summary: "Signed in as \(data.appleID)",
                    detail: "Team ID: \(data.teamID) | Expires: \(data.expiry.formatted(.dateTime))"
                )
            }
        } catch {
            return DoctorCheck(
                id: "auth",
                name: "Apple Developer Auth",
                status: .error,
                summary: "Stored credentials could not be read",
                detail: String(describing: error),
                hint: "Run `devxtool auth logout && devxtool auth login` to reset credentials."
            )
        }
    }

    private static func checkDevices() async -> DoctorCheck {
        do {
            let devices = try await DeviceInspector.snapshotDevicesAsync(mode: .all)
            if devices.isEmpty {
                return DoctorCheck(
                    id: "devices",
                    name: "Connected iOS Devices",
                    status: .ok,
                    summary: "USBMux ready (no devices currently connected)",
                    hint: "Connect an iOS device over USB or Wi-Fi to deploy and manage apps."
                )
            }
            let names = devices.map { "\($0.name) [\($0.connectionType)]" }.joined(separator: ", ")
            return DoctorCheck(
                id: "devices",
                name: "Connected iOS Devices",
                status: .ok,
                summary: "\(devices.count) device(s) connected",
                detail: names
            )
        } catch {
            return DoctorCheck(
                id: "devices",
                name: "Connected iOS Devices",
                status: .warning,
                summary: "USBMux unavailable",
                detail: String(describing: error),
                hint: "Ensure `usbmuxd` is installed and running if deploying to physical iOS devices."
            )
        }
    }

    private static func checkWorkspace(at directory: URL) async -> DoctorCheck {
        let report = await ProjectInspector.inspectProjectDirectory(directory)
        guard report.hasPackageSwift else {
            return DoctorCheck(
                id: "workspace",
                name: "Workspace Project",
                status: .ok,
                summary: "No SwiftPM project in current directory",
                detail: directory.path,
                hint: "Run `devxtool new MyApp` to scaffold a new iOS project, or open a project directory."
            )
        }

        if let configError = report.configError {
            return DoctorCheck(
                id: "workspace",
                name: "Workspace Project",
                status: .error,
                summary: "Invalid xtool.yml configuration",
                detail: configError,
                hint: "Fix xtool.yml (ensure `version: 1` and either `bundleID` or `orgID` is set)."
            )
        }

        let projectName = report.packageName ?? directory.lastPathComponent
        let bundleSummary = report.bundleID ?? report.orgID.map { "\($0).*" } ?? "com.example.*"
        let configLabel = report.hasXToolConfig ? "xtool.yml valid" : "using default config"
        return DoctorCheck(
            id: "workspace",
            name: "Workspace Project",
            status: .ok,
            summary: "\(projectName) (\(bundleSummary), \(configLabel))",
            detail: directory.path
        )
    }

    private static func checkCache() -> DoctorCheck {
        let cacheDir = XToolCache.directory
        let bytes = CleanService.directorySize(at: cacheDir)
        let formatted = CleanService.formatByteCount(bytes)
        if FileManager.default.fileExists(atPath: cacheDir.path) {
            return DoctorCheck(
                id: "cache",
                name: "Cache Storage",
                status: .ok,
                summary: "Using \(formatted)",
                detail: cacheDir.path,
                hint: bytes > 100_000_000 ? "Run `devxtool clean --cache` to reclaim cache space." : nil
            )
        }
        return DoctorCheck(
            id: "cache",
            name: "Cache Storage",
            status: .ok,
            summary: "Clean (0 B)",
            detail: cacheDir.path
        )
    }
}

struct DoctorCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "doctor",
        abstract: "Diagnose environment, SDK, auth, devices, and project health"
    )

    @Option(
        name: .shortAndLong,
        help: "Project directory to check (defaults to the current directory)"
    ) var path: String?

    @Flag(help: "Output diagnostic report as JSON")
    var json = false

    func run() async throws {
        let workspaceURL = path.map { URL(fileURLWithPath: $0) }
        let report = await DoctorService.run(workspaceDirectory: workspaceURL)

        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(report)
            d.out.print(String(decoding: data, as: UTF8.self))
            return
        }

        d.out.print("\(report.toolName) \(report.version) (fork of \(report.forkOf)) — \(report.platform)")
        d.out.print("Workspace: \(report.workspacePath)\n")

        for check in report.checks {
            d.out.print("\(check.status.badge) \(check.name): \(check.summary)")
            if let detail = check.detail, !detail.isEmpty {
                d.out.print("     \(detail)")
            }
            if let hint = check.hint, !hint.isEmpty {
                d.out.print("     Hint: \(hint)")
            }
        }

        d.out.print()
        switch report.overallStatus {
        case .ok:
            d.out.print("All checks passed.")
        case .warning:
            d.out.print("Completed with warnings. Review the hints above.")
        case .error:
            d.out.print("Found one or more errors that require attention.")
            throw ExitCode.failure
        }
    }
}
