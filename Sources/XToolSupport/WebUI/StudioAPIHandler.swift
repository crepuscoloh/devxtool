import DeveloperAPI
import Dependencies
import Foundation
import PackLib
import XCLIUtils
import XKit
import XUtils

actor StudioAPIHandler {
    private let sessionToken: String
    private let jobRunner: StudioJobRunner
    private var workspaceURL: URL
    private let resourceDirectory: URL?

    init(
        sessionToken: String,
        workspaceURL: URL,
        jobRunner: StudioJobRunner = StudioJobRunner(),
        resourceDirectory: URL? = Bundle.module.resourceURL?.appendingPathComponent("Resources")
    ) {
        self.sessionToken = sessionToken
        self.workspaceURL = workspaceURL.standardizedFileURL
        self.jobRunner = jobRunner
        self.resourceDirectory = resourceDirectory
    }

    func shutdown() async {
        await jobRunner.cancelAll()
    }

    func handle(_ request: LocalHTTPRequest) async -> LocalHTTPResponse {
        if request.method == "OPTIONS" {
            return LocalHTTPResponse(statusCode: 204)
        }

        if request.path.hasPrefix("/api/") {
            if request.method != "GET" && request.method != "HEAD" {
                guard validateMutationSecurity(request) else {
                    return .error(statusCode: 403, message: "Invalid or missing session token.")
                }
            }
            return await routeAPI(request)
        }

        return serveStaticAsset(for: request.path)
    }

    private func validateMutationSecurity(_ request: LocalHTTPRequest) -> Bool {
        guard request.header("x-devxtool-token") == sessionToken else {
            return false
        }
        if let origin = request.header("origin"), !origin.isEmpty {
            guard origin.hasPrefix("http://127.0.0.1") || origin.hasPrefix("http://localhost") else {
                return false
            }
        }
        return true
    }

    private func serveStaticAsset(for path: String) -> LocalHTTPResponse {
        let normalized = path == "/" ? "index.html" : String(path.dropFirst())
        guard !normalized.contains(".."), !normalized.contains("/") else {
            return .error(statusCode: 404, message: "Not found")
        }

        let allowedTypes: [String: String] = [
            "index.html": "text/html; charset=utf-8",
            "styles.css": "text/css; charset=utf-8",
            "app.js": "application/javascript; charset=utf-8",
        ]
        guard let contentType = allowedTypes[normalized] else {
            return .error(statusCode: 404, message: "Asset not found")
        }

        guard let fileURL = locateResource(named: normalized),
              let data = try? Data(contentsOf: fileURL) else {
            return .error(statusCode: 500, message: "Missing bundled UI asset '\(normalized)'")
        }

        if normalized == "index.html" {
            let html = String(decoding: data, as: UTF8.self)
                .replacingOccurrences(of: "__DEVXTOOL_TOKEN__", with: sessionToken)
            return .html(html)
        }

        return LocalHTTPResponse(
            statusCode: 200,
            contentType: contentType,
            headers: ["Cache-Control": "no-cache"],
            body: data
        )
    }

    private func locateResource(named filename: String) -> URL? {
        if let direct = resourceDirectory?.appendingPathComponent(filename),
           FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }
        if let nested = Bundle.module.url(forResource: filename, withExtension: nil, subdirectory: "Resources") {
            return nested
        }
        return Bundle.module.url(forResource: filename, withExtension: nil)
    }

    private func routeAPI(_ request: LocalHTTPRequest) async -> LocalHTTPResponse {
        let segments = request.path.split(separator: "/").map(String.init)
        guard segments.first == "api", segments.count >= 2 else {
            return .error(statusCode: 404, message: "Unknown API endpoint '\(request.path)'")
        }

        let section = segments[1]
        let tail = Array(segments.dropFirst(2))

        switch section {
        case "overview" where request.method == "GET" && tail.isEmpty:
            return await handleOverview()
        case "doctor" where request.method == "GET" && tail.isEmpty:
            let target = request.queryItems["path"].map { URL(fileURLWithPath: $0) } ?? workspaceURL
            return .json(await DoctorService.run(workspaceDirectory: target))
        case "inspect" where request.method == "POST" && tail.isEmpty:
            return await handleInspectTarget(request.body)
        case "browse" where request.method == "GET" && tail.isEmpty:
            return handleBrowseDirectory(path: request.queryItems["path"])
        case "project":
            return await routeProjectAPI(method: request.method, tail: tail, request: request)
        case "devices":
            return await routeDevicesAPI(method: request.method, tail: tail, request: request)
        case "auth":
            return await routeAuthAPI(method: request.method, tail: tail, body: request.body)
        case "sdk" where request.method == "GET" && tail == ["status"]:
            return .json(buildSDKStatus())
        case "ds" where request.method == "GET" && tail.count == 1:
            return await handleDeveloperServices(resource: tail[0])
        case "jobs":
            return await routeJobsAPI(method: request.method, tail: tail)
        default:
            return .error(statusCode: 404, message: "Unknown API endpoint '\(request.path)'")
        }
    }

    private func routeProjectAPI(method: String, tail: [String], request: LocalHTTPRequest) async -> LocalHTTPResponse {
        if method == "GET" && tail.isEmpty {
            let target = request.queryItems["path"].map { URL(fileURLWithPath: $0) } ?? workspaceURL
            return .json(await ProjectInspector.inspectProjectDirectory(target))
        }
        guard method == "POST", tail.count == 1 else {
            return .error(statusCode: 404, message: "Unknown project endpoint")
        }
        switch tail[0] {
        case "select": return await handleSelectProject(request.body)
        case "config": return await handleSaveProjectConfig(request.body)
        case "new": return await handleNewProject(request.body)
        case "build": return await handleBuildProject(request.body)
        case "run": return await handleRunProject(request.body)
        case "xcode": return await handleGenerateXcodeProject()
        case "clean": return handleCleanProject(request.body)
        default: return .error(statusCode: 404, message: "Unknown project action '\(tail[0])'")
        }
    }

    private func routeDevicesAPI(method: String, tail: [String], request: LocalHTTPRequest) async -> LocalHTTPResponse {
        if method == "GET" && tail.isEmpty {
            return await handleListDevices()
        }
        guard tail.count == 2 else {
            return .error(statusCode: 404, message: "Unknown device endpoint")
        }
        let udid = tail[0]
        let action = tail[1]
        switch (method, action) {
        case ("GET", "info"): return handleDeviceInfo(udid: udid)
        case ("GET", "apps"): return await handleDeviceApps(udid: udid, queryItems: request.queryItems)
        case ("POST", "launch"): return handleLaunchApp(udid: udid, body: request.body)
        case ("POST", "uninstall"): return await handleUninstallApp(udid: udid, body: request.body)
        case ("POST", "install"): return await handleInstallApp(udid: udid, body: request.body)
        default: return .error(statusCode: 404, message: "Unknown device action '\(action)'")
        }
    }

    private func routeAuthAPI(method: String, tail: [String], body: Data) async -> LocalHTTPResponse {
        switch (method, tail.first, tail.count) {
        case ("GET", "status", 1): return .json(buildAuthStatus())
        case ("POST", "logout", 1): return await handleLogout(body)
        default: return .error(statusCode: 404, message: "Unknown auth endpoint")
        }
    }

    private func routeJobsAPI(method: String, tail: [String]) async -> LocalHTTPResponse {
        if method == "GET" && tail.isEmpty {
            return .json(await jobRunner.allJobs())
        }
        if method == "GET" && tail.count == 1 {
            if let job = await jobRunner.job(id: tail[0]) {
                return .json(job)
            }
            return .error(statusCode: 404, message: "Job not found")
        }
        if method == "POST" && tail.count == 2 && tail[1] == "cancel" {
            let cancelled = await jobRunner.cancel(id: tail[0])
            return .json(["cancelled": cancelled])
        }
        return .error(statusCode: 404, message: "Unknown jobs endpoint")
    }
}

