import ArgumentParser
import Foundation
import PackLib
import XCLIUtils
import XUtils

public enum ProjectTemplate: String, CaseIterable, Codable, Sendable, ExpressibleByArgument {
    case basic
    case tabs
    case navigation

    public var displayName: String {
        switch self {
        case .basic: "Basic SwiftUI App"
        case .tabs: "Tabbed SwiftUI App"
        case .navigation: "Navigation Stack App"
        }
    }

    public var summary: String {
        switch self {
        case .basic: "Minimal single-view SwiftUI starter"
        case .tabs: "Multi-tab app with Home, Explore, and Settings"
        case .navigation: "Master-detail NavigationStack list starter"
        }
    }
}

public struct ProjectCreationOptions: Sendable {
    public var name: String
    public var parentDirectory: URL
    public var bundleID: String?
    public var orgID: String
    public var template: ProjectTemplate

    public init(
        name: String,
        parentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
        bundleID: String? = nil,
        orgID: String = "com.example",
        template: ProjectTemplate = .basic
    ) {
        self.name = name
        self.parentDirectory = parentDirectory
        self.bundleID = bundleID
        self.orgID = orgID
        self.template = template
    }
}

public enum ProjectGenerator {
    public static func validateName(_ name: String) throws {
        guard !name.isEmpty else {
            throw Console.Error("Package name cannot be empty.")
        }

        var allowedFirstCharacters: CharacterSet = ["_"]
        allowedFirstCharacters.insert(charactersIn: "a"..."z")
        allowedFirstCharacters.insert(charactersIn: "A"..."Z")

        var allowedOtherCharacters = allowedFirstCharacters
        allowedOtherCharacters.insert(charactersIn: "0"..."9")
        allowedOtherCharacters.insert("-")

        if let firstScalar = name.unicodeScalars.first, !allowedFirstCharacters.contains(firstScalar) {
            throw Console.Error("""
            Package name '\(name)' is invalid. \
            The package name must start with one of [a-z, A-Z, _]. Found '\(firstScalar)'.
            """)
        }

        if let firstInvalid = name.rangeOfCharacter(from: allowedOtherCharacters.inverted) {
            let invalidValue = name[firstInvalid]
            throw Console.Error("""
            Package name '\(name)' is invalid. \
            The package name may only contain [a-z, A-Z, 0-9, _, -]. Found '\(invalidValue)'.
            """)
        }
    }

    @discardableResult
    public static func createProject(
        options: ProjectCreationOptions,
        quiet: Bool = false
    ) async throws -> URL {
        try validateName(options.name)

        let parent = options.parentDirectory.standardizedFileURL
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)

        let baseURL = parent.appendingPathComponent(options.name)
        guard !baseURL.exists else {
            throw Console.Error("Cannot create \(options.name): a file already exists at that path.")
        }

        if !quiet {
            d.out.print("Creating package: \(options.name) (template: \(options.template.rawValue))")
        }

