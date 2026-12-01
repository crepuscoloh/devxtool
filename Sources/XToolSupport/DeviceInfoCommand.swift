import ArgumentParser
import Foundation
import XKit
import XUtils

struct DeviceInfoCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "info",
        abstract: "Show detailed information about a connected iOS device"
    )

    @OptionGroup var connectionOptions: ConnectionOptions

    @Flag(help: "Output device information as JSON")
    var json = false

    func run() async throws {
        let client = try await connectionOptions.client()
        let details = try DeviceInspector.deviceDetails(
            for: client.device,
            udid: client.udid,
            fallbackName: client.deviceName,
            connectionType: client.connectionType
        )

        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(details)
            d.out.print(String(decoding: data, as: UTF8.self))
            return
        }

        d.out.print("Device: \(details.name)")
        d.out.print("  UDID: \(details.udid)")
        d.out.print("  Connection: \(details.connectionType)")
        if let deviceClass = details.deviceClass { d.out.print("  Class: \(deviceClass)") }
        if let productType = details.productType { d.out.print("  Model Identifier: \(productType)") }
        if let productVersion = details.productVersion {
            let build = details.buildVersion.map { " (\($0))" } ?? ""
            d.out.print("  OS Version: \(productVersion)\(build)")
        }
        if let arch = details.cpuArchitecture { d.out.print("  Architecture: \(arch)") }
        if let hw = details.hardwareModel { d.out.print("  Hardware Model: \(hw)") }
        if let wifi = details.wifiAddress { d.out.print("  Wi-Fi Address: \(wifi)") }
        if let battery = details.batteryLevel {
            let charging = details.isCharging == true ? " (charging)" : ""
            d.out.print("  Battery: \(battery)%\(charging)")
        }
    }
}
