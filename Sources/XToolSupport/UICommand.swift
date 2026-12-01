import ArgumentParser
import Dependencies
import Foundation
import XCLIUtils
import XUtils

struct UICommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "ui",
        abstract: "Launch the devxtool graphical interface in your browser",
        discussion: """
        Starts a lightweight local web server and opens devxtool Studio — \
        a clean, cross-platform graphical interface for building, inspecting, \
        and deploying iOS apps on Linux, Windows (WSL), and macOS.
        """,
        aliases: ["gui"]
    )

    @Option(
        name: .shortAndLong,
        help: "Port to listen on (use 0 for an automatic free port)"
    ) var port: UInt16 = 8420

    @Option(
        help: "Host address to bind to (defaults to 127.0.0.1 for local-only access)"
    ) var host: String = "127.0.0.1"

    @Option(
        name: .customLong("project"),
        help: "Initial project directory to open (defaults to the current directory)"
    ) var projectPath: String?

    @Flag(
        inversion: .prefixedNo,
        help: "Automatically open the graphical interface in your default browser"
    ) var open = true

    func run() async throws {
        let workspaceDir = projectPath.map { URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

        let server = StudioServer()
        @Dependency(\.shutdownRegistry) var shutdownRegistry
        shutdownRegistry.register {
            await server.stop()
        }

        let url = try await server.start(
            host: host,
            port: port,
            workspaceDirectory: workspaceDir
        )

        d.out.print("devxtool Studio is running at \(url.absoluteString)")
        d.out.print("Workspace: \(workspaceDir.standardizedFileURL.path)")
        d.out.print("Press Ctrl+C to stop.")

        if open {
            await StudioServer.openInBrowser(url)
        }

        do {
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(60))
            }
        } catch is CancellationError {
            // graceful shutdown via shutdownRegistry
        }
        await server.stop()
    }
}
