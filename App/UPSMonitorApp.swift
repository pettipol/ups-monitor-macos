import AppKit
import SwiftUI
import UPSMonitorUI

@main
struct UPSMonitorApp: App {
    @State private var model = MonitorAppModel()
    @NSApplicationDelegateAdaptor(MonitorApplicationDelegate.self) private var appDelegate

    var body: some Scene {
        Window("UPS Monitor", id: "details") {
            MonitorWindow(model: model)
                .task { appDelegate.model = model; await model.startIfNeeded() }
                .frame(minWidth: 640, minHeight: 520)
                .onOpenURL { url in
                    guard WidgetAppLink.isDetailsURL(url) else { return }
                    WidgetAppLink.activateDetailsWindow()
                }
                .handlesExternalEvents(preferring: [WidgetAppLink.detailsURL.absoluteString],
                                       allowing: [WidgetAppLink.detailsURL.absoluteString])
                .background(DetailsWindowIdentityView())
        }
        .defaultSize(width: 900, height: 740)
        .handlesExternalEvents(matching: [WidgetAppLink.detailsURL.absoluteString])
        .commands {
            CommandGroup(replacing: .newItem) {}
            WidgetStatusCommands(model: model)
        }

        MenuBarExtra {
            MonitorMenu(model: model)
                .task { await model.startIfNeeded() }
        } label: {
            Label(model.menuTitle, systemImage: "bolt.horizontal.circle")
                .task { appDelegate.model = model; await model.startIfNeeded() }
        }
        .menuBarExtraStyle(.window)
    }
}

private enum WidgetAppLink {
    static let detailsWindowIdentifier = "org.openupsmonitor.details-window"

    static var detailsURL: URL {
        var components = URLComponents()
        components.scheme = Bundle.main.bundleIdentifier ?? "org.openupsmonitor.mac.preview"
        components.host = "widget"
        components.path = "/details"
        return components.url!
    }

    static func isDetailsURL(_ url: URL) -> Bool {
        url.absoluteString == detailsURL.absoluteString
    }

    @MainActor
    static func activateDetailsWindow() {
        Task { @MainActor in
            let application = NSApplication.shared
            application.activate(ignoringOtherApps: true)
            for _ in 0..<20 {
                if let window = application.windows.first(where: {
                    $0.identifier?.rawValue == detailsWindowIdentifier
                }) {
                    window.makeKeyAndOrderFront(nil)
                    application.activate(ignoringOtherApps: true)
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}

private struct DetailsWindowIdentityView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = DetailsWindowIdentityNSView(frame: .zero)
        view.isHidden = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class DetailsWindowIdentityNSView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.identifier = NSUserInterfaceItemIdentifier(WidgetAppLink.detailsWindowIdentifier)
    }
}

private struct WidgetStatusCommands: Commands {
    @Bindable var model: MonitorAppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            if !model.isSyntheticMode {
                Button("Widget status", systemImage: "square.grid.2x2") {
                    openWindow(id: "details")
                    model.showsWidgetStatus = true
                }
            }
        }
    }
}

@MainActor
private final class MonitorApplicationDelegate: NSObject, NSApplicationDelegate {
    weak var model: MonitorAppModel?
    private var terminating = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        guard !terminating else { return .terminateLater }
        terminating = true
        Task {
            let mayQuit = await model.prepareToQuit()
            sender.reply(toApplicationShouldTerminate: mayQuit)
            if !mayQuit {
                terminating = false
                let alert = NSAlert()
                alert.messageText = "Monitoring could not be confirmed stopped"
                alert.informativeText = "The app stays open for inspection; no new session will start."
                alert.addButton(withTitle: "Keep app open")
                alert.runModal()
            }
        }
        return .terminateLater
    }
}

