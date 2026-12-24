import Foundation
import ScribeConfig
import UserNotifications

/// What Scribe tells the user about a deploy or a sync, as Squirrel does: a
/// quiet notification, which needs no permission prompt.
enum DeployMessage: Equatable {
    case start
    case success
    case failure
    /// librime reported success and left these files out.
    case ignoredFiles([IgnoredFile])
    /// Something did not happen because the disk is full. It happens by
    /// itself once there is room, so each says what is safe and what to do.
    case diskFull(DiskFull)
    case syncFailure

    /// A config file librime could not parse.
    struct IgnoredFile: Equatable {
        var file: BrokenConfigFile
        /// librime moved it out of the user folder, to `trash`.
        var isInTrash: Bool
    }

    enum DiskFull: CaseIterable {
        /// librime is not running: Chinese input is off.
        case stopped
        case deploy
        case sync
        /// The session keeps its schema, and typing goes on.
        case schema
    }

    /// From librime's "deploy" notification.
    init?(event: String) {
        switch event {
        case "start": self = .start
        case "success": self = .success
        case "failure": self = .failure
        default: return nil
        }
    }

    /// The short line's key in Localizable.strings.
    var key: String {
        switch self {
        case .start: "deploy_start"
        case .success: "deploy_success"
        case .failure: "deploy_failure"
        case .ignoredFiles: "ignored_files"
        case .diskFull(.stopped): "disk_full_stopped"
        case .diskFull(.deploy): "disk_full_deploy"
        case .diskFull(.sync): "disk_full_sync"
        case .diskFull(.schema): "disk_full_schema"
        case .syncFailure: "sync_failure"
        }
    }

    /// The short line. `localized` looks up a key in Localizable.strings.
    func summary(_ localized: (String) -> String) -> String {
        localized(key)
    }

    /// The explanation below it, where the short line is not enough.
    func detail(_ localized: (String) -> String) -> String? {
        switch self {
        case .start, .success, .failure:
            return nil
        case .ignoredFiles(let files):
            var text = ignored(files, localized)
            for file in files.map(\.file) {
                guard let line = file.tabLine else { continue }
                text += String(format: localized("ignored_file_tab"), file.name, String(line))
            }
            for ignored in files where ignored.isInTrash {
                text += String(format: localized("ignored_file_in_trash"), ignored.file.name)
            }
            return text
        case .diskFull(.stopped), .diskFull(.schema), .syncFailure:
            return localized("\(key)_detail")
        case .diskFull(.deploy), .diskFull(.sync):
            let room = DiskSpace.Need.deploy.bytes.formatted(.byteCount(style: .file))
            return String(format: localized("\(key)_detail"), room)
        }
    }

    /// What to show near the caret as well, for the messages the user must
    /// not miss: the notification comes without a banner.
    func notice(_ localized: (String) -> String) -> String? {
        switch self {
        case .start, .success, .failure: nil
        // One line has no room for more names.
        case .ignoredFiles(let files) where files.count > 2:
            String(format: localized("ignored_files_short"), names(files.prefix(2), localized), String(files.count))
        case .ignoredFiles(let files): ignored(files, localized)
        case .diskFull, .syncFailure: summary(localized)
        }
    }

    private func ignored(_ files: [IgnoredFile], _ localized: (String) -> String) -> String {
        String(format: localized("ignored_files_detail"), names(files[...], localized))
    }

    private func names(_ files: ArraySlice<IgnoredFile>, _ localized: (String) -> String) -> String {
        files.map(\.file.name).joined(separator: localized("name_separator"))
    }

    /// Each message replaces the one before.
    private static let identifier = "io.github.itvx.inputmethod.Scribe.deploy"

    func post(bundle: Bundle = .main) {
        let title = bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String ?? "Scribe"
        let summary = summary(bundle.localized)
        let detail = detail(bundle.localized)
        Task {
            let center = UNUserNotificationCenter.current()
            _ = try? await center.requestAuthorization(options: [.alert, .provisional])
            let settings = await center.notificationSettings()
            guard [.authorized, .provisional].contains(settings.authorizationStatus), settings.alertSetting == .enabled else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.subtitle = summary
            content.body = detail ?? ""
            content.interruptionLevel = .active
            try? await center.add(UNNotificationRequest(identifier: Self.identifier, content: content, trigger: nil))
        }
    }
}

extension Bundle {
    /// From Localizable.strings.
    func localized(_ key: String) -> String {
        localizedString(forKey: key, value: nil, table: nil)
    }
}
