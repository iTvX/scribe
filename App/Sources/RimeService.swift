import AppKit
import RimeKit
import ScribeConfig
import ScribeCore
import ScribeUI

@MainActor
protocol FrontendPanel: CandidatePresenting {
    var appearance: Appearance { get set }
    func prepare()
}

extension CandidatePanel: FrontendPanel {}

extension RimeService: MaintenanceEngine {
    var isInMaintenance: Bool {
        engine.isInMaintenance
    }

    /// Restarts librime and deploys everything again. Open sessions are
    /// dropped; each client starts a new one on its next key.
    func reload() {
        guard hasRoom(for: .deploy) else {
            // There may be room to run, at least; that puts the deploy off too.
            restartAfterCancelledPowerOff()
            if !startIfPostponed() { postpone(.reload) }
            return
        }
        Log.app.notice("Redeploying")
        // This does it all, except for a sync.
        postponedTasks.removeAll { $0 != .sync }
        isStartPostponed = false
        stoppedForPowerOff = false
        finishCompositionBeforeDroppingSessions()
        engine.stop()
        let configuration = engineConfiguration()
        BuildFolder.removeEmptyBinaries(in: configuration.userDataDirectory)
        engine.start(configuration)
        startMaintenance(fullCheck: true)
    }

    /// Deploys squirrel.yaml and scribe.yaml again and applies them to the
    /// window and every session, which keep running: what Scribe Settings
    /// asks for after saving scribe.custom.yaml. Without librime running, as
    /// after the startup guard, it reloads instead.
    func reloadFrontend() {
        guard engine.isRunning else { return reload() }
        guard hasRoom(for: .run) else { return postpone(.reloadFrontend) }
        Log.app.notice("Reloading squirrel.yaml and scribe.yaml")
        let check = DeployCheck(userDirectory: engineConfiguration().userDataDirectory, engine: engine, frontendOnly: true)
        FrontendConfig.deploy(engine)
        reportFrontend(check)
        loadAppearance()
        modeStatusItem.isEnabled = settings?.showsStatusIcon ?? true
        // report_as_squirrel takes a restart of librime.
        updateIdentity(after: check)
    }

    /// librime closes all sessions before syncing; each client starts a new
    /// one on its next key, which opens the user dictionaries again.
    func startSync() -> Bool {
        // After the startup guard, only a redeploy starts librime.
        guard engine.isRunning || isStartPostponed else {
            tell(.syncFailure)
            return false
        }
        guard hasRoom(for: .deploy) else {
            postpone(.sync)
            return false
        }
        Log.app.notice("Syncing user data")
        finishCompositionBeforeDroppingSessions()
        guard engine.syncUserData() else {
            tell(.syncFailure)
            return false
        }
        underway.append(.sync)
        return true
    }
}

/// The process's Rime engine and candidate window, shared by every client.
@MainActor
final class RimeService {
    static let shared = RimeService()

    static let reloadNotification = Notification.Name(ServerNotification.reload)
    static let reloadFrontendNotification = Notification.Name(ServerNotification.reloadFrontend)
    static let syncNotification = Notification.Name(ServerNotification.sync)
    static let setASCIIModeNotification = Notification.Name(ServerNotification.setASCIIMode)
    static let getASCIIModeNotification = Notification.Name(ServerNotification.getASCIIMode)
    static let asciiModeResponseNotification = Notification.Name(ServerNotification.asciiModeResponse)

    let engine = LibrimeEngine.shared
    let candidatePanel: any FrontendPanel
    private let modeStatusItem: ModeStatusItem
    private let isDark: () -> Bool
    private var appearanceObservation: NSKeyValueObservation?
    private var lastIsDark: Bool?

    /// Posts a notification. Tests, which have no notification center, record them.
    var post: (DeployMessage) -> Void = { $0.post() }
    /// Whether the user folder's disk has room; tests answer for it.
    var diskSpace = DiskSpace()