// MARK: - Overview, Workspace, Auth & SDK Handlers

extension StudioAPIHandler {
    private struct TemplateOption: Encodable {
        let id: String
        let name: String
        let summary: String
    }

    private struct AuthStatusPayload: Encodable {
        let loggedIn: Bool
        let mode: String?
        let label: String
        let detail: String?
        let expired: Bool
    }

    private struct SDKStatusPayload: Encodable {
        let installed: Bool
        let managedByXcode: Bool
        let version: String?
        let flavor: String?
        let path: String?
        let upToDate: Bool
    }

    private struct OverviewPayload: Encodable {
        let toolName: String
        let forkOf: String
        let version: String
        let platform: String
        let isMacOS: Bool
        let workspace: ProjectSummary
        let auth: AuthStatusPayload
        let sdk: SDKStatusPayload
        let devices: [ConnectedDeviceSummary]
        let devicesError: String?
        let runningJobs: Int
        let templates: [TemplateOption]
    }

    private func handleOverview() async -> LocalHTTPResponse {
        let workspace = await ProjectInspector.inspectProjectDirectory(workspaceURL)
        let jobs = await jobRunner.allJobs()
        let runningJobs = jobs.filter { $0.status == .running }.count

        var devices: [ConnectedDeviceSummary] = []
        var devicesError: String?
        do {
            devices = try await DeviceInspector.snapshotDevicesAsync(mode: .all)
        } catch {
            devicesError = String(describing: error)
        }

        #if os(macOS)
        let isMacOS = true
        #else
        let isMacOS = false
        #endif

        let templates = ProjectTemplate.allCases.map {
            TemplateOption(id: $0.rawValue, name: $0.displayName, summary: $0.summary)
        }

        return .json(OverviewPayload(
            toolName: "devxtool",
            forkOf: "xtool",
            version: XTool.version.description,
            platform: DoctorService.platformDescription,
            isMacOS: isMacOS,
            workspace: workspace,
            auth: buildAuthStatus(),
            sdk: buildSDKStatus(),
            devices: devices,
            devicesError: devicesError,
            runningJobs: runningJobs,
            templates: templates
        ))
    }

