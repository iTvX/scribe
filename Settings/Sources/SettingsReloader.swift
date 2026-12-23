import AppKit

/// Reads the settings again when another program changed the files while this
/// app was in the background, such as an editor.
@MainActor
final class SettingsReloader {
    private let defaults: DefaultsModel
    private let looks: LooksModel
    /// Whether something is going on that new values must not disturb.
    private let isBusy: () -> Bool
    private var observer: NSObjectProtocol?

    init(defaults: DefaultsModel, looks: LooksModel, isBusy: @escaping () -> Bool) {
        self.defaults = defaults
        self.looks = looks
        self.isBusy = isBusy
    }

    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadIfChanged() }
        }
    }

    /// Pages with unsaved edits stay as they are, so nothing changes under
    /// them; a save finds out about the other program's change itself.
    /// 输入方案 and 快捷键 edit one file and count as one.
    func reloadIfChanged() {
        guard !isBusy() else { return }
        if !defaults.hasEdits(.schemas), !defaults.hasEdits(.shortcuts), defaults.isOutdated {
            defaults.reload()
        }
        // The active schema decides what applies on 外观.
        let schema = defaults.activeSchema
        if !looks.hasEdits, looks.isOutdated || looks.schemaID != schema {
            looks.reload(activeSchema: schema, schemaName: schema.map { defaults.name(ofSchema: $0) })
        }
    }

    /// Whether a sheet, a dialog or a popover is open. AppKit has no public
    /// name for a popover's window.
    static var isSomethingOpen: Bool {
        NSApp.modalWindow != nil || NSApp.windows.contains {
            $0.isVisible && ($0.attachedSheet != nil || $0.className.contains("Popover"))
        }
    }
}