    private lazy var maintenance = MaintenanceQueue(engine: self)
    /// Checks for finished maintenance while tasks wait in the queue.
    private var maintenanceTimer: Timer?

    init(candidatePanel: any FrontendPanel = CandidatePanel(),
         modeStatusItem: ModeStatusItem = ModeStatusItem(),
         isDark: @escaping () -> Bool = {
             NSApplication.shared.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
         }) {
        self.candidatePanel = candidatePanel
        self.modeStatusItem = modeStatusItem
        self.isDark = isDark
        appearanceObservation = NSApplication.shared.observe(\.effectiveAppearance) { [weak self] _, _ in
            // AppKit can deliver KVO during drawing. Finish that transaction
            // before asking the client to replace its marked text.
            DispatchQueue.main.async { self?.systemAppearanceChanged() }
        }
    }

    /// The distribution librime reports to schemas and plugins, as the last
    /// deploy's scribe.yaml chose it.
    var identity = DistributionIdentity.stored(in: .standard)

    /// Starts librime and deploys if the user's files changed. After a crash
    /// at startup it starts without librime, so the user can still type and
    /// fix the configuration; a reload starts librime again.
    func start(launchGuard: LaunchGuard = .standard, logDirectory: URL? = defaultLogDirectory,
               warning: ((String) -> Void)? = nil, now: Date = Date()) {
        if let logDirectory {
            try? FileManager.default.createDirectory(at: logDirectory, withIntermediateDirectories: true)
            // Plugins such as librime-lua log here too.
            setenv("RIME_LOG_DIR", logDirectory.path(percentEncoded: false), 1)
        }
        self.launchGuard = launchGuard
        observeServerNotifications()
        modeStatusItem.isScribeCurrent = InputSourceInstaller(system: CarbonInputSources()).isScribeCurrent
        // Install routing even when the crash guard defers engine startup:
        // the user's later Redeploy must still receive completion and state.
        connectEngine()
        if launchGuard.isRelaunchTooSoon(now: now) {
            Log.app.fault("Relaunched within two seconds; starting without Rime")
            let message = Bundle.main.localizedString(forKey: LaunchGuard.warningKey, value: nil, table: nil)
            if let warning { warning(message) } else { Self.speak(message) }
            return
        }
        startEngine(deploying: true)
        candidatePanel.prepare()
    }

    /// Takes librime's notifications and answers its question about the disk.
    func connectEngine() {
        underway = []
        engine.notificationHandler = { [weak self] in self?.handle($0) }
        engine.allowsNewSession = { [weak self] in self?.canOpenUserDictionaries() ?? true }
    }

    private func handle(_ notification: RimeNotification) {
        Self.log(notification)
        switch notification.type {
        case "deploy":
            if notification.value != "start" {
                // librime reports the result just before its maintenance
                // thread ends; wait for it, or the settings and themes
                // below would be skipped as still in maintenance.
                engine.joinMaintenance()
            }
            let task = notification.value == "start" || underway.isEmpty ? nil : underway.removeFirst()
            report(notification.value, of: task)
            if notification.value != "start" {
                updateIdentity(after: task?.check)
                // Schemas, and their styles, are deployed now.
                loadAppearance()
            }
            // Last: librime's configs must not be read while it deploys.
            resumeMaintenance()
        case "option", "schema", "property":
            announce(notification)
        default:
            break
        }
    }

    /// A deploy or sync whose end librime has not announced yet, or has but
    /// it was not handled here: the next one can start before that.
    private enum Underway {
        case deploy(DeployCheck)
        case sync

        var check: DeployCheck? {
            if case .deploy(let check) = self { check } else { nil }
        }
    }

    /// In the order librime announces them, which is the same event for both.
    private var underway: [Underway] = []