    private func buildAuthStatus() -> AuthStatusPayload {
        guard let token = try? AuthToken.savedIfPresent() else {
            return AuthStatusPayload(
                loggedIn: false,
                mode: nil,
                label: "Not signed in",
                detail: "Run `devxtool auth login` in a terminal to authenticate.",
                expired: false
            )
        }

        switch token {
        case .appStoreConnect(let key):
            return AuthStatusPayload(
                loggedIn: true,
                mode: "api-key",
                label: "App Store Connect Key (\(key.id))",
                detail: "Issuer: \(key.issuerID)",
                expired: false
            )
        case .xcode(let data):
            let expired = data.expiry <= Date()
            return AuthStatusPayload(
                loggedIn: true,
                mode: "apple-id",
                label: data.appleID,
                detail: "Team \(data.teamID) • Expires \(data.expiry.formatted(.dateTime))",
                expired: expired
            )
        }
    }

    private func buildSDKStatus() -> SDKStatusPayload {
        #if os(macOS)
        return SDKStatusPayload(
            installed: true,
            managedByXcode: true,
            version: "Xcode",
            flavor: "system",
            path: nil,
            upToDate: true
        )
        #else
        guard let sdk = try? DarwinSDK.current() else {
            return SDKStatusPayload(
                installed: false,
                managedByXcode: false,
                version: nil,
                flavor: nil,
                path: nil,
                upToDate: false
            )
        }
        return SDKStatusPayload(
            installed: true,
            managedByXcode: false,
            version: sdk.version,
            flavor: String(describing: sdk.flavor),
            path: sdk.bundle.path,
            upToDate: sdk.isUpToDate()
        )
        #endif
    }

