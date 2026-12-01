import Dispatch
import Foundation
#if canImport(Glibc)
@preconcurrency import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

public struct LocalHTTPRequest: Sendable {
    public var method: String
    public var target: String
    public var path: String
    public var queryItems: [String: String]
    public var headers: [String: String]
    public var body: Data

    public init(
        method: String,
        target: String,
        path: String,
        queryItems: [String: String],
        headers: [String: String],
        body: Data
    ) {
        self.method = method
        self.target = target
        self.path = path
        self.queryItems = queryItems
        self.headers = headers
        self.body = body
    }

    public func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

public struct LocalHTTPResponse: Sendable {
    public var statusCode: Int
    public var statusText: String
    public var contentType: String
    public var headers: [String: String]
    public var body: Data

    public init(
        statusCode: Int,
        statusText: String? = nil,
        contentType: String = "application/octet-stream",
        headers: [String: String] = [:],
        body: Data = Data()
    ) {
        self.statusCode = statusCode
        self.statusText = statusText ?? Self.defaultReasonPhrase(for: statusCode)
        self.contentType = contentType
        self.headers = headers
        self.body = body
    }

    public static func text(
        _ string: String,
        statusCode: Int = 200,
        contentType: String = "text/plain; charset=utf-8"
    ) -> LocalHTTPResponse {
        LocalHTTPResponse(
            statusCode: statusCode,
            contentType: contentType,
            body: Data(string.utf8)
        )
    }

    public static func html(_ string: String, statusCode: Int = 200) -> LocalHTTPResponse {
        LocalHTTPResponse(
            statusCode: statusCode,
            contentType: "text/html; charset=utf-8",
            headers: ["Cache-Control": "no-store"],
            body: Data(string.utf8)
        )
    }

    public static func json<T: Encodable>(_ value: T, statusCode: Int = 200) -> LocalHTTPResponse {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            let data = try encoder.encode(value)
            return LocalHTTPResponse(
                statusCode: statusCode,
                contentType: "application/json; charset=utf-8",
                headers: ["Cache-Control": "no-store"],
                body: data
            )
        } catch {
            return .error(statusCode: 500, message: "Failed to encode response: \(error)")
        }
    }

    public static func error(statusCode: Int, message: String) -> LocalHTTPResponse {
        struct ErrorBody: Encodable {
            let error: String
        }
        return .json(ErrorBody(error: message), statusCode: statusCode)
    }

    private static let reasonPhrases: [Int: String] = [
        200: "OK",
        201: "Created",
        202: "Accepted",
        204: "No Content",
        400: "Bad Request",
        401: "Unauthorized",
        403: "Forbidden",
        404: "Not Found",
        405: "Method Not Allowed",
        409: "Conflict",
        413: "Payload Too Large",
        431: "Request Header Fields Too Large",
        500: "Internal Server Error",
        502: "Bad Gateway",
        503: "Service Unavailable",
    ]

    private static func defaultReasonPhrase(for statusCode: Int) -> String {
        reasonPhrases[statusCode] ?? "Status \(statusCode)"
    }

    func serialize() -> Data {
        var headerLines = [
            "HTTP/1.1 \(statusCode) \(statusText)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Connection: close",
            "X-Content-Type-Options: nosniff",
            "Referrer-Policy: no-referrer",
        ]
        for (key, value) in headers.sorted(by: { $0.key < $1.key }) {
            headerLines.append("\(key): \(value)")
        }
        let headerString = headerLines.joined(separator: "\r\n") + "\r\n\r\n"
        var result = Data(headerString.utf8)
        result.append(body)
        return result
    }
}

public enum LocalHTTPServerError: Error, LocalizedError {
    case socketCreationFailed(Int32)
    case invalidHost(String)
    case bindFailed(String, UInt16, Int32)
    case listenFailed(Int32)

    public var errorDescription: String? {
        switch self {
        case .socketCreationFailed(let code):
            "Failed to create TCP socket (errno \(code))."
        case .invalidHost(let host):
            "Invalid IPv4 bind host '\(host)'. Use an IPv4 address such as 127.0.0.1."
        case .bindFailed(let host, let port, let code):
            "Failed to bind to \(host):\(port) (errno \(code)). Is another process already using that port?"
        case .listenFailed(let code):
            "Failed to listen on TCP socket (errno \(code))."
        }
    }
}

