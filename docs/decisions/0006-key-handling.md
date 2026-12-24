# 0006 按键处理与鼠须管一致

日期：2026-10-23，2026-12-23 补充「回到窗口时」和「按着修饰键点鼠标」

macOS 的按键事件如何变成 Rime 的按键，按鼠须管的行为实现（代码自己写，在 `ScribeCore/MacKeyTranslator.swift`），每条规则都有单元测试或回放测试。

## 普通按键

- 带 Command 的组合键一律交给应用，不送给 Rime。
- 回车、方向键、功能键、小键盘、JIS/ISO 特有键等按位置识别。
- 其他键按打出的 ASCII 字符识别，跟随键盘布局：只按着 Shift 或开着 Caps Lock 时，符号取实际打出的字符（Shift+1 是 `!`）；按着其他修饰键时取不带修饰键的基础字符。Shift 和 Caps Lock 只有一个生效时，小写字母转成大写。Control+[、\、]、- 产生的控制字符换回对应的键。
- 打出非 ASCII 字符的布局（法语、俄语等）退回到 ANSI 键盘上同一位置的字符。

## 修饰键

- Shift、Control、Option、Command 的按下和松开都送给 Rime（单按 Shift 切换中英由 Rime 的 ascii_composer 决定），同时总是交给应用，保持应用里的修饰键状态正确。修饰键状态没有变化的事件不送给 Rime，但也交给应用：iPhone 镜像会把 Command 的按下和松开各发两遍，两遍都要收到，少一遍 Command+V 就变成打出一个 v（[squirrel#1137](https://github.com/rime/squirrel/issues/1137)，鼠须管会吃掉第二遍）。
- 一个事件里同时有松开和按下时，先送松开。按下带新的修饰键状态；松开带松开后的状态加 Release。
- Caps Lock 变化最先送，带切换之前的锁定状态，这是 Rime 期望的。
- 远程桌面工具发来的修饰键事件可能没有键码，按状态的变化推断是哪个键（Caps Lock、Shift、Control、Option、Command 依次）。
- 激活时没有修饰键事件，Caps Lock 和按着的修饰键从系统（`CGEventSource` 的会话状态）读取，否则下一次切换会被当成没有变化而丢掉。

### 回到窗口时

用 Command+Tab、聚焦搜索之类离开窗口时，Command 在这个窗口按下，在别处松开。中书激活时会重新读硬件状态，但 librime 的 ascii_composer 给每个会话各记了一份「哪个修饰键按着」，还以为 Command 没松开，于是回来后第一下单按 Shift 不算数。鼠须管沿用旧状态，下一个修饰键事件会补一个松开，碰巧没有这个问题；0.2.5 改成读硬件状态后才出现。

- 激活时，如果会话已经存在，先送一个中性键：VoidSymbol（0xffffff）加 Release。ascii_composer 收到别的键就清掉这些标记；其他处理器都不理会松开的键，所以输入、中西文模式和待上屏的文字都不变。用雾凇拼音（带 librime-lua）和 chord_composer 的方案验证过，一次通常不到 0.01 毫秒。
- 并击还没放开时不送：chord_composer 收到任何别的键都会丢掉正在按的并击。这时并击的键已经清过标记了。
- 回来时按着的修饰键和离开前一样，也不送：松开还会送到这里，而且可能正是一次单按的结束（按着 Shift 时，应用把焦点移走又移回来）。就算 Command 的松开没有送到，下一次按 Shift 时也会先补一个松开。
- 离开期间 Caps Lock 变了，就像在这里按了一下那样告诉 Rime：Caps Lock 自己切过去的西文会切回来，用 Shift 选的西文不动（`good_old_caps_lock: true` 时）。送的时候不带当时按着的修饰键，否则 Command+Shift+Tab 回来时有两个修饰键，Rime 会忽略它。之后刷新菜单栏的状态。系统设置里可以让大写锁定键切换输入法，切过来的一瞬间硬件状态可能还没稳定，所以激活后的第一个按键自带的状态和刚才告诉 Rime 的不一样时，以按键为准，马上改回来。
- 新会话什么都不用补。

### 按着修饰键点鼠标

输入法只收到按键事件。按住 Shift 点一下鼠标扩展选区，如果整个过程不到 500 毫秒，librime 看到的就是单按一下 Shift，会切换中西文（[squirrel#681](https://github.com/rime/squirrel/issues/681)、[squirrel#1031](https://github.com/rime/squirrel/issues/1031)）。凡是能切换模式的修饰键（`ascii_composer/switch_key`）都这样，不只是 Shift。

- 按下和松开之间有过鼠标点击，松开时就多带两个修饰键（Release+Shift+Control）送给 Rime。ascii_composer 遇到两个以上的修饰键就忘掉这次单按，别的什么也不做，正在输入时也一样。
- 按事件自己的时间判断，不看「现在为止有没有点过」：应用卡住时松开事件来得晚，后面的点击可能已经发生了，那样会丢掉一次真的单按。时间缺失、为零或对不上时，一律当作单按。
- 点击时间来自 `NSEvent` 的全局监听，只听鼠标按下，不需要任何权限（实测没有任何权限的进程在点击后 1 到 4 毫秒收到），时间和按键事件用同一个时钟。只记最近几次的时间，不记位置和应用。不听滚动：惯性滚动会持续到手指离开之后。
- 没有用 `CGEventSource` 的计数和「距上次事件多久」，虽然它也管键盘。实测 macOS 27.3.1 上这两样每半秒才更新一次，时间还向下取整到半秒，500 毫秒以内的先后分不出来。
- 中书自己看得到、但不送给 Rime 的键不用猜：期间有 Command 快捷键或 Fn（笔记本上 Shift+Fn+← 就是 Shift+Home），也不算单按。
- Rime 自己看到了中间的键时，松开事件原样送，并击方案可能要用它。

没有解决的：有的编辑器（如 Sublime Text）先截走 Shift+Home、Shift+方向键这类键，中书收不到。没有「输入监控」权限就没有办法及时知道，所以快速按这些键仍然可能切换中西文，和鼠须管一样。

## vim_mode

会话开启 `vim_mode` 选项时，Rime 没有处理的 Esc、Control+C、Control+[ 会把会话切到 ASCII，就像 Vim 回到普通模式。这个选项由 `app_options` 按应用打开（接配置时实现）。
