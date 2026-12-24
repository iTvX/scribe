# 0008 行内显示和 app_options

日期：2026-10-23

## 决定

- 行内显示由会话决定，不由候选窗决定。`InputSession` 按鼠须管的规则算：`inline_preedit = (主题的 inline_preedit && !no_inline) || inline`，`inline_candidate = 主题的 inline_candidate && !no_inline`。`inline`、`no_inline` 是会话的 Rime 选项，一般来自 `app_options`。
  - 行内显示输入码时，交给候选窗的快照里没有 preedit，候选窗只画候选。
  - 不在行内显示时，客户端里只放一个全角空格「　」，候选窗显示输入码；同时打开 Rime 的 `soft_cursor`，输入码里带「‸」标出光标。
  - 行内显示候选时，客户端显示 `commit_text_preview`。光标移到中间时，后面接上光标后还没转换的输入码，光标位置和鼠须管一样。
- `app_options` 里的每一项都直接设成会话的 Rime 选项（`ascii_mode`、`inline`、`no_inline`、`vim_mode`、`force_marked_text_for_direct_commit` 等），在新建会话时、以及客户端应用变了时设置，和鼠须管一样。开了 `unsafe/report_bundleid` 时，同时把 bundle ID 设成会话的 `client_app` 属性。
- 每次按键前，把候选窗的排列方式写进 `_linear`、`_vertical` 两个选项，方案可以按它调整按键。
- 开了 `force_marked_text_for_direct_commit` 时，没有标记文字就直接上屏的文字，先设成标记文字再上屏（Alacritty 需要这样）。
- 在自带 Chromium 的应用里，没有标记文字就直接上屏的单个字符等按键结束以后再上屏，见「等按键结束再上屏」。

## 原因

- 鼠须管就是这么做的，`app_options` 表和用户的方案、Lua 脚本都按这个行为写。
- 候选窗只知道主题，不知道当前应用，靠主题判断会让 Terminal、iTerm2 这类 `no_inline` 的应用在行内主题下两边都不显示输入码。

## 测试

回放 `Tests/Fixtures/replays/inline-*.replay`、`app-option*.replay`、`layout-options.replay` 同时跑假引擎和真 librime，新增的 `@style`、`@app` 指令和 `panel-preedit` 断言见 `Replay.swift`。

## 等按键结束再上屏

0.3.1 起，和鼠须管不同。

