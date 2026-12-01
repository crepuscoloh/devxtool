import Dependencies
import Foundation
import Subprocess
import SystemPackage
import XUtils

public enum StudioJobStatus: String, Codable, Sendable, Equatable {
    case running
    case succeeded
    case failed
    case cancelled
}

public struct StudioJobLog: Codable, Sendable, Equatable {
    public var timestamp: String
    public var stream: String
    public var text: String

    public init(timestamp: String, stream: String, text: String) {
        self.timestamp = timestamp
        self.stream = stream
        self.text = text
    }
}

public struct StudioJob: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var commandSummary: String
    public var workingDirectory: String
    public var status: StudioJobStatus
    public var startedAt: String
    public var finishedAt: String?
    public var exitCode: Int32?
    public var logs: [StudioJobLog]

    public init(
        id: String,
        title: String,
        commandSummary: String,
        workingDirectory: String,
        status: StudioJobStatus,
        startedAt: String,
        finishedAt: String? = nil,
        exitCode: Int32? = nil,
        logs: [StudioJobLog] = []
    ) {
        self.id = id
        self.title = title
        self.commandSummary = commandSummary
        self.workingDirectory = workingDirectory
        self.status = status
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.exitCode = exitCode
        self.logs = logs
    }
}

public actor StudioJobRunner {
    private static let maxJobs = 25
    private static let maxLogLines = 2000

    private var jobs: [StudioJob] = []
    private var tasks: [String: Task<Void, Never>] = [:]

    public init() {}

    public func allJobs() -> [StudioJob] {
        jobs
    }

    public func job(id: String) -> StudioJob? {
        jobs.first(where: { $0.id == id })
    }

    public func cancel(id: String) -> Bool {
        guard let task = tasks[id] else { return false }
        task.cancel()
        return true
    }

    public func cancelAll() {
        for task in tasks.values {
            task.cancel()
        }
        tasks.removeAll()
    }

    @discardableResult
    public func launchCLIJob(
        title: String,
        arguments: [String],
        workingDirectory: URL
    ) -> StudioJob {
        let id = UUID().uuidString.lowercased()
        let now = ISO8601DateFormatter().string(from: Date())
        let commandSummary = (["devxtool"] + arguments).joined(separator: " ")

        let job = StudioJob(
            id: id,
            title: title,
            commandSummary: commandSummary,
            workingDirectory: workingDirectory.standardizedFileURL.path,
            status: .running,
            startedAt: now
        )
        insertJob(job)

        let executablePath = Self.resolveCurrentExecutablePath()
        let task = Task { [weak self] in
            guard let self else { return }
            await self.executeSubprocess(
                jobID: id,
                executablePath: executablePath,
                arguments: arguments,
                workingDirectory: workingDirectory
            )
        }
        tasks[id] = task
        return job
    }

    @discardableResult
    public func launchInProcessJob(
        title: String,
        commandSummary: String,
        workingDirectory: URL,
        operation: @escaping @Sendable () async throws -> Void
    ) -> StudioJob {
        let id = UUID().uuidString.lowercased()
        let now = ISO8601DateFormatter().string(from: Date())

        let job = StudioJob(
            id: id,
            title: title,
            commandSummary: commandSummary,
            workingDirectory: workingDirectory.standardizedFileURL.path,
            status: .running,
            startedAt: now
        )
        insertJob(job)

        let task = Task { [weak self] in
            guard let self else { return }
            let output = CommandOutput { data, stream, _ in
                let text = String(decoding: data, as: UTF8.self)
                Task {
                    await self.appendRawChunk(jobID: id, stream: stream.rawValue, text: text)
                }
            }
            do {
                try await withDependencies {
                    $0.out = output
                } operation: {
                    try await operation()
                }
                await self.finishJob(id: id, status: .succeeded, exitCode: 0)
            } catch is CancellationError {
                await self.appendLog(jobID: id, stream: "stderr", text: "Operation cancelled.")
                await self.finishJob(id: id, status: .cancelled, exitCode: nil)
            } catch {
                await self.appendLog(jobID: id, stream: "stderr", text: "Error: \(error)")
                await self.finishJob(id: id, status: .failed, exitCode: 1)
            }
        }
        tasks[id] = task
        return job
    }

    private func executeSubprocess(
        jobID: String,
        executablePath: FilePath,
        arguments: [String],
        workingDirectory: URL
    ) async {
        do {
            let stdoutOutput = CommandOutput { [weak self] data, _, _ in
                let text = String(decoding: data, as: UTF8.self)
                Task { await self?.appendRawChunk(jobID: jobID, stream: "stdout", text: text) }
            }
            let stderrOutput = CommandOutput { [weak self] data, _, _ in
                let text = String(decoding: data, as: UTF8.self)
                Task { await self?.appendRawChunk(jobID: jobID, stream: "stderr", text: text) }
            }

            let outFD = try stdoutOutput.makeDescriptor(for: .stdout)
            let errFD = try stderrOutput.makeDescriptor(for: .stderr)

            let config = Subprocess.Configuration(
                executable: .path(executablePath),
                arguments: .init(arguments),
                environment: .inherit.updating(["XTL_CLI": "1"]),
                workingDirectory: FilePath(workingDirectory.standardizedFileURL.path),
                platformOptions: .withGracefulShutDown
            )

            let result = try await Subprocess.run(
                config,
                output: .fileDescriptor(outFD, closeAfterSpawningProcess: true),
                error: .fileDescriptor(errFD, closeAfterSpawningProcess: true)
            )

            switch result.terminationStatus {
            case .exited(let code):
                finishJob(id: jobID, status: code == 0 ? .succeeded : .failed, exitCode: code)
            case .signaled(let sig):
                let status: StudioJobStatus = Task.isCancelled ? .cancelled : .failed
                appendLog(jobID: jobID, stream: "stderr", text: "Process terminated by signal \(sig).")
                finishJob(id: jobID, status: status, exitCode: sig)
            }
        } catch is CancellationError {
            appendLog(jobID: jobID, stream: "stderr", text: "Job cancelled.")
            finishJob(id: jobID, status: .cancelled, exitCode: nil)
        } catch {
            appendLog(jobID: jobID, stream: "stderr", text: "Failed to run command: \(error)")
            finishJob(id: jobID, status: .failed, exitCode: 1)
        }
    }

    private func insertJob(_ job: StudioJob) {
        jobs.insert(job, at: 0)
        if jobs.count > Self.maxJobs {
            jobs = Array(jobs.prefix(Self.maxJobs))
        }
    }

    private func appendRawChunk(jobID: String, stream: String, text: String) {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: true)
        for line in lines {
            appendLog(jobID: jobID, stream: stream, text: String(line))
        }
    }

    private func appendLog(jobID: String, stream: String, text: String) {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }) else { return }
        let timestamp = ISO8601DateFormatter().string(from: Date())
        jobs[index].logs.append(StudioJobLog(timestamp: timestamp, stream: stream, text: text))
        if jobs[index].logs.count > Self.maxLogLines {
            let overflow = jobs[index].logs.count - Self.maxLogLines
            jobs[index].logs.removeFirst(overflow)
        }
    }

    private func finishJob(id: String, status: StudioJobStatus, exitCode: Int32?) {
        tasks[id] = nil
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index].status = status
        jobs[index].exitCode = exitCode
        jobs[index].finishedAt = ISO8601DateFormatter().string(from: Date())
    }

    private static func resolveCurrentExecutablePath() -> FilePath {
        #if os(Linux)
        if let realPath = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe") {
            return FilePath(realPath)
        }
        #endif
        if let bundleExec = Bundle.main.executableURL {
            return FilePath(bundleExec.standardizedFileURL.path)
        }
        return FilePath(URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path)
    }
}
