import AppKit
import SwiftUI

/// The outcome of the last save on a page.
struct SaveStatus: Equatable {
    var message: String
    var isError: Bool
    /// The file to show in Finder after a failure.
    var file: URL?
}

/// The bottom of an editing page: the outcome of the last save, and 撤销修改
/// and 保存; or why the page cannot be edited and what helps.
struct SaveBar: View {
    var status: SaveStatus?
    var readOnlyReason: String?
    /// The file that makes the page read-only.
    var readOnlyFile: URL?
    var hasEdits: Bool
    var reload: () -> Void = {}
    var revert: () -> Void
    var save: () -> Void

    enum Message: Equatable {
        case outcome(SaveStatus)
        case readOnly(String)
        case unsaved
        case idle
    }

    /// 已保存 is about the last save, so it gives way to newer edits; an error
    /// stays until the next save. Why nothing can be saved comes before both.
    var message: Message {
        if let readOnlyReason { return .readOnly(readOnlyReason) }
        if let status, status.isError || !hasEdits { return .outcome(status) }
        return hasEdits ? .unsaved : .idle
    }

    /// Also while an error shows, which may ask for just this: the edits may
    /// have been taken back by hand since.
    var canRevert: Bool { hasEdits || status?.isError == true }

    var body: some View {
        HStack(spacing: 12) {
            switch message {
            case .outcome(let status):
                if status.isError {
                    SettingsNotice(text: status.message, color: .red).textSelection(.enabled)
                } else {
                    Label(status.message, systemImage: "checkmark.circle")
                        .foregroundStyle(SettingsStyle.secondary).textSelection(.enabled)
                }
                if status.isError, let file = status.file {
                    Button("在 Finder 中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                    }
                    .fixedSize()
                }
            case .readOnly(let reason):
                SettingsNotice(text: reason).textSelection(.enabled)
            case .unsaved:
                HStack(spacing: 7) {
                    UnsavedDot().accessibilityHidden(true)
                    Text("有未保存的修改")
                }
            case .idle:
                Text("修改后保存生效").foregroundStyle(SettingsStyle.secondary)
            }
            Spacer(minLength: 12)
            Group {
                if case .readOnly = message {
                    // Edits from before the file broke: reading it again keeps them.
                    if hasEdits { Button("撤销修改", action: revert) }
                    ReadOnlyButtons(file: readOnlyFile, reload: reload)
                } else {
                    Button("撤销修改", action: revert)
                        .disabled(!canRevert)
                    Button("保存") {
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        save()
                    }
                    .settingsProminent()
                    .keyboardShortcut("s")
                    .disabled(!hasEdits)
                }
            }
            .controlSize(.large).fixedSize()
        }
        .font(.callout)
        .inSettingsColumn()
        .padding(.vertical, 12)
        .background(SettingsStyle.card)
        .overlay(alignment: .top) { SettingsHairline() }
    }
}

/// What helps when a file keeps a page from being edited: changing it, then
/// reading it again.
private struct ReadOnlyButtons: View {
    var file: URL?
    var reload: () -> Void

    var body: some View {
        if let file {
            Button("打开文件") { Self.open(file) }.help(file.displayPath)
        }
        Button("重新读取", action: reload)
    }

    /// In the default editor; in Finder where no app opens such a file.
    static func open(_ file: URL) {
        guard NSWorkspace.shared.urlForApplication(toOpen: file) != nil, NSWorkspace.shared.open(file) else {
            NSWorkspace.shared.activateFileViewerSelecting([file])
            return
        }
    }
}

extension SaveBar {
    init(model: DefaultsModel, page: DefaultsModel.Page) {
        self.init(
            status: model.statuses[page], readOnlyReason: model.readOnlyReason, readOnlyFile: model.readOnlyFile,
            hasEdits: model.hasEdits(page), reload: model.reload, revert: { model.revert(page) }, save: { model.save(page) })
    }
}

/// Shown instead of a page that could not load.
struct LoadErrorView: View {
    var message: String
    var file: URL?
    var reload: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 32)).foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text("读不到设置").font(.system(size: 17, weight: .semibold)).padding(.top, 12)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: message).multilineTextAlignment(.center).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440).padding(.top, 6)
            HStack(spacing: 10) { ReadOnlyButtons(file: file, reload: reload) }.controlSize(.large).padding(.top, 18)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