private struct MonitorMenu: View {
    @Bindable var model: MonitorAppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            if model.isSyntheticMode || model.isManagedMode {
                Text(model.isManagedMode ? model.managedSessionTitle : model.syntheticModeTitle)
                    .font(.caption).foregroundStyle(.orange).padding(.top, 10)
            }
            if model.canReturnToAppleFromManagedMode {
                Picker("Monitoring mode", selection: Binding(
                    get: { MonitorBackend.managedOperational },
                    set: { backend in
                        if backend == .apple { Task { await model.useAppleBackend() } }
                    }
                )) {
                    Text("Apple").tag(MonitorBackend.apple)
                    Text("Managed").tag(MonitorBackend.managedOperational)
                }
                .pickerStyle(.segmented).padding(.horizontal, 10).padding(.top, 8)
                .disabled(model.backendTransition || model.managedStopInProgress || model.isQuitting)
                if let message = model.managedOperationalAvailabilityMessage ?? model.operationMessage {
                    Text(message).font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 10)
                }
            }
            if model.isManagedMode {
                ManagedSessionControls(model: model).padding(10)
            }
            UPSMenuContentView(
                sources: model.sources, presentationNamesBySourceKey: model.presentationNamesBySourceKey,
                selectedSourceKey: model.selectedSourceKey,
                readState: model.readState, now: model.now, maximumAge: model.maximumAge,
                acquisitionSucceeded: model.acquisitionSucceeded,
                onSelect: { model.select($0) }, onRefresh: { model.refresh() },
                onOpenDetails: {
                    openWindow(id: "details")
                    NSApplication.shared.activate(ignoringOtherApps: true)
                }
            )
            Divider()
            Button("Quit UPS Monitor", systemImage: "power") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .padding(12)
        }
    }
}

private struct MonitorWindow: View {
    @Bindable var model: MonitorAppModel
    @State private var archivedObservation = ArchivedObservationModel()
    @State private var showsArchivedObservation = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                if model.isSyntheticMode || (model.isManagedMode && !model.canReturnToAppleFromManagedMode) {
                    Label(model.isManagedMode ? model.managedSessionTitle : model.syntheticModeTitle, systemImage: "bolt.horizontal.circle")
                } else {
                    Picker("Backend", selection: Binding(
                        get: { model.isManagedOperationalMode ? .managedOperational : model.backend },
                        set: { backend in
                            if backend == .nut { model.showsNUTSettings = true }
                            else if backend == .supervisedSession { model.chooseSupervisedSessionDirectory() }
                            else if backend == .managedOperational { Task { await model.selectManagedOperationalMode() } }
                            else { Task { await model.useAppleBackend() } }
                        }
                    )) {
                        if !model.isManagedMode || model.canReturnToAppleFromManagedMode {
                            Text("Apple").tag(MonitorBackend.apple)
                        }
                        if !model.isManagedMode {
                            Text("Local NUT").tag(MonitorBackend.nut)
                            Text("USB session").tag(MonitorBackend.supervisedSession)
                        }
                        Text("Managed").tag(MonitorBackend.managedOperational)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: model.isManagedMode ? 180 : 320)
                    .disabled(model.backendTransition || model.managedStopInProgress || model.isQuitting)
                    if !model.isManagedMode {
                        Button {
                            model.showsNUTSettings = true
                        } label: { Image(systemName: "gearshape") }
                        .help("Local NUT settings")
                        .accessibilityLabel("Local NUT settings")
                        .disabled(model.backendTransition)
                    }
                    if model.backendTransition || model.managedStopInProgress || model.isQuitting { ProgressView().controlSize(.small) }
                }
                Spacer(minLength: 8)
                if model.isManagedMode { ManagedSessionControls(model: model) }
                Button { showsArchivedObservation = true } label: {
                    Image(systemName: "archivebox")
                }
                .help("Open archived observation")
                .accessibilityLabel("Open archived observation")
                if !model.isSyntheticMode && !model.isSupervisedSession {
                    Button { model.showsAlertSettings = true } label: {
                        Image(systemName: model.alerts.isEnabled ? "bell.badge" : "bell")
                    }
                    .help("Local alert settings")
                    .accessibilityLabel("Local alert settings")
                }
                if model.canBrowseHistory {
                    Button { Task { await model.openHistoryBrowser() } } label: { Image(systemName: "clock") }
                        .help("Browse stored history")
                        .accessibilityLabel("Browse stored history")
                    Toggle("Record history", isOn: Binding(
                        get: { model.recordsHistory },
                        set: { enabled in Task { await model.setHistoryRecording(enabled) } }
                    ))
                    .toggleStyle(.switch)
                    .disabled(model.historyTransition || !model.canRecordHistory)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            Divider()

            if !model.isManagedMode {
                let source = model.isSyntheticMode ? model.syntheticModeTitle : model.backend.title
                let value = "\(source) · \(UPSMonitorFormatters.readStateLabel(model.readState)) · Managed session inactive"
                HStack {
                    Text("App status")
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(value)
                        .multilineTextAlignment(.trailing)
                }
                .font(.caption)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("App status: \(value)")
                Divider()
            }

            if model.isSupervisedSession {
                Label("Supervised session · unqualified", systemImage: "externaldrive.badge.timemachine")
                    .font(.caption).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.vertical, 6)
                Text(model.isManagedMode
                     ? "Stop session asks the reader to finish and release its connection."
                     : "Stop monitoring here does not send UPS commands.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.bottom, 6)
                if !model.isManagedSyntheticMode {
                    Text("Battery and UPS temperature labels share one descriptor reading.")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18).padding(.bottom, 6)
                }
            }

