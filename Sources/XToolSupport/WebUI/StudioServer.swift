import Dependencies
import Foundation
import Subprocess
import XCLIUtils
import XUtils

public actor StudioServer {
    private var httpServer: LocalHTTPServer?
    private var apiHandler: StudioAPIHandler?

    public private(set) var boundURL: URL?
    public private(set) var sessionToken: String = ""

    public init() {}

    public var isRunning: Bool {
        httpServer != nil
    }

    @discardableResult
    public func start(
        host: String = "127.0.0.1",
        port: UInt16 = 8420,
        workspaceDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    ) async throws -> URL {
        if let existing = boundURL {
            return existing
        }

        let token = Self.generateSessionToken()
        let handler = StudioAPIHandler(
            sessionToken: token,
            workspaceURL: workspaceDirectory
        )
        let scopedHandler: LocalHTTPServer.Handler = withEscapedDependencies { deps in
            { request in
                await deps.yield {
                    await handler.handle(request)
                }
            }
        }
        let server = LocalHTTPServer(host: host, port: port, handler: scopedHandler)

        let actualPort = try await server.start()
        let displayHost = host == "0.0.0.0" ? "127.0.0.1" : host
        guard let url = URL(string: "http://\(displayHost):\(actualPort)") else {
            await server.stop()
            throw Console.Error("Could not construct URL for \(displayHost):\(actualPort)")
        }

        self.sessionToken = token
        self.apiHandler = handler
        self.httpServer = server
        self.boundURL = url
        return url
    }

    public func stop() async {
        let server = httpServer
        let handler = apiHandler
        httpServer = nil
        apiHandler = nil
        boundURL = nil
        await handler?.shutdown()
        await server?.stop()
    }

    public static func openInBrowser(_ url: URL) async {
        let candidates: [(Executable, [String])]
        #if os(macOS)
        candidates = [(.path("/usr/bin/open"), [url.absoluteString])]
        #else
        var linuxCandidates: [(Executable, [String])] = []
        if isWSL {
            linuxCandidates.append((.name("wslview"), [url.absoluteString]))
            linuxCandidates.append((.name("cmd.exe"), ["/c", "start", "", url.absoluteString]))
        }
        linuxCandidates.append((.name("xdg-open"), [url.absoluteString]))
        candidates = linuxCandidates
        #endif

        for (executable, args) in candidates {
            let result = try? await Subprocess.run(
                executable,
                arguments: .init(args),
                output: .discarded,
                error: .discarded
            )
            if result?.terminationStatus.isSuccess == true {
                return
            }
        }
    }

    private static var isWSL: Bool {
        let env = ProcessInfo.processInfo.environment
        if env["WSL_DISTRO_NAME"] != nil || env["WSL_INTEROP"] != nil {
            return true
        }
        if let procVersion = try? String(contentsOfFile: "/proc/version", encoding: .utf8),
           procVersion.localizedCaseInsensitiveContains("microsoft") {
            return true
        }
        return false
    }

    private static func generateSessionToken() -> String {
        var rng = SystemRandomNumberGenerator()
        var bytes: [UInt8] = []
        bytes.reserveCapacity(32)
        for _ in 0..<4 {
            var value = rng.next()
            withUnsafeBytes(of: &value) { bytes.append(contentsOf: $0) }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