    private func handleSelectProject(_ body: Data) async -> LocalHTTPResponse {
        struct Payload: Decodable { let path: String }
        guard let req = try? JSONDecoder().decode(Payload.self, from: body) else {
            return .error(statusCode: 400, message: "Invalid JSON payload. Expected { \"path\": \"...\" }.")
        }
        let expanded = (req.path.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return .error(statusCode: 400, message: "Directory does not exist: \(url.path)")
        }
        workspaceURL = url
        return .json(await ProjectInspector.inspectProjectDirectory(url))
    }

    private func handleSaveProjectConfig(_ body: Data) async -> LocalHTTPResponse {
        guard let update = try? JSONDecoder().decode(ProjectConfigUpdate.self, from: body) else {
            return .error(statusCode: 400, message: "Invalid project configuration payload.")
        }
        do {
            let summary = try await ProjectInspector.saveConfig(update, in: workspaceURL)
            return .json(summary)
        } catch {
            return .error(statusCode: 400, message: String(describing: error))
        }
    }

    private func handleNewProject(_ body: Data) async -> LocalHTTPResponse {
        struct Payload: Decodable {
            let name: String
            let parentDirectory: String?
            let bundleID: String?
            let orgID: String?
            let template: String?
        }

        guard let req = try? JSONDecoder().decode(Payload.self, from: body) else {
            return .error(statusCode: 400, message: "Invalid project creation payload.")
        }

        let parentURL: URL
        if let customParent = req.parentDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
           !customParent.isEmpty {
            let expanded = (customParent as NSString).expandingTildeInPath
            parentURL = URL(fileURLWithPath: expanded).standardizedFileURL
        } else {
            parentURL = workspaceURL
        }

        let template = req.template.flatMap(ProjectTemplate.init(rawValue:)) ?? .basic
        do {
            let createdURL = try await ProjectGenerator.createProject(
                options: ProjectCreationOptions(
                    name: req.name.trimmingCharacters(in: .whitespacesAndNewlines),
                    parentDirectory: parentURL,
                    bundleID: req.bundleID,
                    orgID: req.orgID ?? "com.example",
                    template: template
                ),
                quiet: true
            )
            workspaceURL = createdURL
            return .json(await ProjectInspector.inspectProjectDirectory(createdURL), statusCode: 201)
        } catch {
            return .error(statusCode: 400, message: String(describing: error))
        }
    }

    private func handleBuildProject(_ body: Data) async -> LocalHTTPResponse {
        struct Payload: Decodable {
            let configuration: String?
            let sign: Bool?
            let ipa: Bool?
            let triple: String?
        }
        let req = (try? JSONDecoder().decode(Payload.self, from: body)) ?? Payload(
            configuration: "debug", sign: false, ipa: false, triple: nil
        )

        var args = ["dev", "build"]
        let config = req.configuration == "release" ? "release" : "debug"
        args += ["-c", config]
        if req.sign == true { args.append("--sign") }
        if req.ipa == true { args.append("--ipa") }
        if let triple = req.triple?.trimmingCharacters(in: .whitespacesAndNewlines), !triple.isEmpty {
            args += ["--triple", triple]
        }

        let title = "Build (\(config)\(req.ipa == true ? ", IPA" : ""))"
        let job = await jobRunner.launchCLIJob(title: title, arguments: args, workingDirectory: workspaceURL)
        return .json(job, statusCode: 202)
    }

    private func handleRunProject(_ body: Data) async -> LocalHTTPResponse {
        struct Payload: Decodable {
            let configuration: String?
            let udid: String?
            let simulator: Bool?
        }
        let req = (try? JSONDecoder().decode(Payload.self, from: body)) ?? Payload(
            configuration: "debug", udid: nil, simulator: false
        )

        var args = ["dev", "run"]
        let config = req.configuration == "release" ? "release" : "debug"
        args += ["-c", config]
        if let udid = req.udid?.trimmingCharacters(in: .whitespacesAndNewlines), !udid.isEmpty {
            args += ["--udid", udid]
        }
        #if os(macOS)
        if req.simulator == true {
            args.append("--simulator")
        }
        #endif

        let job = await jobRunner.launchCLIJob(title: "Build & Run (\(config))", arguments: args, workingDirectory: workspaceURL)
        return .json(job, statusCode: 202)
    }

