import Dependencies
import Foundation
import Testing
import XKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import XToolSupport

@Test func projectGeneratorValidatesPackageNames() throws {
    try ProjectGenerator.validateName("MyApp")
    try ProjectGenerator.validateName("_Private_App-2")

    #expect(throws: Error.self) {
        try ProjectGenerator.validateName("")
    }
    #expect(throws: Error.self) {
        try ProjectGenerator.validateName("123App")
    }
    #expect(throws: Error.self) {
        try ProjectGenerator.validateName("Bad Name")
    }
}

@Test func projectGeneratorCreatesTemplatesAndInspectorReadsThem() async throws {
    let tempRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("devxtool-gen-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let navProject = try await ProjectGenerator.createProject(
        options: ProjectCreationOptions(
            name: "NavDemo",
            parentDirectory: tempRoot,
            bundleID: "dev.crepuscoloh.navdemo",
            template: .navigation
        ),
        quiet: true
    )

    #expect(FileManager.default.fileExists(atPath: navProject.appendingPathComponent("Package.swift").path))
    #expect(FileManager.default.fileExists(atPath: navProject.appendingPathComponent("xtool.yml").path))
    #expect(FileManager.default.fileExists(atPath: navProject.appendingPathComponent("Sources/NavDemo/ItemDetailView.swift").path))

    let summary = await ProjectInspector.inspectProjectDirectory(navProject)
    #expect(summary.hasPackageSwift)
    #expect(summary.hasXToolConfig)
    #expect(summary.packageName == "NavDemo")
    #expect(summary.bundleID == "dev.crepuscoloh.navdemo")
    #expect(summary.configError == nil)

    let updated = try await ProjectInspector.saveConfig(
        ProjectConfigUpdate(
            bundleID: "dev.crepuscoloh.updated",
            product: "NavDemo",
            skipLSP: true
        ),
        in: navProject
    )
    #expect(updated.bundleID == "dev.crepuscoloh.updated")
    #expect(updated.product == "NavDemo")
    #expect(updated.skipLSP == true)

    await #expect(throws: Error.self) {
        _ = try await ProjectInspector.saveConfig(
            ProjectConfigUpdate(bundleID: nil, orgID: nil),
            in: navProject
        )
    }

    let tabsProject = try await ProjectGenerator.createProject(
        options: ProjectCreationOptions(
            name: "TabsApp",
            parentDirectory: tempRoot,
            orgID: "io.custom",
            template: .tabs
        ),
        quiet: true
    )
    let tabsSummary = await ProjectInspector.inspectProjectDirectory(tabsProject)
    #expect(tabsSummary.bundleID == "io.custom.TabsApp")
    let tabsContent = try String(contentsOf: tabsProject.appendingPathComponent("Sources/TabsApp/ContentView.swift"), encoding: .utf8)
    #expect(tabsContent.contains("TabView"))
}

