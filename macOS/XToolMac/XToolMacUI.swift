import AppKit
import SwiftUI
import XToolSupport

struct XToolMacUI: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .defaultSize(width: 780, height: 520)
    }
}

private enum SidebarSection: String, CaseIterable, Identifiable {
    case studio = "Studio"
    case health = "Doctor"
    case setup = "CLI Setup"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .studio: "macwindow"
        case .health: "stethoscope"
        case .setup: "terminal"
        }
    }
}

private struct ContentView: View {
    @State private var selection: SidebarSection = .studio
    @State private var studioURL: URL?
    @State private var studioError: String?
    @State private var isStartingStudio = false
    @State private var doctorReport: DoctorReport?
    @State private var isLoadingDoctor = false
    @State private var studioServer = StudioServer()

    var body: some View {
        NavigationSplitView {
            List(SidebarSection.allCases, selection: $selection) { section in
                Label(section.rawValue, systemImage: section.icon)
                    .tag(section)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
        } detail: {
            Group {
                switch selection {
                case .studio:
                    StudioPanel(
                        studioURL: studioURL,
                        studioError: studioError,
                        isStarting: isStartingStudio,
                        onStart: startStudio,
                        onStop: stopStudio
                    )
                case .health:
                    DoctorPanel(
                        report: doctorReport,
                        isLoading: isLoadingDoctor,
                        onRefresh: refreshDoctor
                    )
                case .setup:
                    CLISetupPanel()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(24)
        }
        .navigationTitle("devxtool")
        .task {
            await refreshDoctor()
        }
    }

    private func startStudio() {
        guard !isStartingStudio else { return }
        isStartingStudio = true
        studioError = nil
        Task {
            do {
                let url = try await studioServer.start(host: "127.0.0.1", port: 8420)
                await MainActor.run {
                    studioURL = url
                    isStartingStudio = false
                }
                NSWorkspace.shared.open(url)
            } catch {
                await MainActor.run {
                    studioError = error.localizedDescription
                    isStartingStudio = false
                }
            }
        }
    }

    private func stopStudio() {
        Task {
            await studioServer.stop()
            await MainActor.run {
                studioURL = nil
            }
        }
    }

    private func refreshDoctor() async {
        await MainActor.run { isLoadingDoctor = true }
        let report = await DoctorService.run()
        await MainActor.run {
            doctorReport = report
            isLoadingDoctor = false
        }
    }
}

private struct StudioPanel: View {
    let studioURL: URL?
    let studioError: String?
    let isStarting: Bool
    let onStart: () -> Void
    let onStop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("devxtool Studio")
                    .font(.title2.bold())
                Text("Enhanced fork of xtool — build, inspect, and deploy iOS apps with a clean interface.")
                    .foregroundStyle(.secondary)
            }

            Divider()

            if let studioURL {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Studio server running")
                            .font(.headline)
                        Text(studioURL.absoluteString)
                            .font(.callout.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button("Open in Browser") {
                        NSWorkspace.shared.open(studioURL)
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Stop", action: onStop)
                        .buttonStyle(.bordered)
                }
                .padding(14)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text(
                        "Launch the local devxtool Studio web interface to manage workspaces, " +
                        "devices, apps, and Apple Developer Services."
                    )
                        .foregroundStyle(.secondary)
                    Button(isStarting ? "Starting..." : "Launch devxtool Studio", action: onStart)
                        .buttonStyle(.borderedProminent)
                        .disabled(isStarting)
                }
            }

            if let studioError {
                Text(studioError)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            Spacer()
        }
    }
}

private struct DoctorPanel: View {
    let report: DoctorReport?
    let isLoading: Bool
    let onRefresh: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Environment Doctor")
                        .font(.title2.bold())
                    if let report {
                        Text("\(report.toolName) \(report.version) • \(report.platform)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Re-run") {
                    Task { await onRefresh() }
                }
                .disabled(isLoading)
            }

            Divider()

            if let report {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(report.checks) { check in
                            HStack(alignment: .top, spacing: 12) {
                                statusIcon(for: check.status)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(check.name)
                                        .font(.headline)
                                    Text(check.summary)
                                        .font(.callout)
                                    if let detail = check.detail {
                                        Text(detail)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                    if let hint = check.hint {
                                        Text(hint)
                                            .font(.caption)
                                            .foregroundStyle(.orange)
                                    }
                                }
                                Spacer()
                            }
                            .padding(12)
                            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 9))
                        }
                    }
                }
            } else {
                ProgressView("Checking environment...")
            }
        }
    }

    @ViewBuilder
    private func statusIcon(for status: DoctorStatus) -> some View {
        switch status {
        case .ok:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .warning:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .error:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }
}

private struct CLISetupPanel: View {
    private static let command = """
    sudo ln -fs /Applications/xtool.app/Contents/Resources/bin/xtool /usr/local/bin/devxtool && \
    sudo ln -fs /Applications/xtool.app/Contents/Resources/bin/xtool /usr/local/bin/xtool
    """

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Command-Line Installation")
                .font(.title2.bold())

            Divider()

            StepView(1) {
                Text("Move this app into your `/Applications` folder.")
            }

            StepView(2) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Symlink `devxtool` (and compatible `xtool` alias) into your `PATH`:")

                    Text(Self.command)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .padding(10)
                        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))

                    Button("Copy Command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Self.command, forType: .string)
                    }
                }
            }

            Spacer()
        }
    }
}

private struct StepView<Content: View>: View {
    let number: Int
    let content: Content

    init(_ number: Int, @ViewBuilder content: () -> Content) {
        self.number = number
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .foregroundStyle(.background)
                .padding(8)
                .background(.secondary, in: .circle)

            content
        }
    }
}

#Preview {
    ContentView()
}