    private func handleGenerateXcodeProject() async -> LocalHTTPResponse {
        let job = await jobRunner.launchCLIJob(
            title: "Generate Xcode Project",
            arguments: ["dev", "generate-xcode-project"],
            workingDirectory: workspaceURL
        )
        return .json(job, statusCode: 202)
    }

    private func handleCleanProject(_ body: Data) -> LocalHTTPResponse {
        struct Payload: Decodable {
            let includeProject: Bool?
            let includeCache: Bool?
            let dryRun: Bool?
        }
        let req = (try? JSONDecoder().decode(Payload.self, from: body)) ?? Payload(
            includeProject: true, includeCache: false, dryRun: false
        )

        do {
            let result = try CleanService.clean(
                projectDirectory: workspaceURL,
                includeProjectBuild: req.includeProject ?? true,
                includeCache: req.includeCache ?? false,
                dryRun: req.dryRun ?? false
            )
            return .json(result)
        } catch {
            return .error(statusCode: 500, message: String(describing: error))
        }
    }

    private func handleInspectTarget(_ body: Data) async -> LocalHTTPResponse {
        struct Payload: Decodable { let path: String }
        guard let req = try? JSONDecoder().decode(Payload.self, from: body) else {
            return .error(statusCode: 400, message: "Expected { \"path\": \"...\" }.")
        }
        let expanded = (req.path.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        do {
            let report = try await ProjectInspector.inspect(target: URL(fileURLWithPath: expanded))
            return .json(report)
        } catch {
            return .error(statusCode: 400, message: String(describing: error))
        }
    }

    private func handleBrowseDirectory(path: String?) -> LocalHTTPResponse {
        struct Entry: Encodable {
            let name: String
            let path: String
            let isProject: Bool
        }
        struct Response: Encodable {
            let currentPath: String
            let parentPath: String?
            let entries: [Entry]
        }

        let targetURL: URL
        if let raw = path?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let expanded = (raw as NSString).expandingTildeInPath
            targetURL = URL(fileURLWithPath: expanded).standardizedFileURL
        } else {
            targetURL = workspaceURL
        }

        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: targetURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return .error(statusCode: 400, message: "Cannot read directory: \(targetURL.path)")
        }

        let entries = urls.compactMap { url -> Entry? in
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { return nil }
            let isProject = fm.fileExists(atPath: url.appendingPathComponent("Package.swift").path)
            return Entry(name: url.lastPathComponent, path: url.path, isProject: isProject)
        }.sorted { lhs, rhs in
            if lhs.isProject != rhs.isProject { return lhs.isProject }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        let parent = targetURL.path == "/" ? nil : targetURL.deletingLastPathComponent().path
        return .json(Response(currentPath: targetURL.path, parentPath: parent, entries: entries))
    }

    private func handleLogout(_ body: Data) async -> LocalHTTPResponse {
        struct Payload: Decodable { let reset2FA: Bool? }
        let req = try? JSONDecoder().decode(Payload.self, from: body)
        do {
            try AuthToken.clear()
            if req?.reset2FA == true {
                @Dependency(\.anisetteDataProvider) var anisetteProvider
                await anisetteProvider.resetProvisioning()
            }
            return .json(buildAuthStatus())
        } catch {
            return .error(statusCode: 500, message: String(describing: error))
        }
    }
}

// MARK: - Device & Developer Services Handlers

extension StudioAPIHandler {
    private func handleListDevices() async -> LocalHTTPResponse {
        do {
            let devices = try await DeviceInspector.snapshotDevicesAsync(mode: .all)
            return .json(devices)
        } catch {
            return .error(statusCode: 503, message: "USBMux unavailable: \(error)")
        }
    }

