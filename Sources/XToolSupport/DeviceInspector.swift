import ArgumentParser
import ConcurrencyExtras
import Dispatch
import Foundation
import SwiftyMobileDevice
import XCLIUtils
import XKit
import XUtils

public struct ConnectedDeviceSummary: Codable, Sendable, Equatable {
    public var udid: String
    public var name: String
    public var connectionType: String

    public init(udid: String, name: String, connectionType: String) {
        self.udid = udid
        self.name = name
        self.connectionType = connectionType
    }
}

public struct DeviceDetails: Codable, Sendable, Equatable {
    public var udid: String
    public var name: String
    public var connectionType: String
    public var deviceClass: String?
    public var productType: String?
    public var productVersion: String?
    public var buildVersion: String?
    public var cpuArchitecture: String?
    public var hardwareModel: String?
    public var modelNumber: String?
    public var wifiAddress: String?
    public var batteryLevel: Int?
    public var isCharging: Bool?

    public init(
        udid: String,
        name: String,
        connectionType: String,
        deviceClass: String? = nil,
        productType: String? = nil,
        productVersion: String? = nil,
        buildVersion: String? = nil,
        cpuArchitecture: String? = nil,
        hardwareModel: String? = nil,
        modelNumber: String? = nil,
        wifiAddress: String? = nil,
        batteryLevel: Int? = nil,
        isCharging: Bool? = nil
    ) {
        self.udid = udid
        self.name = name
        self.connectionType = connectionType
        self.deviceClass = deviceClass
        self.productType = productType
        self.productVersion = productVersion
        self.buildVersion = buildVersion
        self.cpuArchitecture = cpuArchitecture
        self.hardwareModel = hardwareModel
        self.modelNumber = modelNumber
        self.wifiAddress = wifiAddress
        self.batteryLevel = batteryLevel
        self.isCharging = isCharging
    }
}

public struct InstalledAppSummary: Codable, Sendable, Equatable {
    public var bundleID: String
    public var name: String
    public var version: String?
    public var buildVersion: String?
    public var applicationType: String
    public var path: String?

    public init(
        bundleID: String,
        name: String,
        version: String? = nil,
        buildVersion: String? = nil,
        applicationType: String,
        path: String? = nil
    ) {
        self.bundleID = bundleID
        self.name = name
        self.version = version
        self.buildVersion = buildVersion
        self.applicationType = applicationType
        self.path = path
    }
}

public enum AppListFilter: String, CaseIterable, Codable, Sendable, ExpressibleByArgument {
    case user
    case system
    case all

    var applicationTypeValue: String? {
        switch self {
        case .user: "User"
        case .system: "System"
        case .all: nil
        }
    }
}

public enum DeviceInspector {
    private struct RawAppInfo: Decodable, Sendable {
        var bundleID: String?
        var displayName: String?
        var bundleName: String?
        var shortVersion: String?
        var bundleVersion: String?
        var applicationType: String?
        var path: String?

        enum CodingKeys: String, CodingKey {
            case bundleID = "CFBundleIdentifier"
            case displayName = "CFBundleDisplayName"
            case bundleName = "CFBundleName"
            case shortVersion = "CFBundleShortVersionString"
            case bundleVersion = "CFBundleVersion"
            case applicationType = "ApplicationType"
            case path = "Path"
        }
    }

    public static func snapshotDevicesAsync(
        mode: ClientDevice.SearchMode = .all,
        timeout: Duration = .seconds(2)
    ) async throws -> [ConnectedDeviceSummary] {
        try await withCheckedThrowingContinuation { continuation in
            let resumed = LockIsolated(false)
            let finish: @Sendable (Result<[ConnectedDeviceSummary], Error>) -> Void = { result in
                let shouldResume = resumed.withValue { already in
                    guard !already else { return false }
                    already = true
                    return true
                }
                if shouldResume {
                    continuation.resume(with: result)
                }
            }

            DispatchQueue.global(qos: .userInitiated).async {
                finish(Result { try snapshotDevices(mode: mode) })
            }

            Task {
                try? await Task.sleep(for: timeout)
                finish(.failure(Console.Error("Timed out waiting for USBMux (usbmuxd did not respond).")))
            }
        }
    }