    /// Tells the user how a deploy or sync went: what librime says, unless the
    /// disk got in its way or it left a broken file out.
    private func report(_ event: String, of task: Underway?) {
        guard let message = DeployMessage(event: event) else { return }
        guard message != .start else { return tell(message) }
        // A sync leaves nothing out itself.
        let check = task?.check ?? earlierCheck
        earlierCheck = isFollowed ? check : nil
        // Without a task it is a user dictionary that librime could not
        // repair: nobody waits for that deploy, and its words may be gone.
        if message == .failure, let task, !hasRoom(for: .deploy) {
            earlierCheck = check
            if case .sync = task { return postpone(.sync) }
            return postpone(.reload)
        }
        if message == .success, let check, tellIgnoredFiles(of: check) { return }
        tell(message)
    }

    /// Deploying just squirrel.yaml and scribe.yaml is quiet, unless one of
    /// them is broken.
    private func reportFrontend(_ check: DeployCheck) {
        var check = check
        let isBroken = !check.ignoredFiles().isEmpty
        if let earlierCheck { check.include(earlierCheck) }
        earlierCheck = isFollowed ? check : nil
        if isBroken { _ = tellIgnoredFiles(of: check) }
    }

    /// What was deployed right before the deploy or sync that runs or waits
    /// now. Each message replaces the one before, so the last one has to name
    /// the broken files of all.
    private var earlierCheck: DeployCheck?

    private var isFollowed: Bool {
        !maintenance.pending.isEmpty || !underway.isEmpty
    }

    /// False if there are none.
    private func tellIgnoredFiles(of check: DeployCheck) -> Bool {
        let files = check.ignoredFiles()
        guard !files.isEmpty else { return false }
        tell(.ignoredFiles(files))
        return true
    }

    /// Starts librime, if the disk has room for it. With `deploying` it then
    /// deploys if the user's files changed, if there is room for that too.
    func startEngine(deploying: Bool) {
        guard hasRoom(for: .run) else {
            isStartPostponed = true
            Log.app.error("The disk is full; not starting librime")
            return tell(.diskFull(.stopped))
        }
        // What it says about being stopped is over.
        if isStartPostponed { notice = nil }
        isStartPostponed = false
        let configuration = engineConfiguration()
        let canDeploy = hasRoom(for: .deploy)
        // Only if a deploy can build them again. librime does not notice that
        // they are gone, so it has to check everything.
        let removed = canDeploy ? BuildFolder.removeEmptyBinaries(in: configuration.userDataDirectory) : []
        engine.start(configuration)
        if canDeploy, deploying || !removed.isEmpty {
            startMaintenance(fullCheck: !removed.isEmpty)
        } else if deploying {
            // The last deploy's files still work.
            loadAppearance()
            modeStatusItem.isEnabled = settings?.showsStatusIcon ?? true
            postpone(.reload)
        }
    }

    // MARK: Disk space

    /// librime is not running because the disk was full when it had to start.
    private var isStartPostponed = false
    /// What there was no room for while librime runs.
    private var postponedTasks: [MaintenanceQueue.Task] = []

    private func hasRoom(for need: DiskSpace.Need) -> Bool {
        diskSpace.hasRoom(for: need, in: engineConfiguration().userDataDirectory)
    }

    /// Leaves a task until there is room for it, and says so.
    private func postpone(_ task: MaintenanceQueue.Task) {
        Log.app.error("The disk is full; a deploy or sync waits")
        if !postponedTasks.contains(task) { postponedTasks.append(task) }
        tell(.diskFull(!engine.isRunning ? .stopped : task == .sync ? .sync : .deploy))
    }

    /// The disk can fill up while librime runs, most of all in a deploy. A
    /// new session opens the user dictionaries that no other one has open,
    /// and opening one on a full disk would lose it.
    private func canOpenUserDictionaries() -> Bool {
        // During a deploy librime makes no session, and stopping it would
        // hold the key up until the deploy is done.
        guard !engine.isInMaintenance, !hasRoom(for: .run) else { return true }
        Log.app.error("The disk is full; stopping librime before it opens the user dictionaries")
        finishCompositionBeforeDroppingSessions()
        engine.stop()
        isStartPostponed = true
        tell(.diskFull(.stopped))
        return false
    }