没有标记文字时，一个键直接上屏的文字如果只有一个 UTF-16 单元，Chromium 会把它当成这个键打出的字，交给网页的是这个键自己的事件。VS Code、Cursor、Claude 的终端都用 xterm.js，它从事件里读到「,」，就不要后面的「，」了（[xterm.js#4486](https://github.com/xtermjs/xterm.js/issues/4486)、[squirrel#1171](https://github.com/rime/squirrel/pull/1171)）。「……」「——」有两个单元，没有这个问题。

- **做法**：按键时把「，」设成标记文字，光标在它后面；`handle` 返回 8 毫秒以后再上屏。按键结束时客户端里有标记文字，Chromium 就按输入法组字通知网页，终端收到的是「，」。
- **什么时候**：正在处理按键，上屏的文字只有一个单元，而且不是这个键本来打出的字符，之前没有标记文字，之后也没有新的。并击、鼠标选字这些不在按键里的上屏照旧。`force_marked_text_for_direct_commit` 也照旧，在同一个键里标记并上屏：Alacritty 这类应用在两个键之间收到文字，会吞掉下一个键。
- **为什么是 8 毫秒**：放到下一轮运行循环太早，InputMethodKit 会把它和按键的结果一起交给客户端，还在这个键里面。客户端通常不到 0.1 毫秒就结束，机器很忙时最多 7 毫秒左右（实测 1.8 万次，满载时有两次更久）。赶早了也只是和以前一样得到「,」。延迟从 `handle` 返回算起，用严格的 GCD 计时器：`Timer` 和 `asyncAfter` 会再晚 1 到 2 毫秒。
- **不打乱顺序**：下一个键（包括单按修饰键，这样 ⌘K 照常生效）、失焦、提交、关闭之前，都先把等着的字上屏。先清掉记录再上屏，因为 InputMethodKit 等客户端的时候可能又送来一个键。
- **键不能跑到字前面**：xterm.js 收到文字以后过一会儿才读，这之前来了别的键，它就不要那段文字，标点前面的词有时也一起丢掉。应用卡了一下、几个键攒在一起送来时会这样，网页卡住时也会。所以有两种情况，要交给应用的键先等网页收完文字：离上一次上屏不到 32 毫秒，平时打字很少这么快；或者一秒内上屏过标点一类、之前没有标记文字的内容。等的办法是问客户端某一点上是第几个字符，Chromium 要问网页才知道，网页闲着时约 2 毫秒，卡住时最多等 1.5 秒；网页刚才在忙，就过 16 毫秒再问一次，让它有时间读。看光标的位置不行：Chromium 不等网页，自己先移动了它。打完一个词不问：网页多半早就收到了词的开头，这就不会丢；而网页如果正好在等应用（Electron 的 `sendSync`），一问，两边会互相等 1.5 秒。有一次没等到回答，一分钟内就不再问，几个键攒在一起时只等 32 毫秒。浏览器里只管第一种情况，除非打开了 `defer_direct_commit`。
- **不多打**：计时器到点时，先问客户端还有没有标记文字。没有，说明焦点已经换了或者网页已经重新载入，那个字已经留在原处，再上屏就会多一个，还可能打进别的输入框。
- **哪些应用**：看应用包里有没有 Chromium 的资源文件（`Contents/Frameworks/*.framework/Resources/resources.pak`），不列名单。框架的名字各家不同，新的应用也一直在出现；`app_options` 也不行，用户的 `squirrel.yaml` 可能把整张表换掉，雾凇拼音就清空了它。只看装在主目录和外接磁盘以外（或 `~/Applications`）的应用，免得系统弹窗问用户要访问权限。每个应用只看一次，在激活时做：通常不到 1 毫秒，框架多的应用一两毫秒，刚开机时最多十几毫秒。因为在不能看的地方而没有看的不记住，搬到 `/Applications` 以后重新打开就会看。
- **浏览器不算**（登记了 `http` 的应用，和从浏览器安装的网页应用）：网页看到的事件变了，每次输入都改写内容的网页会多出一个标点，按键就生成标签的网页会漏掉一个。`app_options/<bundle ID>/defer_direct_commit` 可以逐个应用打开或关掉。

没有采用的做法：在同一个键里先标记再上屏，终端收到的还是「,」；把键盘布局换成系统拼音用的那种（fcitx5-macos 和 [squirrel#1182](https://github.com/rime/squirrel/pull/1182)），用别的键盘布局的人会受影响，也管不到引号；先放一个空格占位，网页提前结束组字时会丢掉标点。

已知的不足：打一个词以前网页就卡住，打完马上按回车，终端会丢掉这个词，0.3.0 也是这样。在编辑框里，一个标点多一步撤销。

## 插件的保留属性

和鼠须管一样（rime/squirrel#1124），插件可以通过 librime 的属性通知前端：`_comment_highlight`、`_comment_warning` 标出本页哪些候选的注释用强调色、警告色，值是逗号分隔的序号，或者带 `value` 字段的查询串；`_refresh_ui` 让候选窗重画。标记保存在会话里，重画时带上，下一次正常更新（比如按键）就清掉。标记通过 `CandidateSnapshot.accentCommentIndices`、`warningCommentIndices` 交给候选窗。

## 什么时候读配置

- 每次开始维护（启动、重新部署、`--reload`）时，先部署 squirrel.yaml 和 scribe.yaml，紧接着读设置（scribe.yaml 里设了的键覆盖 squirrel.yaml）：这两个文件在主线程上同步部署，读的时候已经是新的。
- 方案的 `style` 在部署结束后读，也在某个会话开始用一个方案时读；部署进行中不读，因为方案文件正在重写。0.1.6 起按方案缓存解析结果，在重新部署后失效，首键前就准备好配置。
- 每个会话取得自己方案的 `SessionConfiguration`：`chord_duration`、`show_notifications_when`、`status_message_type`、行内显示、`_linear`/`_vertical`、`app_options`、`unsafe/report_bundleid`、`keyboard_layout`。不能将最后一个切换方案的配置广播给其他会话。重新激活保留的会话时，按它在引擎中的实际方案恢复候选窗主题。
- 观察应用的 `effectiveAppearance`，深浅色改变时同步当前会话的行内显示和候选窗；下一次按键前也检查，覆盖观察回调尚未执行的情况。已有拼音重新呈现，不发送合成按键，不提交文字。

## 共享窗口的归属

0.1.6 起由 `RimeService` 记录当前激活的适配器。输入会话继续保留，但只有当前适配器能显示、隐藏或接收候选窗操作。较晚到达的旧控制器失焦可以向旧输入框上屏，不得隐藏新输入框的候选窗；失焦和关闭会撤销当前适配器的归属。

异步通知只路由给当前会话，并核对方案或选项是否仍是通知所说的状态，避免过期提示覆盖现在的状态。方案改变回调只修改配置：它可能发生在一次更新中间，不能递归刷新，否则会打乱上屏文字和新的标记文字的顺序。应用专属选项在激活时设置，当前模式标识在按键后同步更新。

`App/ServiceTests/SessionStateTests.swift` 用真实服务、适配器、输入会话和 librime 重现应用间、同应用输入框间的切换；录制客户端和候选窗用于精确核对文字、归属和可见状态。测试目录和词库均为临时副本。`ScribeCore` 另测首次配置、无按键重画和失效会话，真实应用仍按手动清单检查。
