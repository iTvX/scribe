import Foundation
import RimeKit
import ScribeConfig
import ScribeCore

/// What each client's session takes from squirrel.yaml and the current
/// schema's style.
struct SessionConfiguration: Equatable {
    var chordDuration: TimeInterval = 0.1
    var notifications = NotificationPolicy.appropriate
    var statusMessageType = StatusMessageType.mix
    var presentation = InputSession.Presentation()
    var appOptions = AppOptions()
    var reportsBundleID = false
    var keyboardLayout = KeyboardLayout.last
    /// The keys the schema binds to switching schemas.
    var schemaKeys: Set<KeyEvent> = []

    /// Squirrel's defaults, until squirrel.yaml is read.
    init() {}

    init(settings: ScribeSettings, theme: Theme, schemaKeys: Set<KeyEvent> = []) {
        chordDuration = settings.chordDuration
        notifications = settings.notificationPolicy
        statusMessageType = theme.statusMessageType
        presentation = InputSession.Presentation(
            inlinePreedit: theme.inlinePreedit,
            inlineCandidate: theme.inlineCandidate,
            linear: theme.layout == .linear,
            vertical: theme.orientation == .vertical
        )
        appOptions = settings.appOptions
        reportsBundleID = settings.reportsBundleID
        keyboardLayout = settings.keyboardLayout
        self.schemaKeys = schemaKeys
    }

    /// The keys a deployed schema's `key_binder` gives a `select` action, such
    /// as Control+Shift+1 for the next schema in Rime's own key bindings.
    @MainActor
    static func schemaKeys(of schemaID: String, in engine: LibrimeEngine) -> Set<KeyEvent> {
        // Not a schema: none yet, or librime's own for the schema menu.
        guard !schemaID.isEmpty, !schemaID.hasPrefix(".") else { return [] }
        let keys = engine.withConfig(.schema(schemaID)) { reader in
            (0..<(reader.listCount(at: "key_binder/bindings") ?? 0)).compactMap { index -> KeyEvent? in
                let binding = "key_binder/bindings/@\(index)"
                guard reader.string(at: "\(binding)/select") != nil else { return nil }
                return reader.string(at: "\(binding)/accept").flatMap(KeyEvent.init(name:))
            }
        }
        return Set(keys ?? [])
    }

    func clientApp(_ bundleID: String) -> InputSession.ClientApp {
        InputSession.ClientApp(bundleID: bundleID, options: appOptions.options(for: bundleID), reportsBundleID: reportsBundleID)
    }
}