@Test func projectInspectorReadsAppBundleMetadata() async throws {
    let tempRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("devxtool-bundle-\(UUID().uuidString)", isDirectory: true)
    let appURL = tempRoot.appendingPathComponent("Sample.app", isDirectory: true)
    let frameworksURL = appURL.appendingPathComponent("Frameworks", isDirectory: true)
    try FileManager.default.createDirectory(at: frameworksURL, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let plist: [String: Any] = [
        "CFBundleName": "Sample",
        "CFBundleDisplayName": "Sample App",
        "CFBundleIdentifier": "dev.crepuscoloh.sample",
        "CFBundleShortVersionString": "1.2.3",
        "CFBundleVersion": "42",
        "MinimumOSVersion": "17.0",
        "CFBundleExecutable": "Sample",
        "CFBundleSupportedPlatforms": ["iPhoneOS"],
    ]
    let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try plistData.write(to: appURL.appendingPathComponent("Info.plist"))
    try Data([0x01, 0x02]).write(to: frameworksURL.appendingPathComponent("Demo.framework"))

    let report = try await ProjectInspector.inspect(target: appURL)
    #expect(report.kind == "app")
    #expect(report.bundle?.displayName == "Sample App")
    #expect(report.bundle?.bundleID == "dev.crepuscoloh.sample")
    #expect(report.bundle?.version == "1.2.3")
    #expect(report.bundle?.buildVersion == "42")
    #expect(report.bundle?.minimumOSVersion == "17.0")
    #expect(report.bundle?.frameworks == ["Demo.framework"])
}

@Test func cleanServiceSupportsDryRunAndRemovesArtifacts() throws {
    let tempRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("devxtool-clean-\(UUID().uuidString)", isDirectory: true)
    let xtoolOut = tempRoot.appendingPathComponent("xtool", isDirectory: true)
    let buildOut = tempRoot.appendingPathComponent(".build", isDirectory: true)
    let cacheOut = tempRoot.appendingPathComponent("cache", isDirectory: true)
    try FileManager.default.createDirectory(at: xtoolOut, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: buildOut, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: cacheOut, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    try Data(repeating: 0xAA, count: 2048).write(to: xtoolOut.appendingPathComponent("artifact.bin"))
    try Data(repeating: 0xBB, count: 4096).write(to: buildOut.appendingPathComponent("obj.o"))
    try Data(repeating: 0xCC, count: 1024).write(to: cacheOut.appendingPathComponent("cached.dat"))

    let dryResult = try CleanService.clean(
        projectDirectory: tempRoot,
        includeProjectBuild: true,
        includeCache: true,
        dryRun: true,
        cacheDirectory: cacheOut
    )
    #expect(dryResult.dryRun)
    #expect(dryResult.totalBytesFreed == 7168)
    #expect(FileManager.default.fileExists(atPath: xtoolOut.path))
    #expect(FileManager.default.fileExists(atPath: cacheOut.path))

    let cleanResult = try CleanService.clean(
        projectDirectory: tempRoot,
        includeProjectBuild: true,
        includeCache: true,
        dryRun: false,
        cacheDirectory: cacheOut
    )
    #expect(!cleanResult.dryRun)
    #expect(cleanResult.totalBytesFreed == 7168)
    #expect(!FileManager.default.fileExists(atPath: xtoolOut.path))
    #expect(!FileManager.default.fileExists(atPath: buildOut.path))
    #expect(!FileManager.default.fileExists(atPath: cacheOut.path))

    #expect(CleanService.formatByteCount(512) == "512 B")
    #expect(CleanService.formatByteCount(2048) == "2.0 KB")
}

@Test func doctorServiceReportsForkMetadataAndWorkspaceHealth() async throws {
    let tempRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("devxtool-doc-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let project = try await ProjectGenerator.createProject(
        options: ProjectCreationOptions(name: "HealthApp", parentDirectory: tempRoot),
        quiet: true
    )

    let report = await withDependencies {
        $0.keyValueStorage = MemoryKeyValueStorage()
    } operation: {
        await DoctorService.run(workspaceDirectory: project)
    }

    #expect(report.toolName == "devxtool")
    #expect(report.forkOf == "xtool")
    let workspaceCheck = report.checks.first(where: { $0.id == "workspace" })
    #expect(workspaceCheck?.status == .ok)
    #expect(workspaceCheck?.summary.contains("HealthApp") == true)
}

@Test func studioServerServesUIAndEnforcesTokenSecurity() async throws {
    let tempRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("devxtool-studio-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    try await withDependencies {
        $0.keyValueStorage = MemoryKeyValueStorage()
    } operation: {
        let server = StudioServer()
        let baseURL = try await server.start(host: "127.0.0.1", port: 0, workspaceDirectory: tempRoot)
        let token = await server.sessionToken
        defer {
            Task { await server.stop() }
        }

        // 1. HTML index injects token and loads cleanly
        let (indexData, indexResp) = try await URLSession.shared.data(from: baseURL)
        let httpIndex = try #require(indexResp as? HTTPURLResponse)
        #expect(httpIndex.statusCode == 200)
        let html = String(decoding: indexData, as: UTF8.self)
        #expect(html.contains("devxtool Studio"))
        #expect(html.contains(token))
        #expect(!html.contains("__DEVXTOOL_TOKEN__"))

        // 2. CSS and JS static assets load cleanly
        let (_, cssResp) = try await URLSession.shared.data(from: baseURL.appendingPathComponent("styles.css"))
        #expect((cssResp as? HTTPURLResponse)?.statusCode == 200)
        let (_, jsResp) = try await URLSession.shared.data(from: baseURL.appendingPathComponent("app.js"))
        #expect((jsResp as? HTTPURLResponse)?.statusCode == 200)

        // 3. GET /api/overview returns valid JSON with devxtool metadata
        let (overviewData, overviewResp) = try await URLSession.shared.data(from: baseURL.appendingPathComponent("api/overview"))
        #expect((overviewResp as? HTTPURLResponse)?.statusCode == 200)
        let overviewJSON = try #require(try JSONSerialization.jsonObject(with: overviewData) as? [String: Any])
        #expect(overviewJSON["toolName"] as? String == "devxtool")
        #expect(overviewJSON["forkOf"] as? String == "xtool")

        // 4. Mutating POST without session token is rejected with 403
        var unauthReq = URLRequest(url: baseURL.appendingPathComponent("api/project/clean"))
        unauthReq.httpMethod = "POST"
        unauthReq.httpBody = Data("{\"dryRun\":true}".utf8)
        let (_, unauthResp) = try await URLSession.shared.data(for: unauthReq)
        #expect((unauthResp as? HTTPURLResponse)?.statusCode == 403)

        // 5. Mutating POST with valid session token succeeds
        var authReq = URLRequest(url: baseURL.appendingPathComponent("api/project/clean"))
        authReq.httpMethod = "POST"
        authReq.setValue(token, forHTTPHeaderField: "X-DevXTool-Token")
        authReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authReq.httpBody = Data("{\"dryRun\":true}".utf8)
        let (cleanData, authResp) = try await URLSession.shared.data(for: authReq)
        #expect((authResp as? HTTPURLResponse)?.statusCode == 200)
        let decodedClean = try JSONDecoder().decode(CleanResult.self, from: cleanData)
        #expect(decodedClean.dryRun)

        await server.stop()
    }
}
