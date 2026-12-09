import AppKit
import Sparkle
import UserNotifications

/// Keeps a release build up to date with Sparkle. Once a day Scribe probes
/// the feed (UpdateSchedule); an input method must never take focus while
/// the user types, so a probe that finds an update only posts a notification.
/// Sparkle's window appears when the user clicks it or chooses "Check for
/// updates…", which always checks the feed again, so it offers the newest
/// release.
@MainActor
final class SoftwareUpdater: NSObject {
    static let shared = SoftwareUpdater()

    /// Each notification replaces the one before.
    nonisolated private static let notificationIdentifier = "io.github.itvx.inputmethod.Scribe.update"

    private var controller: SPUStandardUpdaterController?
    private var bundle = Bundle.main
    private let schedule = UpdateSchedule(defaults: .standard)
    private var probeTimer: Timer?
    private var isProbing = false
    /// Sparkle's window is up for the user: from when it shows an update
    /// until its session ends.
    private var showsUpdate = false

    /// Whether this copy updates itself, and so offers "Check for updates…".
    var isAvailable: Bool {
        controller != nil
    }

    func start(bundle: Bundle = .main) {
        guard controller == nil else { return }
        guard let configuration = configuration(bundle: bundle) else {
            Log.app.info("Software updates are off for this build")
            return
        }
        self.bundle = bundle
        UNUserNotificationCenter.current().delegate = self
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        // Sparkle's own daily check is off in Info.plist; a value saved in
        // the defaults would turn it back on.
        if controller.updater.automaticallyChecksForUpdates {
            controller.updater.automaticallyChecksForUpdates = false
        }
        scheduleProbes()
        Log.app.notice("Checking for updates at \(configuration.feedURL.absoluteString, privacy: .public)")
    }

    func checkForUpdates() {
        guard let controller else { return }
        // False for the second or so a daily probe downloads the feed.
        guard controller.updater.canCheckForUpdates else {
            Log.app.notice("Not checking for updates: Sparkle is busy")
            return
        }
        controller.checkForUpdates(nil)
    }

    private func scheduleProbes() {
        DispatchQueue.main.asyncAfter(deadline: .now() + UpdateSchedule.delayAfterLaunch) { [weak self] in
            MainActor.assumeIsolated { self?.probeIfDue() }
        }
        let timer = Timer(timeInterval: UpdateSchedule.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.probeIfDue() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        probeTimer = timer
    }

    /// Looks for an update without starting one, so nothing waits in a
    /// session for the next 检查更新….
    private func probeIfDue() {
        guard let updater = controller?.updater, !updater.sessionInProgress, schedule.isDue() else { return }
        schedule.recordProbe()
        isProbing = true
        updater.checkForUpdateInformation()
    }

    /// Sparkle's window is showing an update: bring it in front of the app
    /// the user was in. Scribe is a background app until the session ends.
    private func showUpdateWindow() {
        showsUpdate = true
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    /// Read again for every check, so changing BetaUpdates needs no restart.
    private func configuration(bundle: Bundle) -> UpdateConfiguration? {
        UpdateConfiguration(infoDictionary: bundle.infoDictionary ?? [:], bundleURL: bundle.bundleURL, defaults: .standard)
    }

    /// A quiet notification, posted as DeployMessage posts its own.
    private func postUpdateNotification(version: String) {
        let title = bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String ?? "Scribe"
        let format = bundle.localizedString(forKey: "update_available", value: nil, table: nil)
        Self.post(title: title, subtitle: String.localizedStringWithFormat(format, version))
    }

    nonisolated private static func post(title: String, subtitle: String) {
        Task {
            let center = UNUserNotificationCenter.current()
            _ = try? await center.requestAuthorization(options: [.alert, .provisional])
            let settings = await center.notificationSettings()
            guard [.authorized, .provisional].contains(settings.authorizationStatus), settings.alertSetting == .enabled else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.subtitle = subtitle
            content.interruptionLevel = .active
            try? await center.add(UNNotificationRequest(identifier: notificationIdentifier, content: content, trigger: nil))
        }
    }
}

extension SoftwareUpdater: SPUUpdaterDelegate {
    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        configuration(bundle: bundle)?.allowedChannels ?? []
    }

    /// Sparkle asks for the administrator's password while it extracts a
    /// package update, and the window asking to install comes next, behind
    /// whatever app the password prompt gave focus back to. Bring it back,
    /// and again a moment later in case the system brings that app forward
    /// after this runs.
    func updater(_ updater: SPUUpdater, didExtractUpdate item: SUAppcastItem) {
        guard showsUpdate else { return }
        UpdateWindows.bringForward()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated {
                guard self?.showsUpdate == true, !NSApp.isActive else { return }
                UpdateWindows.bringForward()
            }
        }
    }

    /// Only a probe notifies; a check the user asked for shows the update.
    @objc(updater:didFindValidUpdate:)
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        guard isProbing else { return }
        postUpdateNotification(version: item.displayVersionString)
    }

    @objc(updater:didFinishUpdateCycleForUpdateCheck:error:)
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        if updateCheck == .updateInformation {
            isProbing = false
        }
    }
}

extension SoftwareUpdater: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool {
        true
    }

    /// Sparkle never shows a window for a scheduled check on its own. With
    /// its daily check off there are none, but a check started some other way
    /// still only notifies.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        if handleShowingUpdate {
            // The user asked, so bring Sparkle's window forward, as Squirrel does.
            showUpdateWindow()
        } else {
            postUpdateNotification(version: update.displayVersionString)
        }
    }

    /// Also called when the user opens an update Sparkle found without
    /// showing it, which never comes through standardUserDriverWillHandleShowingUpdate.
    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        showUpdateWindow()
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [Self.notificationIdentifier])
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationIdentifier])
    }

    func standardUserDriverWillFinishUpdateSession() {
        showsUpdate = false
        NSApp.setActivationPolicy(.accessory)
    }
}

extension SoftwareUpdater: UNUserNotificationCenterDelegate {
    /// Deploy messages keep showing too.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.notification.request.identifier == Self.notificationIdentifier,
              response.actionIdentifier == UNNotificationDefaultActionIdentifier
        else { return }
        await checkForUpdates()
    }
}