        let moduleName = options.name.replacingOccurrences(of: "-", with: "_")
        let resolvedBundleID: String
        if let explicit = options.bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            resolvedBundleID = explicit
        } else {
            let cleanOrg = options.orgID.trimmingCharacters(in: .whitespacesAndNewlines)
            resolvedBundleID = "\(cleanOrg.isEmpty ? "com.example" : cleanOrg).\(options.name)"
        }

        let files = projectFiles(
            name: options.name,
            moduleName: moduleName,
            bundleID: resolvedBundleID,
            template: options.template
        )

        for (path, contents) in files {
            let url = baseURL.appendingPathComponent(path)
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if !quiet {
                d.out.print("Creating \(path)")
            }
            try "\(contents)\n".write(to: url, atomically: true, encoding: .utf8)
        }

        await LSPConfig.tryEnsure(
            using: .default,
            quiet: true,
            currentDirectory: baseURL
        )

        return baseURL
    }

    private static func projectFiles(
        name: String,
        moduleName: String,
        bundleID: String,
        template: ProjectTemplate
    ) -> [(String, String)] {
        var files: [(String, String)] = [
            ("Package.swift", packageManifest(name: name, moduleName: moduleName)),
            ("xtool.yml", "version: 1\nbundleID: \(bundleID)"),
            (".gitignore", gitignoreContent),
            ("Sources/\(moduleName)/\(moduleName)App.swift", appEntrySource(moduleName: moduleName)),
            ("Sources/\(moduleName)/ContentView.swift", contentViewSource(name: name, template: template)),
        ]

        if template == .navigation {
            files.append(("Sources/\(moduleName)/ItemDetailView.swift", itemDetailSource))
        }
        return files
    }

    private static func packageManifest(name: String, moduleName: String) -> String {
        """
        // swift-tools-version: 6.0

        import PackageDescription

        let package = Package(
            name: "\(name)",
            platforms: [
                .iOS(.v17),
                .macOS(.v14),
            ],
            products: [
                // An xtool/devxtool project should contain exactly one library product,
                // representing the main app.
                .library(
                    name: "\(moduleName)",
                    targets: ["\(moduleName)"]
                ),
            ],
            targets: [
                .target(
                    name: "\(moduleName)"
                ),
            ]
        )
        """
    }

    private static let gitignoreContent = """
    .DS_Store
    /.build
    /Packages
    xcuserdata/
    DerivedData/
    .swiftpm/configuration/registries.json
    .swiftpm/xcode/package.xcworkspace/contents.xcworkspacedata
    .netrc

    /xtool
    """

    private static func appEntrySource(moduleName: String) -> String {
        """
        import SwiftUI

        @main
        struct \(moduleName)App: App {
            var body: some Scene {
                WindowGroup {
                    ContentView()
                }
            }
        }
        """
    }

    private static func contentViewSource(name: String, template: ProjectTemplate) -> String {
        switch template {
        case .basic: basicContentView
        case .tabs: tabsContentView(name: name)
        case .navigation: navigationContentView(name: name)
        }
    }

    private static let basicContentView = """
    import SwiftUI

    struct ContentView: View {
        var body: some View {
            VStack(spacing: 12) {
                Image(systemName: "globe")
                    .imageScale(.large)
                    .foregroundStyle(.tint)
                Text("Hello, world!")
            }
            .padding()
        }
    }
    """

    private static func tabsContentView(name: String) -> String {
        """
        import SwiftUI

        struct ContentView: View {
            var body: some View {
                TabView {
                    NavigationStack {
                        VStack(spacing: 12) {
                            Image(systemName: "sparkles")
                                .font(.largeTitle)
                                .foregroundStyle(.tint)
                            Text("Welcome to \(name)")
                                .font(.title2.bold())
                        }
                        .navigationTitle("Home")
                    }
                    .tabItem {
                        Label("Home", systemImage: "house")
                    }

                    NavigationStack {
                        Text("Explore content")
                            .foregroundStyle(.secondary)
                            .navigationTitle("Explore")
                    }
                    .tabItem {
                        Label("Explore", systemImage: "safari")
                    }

                    NavigationStack {
                        Form {
                            Section("About") {
                                LabeledContent("App", value: "\(name)")
                                LabeledContent("Built with", value: "devxtool")
                            }
                        }
                        .navigationTitle("Settings")
                    }
                    .tabItem {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
        }
        """
    }

    private static func navigationContentView(name: String) -> String {
        """
        import SwiftUI

        struct SampleItem: Identifiable, Hashable {
            let id = UUID()
            let title: String
            let subtitle: String
        }

        struct ContentView: View {
            @State private var items = [
                SampleItem(title: "Getting Started", subtitle: "Built with devxtool and SwiftUI"),
                SampleItem(title: "Deploy to Device", subtitle: "Run `devxtool dev` to test on iOS"),
                SampleItem(title: "Visual Studio", subtitle: "Launch `devxtool ui` for the desktop dashboard"),
            ]

            var body: some View {
                NavigationStack {
                    List(items) { item in
                        NavigationLink(value: item) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.headline)
                                Text(item.subtitle)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .navigationTitle("\(name)")
                    .navigationDestination(for: SampleItem.self) { item in
                        ItemDetailView(item: item)
                    }
                }
            }
        }
        """
    }

    private static let itemDetailSource = """
    import SwiftUI

    struct ItemDetailView: View {
        let item: SampleItem

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(item.title)
                    .font(.title.bold())
                Text(item.subtitle)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .navigationTitle(item.title)
        }
    }
    """
}

struct NewCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "new",
        abstract: "Create a new devxtool SwiftPM project"
    )

    @Argument var name: String?

    @Option(
        name: .shortAndLong,
        help: "Project starter template (basic, tabs, navigation)"
    ) var template: ProjectTemplate = .basic

    @Option(
        name: .customLong("bundle-id"),
        help: "Explicit bundle identifier (overrides --org-id)"
    ) var bundleID: String?

    @Option(
        name: .customLong("org-id"),
        help: "Organization identifier prefix (defaults to com.example)"
    ) var orgID: String = "com.example"

    @Option(
        name: .shortAndLong,
        help: "Parent directory where the new project folder will be created"
    ) var directory: String?

    @Flag(
        help: ArgumentHelp(
            "Skip setup steps. (default: false)",
            discussion: """
            By default, this command first invokes `xtool setup` to complete \
            any missing setup steps, like authenticating and installing the SDK. Use \
            this flag to always skip setup.
            """
        )
    ) var skipSetup = false

    func run() async throws {
        if !skipSetup {
            try await SetupOperation(quiet: true).run()
        }

        let resolvedName = try await Console.promptRequired("Package name: ", existing: self.name)
        let parentDir = directory.map { URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

        _ = try await ProjectGenerator.createProject(options: ProjectCreationOptions(
            name: resolvedName,
            parentDirectory: parentDir,
            bundleID: bundleID,
            orgID: orgID,
            template: template
        ))

        d.out.print("\nFinished generating project \(resolvedName). Next steps:")
        d.out.print("- Enter the directory with `cd \(resolvedName)`")
        d.out.print("- Build and run with `devxtool dev` (or `xtool dev`)")
        d.out.print("- Open the graphical interface with `devxtool ui`")
    }
}