    public static func snapshotDevices(
        mode: ClientDevice.SearchMode = .all
    ) throws -> [ConnectedDeviceSummary] {
        let rawDevices = try USBMux.allDevices()
        var summaries: [ConnectedDeviceSummary] = []
        var seen: Set<String> = []

        for raw in rawDevices {
            guard allows(mode: mode, connectionType: raw.connectionType) else { continue }
            let key = "\(raw.udid)-\(raw.connectionType)"
            guard seen.insert(key).inserted else { continue }

            let name: String
            if let device = try? Device(udid: raw.udid, lookupMode: .only(raw.connectionType)),
               let client = try? LockdownClient(device: device, label: "devxtool", performHandshake: false),
               let fetchedName = try? client.deviceName() {
                name = fetchedName
            } else {
                name = raw.udid
            }

            summaries.append(ConnectedDeviceSummary(
                udid: raw.udid,
                name: name,
                connectionType: String(describing: raw.connectionType)
            ))
        }

        return summaries.sorted {
            if $0.name != $1.name { return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return $0.udid < $1.udid
        }
    }

    public static func findDevice(
        udid: String,
        connectionType: String? = nil
    ) throws -> (device: Device, name: String, connectionType: ConnectionType) {
        let preferredType: ConnectionType? = switch connectionType?.lowercased() {
        case "usb": .usb
        case "network": .network
        default: nil
        }

        let candidates = try USBMux.allDevices().filter { $0.udid == udid }
        let matched = preferredType.flatMap { pref in
            candidates.first(where: { $0.connectionType == pref })
        } ?? candidates.first(where: { $0.connectionType == .usb }) ?? candidates.first

        guard let target = matched else {
            throw Console.Error("Device with UDID '\(udid)' is not connected.")
        }

        let device = try Device(udid: target.udid, lookupMode: .only(target.connectionType))
        let lockdown = try? LockdownClient(device: device, label: "devxtool", performHandshake: false)
        let name = (try? lockdown?.deviceName()) ?? udid
        return (device, name, target.connectionType)
    }

    public static func deviceDetails(
        for device: Device,
        udid: String,
        fallbackName: String,
        connectionType: ConnectionType
    ) throws -> DeviceDetails {
        let client: LockdownClient
        if let handshaked = try? LockdownClient(device: device, label: "devxtool", performHandshake: true) {
            client = handshaked
        } else {
            client = try LockdownClient(device: device, label: "devxtool", performHandshake: false)
        }

        let name = (try? client.deviceName()) ?? fallbackName
        let deviceClass = try? client.value(ofType: String.self, forDomain: nil, key: "DeviceClass")
        let productType = try? client.value(ofType: String.self, forDomain: nil, key: "ProductType")
        let productVersion = try? client.value(ofType: String.self, forDomain: nil, key: "ProductVersion")
        let buildVersion = try? client.value(ofType: String.self, forDomain: nil, key: "BuildVersion")
        let cpuArchitecture = try? client.value(ofType: String.self, forDomain: nil, key: "CPUArchitecture")
        let hardwareModel = try? client.value(ofType: String.self, forDomain: nil, key: "HardwareModel")
        let modelNumber = try? client.value(ofType: String.self, forDomain: nil, key: "ModelNumber")
        let wifiAddress = try? client.value(ofType: String.self, forDomain: nil, key: "WiFiAddress")
        let batteryLevel = try? client.value(
            ofType: Int.self,
            forDomain: "com.apple.mobile.battery",
            key: "BatteryCurrentCapacity"
        )
        let isCharging = try? client.value(
            ofType: Bool.self,
            forDomain: "com.apple.mobile.battery",
            key: "BatteryIsCharging"
        )

        return DeviceDetails(
            udid: udid,
            name: name,
            connectionType: String(describing: connectionType),
            deviceClass: deviceClass,
            productType: productType,
            productVersion: productVersion,
            buildVersion: buildVersion,
            cpuArchitecture: cpuArchitecture,
            hardwareModel: hardwareModel,
            modelNumber: modelNumber,
            wifiAddress: wifiAddress,
            batteryLevel: batteryLevel,
            isCharging: isCharging
        )
    }

    public static func installedApps(
        on device: Device,
        filter: AppListFilter = .user,
        query: String? = nil
    ) async throws -> [InstalledAppSummary] {
        let installProxy = try InstallationProxyClient(device: device, label: "devxtool-apps")
        let options = InstallationProxyClient.Options(
            applicationType: filter.applicationTypeValue,
            returnAttributes: [
                "CFBundleIdentifier",
                "CFBundleDisplayName",
                "CFBundleName",
                "CFBundleShortVersionString",
                "CFBundleVersion",
                "ApplicationType",
                "Path",
            ]
        )

        let collected = LockIsolated<[InstalledAppSummary]>([])
        try await installProxy.browse(resultType: RawAppInfo.self, options: options) { _, _, result in
            guard case .success(let batch) = result else { return }
            let mapped = batch.compactMap { raw -> InstalledAppSummary? in
                guard let bundleID = raw.bundleID, !bundleID.isEmpty else { return nil }
                let displayName = raw.displayName ?? raw.bundleName ?? bundleID
                return InstalledAppSummary(
                    bundleID: bundleID,
                    name: displayName,
                    version: raw.shortVersion,
                    buildVersion: raw.bundleVersion,
                    applicationType: raw.applicationType ?? "Unknown",
                    path: raw.path
                )
            }
            collected.withValue { $0.append(contentsOf: mapped) }
        }

        let trimmedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let apps = collected.value.filter { app in
            guard !trimmedQuery.isEmpty else { return true }
            return app.name.localizedCaseInsensitiveContains(trimmedQuery)
                || app.bundleID.localizedCaseInsensitiveContains(trimmedQuery)
        }

        return apps.sorted {
            let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return $0.bundleID < $1.bundleID
        }
    }

    public static func launchApp(bundleID: String, on device: Device, arguments: [String] = []) throws -> String {
        let installProxy = try InstallationProxyClient(device: device, label: "devxtool-inst")
        let executable: URL
        do {
            executable = try installProxy.executable(forBundleID: bundleID)
        } catch {
            throw Console.Error("Could not find an installed app with bundle ID '\(bundleID)'")
        }

        let debugserver = try DebugserverClient(device: device, label: "devxtool")
        guard try debugserver.launch(executable: executable, arguments: arguments) == "OK" else {
            throw Console.Error("Launch failed (!OK)")
        }
        guard try debugserver.send(command: "qLaunchSuccess", arguments: []) == Data("OK".utf8) else {
            throw Console.Error("Launch failed (!qLaunchSuccess)")
        }
        try debugserver.send(command: "D", arguments: [])
        return executable.lastPathComponent
    }

    public static func uninstallApp(bundleID: String, on device: Device) async throws {
        let installProxy = try InstallationProxyClient(device: device, label: "devxtool-inst")
        try await installProxy.uninstall(bundleID: bundleID, progress: { _ in })
    }

    private static func allows(mode: ClientDevice.SearchMode, connectionType: ConnectionType) -> Bool {
        switch mode {
        case .usb: connectionType == .usb
        case .network: connectionType == .network
        case .all: true
        }
    }
}