    /// Another schema has user dictionaries of its own. Typing goes on with
    /// the ones that are open.
    private func canChangeSchema() -> Bool {
        guard !hasRoom(for: .run) else { return true }
        Log.app.error("The disk is full; not switching schemas")
        tell(.diskFull(.schema))
        return false
    }

    /// Does what the disk had no room for, once it has. Says nothing while it
    /// still has none, and costs the activation it runs in next to nothing.
    private func retryPostponed() {
        if !postponedTasks.isEmpty, hasRoom(for: .deploy) {
            let tasks = postponedTasks
            postponedTasks = []
            tasks.forEach(request)
        }
        startIfPostponed()
    }

    @discardableResult
    private func startIfPostponed() -> Bool {
        guard isStartPostponed, hasRoom(for: .run) else { return false }
        startEngine(deploying: true)
        return true
    }

    /// Posts a message, and shows one the user must not miss near the caret
    /// too, now or when they next use Scribe.
    private func tell(_ message: DeployMessage) {
        post(message)
        notice = message.notice(Bundle.main.localized)
        showNoticeSoon()
    }

    /// Shown once, as soon as a client is active.
    private var notice: String?

    /// Not at once: a client that is being activated cannot show it yet.
    private func showNoticeSoon() {
        guard notice != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.showNotice() }
    }

    private func showNotice() {
        guard let notice, let activeAdapter, let client = adapters.first(where: { $0.adapter === activeAdapter }) else { return }
        self.notice = nil
        client.showStatus(notice)
    }

    // MARK: Configuration

    /// Starts maintenance, deploying the frontend's config files on the way,
    /// and reads them again.
    func startMaintenance(fullCheck: Bool) {
        var check = DeployCheck(userDirectory: engineConfiguration().userDataDirectory, engine: engine)
        // The one before may have ended without having been reported yet.
        let earlier = ([earlierCheck] + underway.map(\.check)).compactMap { $0 }
        earlier.forEach { check.include($0) }
        let started = FrontendConfig.startMaintenance(engine, fullCheck: fullCheck) {
            settings = ScribeSettings.load(from: engine)
            modeStatusItem.isEnabled = settings?.showsStatusIcon ?? true
        }
        if started {
            underway.append(.deploy(check))
            earlierCheck = nil
        } else {
            // Nothing to do for librime, and no event from it, but the
            // frontend's files were deployed.
            loadAppearance()
            // After another deploy, its message still stands.
            if earlier.isEmpty {
                check = check.ofFrontend
                _ = tellIgnoredFiles(of: check)
            }
            earlierCheck = isFollowed ? check : nil
            updateIdentity(after: check)
        }
    }

    /// From the deployed squirrel.yaml.
    private var settings: ScribeSettings?
    /// Parsed once per schema/deploy, never from disk for each typed key.
    private var appearances: [String: Appearance] = [:]
    private var schemaKeys: [String: Set<KeyEvent>] = [:]
    private var configuration = SessionConfiguration()

    /// A deploy invalidates all cached themes. Each retained session keeps
    /// its own schema's configuration; only the focused one owns the window.
    func loadAppearance() {
        // Without librime there is nothing to read; what was read stays.
        guard engine.isRunning, !engine.isInMaintenance else { return }
        settings = ScribeSettings.load(from: engine)
        appearances.removeAll()
        schemaKeys.removeAll()
        lastIsDark = isDark()
        if let settings, let appearance = appearance(for: "") {
            configuration = SessionConfiguration(settings: settings, theme: appearance.theme(isDark: isDark()))
            if activeAdapter == nil { candidatePanel.appearance = appearance }
        }
        adapters.removeAll { $0.adapter == nil }
        for adapter in adapters.compactMap(\.adapter) {
            configure(adapter, schemaID: adapter.currentSchemaID ?? "")
        }
        activeAdapter?.refreshPresentation()
    }

    private func appearance(for schemaID: String) -> Appearance? {
        if let appearance = appearances[schemaID] { return appearance }
        guard engine.isRunning, !engine.isInMaintenance, let appearance = Appearance.load(from: engine, schemaID: schemaID) else { return nil }
        appearances[schemaID] = appearance
        schemaKeys[schemaID] = SessionConfiguration.schemaKeys(of: schemaID, in: engine)
        return appearance
    }

    private func configure(_ adapter: InputAdapter, schemaID: String) {
        guard let settings, let appearance = appearance(for: schemaID) else { return }
        adapter.configuration = SessionConfiguration(settings: settings, theme: appearance.theme(isDark: isDark()),
                                                     schemaKeys: schemaKeys[schemaID] ?? [])
        if activeAdapter === adapter {
            candidatePanel.appearance = appearance
            updateModeIndicator(adapter)
        }
    }

    func systemAppearanceChanged() {
        let dark = isDark()
        guard dark != lastIsDark else { return }
        lastIsDark = dark
        guard let adapter = activeAdapter else { return }
        configure(adapter, schemaID: adapter.currentSchemaID ?? "")
        adapter.refreshPresentation()
    }

    /// Applies scribe.yaml's `compatibility/report_as_squirrel` after a
    /// deploy. librime takes the names when it starts, so a change is kept
    /// for the next launch and librime starts again now; clients start new
    /// sessions on their next keys.
    private func updateIdentity(after check: DeployCheck?) {
        guard engine.isRunning, !engine.isInMaintenance, let compatibility = ScribeCompatibility.load(from: engine) else { return }
        let identity = DistributionIdentity(compatibility)
        // Without room to start again, the next deploy sees to it.
        guard identity != self.identity, hasRoom(for: .run) else { return }
        Log.app.notice("Restarting librime as \(identity.codeName, privacy: .public)")
        identity.store(in: .standard)
        self.identity = identity
        finishCompositionBeforeDroppingSessions()
        engine.stop()
        if let check { earlierCheck = check }
        startEngine(deploying: true)
    }

    /// Where librime runs: the user's directories, with the distribution the
    /// last deploy chose. Tests point it at their own directories.
    lazy var engineConfiguration: () -> RimeConfiguration = { [unowned self] in
        Self.configuration(identity: self.identity)
    }

    /// librime drops every session in a reload, a sync or a restart. Only the
    /// active client can be composing (the others committed when they were
    /// deactivated), so commit its input first, as losing focus would;
    /// otherwise it stays marked in the client and shown in the window, and
    /// no key but a new letter clears it.
    private func finishCompositionBeforeDroppingSessions() {
        activeAdapter?.commitBeforeSessionsAreDropped()
        candidatePanel.hide()
    }

    /// librime was stopped for a logout or shutdown that another app then
    /// cancelled; it starts again with the next key or activation. Until then
    /// the queue waits too: the Mac may end Scribe at any moment.
    private var stoppedForPowerOff = false

    /// Logging out or shutting down: close librime now, so the user
    /// dictionaries are written out, as Squirrel does. Another app can still
    /// cancel the logout, and Scribe then goes on running, so librime starts
    /// again when it is next needed rather than never.
    func finalizeForPowerOff() {
        // Not after the startup guard kept librime from starting.
        let wasRunning = engine.isRunning
        finalize()
        // A second attempt, after a first that was cancelled, finds it closed.
        if wasRunning { stoppedForPowerOff = true }
    }

    private func restartAfterCancelledPowerOff() {
        guard stoppedForPowerOff else { return }
        stoppedForPowerOff = false
        guard !engine.isRunning else { return }
        Log.app.notice("Starting librime again after a cancelled logout")
        // No deploy: nothing changed, and keys would go unconverted while it ran.
        startEngine(deploying: false)
        // What a deploy that ended in between has changed.
        updateIdentity(after: nil)
        loadAppearance()
        resumeMaintenance()
    }

    private func observeServerNotifications() {
        // Closes librime cleanly, so user dictionaries are written out, when
        // the Mac logs out or shuts down and when Scribe quits, as Squirrel
        // does before logging out.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                RimeService.shared.finalizeForPowerOff()
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                RimeService.shared.finalize()
            }
        }

        inputSourceObserver = DistributedObserver(CarbonInputSources.selectionChanged) {
            RimeService.shared.inputSourceChanged()
        }
        // Scribe and Scribe Settings post these for immediate delivery, so
        // they arrive while AppKit holds others back.
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: Self.reloadNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                RimeService.shared.request(.reload)
            }
        }
        center.addObserver(forName: Self.reloadFrontendNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                RimeService.shared.request(.reloadFrontend)
            }
        }
        center.addObserver(forName: Self.syncNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                RimeService.shared.request(.sync)
            }
        }
        center.addObserver(forName: Self.setASCIIModeNotification, object: nil, queue: .main) { notification in
            guard let mode = notification.object as? String, ["ascii", "nascii"].contains(mode) else { return }
            MainActor.assumeIsolated {
                RimeService.shared.setASCIIMode(mode == "ascii")
            }
        }
        center.addObserver(forName: Self.getASCIIModeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                RimeService.shared.reportASCIIMode()
            }
        }
    }

    private var inputSourceObserver: DistributedObserver?

    /// The adapter of the client that was activated last.
    private weak var activeAdapter: InputAdapter?

    /// macOS 26 does not deactivate Scribe when another process switches the
    /// input source, as tools such as macism do (rime/squirrel#1140). Commit
    /// what was typed then, as deactivating would. Tests say what is current.
    func inputSourceChanged(isScribeCurrent: Bool = InputSourceInstaller(system: CarbonInputSources()).isScribeCurrent) {
        modeStatusItem.isScribeCurrent = isScribeCurrent
        guard !isScribeCurrent else { return }
        activeAdapter?.finishComposition()
        activeAdapter = nil
        candidatePanel.hide()
        candidatePanel.delegate = nil
    }

    func activated(_ adapter: InputAdapter) {
        restartAfterCancelledPowerOff()
        retryPostponed()
        if activeAdapter !== adapter {
            candidatePanel.hide()
            candidatePanel.delegate = nil
        }
        activeAdapter = adapter
        modeStatusItem.isScribeCurrent = true
        lastIsDark = isDark()
        configure(adapter, schemaID: adapter.currentSchemaID ?? "")
        updateModeIndicator(adapter)
        showNoticeSoon()
    }

    private func deactivated(_ adapter: InputAdapter) {
        if activeAdapter === adapter { activeAdapter = nil }
    }

    private func prepareForInput(_ adapter: InputAdapter) {
        // IMK may reuse a controller for another input field without the
        // usual activation pair. The client delivering a key owns focus.
        if activeAdapter !== adapter { activated(adapter) }
        restartAfterCancelledPowerOff()
        systemAppearanceChanged()
    }

    private func updateModeIndicator(_ adapter: InputAdapter) {
        if let indicator = adapter.modeIndicator, indicator != modeStatusItem.title {
            modeStatusItem.title = indicator
        }
    }

    /// Sets ASCII mode in every client's session, as Squirrel does.
    private func setASCIIMode(_ on: Bool) {
        adapters.removeAll { $0.adapter == nil }
        for adapter in adapters.compactMap(\.adapter) {
            adapter.setASCIIMode(on)
        }
    }

    private func reportASCIIMode() {
        guard let isASCIIMode = activeAdapter?.isASCIIMode else { return }
        DistributedNotificationCenter.default().postNotificationName(
            Self.asciiModeResponseNotification,
            object: isASCIIMode ? "ascii" : "nascii",
            userInfo: nil,
            deliverImmediately: true
        )
    }

    enum Place {
        case logs
        case userFolder
        case help
    }

    /// Opens a folder in the Finder, or the help in the browser.
    func open(_ place: Place) {
        let url: URL? = switch place {
        case .logs: Self.defaultLogDirectory
        case .userFolder: Self.configuration(logDirectory: nil, identity: identity).userDataDirectory
        case .help: URL(string: "https://github.com/iTvX/scribe#readme")
        }
        if let url {
            if url.isFileURL {
                try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
            NSWorkspace.shared.open(url)
        }
    }

    /// Scribe Settings, embedded in Scribe.app.
    static let settingsApp = Bundle.main.bundleURL.appending(path: "Contents/Helpers/ScribeSettings.app", directoryHint: .isDirectory)

    func openSettings() {
        // The one-time upgrade from a legacy Settings version preserves its
        // window for unsaved edits. Subsequent menu actions choose the newest
        // instance instead of allowing LaunchServices to reopen the legacy UI.
        if let newest = NSWorkspace.shared.runningApplications.filter({
            $0.bundleURL?.standardizedFileURL == Self.settingsApp.standardizedFileURL && !$0.isTerminated
        }).max(by: { ($0.launchDate ?? .distantPast) < ($1.launchDate ?? .distantPast) }) {
            newest.activate(options: [.activateAllWindows])
            return
        }
        NSWorkspace.shared.openApplication(at: Self.settingsApp, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error {
                Log.app.error("Could not open Scribe Settings: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func speak(_ message: String) {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/say")
        process.arguments = [message]
        try? process.run()
    }

    /// The guard this launch was recorded with, told about a clean quit.
    private var launchGuard: LaunchGuard?

    /// Closes librime when the Mac logs out or shuts down and when Scribe
    /// quits, and notes the clean quit for the startup guard.
    func finalize() {
        Log.app.notice("Finalizing librime")
        candidatePanel.hide()
        engine.stop()
        launchGuard?.recordCleanQuit()
    }

    /// Queues a reload or a sync; it starts once librime is not busy.
    func request(_ task: MaintenanceQueue.Task) {
        let name = switch task {
        case .reload: "reload"
        case .reloadFrontend: "frontend reload"
        case .sync: "sync"
        }
        Log.app.notice("Requested \(name, privacy: .public)")
        // A reload starts librime itself, unless something else goes first.
        if task != .reload || !maintenance.pending.isEmpty {
            restartAfterCancelledPowerOff()
            startIfPostponed()
        }
        maintenance.enqueue(task)
        resumeMaintenance()
    }

    private func resumeMaintenance() {
        if !stoppedForPowerOff { maintenance.resume() }
        if maintenance.pending.isEmpty || stoppedForPowerOff {
            maintenanceTimer?.invalidate()
            maintenanceTimer = nil
        } else if maintenanceTimer == nil {
            maintenanceTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
                MainActor.assumeIsolated {
                    RimeService.shared.resumeMaintenance()
                }
            }
        }
    }

    func makeAdapter() -> InputAdapter {
        let session = InputSession(engine: engine, chordTimer: RunLoopChordTimer())
        session.allowsSchemaChange = { [weak self] in self?.canChangeSchema() ?? true }
        let adapter = InputAdapter(session: session, candidates: candidatePanel)
        adapter.configuration = configuration
        adapter.canPresent = { [weak self, weak adapter] in
            guard let self, let adapter else { return false }
            return self.activeAdapter === adapter
        }
        adapter.onActivate = { [weak self, weak adapter] in
            guard let adapter else { return }
            self?.activated(adapter)
        }
        adapter.onDeactivate = { [weak self, weak adapter] in
            guard let adapter else { return }
            self?.deactivated(adapter)
        }
        adapter.beforeInput = { [weak self, weak adapter] in
            guard let adapter else { return }
            self?.prepareForInput(adapter)
        }
        adapter.onStateChange = { [weak self, weak adapter] in
            guard let self, let adapter, self.activeAdapter === adapter else { return }
            self.updateModeIndicator(adapter)
        }
        adapter.onSchemaChange = { [weak self, weak adapter] schemaID in
            guard let adapter else { return }
            // This can run inside InputSession.update, before its commit and
            // marked-text actions reach the client. Change configuration
            // only; a nested refresh would reorder or lose those actions.
            self?.configure(adapter, schemaID: schemaID)
        }
        adapters.append(WeakAdapter(adapter: adapter) { [weak session] message in
            session?.onAsyncActions?([.showStatus(message)])
        })
        return adapter
    }

    private struct WeakAdapter {
        weak var adapter: InputAdapter?
        /// Shows a message near the caret of the adapter's client.
        let showStatus: (String) -> Void
    }

    /// Every client's adapter, for routing notifications to their sessions.
    private var adapters: [WeakAdapter] = []

    /// Queued notifications can arrive after focus or the option changed.
    /// Inactive sessions keep their engine state but cannot change this UI.
    func announce(_ notification: RimeNotification) {
        guard let adapter = activeAdapter, adapter.owns(notification),
              let id = adapter.sessionID, engine.sessionExists(id), !engine.isInMaintenance else { return }
        switch notification.type {
        case "schema":
            let schemaID = String(notification.value.prefix { $0 != "/" })
            guard schemaID == adapter.currentSchemaID else { return }
            configure(adapter, schemaID: schemaID)
            adapter.refreshPresentation()
            updateModeIndicator(adapter)
        case "option":
            let value = !notification.value.hasPrefix("!")
            let option = value ? notification.value : String(notification.value.dropFirst())
            guard engine.option(option, in: id) == value else { return }
            updateModeIndicator(adapter)
        default:
            break
        }
        adapter.handle(notification)
    }

    /// Shared data from the app bundle, user data in ~/Library/Scribe, logs
    /// in ~/Library/Logs/Scribe.
    static func configuration(
        bundle: Bundle = .main,
        userDirectory: URL? = nil,
        logDirectory: URL? = defaultLogDirectory,
        identity: DistributionIdentity = .scribe
    ) -> RimeConfiguration {
        let fileManager = FileManager.default
        let userDirectory = userDirectory ?? UserDirectories(home: fileManager.homeDirectoryForCurrentUser).scribe
        for directory in [userDirectory, logDirectory].compactMap(\.self) {
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return RimeConfiguration(
            sharedDataDirectory: sharedDataDirectory(bundle: bundle),
            userDataDirectory: userDirectory,
            logDirectory: logDirectory,
            minimumLogLevel: logDirectory == nil ? 2 : 0,
            appName: "rime.scribe",
            distributionName: identity.name,
            distributionCodeName: identity.codeName,
            distributionVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        )
    }

    static func sharedDataDirectory(bundle: Bundle = .main) -> URL {
        bundle.sharedSupportURL ?? bundle.bundleURL.appending(path: "Contents/SharedSupport", directoryHint: .isDirectory)
    }

    /// OpenCC resolves its dictionaries relative to the working directory,
    /// so librime runs in the shared data directory, as in Squirrel.
    static func useSharedDataAsWorkingDirectory(bundle: Bundle = .main) {
        FileManager.default.changeCurrentDirectoryPath(sharedDataDirectory(bundle: bundle).path(percentEncoded: false))
    }

    static let defaultLogDirectory: URL? = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Logs/Scribe", directoryHint: .isDirectory)

    private static func log(_ notification: RimeNotification) {
        switch (notification.type, notification.value) {
        case ("deploy", "start"):
            Log.app.notice("Deploy started")
        case ("deploy", "success"):
            Log.app.notice("Deploy succeeded")
        case ("deploy", "failure"):
            Log.app.error("Deploy failed")
        case ("schema", let schema):
            Log.app.notice("Schema \(schema, privacy: .public)")
        default:
            Log.app.info("Rime \(notification.type, privacy: .public): \(notification.value, privacy: .public)")
        }
    }
}