public actor LocalHTTPServer {
    public typealias Handler = @Sendable (LocalHTTPRequest) async -> LocalHTTPResponse

    private static let maxHeaderBytes = 64 * 1024
    private static let maxBodyBytes = 1024 * 1024

    private let host: String
    private let requestedPort: UInt16
    private let handler: Handler
    private let acceptQueue = DispatchQueue(label: "devxtool.http.accept")
    private let ioQueue = DispatchQueue(label: "devxtool.http.io", attributes: .concurrent)
    private var acceptSource: DispatchSourceRead?

    public private(set) var boundPort: UInt16 = 0

    public init(host: String = "127.0.0.1", port: UInt16 = 8420, handler: @escaping Handler) {
        self.host = host
        self.requestedPort = port
        self.handler = handler
    }

    public func start() throws -> UInt16 {
        guard acceptSource == nil else { return boundPort }

        #if canImport(Glibc)
        let sockType = Int32(SOCK_STREAM.rawValue)
        let fd = Glibc.socket(AF_INET, sockType, 0)
        #else
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        #endif
        guard fd >= 0 else {
            throw LocalHTTPServerError.socketCreationFailed(errno)
        }

        var reuseAddr: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuseAddr, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        #if canImport(Darwin)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = requestedPort.bigEndian

        let resolvedHost = host == "localhost" ? "127.0.0.1" : host
        let ptonResult = resolvedHost.withCString { cHost in
            inet_pton(AF_INET, cHost, &addr.sin_addr)
        }
        guard ptonResult == 1 else {
            Self.closeFD(fd)
            throw LocalHTTPServerError.invalidHost(host)
        }

        let bindResult: Int32 = withUnsafePointer(to: &addr) { ptr in
            #if canImport(Glibc)
            Glibc.bind(fd, __CONST_SOCKADDR_ARG(__sockaddr_in__: ptr), socklen_t(MemoryLayout<sockaddr_in>.size))
            #else
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
            #endif
        }
        guard bindResult == 0 else {
            let err = errno
            Self.closeFD(fd)
            throw LocalHTTPServerError.bindFailed(resolvedHost, requestedPort, err)
        }

        #if canImport(Glibc)
        let listenResult = Glibc.listen(fd, 64)
        #else
        let listenResult = Darwin.listen(fd, 64)
        #endif
        guard listenResult == 0 else {
            let err = errno
            Self.closeFD(fd)
            throw LocalHTTPServerError.listenFailed(err)
        }

        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            #if canImport(Glibc)
            Glibc.getsockname(fd, __SOCKADDR_ARG(__sockaddr_in__: ptr), &boundLen)
            #else
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.getsockname(fd, sockPtr, &boundLen)
            }
            #endif
        }

        self.boundPort = UInt16(bigEndian: boundAddr.sin_port)

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        let capturedHandler = handler
        let capturedIOQueue = ioQueue

        source.setEventHandler {
            Self.drainAcceptedConnections(
                listenFD: fd,
                ioQueue: capturedIOQueue,
                handler: capturedHandler
            )
        }
        source.setCancelHandler {
            Self.closeFD(fd)
        }
        self.acceptSource = source
        source.resume()

        return self.boundPort
    }

    public func stop() {
        let source = acceptSource
        acceptSource = nil
        source?.cancel()
    }

    private static func drainAcceptedConnections(
        listenFD: Int32,
        ioQueue: DispatchQueue,
        handler: @escaping Handler
    ) {
        while true {
            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD: Int32 = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                #if canImport(Glibc)
                Glibc.accept(listenFD, __SOCKADDR_ARG(__sockaddr_in__: ptr), &clientLen)
                #else
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(listenFD, sockPtr, &clientLen)
                }
                #endif
            }

            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }

            ioQueue.async {
                Self.processConnection(clientFD: clientFD, ioQueue: ioQueue, handler: handler)
            }
        }
    }

    private static func processConnection(
        clientFD: Int32,
        ioQueue: DispatchQueue,
        handler: @escaping Handler
    ) {
        var timeout = timeval(tv_sec: 15, tv_usec: 0)
        _ = setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(clientFD, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        guard let rawRequest = readHTTPRequest(from: clientFD) else {
            closeFD(clientFD)
            return
        }

        switch rawRequest {
        case .failure(let errorResponse):
            writeAll(errorResponse.serialize(), to: clientFD)
            closeFD(clientFD)
        case .success(let request):
            Task { @concurrent in
                let response = await handler(request)
                let payload = response.serialize()
                ioQueue.async {
                    Self.writeAll(payload, to: clientFD)
                    Self.closeFD(clientFD)
                }
            }
        }
    }

    private enum ReadResult {
        case success(LocalHTTPRequest)
        case failure(LocalHTTPResponse)
    }

    private static func readHTTPRequest(from fd: Int32) -> ReadResult? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let separator = Data("\r\n\r\n".utf8)
        var headerEndRange: Range<Data.Index>?

        while headerEndRange == nil {
            let bytesRead = readChunk(from: fd, into: &chunk)
            if bytesRead <= 0 {
                return buffer.isEmpty ? nil : .failure(.error(statusCode: 400, message: "Incomplete HTTP request"))
            }
            buffer.append(contentsOf: chunk[0..<bytesRead])
            headerEndRange = buffer.range(of: separator)
            if buffer.count > maxHeaderBytes && headerEndRange == nil {
                return .failure(.error(statusCode: 431, message: "Request headers too large"))
            }
        }

        guard let range = headerEndRange else { return nil }
        let headerData = Data(buffer[..<range.lowerBound])
        switch parseHeaderBlock(headerData) {
        case .failure(let errResponse):
            return .failure(errResponse)
        case .success(let parsed):
            let contentLength = Int(parsed.headers["content-length"] ?? "0") ?? 0
            if contentLength < 0 || contentLength > maxBodyBytes {
                return .failure(.error(statusCode: 413, message: "Request body too large"))
            }

            let initialBody = Data(buffer[range.upperBound...])
            let body = readRemainingBody(from: fd, initial: initialBody, contentLength: contentLength)
            let (path, queryItems) = parseTarget(parsed.target)
            return .success(LocalHTTPRequest(
                method: parsed.method,
                target: parsed.target,
                path: path,
                queryItems: queryItems,
                headers: parsed.headers,
                body: body
            ))
        }
    }

    private struct ParsedHeaders {
        let method: String
        let target: String
        let headers: [String: String]
    }

    private enum HeaderParseResult {
        case success(ParsedHeaders)
        case failure(LocalHTTPResponse)
    }

    private static func parseHeaderBlock(_ headerData: Data) -> HeaderParseResult {
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            return .failure(.error(statusCode: 400, message: "Invalid UTF-8 in headers"))
        }

        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            return .failure(.error(statusCode: 400, message: "Missing request line"))
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            return .failure(.error(statusCode: 400, message: "Malformed request line"))
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        return .success(ParsedHeaders(
            method: String(parts[0]).uppercased(),
            target: String(parts[1]),
            headers: headers
        ))
    }

    private static func readRemainingBody(from fd: Int32, initial: Data, contentLength: Int) -> Data {
        var body = initial
        var chunk = [UInt8](repeating: 0, count: 4096)
        while body.count < contentLength {
            let bytesRead = readChunk(from: fd, into: &chunk)
            if bytesRead <= 0 { break }
            body.append(contentsOf: chunk[0..<bytesRead])
        }
        if body.count > contentLength {
            return Data(body.prefix(contentLength))
        }
        return body
    }

    static func parseTarget(_ target: String) -> (path: String, queryItems: [String: String]) {
        guard let components = URLComponents(string: "http://127.0.0.1\(target)") else {
            return (target, [:])
        }
        let path = components.path.isEmpty ? "/" : components.path
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] {
            query[item.name] = item.value ?? ""
        }
        return (path, query)
    }

    private static func readChunk(from fd: Int32, into buffer: inout [UInt8]) -> Int {
        buffer.withUnsafeMutableBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return -1 }
            #if canImport(Glibc)
            return Glibc.read(fd, base, rawBuf.count)
            #else
            return Darwin.read(fd, base, rawBuf.count)
            #endif
        }
    }

    private static func writeAll(_ data: Data, to fd: Int32) {
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var totalSent = 0
            while totalSent < rawBuf.count {
                let remaining = rawBuf.count - totalSent
                let ptr = base.advanced(by: totalSent)
                #if canImport(Glibc)
                let sent = Glibc.send(fd, ptr, remaining, Int32(MSG_NOSIGNAL))
                #else
                let sent = Darwin.write(fd, ptr, remaining)
                #endif
                if sent <= 0 {
                    if errno == EINTR { continue }
                    break
                }
                totalSent += sent
            }
        }
    }

    private static func closeFD(_ fd: Int32) {
        #if canImport(Glibc)
        _ = Glibc.close(fd)
        #else
        _ = Darwin.close(fd)
        #endif
    }
}
