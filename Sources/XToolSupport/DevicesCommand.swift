import XUtils
import Foundation
import XKit
import ArgumentParser

extension ClientDevice.SearchMode: EnumerableFlag {
//    public static func name(for value: ConnectionManager.SearchMode) -> NameSpecification {
//        [.short, .long]
//    }
}

struct DevicesCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "devices",
        abstract: "List devices"
    )

    @Flag(help: "Which devices to search for") var search: ClientDevice.SearchMode = .all
    @Flag(
        inversion: .prefixedNo,
        help: "If no devices are found at first, wait until at least one is connected."
    ) var wait = true

    @Flag(help: "Output connected devices as JSON")
    var json = false

    func run() async throws {
        var shouldPrint = !json
        var foundDevices: [ClientDevice] = []
        for await devices in try await ClientDevice.search(mode: search) {
            if !devices.isEmpty {
                foundDevices = devices
                break
            }
            guard wait else { break }
            if shouldPrint {
                shouldPrint = false
                d.out.print("Waiting for devices to be connected...")
            }
        }

        if json {
            let summaries = foundDevices.map {
                ConnectedDeviceSummary(
                    udid: $0.udid,
                    name: $0.deviceName,
                    connectionType: String(describing: $0.connectionType)
                )
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(summaries)
            d.out.print(String(decoding: data, as: UTF8.self))
            return
        }

        d.out.print(foundDevices.map { "\($0.deviceName) [\($0.connectionType)]: \($0.udid)" }.joined(separator: "\n"))
    }
}
