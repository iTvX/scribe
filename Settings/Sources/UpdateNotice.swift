import Foundation

/// A message in the banner above the pages. What it is about decides when it
/// goes: each subject has its end, and nothing else takes its message away.
struct UpdateNotice: Equatable {
    enum Subject {
        /// Handing over to a new version: until that is done, or until the
        /// version is gone again.
        case newVersion
        /// Unsaved edits of an earlier window: until nothing is unsaved.
        case edits
        /// Something that is done: until `end`.
        case finished
        /// Unsaved edits without a backup: until they have one, or nothing is
        /// unsaved.
        case backup
        /// Edits of an earlier window that could not be restored: until they
        /// are, or until there are none.
        case restore
        /// Windows of a version that cannot hand over: until they are closed.
        case oldWindow
    }

    var subject: Subject
    var text: String
    /// 重试 beside the message tries again what it says has failed.
    var offersRetry = false
    var end = Date.distantFuture

    static let waiting = Self(subject: .newVersion, text: "新版已准备好，当前操作结束后会自动切换，修改会保留。")
    static let switching = Self(subject: .newVersion, text: "正在切换到新版设置…")
    static let receiving = Self(subject: .newVersion, text: "正在接续未保存的修改…")
    static let unconfirmed = Self(subject: .newVersion, text: "暂时无法确认新版已接收修改，草稿仍保留。正在重试…")
    static let notStaged = Self(subject: .newVersion, text: "无法暂存修改，当前窗口已保留。请稍后重试更新切换。", offersRetry: true)
    static let notReceived = Self(subject: .newVersion, text: "新版暂时未能接收修改，当前窗口和草稿已保留。", offersRetry: true)
    static let notConfirmed = Self(subject: .newVersion, text: "无法确认新版是否接收了修改，当前窗口和草稿已保留。", offersRetry: true)

    static let keptEdits = Self(subject: .edits, text: "已切换到新版设置，未保存的修改已保留。")
    static let restoredEdits = Self(subject: .edits, text: "已恢复上次关闭时没有保存的修改，请检查后保存；不需要的话点「撤销修改」。")

    /// Written again every second, so there is nothing to press.
    static let noBackup = Self(subject: .backup, text: "暂时无法备份未保存的修改，正在重试。关闭窗口前请先保存。")

    static let notRestored = Self(subject: .restore, text: "上次没有保存的修改（如果有）暂时无法恢复，草稿仍保留。", offersRetry: true)
    static let restoreBlocked = Self(subject: .restore, text: "先保存或撤销这里的修改，结束正在进行的操作，再点「重试」恢复上次的修改。", offersRetry: true)

    static let oldWindow = Self(subject: .oldWindow, text: "新版设置已打开。旧窗口已保留，以免丢失其中未保存的修改。")

    static func switched(now: Date) -> Self { finished("已切换到新版设置。", now: now) }
    static func editsTakenBack(now: Date) -> Self { finished("旧窗口已经收回未保存的修改，这里显示的是文件里现在的设置。", now: now) }

    /// Four seconds to notice it, then five characters a second to read it.
    private static func finished(_ text: String, now: Date) -> Self {
        Self(subject: .finished, text: text, end: now.addingTimeInterval(4 + Double(text.count) / 5))
    }
}
