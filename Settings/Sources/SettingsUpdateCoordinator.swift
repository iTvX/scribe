import AppKit

/// All model access is serialized on the main actor. Only one window can edit
/// a transaction: old freezes before launch; new stays frozen until commit.
@MainActor
final class SettingsUpdateCoordinator {
    let runtime: any SettingsUpdateRuntime
    let store: SettingsHandoffStore
    let session: SettingsSession
    let defaults: DefaultsModel
    let looks: LooksModel
    let importer: ImportModel
    var timeout: TimeInterval = 30
    /// How much longer than the sending window a receiving one waits, from
    /// the same start, so that the sender decides first.
    static let receiverGrace: TimeInterval = 5
    /// A draft nobody has touched for this long is dropped instead of restored.
    static let draftLifetime: TimeInterval = 7 * 24 * 60 * 60
    /// The age of a draft counts from here, so that one this window said it
    /// kept is still there for 重试 however long the window stays open.
    private var openedAt = Date.distantPast
    private var timer: Timer?
    private var installObserver: NSObjectProtocol?
    private var outgoing: UUID?
    /// A handoff that this window gave up while the store does not say so.
    private var givenUp: UUID?
    private var incoming: UUID?
    /// The window that handed `incoming` over, and when it did.
    private var incomingSource: SettingsProcess?
    private var incomingCreatedAt: Date?
    private var recovery: UUID?
    private var deadline = Date.distantFuture
    /// The new version there was at the last tick: one that is still being
    /// installed may change until the next.
    private var candidate: SettingsManifest?
    private var failedBuild: String?
    private(set) var isQuitting = false
    private var started = false
    private var isRegistered = false

    init(runtime: any SettingsUpdateRuntime, store: SettingsHandoffStore, session: SettingsSession,
         defaults: DefaultsModel, looks: LooksModel, importer: ImportModel) {
        self.runtime = runtime
        self.store = store
        self.session = session
        self.defaults = defaults
        self.looks = looks
        self.importer = importer
    }