            if let message = model.widgetMessage {
                Label(message, systemImage: "square.grid.2x2")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 6)
            }

            if let message = model.operationMessage {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
            }

            if let message = model.managedOperationalAvailabilityMessage {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.vertical, 6)
            }

            if let message = model.alerts.message {
                Label(message, systemImage: "bell.slash")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.vertical, 6)
            }

            UPSDetailsView(
                sources: model.sources, presentationNamesBySourceKey: model.presentationNamesBySourceKey,
                selectedSourceKey: model.selectedSourceKey,
                readState: model.readState, now: model.now, maximumAge: model.maximumAge,
                acquisitionSucceeded: model.acquisitionSucceeded,
                history: model.history,
                energyEstimates: model.energyEstimates,
                onResetEnergy: !model.isSyntheticMode && !model.isSupervisedSession
                    ? { @MainActor @Sendable [model] in model.resetEnergy() } : nil,
                onExportEnergy: model.canExportEnergy ? { @MainActor @Sendable [model] in model.exportEnergy() } : nil,
                onSelect: { model.select($0) }, onRefresh: { model.refresh() },
                onExportJSON: model.canExport ? { @MainActor @Sendable [model] in model.export(.json) } : nil,
                onExportCSV: model.canExport ? { @MainActor @Sendable [model] in model.export(.csv) } : nil,
                onClearHistory: model.canClearHistory ? { @MainActor @Sendable [model] in Task { await model.clearHistory() } } : nil
            )
        }
        .sheet(isPresented: $model.showsNUTSettings) {
            NUTConnectionView(draft: $model.connectionDraft,
                              isConnecting: model.backendTransition,
                              errorMessage: model.connectionMessage,
                              onChooseExecutable: { model.chooseNUTExecutable() },
                              onConnect: { Task { await model.connectNUT() } },
                              onCancel: { model.showsNUTSettings = false })
                .interactiveDismissDisabled(model.backendTransition)
        }
        .sheet(isPresented: $model.showsSupervisedSessionPicker) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Supervised USB session").font(.title2)
                Text("Choose a session directory that is already being produced externally. This app only reads its files; it does not start a driver.")
                    .foregroundStyle(.secondary)
                if let directory = model.supervisedSessionDirectoryURL {
                    Text(directory.lastPathComponent).font(.caption.monospaced())
                }
                if let message = model.supervisedSessionMessage {
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                HStack {
                    Button("Choose directory") { model.chooseSupervisedSessionDirectory() }
                    Spacer()
                    Button("Cancel") { model.showsSupervisedSessionPicker = false }
                    Button("Connect") { Task { await model.connectSupervisedSession() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.supervisedSessionDirectoryURL == nil || model.backendTransition)
                }
            }
            .padding(22).frame(width: 470)
        }
        .sheet(item: $model.historyBrowser) { browser in
            HistoryBrowserView(model: browser)
        }
        .sheet(isPresented: $model.showsAlertSettings) {
            UPSAlertSettingsView(model: model)
        }
        .sheet(isPresented: $model.showsWidgetStatus) {
            WidgetStatusView(model: model.widgetInstallation)
        }
        .sheet(isPresented: $showsArchivedObservation, onDismiss: { archivedObservation.clear() }) {
            ArchivedObservationView(model: archivedObservation)
        }
    }
}

private struct ManagedSessionControls: View {
    @Bindable var model: MonitorAppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(model.managedSessionMessage).font(.caption).foregroundStyle(.orange)
            HStack {
                Button(model.managedSessionStartTitle) { Task { await model.startManagedSession() } }
                    .disabled(model.isManagedOperationalMode ? !model.canStartManagedOperationalSession
                        : model.managedSyntheticSession.attempted || model.backendTransition)
                Button("Stop session") { Task { await model.stopManagedSession() } }
                    .disabled(!model.managedSyntheticSession.canStop)
            }
            Text("Stop asks the reader to finish, verifies cleanup and releases its connection; it sends no UPS control command.")
                .font(.caption2).foregroundStyle(.secondary)
            if model.isManagedOperationalMode && model.managedSyntheticSession.cleanupResolved
                && [.completed, .stopped, .failed].contains(model.managedSyntheticSession.state) {
                Text("Start creates a fresh session after cleanup was confirmed.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if !model.managedSyntheticSession.cleanupResolved
                        && model.managedSyntheticSession.state == .unresolved {
                Text("Ownership is unresolved; another session cannot start.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }
}