    private func handleDeviceInfo(udid: String) -> LocalHTTPResponse {
        do {
            let match = try DeviceInspector.findDevice(udid: udid)
            let details = try DeviceInspector.deviceDetails(
                for: match.device,
                udid: udid,
                fallbackName: match.name,
                connectionType: match.connectionType
            )
            return .json(details)
        } catch {
            return .error(statusCode: 400, message: String(describing: error))
        }
    }

    private func handleDeviceApps(udid: String, queryItems: [String: String]) async -> LocalHTTPResponse {
        let filter = queryItems["type"].flatMap(AppListFilter.init(rawValue:)) ?? .user
        let query = queryItems["query"]
        do {
            let match = try DeviceInspector.findDevice(udid: udid)
            let apps = try await DeviceInspector.installedApps(on: match.device, filter: filter, query: query)
            return .json(apps)
        } catch {
            return .error(statusCode: 400, message: String(describing: error))
        }
    }

    private func handleLaunchApp(udid: String, body: Data) -> LocalHTTPResponse {
        struct Payload: Decodable { let bundleID: String }
        guard let req = try? JSONDecoder().decode(Payload.self, from: body),
              !req.bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .error(statusCode: 400, message: "Missing bundleID.")
        }
        do {
            let match = try DeviceInspector.findDevice(udid: udid)
            let launched = try DeviceInspector.launchApp(bundleID: req.bundleID, on: match.device)
            return .json(["launched": launched, "bundleID": req.bundleID])
        } catch {
            return .error(statusCode: 400, message: String(describing: error))
        }
    }

    private func handleUninstallApp(udid: String, body: Data) async -> LocalHTTPResponse {
        struct Payload: Decodable { let bundleID: String }
        guard let req = try? JSONDecoder().decode(Payload.self, from: body),
              !req.bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .error(statusCode: 400, message: "Missing bundleID.")
        }
        do {
            let match = try DeviceInspector.findDevice(udid: udid)
            try await DeviceInspector.uninstallApp(bundleID: req.bundleID, on: match.device)
            return .json(["uninstalled": req.bundleID])
        } catch {
            return .error(statusCode: 400, message: String(describing: error))
        }
    }

    private func handleInstallApp(udid: String, body: Data) async -> LocalHTTPResponse {
        struct Payload: Decodable { let path: String }
        guard let req = try? JSONDecoder().decode(Payload.self, from: body) else {
            return .error(statusCode: 400, message: "Expected { \"path\": \"...\" }.")
        }
        let expanded = (req.path.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: expanded) else {
            return .error(statusCode: 400, message: "App or IPA not found at '\(expanded)'.")
        }
        let job = await jobRunner.launchCLIJob(
            title: "Install \(URL(fileURLWithPath: expanded).lastPathComponent)",
            arguments: ["install", "--udid", udid, expanded],
            workingDirectory: workspaceURL
        )
        return .json(job, statusCode: 202)
    }

    private struct DSItem: Encodable {
        let id: String
        let title: String
        let subtitle: String?
        let meta: [String]
    }

    private func handleDeveloperServices(resource: String) async -> LocalHTTPResponse {
        guard let token = try? AuthToken.savedIfPresent() else {
            return .error(statusCode: 401, message: "Sign in with `devxtool auth login` to access Apple Developer Services.")
        }

        do {
            switch resource {
            case "teams":
                return try await fetchTeams(token: token)
            case "certificates":
                return try await fetchCertificates(auth: token.authData())
            case "identifiers":
                return try await fetchIdentifiers(auth: token.authData())
            case "devices":
                return try await fetchRegisteredDevices(auth: token.authData())
            case "profiles":
                return try await fetchProfiles(auth: token.authData())
            default:
                return .error(statusCode: 404, message: "Unknown Developer Services resource '\(resource)'.")
            }
        } catch {
            return .error(statusCode: 502, message: String(describing: error))
        }
    }

    private func fetchTeams(token: AuthToken) async throws -> LocalHTTPResponse {
        guard case let .xcode(authData) = token.authData() else {
            return .error(statusCode: 400, message: "Listing teams requires password-based Apple ID authentication.")
        }
        let client = DeveloperServicesClient(authData: authData)
        let teams: [DeveloperServicesTeam] = try await client.send(DeveloperServicesListTeamsRequest())
        let items = teams.map { team in
            DSItem(
                id: team.id.rawValue,
                title: team.name,
                subtitle: team.id.rawValue,
                meta: [team.status] + team.memberships.map { "\($0.name) (\($0.platform))" }
            )
        }
        return .json(items)
    }

    private func fetchCertificates(auth: DeveloperAPIAuthData) async throws -> LocalHTTPResponse {
        let client = DeveloperAPIClient(auth: auth)
        let certs = try await DeveloperAPIPages(\.links.next) {
            try await client.certificatesGetCollection().ok.body.json
        }.map(\.data).reduce(into: [], +=)

        let items = certs.map { cert in
            var meta: [String] = []
            if let type = cert.attributes?.certificateType?.rawValue { meta.append(type) }
            if let platform = cert.attributes?.platform?.rawValue { meta.append(platform) }
            if let expiry = cert.attributes?.expirationDate {
                meta.append("Expires \(expiry.formatted(date: .abbreviated, time: .omitted))")
            }
            return DSItem(
                id: cert.id,
                title: cert.attributes?.displayName ?? cert.attributes?.name ?? cert.id,
                subtitle: cert.attributes?.serialNumber,
                meta: meta
            )
        }
        return .json(items)
    }

    private func fetchIdentifiers(auth: DeveloperAPIAuthData) async throws -> LocalHTTPResponse {
        let client = DeveloperAPIClient(auth: auth)
        let ids = try await DeveloperAPIPages(\.links.next) {
            try await client.bundleIdsGetCollection().ok.body.json
        }.map(\.data).reduce(into: [], +=)

        let items = ids.map { item in
            var meta: [String] = []
            if let platform = item.attributes?.platform?.rawValue { meta.append(platform) }
            if let seed = item.attributes?.seedId { meta.append("Seed \(seed)") }
            return DSItem(
                id: item.id,
                title: item.attributes?.name ?? item.id,
                subtitle: item.attributes?.identifier,
                meta: meta
            )
        }
        return .json(items)
    }

    private func fetchRegisteredDevices(auth: DeveloperAPIAuthData) async throws -> LocalHTTPResponse {
        let client = DeveloperAPIClient(auth: auth)
        let devices = try await DeveloperAPIPages(\.links.next) {
            try await client.devicesGetCollection().ok.body.json
        }.map(\.data).reduce(into: [], +=)

        let items = devices.map { dev in
            var meta: [String] = []
            if let model = dev.attributes?.model { meta.append(model) }
            if let status = dev.attributes?.status?.rawValue { meta.append(status) }
            if let platform = dev.attributes?.platform?.rawValue { meta.append(platform) }
            return DSItem(
                id: dev.id,
                title: dev.attributes?.name ?? dev.id,
                subtitle: dev.attributes?.udid,
                meta: meta
            )
        }
        return .json(items)
    }

    private func fetchProfiles(auth: DeveloperAPIAuthData) async throws -> LocalHTTPResponse {
        let client = DeveloperAPIClient(auth: auth)
        let profiles = try await DeveloperAPIPages(\.links.next) {
            try await client.profilesGetCollection().ok.body.json
        }.map(\.data).reduce(into: [], +=)

        let items = profiles.map { profile in
            var meta: [String] = []
            if let state = profile.attributes?.profileState?.rawValue { meta.append(state) }
            if let type = profile.attributes?.profileType?.rawValue { meta.append(type) }
            if let expiry = profile.attributes?.expirationDate {
                meta.append("Expires \(expiry.formatted(date: .abbreviated, time: .omitted))")
            }
            return DSItem(
                id: profile.id,
                title: profile.attributes?.name ?? profile.id,
                subtitle: profile.attributes?.uuid,
                meta: meta
            )
        }
        return .json(items)
    }
}