    /// Returns true when restoring a session, so launch-time import/conversion
    /// automation cannot mutate its files before the draft has been restored.
    @discardableResult
    func start(token: UUID? = nil, scheduled: Bool = true, now: Date = .now) -> Bool {
        guard !started else { return true }
        started = true
        openedAt = now
        register()
        let restored: Bool
        if let token {
            session.isFrozen = true
            do { try receive(token) }
            catch {
                // The window that sent them keeps the edits.
                isQuitting = true
                runtime.quit()
            }
            restored = true
        } else {
            restored = recoverDraft()
        }
        guard !isQuitting else { return true }
        if scheduled {
            installObserver = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(SettingsInstallationBridge.completedNotification),
                object: runtime.identifier, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.retrySwitch() }
            }
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        }
        return restored
    }

    /// Tells the installer that this window hands over by itself. Without the
    /// lease it takes it for an old one and opens a second window.
    private func register() {
        guard !isRegistered else { return }
        isRegistered = (try? store.register(SettingsLease(process: runtime.process, build: runtime.loadedBuild))) != nil
    }

    /// Shows the edits another window hands over, frozen until that one has
    /// let go of them.
    private func receive(_ token: UUID) throws {
        let record = try store.read(token)
        guard record.targetBuild == runtime.loadedBuild, record.phase == .waiting else {
            throw SettingsHandoffError.incompatibleVersion
        }
        try restore(record.draft)
        guard try store.transition(token, from: .waiting, to: .ready, receiver: runtime.process) else {
            throw SettingsHandoffError.invalidRecord
        }
        incoming = token
        incomingSource = record.source
        incomingCreatedAt = record.createdAt
        deadline = record.createdAt.addingTimeInterval(timeout + Self.receiverGrace)
        session.say(hasUnsavedEdits ? .receiving : .switching)
    }

    func tick(now: Date = .now) {
        guard !isQuitting else { return }
        session.end { $0.end <= now }
        let closed = session.legacyPIDs.filter { !runtime.isLegacyOpen($0) }
        if !closed.isEmpty { session.legacyPIDs.removeAll(where: closed.contains) }
        do {
            if let incoming {
                // The sender gave up and took its edits back.
                if store.isAbandoned(incoming) { return abandonIncoming(now: now) }
                let record = try store.read(incoming)
                if record.phase == .cancelled {
                    isQuitting = true
                    runtime.quit()
                } else if record.phase == .committed {
                    self.incoming = nil
                    recovery = incoming
                    finishSwitch(now: now)
                } else if record.phase == .ready && !runtime.isAlive(record.source) {
                    // The old window went after the receipt: whether it gave
                    // the handoff up or left newer edits decides.
                    abandonIncoming(now: now)
                } else if now >= deadline {
                    // The sender has not committed by the shared deadline.
                    abandonIncoming(now: now)
                }
                return
            }
            if let outgoing {
                let record = try store.read(outgoing)
                if record.phase == .ready, let receiver = record.receiver, runtime.isAlive(receiver) {
                    guard try store.transition(outgoing, from: .ready, to: .committed) else { return }
                    if let recovery { try? store.remove(recovery) }
                    self.recovery = nil
                    isQuitting = true
                    runtime.quit()
                } else if record.phase == .ready || now >= deadline {
                    failOutgoing(now: now)
                } else {
                    // The record can be read, maybe again.
                    session.say(.switching)
                }
                return
            }
        } catch {
            if outgoing != nil {
                // Reading a receipt failed: never assume the new process owns it.
                // Keep the old draft frozen until cancellation can be recorded,
                // or until the deadline: the new window gives up by then too.
                guard now < deadline else { return abandonOutgoing() }
                session.say(.unconfirmed)
            } else if now >= deadline {
                abandonIncoming(now: now)
            }
            return
        }
        register()
        settleGivenUp()
        // Another window may have restored the draft, or there never was one.
        if session.says(.restore), (try? orphanedDraft() == nil) == true { session.end(.restore) }
        let isBackedUp = checkpoint()
        let last = candidate
        candidate = runtime.installed.flatMap { installed in
            installed.identifier == runtime.identifier && installed.build != runtime.loadedBuild && installed.protocolVersion == 1
                ? installed : nil
        }
        guard let installed = candidate else {
            // Gone again. If it comes back, it was installed once more.
            failedBuild = nil
            session.end(.newVersion)
            return
        }
        guard installed == last, installed.build != failedBuild, isBackedUp else { return }
        guard !isBusy, runtime.flushEditing() else { return session.say(.waiting) }
        begin(installed, now: now)
    }

    var isBusy: Bool { importer.handoffBlocked || session.isRecordingShortcut || runtime.interactionBlocked }

    private func begin(_ installed: SettingsManifest, now: Date) {
        session.isFrozen = true
        do {
            let record = SettingsHandoff(source: runtime.process, targetBuild: installed.build, draft: snapshot())
            try store.create(record)
            // It has the same edits: two drafts would come back one after the
            // other if both windows were killed now.
            if let recovery { try? store.remove(recovery) }
            recovery = nil
            outgoing = record.token
            deadline = now.addingTimeInterval(timeout)
            session.say(.switching)
            Task {
                do { try await runtime.launch(token: record.token) }
                catch {
                    guard outgoing == record.token, !isQuitting else { return }
                    failOutgoing()
                }
            }
        } catch {
            session.isFrozen = false
            failedBuild = installed.build
            session.say(.notStaged)
        }
    }

    private func failOutgoing(now: Date = .now) {
        guard let token = outgoing else { return }
        do {
            let record = try store.read(token)
            // A valid ACK wins over a timeout or late launch callback.
            if record.phase == .ready, let receiver = record.receiver, runtime.isAlive(receiver) {
                tick()
                return
            }
            guard try store.transition(token, from: record.phase, to: .cancelled) else { return }
            if let recovery { try? store.remove(recovery) }
            recovery = token
            failedBuild = record.targetBuild
            outgoing = nil
            session.isFrozen = false
            session.say(.notReceived)
        } catch {
            // On a full disk the record can be read but not changed. The new
            // window gives up at the deadline too.
            guard now >= deadline else { return session.say(.unconfirmed) }
            abandonOutgoing()
        }
    }

    /// The handoff record can no longer be read, so whether the new window
    /// took the edits cannot be known. This window takes them back and says
    /// so apart from the record; the new window gives up when it sees that,
    /// or at the same deadline (abandonIncoming). Quitting keeps the edits
    /// as a draft.
    private func abandonOutgoing() {
        givenUp = outgoing
        outgoing = nil
        failedBuild = candidate?.build
        session.isFrozen = false
        session.say(.notConfirmed)
        settleGivenUp()
    }

    /// Says in the store that the handoff was given up, once the edits have
    /// another copy there. A full disk can keep both from being written.
    private func settleGivenUp() {
        guard let token = givenUp else { return }
        if hasUnsavedEdits, (try? write(snapshot())) == nil { return }
        guard (try? store.markAbandoned(token)) != nil else { return }
        givenUp = nil
    }

    /// This is the only window now, with the edits of the one before.
    private func finishSwitch(now: Date) {
        session.isFrozen = false
        session.end(.newVersion)
        session.say(hasUnsavedEdits ? .keptEdits : .switched(now: now))
    }

    /// The receiving side of a handoff that will not complete. While the
    /// old window lives it has the edits, so this one quits. Once it is
    /// gone, its edits went where it left them: if it gave the handoff up,
    /// or left a newer draft, this window's copy is stale and only that
    /// draft, if any, is restored. Otherwise it went before giving up, and
    /// this copy is the only one.
    private func abandonIncoming(now: Date) {
        if let incomingSource, runtime.isAlive(incomingSource) {
            isQuitting = true
            runtime.quit()
            return
        }
        guard let token = incoming else { return }
        let abandoned = store.isAbandoned(token)
        incoming = nil
        incomingSource = nil
        var newer: SettingsHandoff?
        if let orphan = try? orphanedDraft(), orphan.createdAt > (incomingCreatedAt ?? .distantPast) {
            newer = orphan
        }
        guard abandoned || newer != nil else {
            // Ours from now on, as after a commit, so a quit updates this
            // draft. A record that cannot be committed goes instead: this
            // window holds the edits, and a quit keeps them in a new one.
            let committed = (try? store.transition(token, from: .ready, to: .committed)) == true
                || (try? store.read(token))?.phase == .committed
            if committed {
                recovery = token
            } else {
                try? store.remove(token)
            }
            finishSwitch(now: now)
            return
        }
        // Drop the stale copy, here and in the store, where it would come
        // back as a draft: show what the files hold.
        let hadEdits = hasUnsavedEdits
        try? store.remove(token)
        load()
        session.end(.newVersion)
        if newer != nil {
            recoverDraft()
        } else {
            session.say(hadEdits ? .editsTakenBack(now: now) : .switched(now: now))
        }
        if !isQuitting { session.isFrozen = false }
    }

    /// 重试 in the banner: does again what the message beside it is about.
    func retry() {
        if session.notice?.subject == .restore { restoreAgain() } else { retrySwitch() }
    }

    /// Also after an installation: a version that failed may work now.
    private func retrySwitch() {
        failedBuild = nil
        tick()
    }

    /// The window has been in use since the draft could not be restored, and
    /// what was edited, typed or picked here meanwhile stays.
    private func restoreAgain() {
        guard !isBusy, runtime.flushEditing(), !hasUnsavedEdits else { return session.say(.restoreBlocked) }
        let recipe = session.recipe
        let importSource = importer.source
        load() // The configuration may be what could not be read.
        recoverDraft(filesMayHaveChanged: true)
        if !recipe.isEmpty { session.recipe = recipe }
        importer.source = importSource
    }

    func showLegacy() { runtime.showLegacy(session.legacyPIDs) }

    /// Quitting during the brief handshake would violate the single-editor
    /// guarantee. A normal quit keeps unsaved edits for the next launch.
    func prepareToQuit() -> Bool {
        if isQuitting { store.unregister(runtime.process); return true }
        guard outgoing == nil, incoming == nil else { return false }
        // ⌘Q can arrive while a field is still being edited.
        _ = runtime.flushEditing()
        do { try keepDraft() }
        catch {
            session.say(.noBackup)
            return false
        }
        // Its edits must not come back as a draft. Deleting works on a full
        // disk, too.
        if let givenUp, (try? store.markAbandoned(givenUp)) == nil { try? store.remove(givenUp) }
        timer?.invalidate()
        if let installObserver { DistributedNotificationCenter.default().removeObserver(installObserver) }
        store.unregister(runtime.process)
        return true
    }

    private func snapshot() -> SettingsDraft {
        SettingsDraft(defaults: defaults, looks: looks, importer: importer, session: session)
    }

    private func restore(_ draft: SettingsDraft) throws {
        try draft.restore(defaults: defaults, looks: looks, importer: importer, session: session)
    }

    /// What the pages mark as unsaved. Nobody can save or revert a typed
    /// recipe or the message of a failed import, so nothing waits for them.
    private var hasUnsavedEdits: Bool {
        defaults.hasEdits(.schemas) || defaults.hasEdits(.shortcuts) || looks.hasEdits
    }

    /// Shows what the files hold.
    private func load() {
        defaults.load()
        looks.load(activeSchema: defaults.activeSchema, schemaName: defaults.activeSchema.map { defaults.name(ofSchema: $0) })
    }

    /// Restores what a window left that quit with unsaved edits, or crashed
    /// during an update. Only for pages without unsaved edits. Returns false
    /// if there is nothing, or if that fails, which 重试 does again: by then
    /// this window may have saved to the files that the edits began from.
    @discardableResult
    private func recoverDraft(filesMayHaveChanged: Bool = false) -> Bool {
        do {
            guard let record = try orphanedDraft() else {
                session.end(.restore)
                return false
            }
            var draft = record.draft
            if filesMayHaveChanged, draft.defaults?.hasBases == true {
                // Each page of default.custom.yaml still compares its own keys
                // with what its edits began from. 外观 compares only the whole
                // file, so its edits are refused after a save here: they could
                // undo it.
                draft.defaults?.original = defaults.loaded?.customText
            }
            try restore(draft)
            // Claimed before anybody can edit it, so a second launch cannot
            // recover it concurrently.
            guard try store.claim(record, by: runtime.process) else {
                isQuitting = true
                runtime.quit()
                return true
            }
            if let recovery { try? store.remove(recovery) }
            recovery = record.token
            session.end(.restore)
            if hasUnsavedEdits { session.say(.restoredEdits) }
            return true
        } catch {
            // Not claimed, so not to be edited here.
            if hasUnsavedEdits { load() }
            session.say(.notRestored)
            return false
        }
    }

    /// Brings the backup of this window up to date, if it keeps one, and ends
    /// the messages about unsaved edits when none are left. Returns false
    /// while there are some and the backup fails.
    private func checkpoint() -> Bool {
        let hasEdits = hasUnsavedEdits
        if !hasEdits {
            session.end(.edits)
            session.end(.backup)
        }
        // After a refused quit there is none, and it is still to be written.
        guard recovery != nil || session.says(.backup) else { return true }
        do {
            let draft = snapshot()
            if draft.hasPendingChanges {
                try write(draft)
            } else if let recovery {
                try store.remove(recovery)
                self.recovery = nil
            }
            session.end(.backup)
            return true
        } catch {
            if hasEdits { session.say(.noBackup) }
            return !hasEdits
        }
    }

    /// Closing the window, ⌘Q or logging out with unsaved edits leaves them
    /// for the next launch, which restores them like a crashed update. Only
    /// the edits the pages mark as unsaved count: an import error or an old
    /// window from before an update is not worth bringing back.
    private func keepDraft() throws {
        guard hasUnsavedEdits else {
            // Nothing to lose, so nothing to refuse a quit for.
            if let recovery { try? store.remove(recovery) }
            recovery = nil
            return
        }
        var draft = snapshot()
        draft.importFailure = nil
        draft.legacyPIDs = nil
        try write(draft)
    }

    /// Writes the backup to the record of this window, or to a new one if
    /// there is none yet or somebody deleted it.
    private func write(_ draft: SettingsDraft) throws {
        let old = recovery
        if let old, (try? store.checkpoint(old, draft: draft)) != nil { return }
        let record = SettingsHandoff(source: runtime.process, targetBuild: runtime.loadedBuild,
                                     phase: .cancelled, draft: draft)
        try store.create(record)
        // Ours until this process is gone, so a quit that does not happen
        // updates this draft instead of leaving a second one.
        recovery = record.token
        if let old { try? store.remove(old) }
    }

    /// The newest draft for this user directory whose windows are all gone.
    /// Ones untouched for `draftLifetime` are deleted instead.
    private func orphanedDraft() throws -> SettingsHandoff? {
        let directory = defaults.directories.user.standardizedFileURL
        var orphans = try store.records().filter {
            $0.draft.userDirectory == directory
                && !runtime.isAlive($0.source) && !($0.receiver.map(runtime.isAlive) ?? false)
        }
        // A handoff its sender gave up is no draft: the sender took the
        // edits back, and kept, saved or dropped them itself.
        let abandoned = orphans.filter { store.isAbandoned($0.token) }
        for record in abandoned { try? store.discard(record) }
        orphans.removeAll { record in abandoned.contains { $0.token == record.token } }
        let isStale = { [openedAt] (record: SettingsHandoff) in openedAt.timeIntervalSince(record.createdAt) > Self.draftLifetime }
        for record in orphans where isStale(record) { try? store.discard(record) }
        return orphans.first { !isStale($0) }
    }
}
