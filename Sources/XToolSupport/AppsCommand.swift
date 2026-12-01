import ArgumentParser
import Foundation
import XKit
import XUtils

struct AppsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "apps",
        abstract: "List installed apps on a connected iOS device"
    )

    @OptionGroup var connectionOptions: ConnectionOptions

    @Option(
        name: .shortAndLong,
        help: "Application type to include (user, system, all)"
    ) var type: AppListFilter = .user

    @Option(
        name: .shortAndLong,
        help: "Filter apps by name or bundle identifier"
    ) var filter: String?

    @Flag(help: "Output installed apps as JSON")
    var json = false

    func run() async throws {
        let client = try await connectionOptions.client()
        let apps = try await DeviceInspector.installedApps(
            on: client.device,
            filter: type,
            query: filter
        )

        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(apps)
            d.out.print(String(decoding: data, as: UTF8.self))
            return
        }

        if apps.isEmpty {
            d.out.print("No matching apps found on \(client.deviceName).")
            return
        }

        d.out.print("Installed apps on \(client.deviceName) (\(apps.count)):")
        for app in apps {
            let version = app.version.map { " v\($0)" } ?? ""
            d.out.print("- \(app.name)\(version) [\(app.bundleID)]")
        }
    }
}
