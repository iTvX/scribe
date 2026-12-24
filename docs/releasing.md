# 发布中书

发布由 `.github/workflows/release.yml` 完成：推送 `v*` 标签就发布；手动运行只验证，而且只能对已有的 `v*` 标签做。为什么这样设计见 [`decisions/0011-releases-and-updates.md`](decisions/0011-releases-and-updates.md)。

> 现状：0.1.0 于 2026-10-23 发布，0.1.1 和 0.1.2 于 2026-10-24 发布。按 Max 2026-10-24 的决定，准备好的改动直接发布，不先问他，发布后通知他（见下一节）。更新签名密钥于 2026-10-23 生成（见最后一节），`release.yml` 的 `SPARKLE_PUBLIC_KEY` 是它的公钥。

## 什么时候发布

满足下面三条就自动发布，不用再等 Max 点头（Max 于 2026-10-24 同意）：

1. 合并进 main 的 PR 改好了版本号（`project.yml` 的 `MARKETING_VERSION`）；
2. `CHANGELOG.md` 有对应的 `## <版本号>` 一节；
3. 这个 PR 的 CI 通过，而且合并时它的分支和 main 是同步的（合并前先 rebase 到最新的 main），也就是合并出来的提交和 CI 测过的内容完全一样。

合并后马上在合并出来的提交上打标签推送（下一节第 5 步），只推这一个标签。不用自己等 main 的 CI，发布会等：它一边构建，一边等这个提交在 main 上的 CI，全部通过才发布。也不用另外跑一次「只验证」：标签触发的发布本身就会完整地构建、签名、公证、检查，任何一步失败都不会发布。发布完成之前不要往 main 推别的提交，新的推送会取消还没跑完的 CI。跟到发布完成并检查结果，再告诉 Max 发了什么。

## 发一个正式版

1. **改版本号**：开一个 PR，把 `project.yml` 里的 `MARKETING_VERSION` 改成新版本号，比如 `0.2.0`。
2. **写更新记录**：同一个 PR 里，在 `CHANGELOG.md` 最上面加一节 `## 0.2.0`，写给用户看（中文、Markdown）。这一节原样成为 GitHub Release 的说明，也是 Sparkle 更新窗口里显示的内容。
3. **合并**：分支先 rebase 到最新的 main，CI 通过再合并。
4. **手动检查**（需要时）：发正式版之前想装上试一遍，就先发一个测试版，比如 `0.2.0-beta.1`（见「测试版」），装好以后按 [`manual-checklist.md`](manual-checklist.md) 过一遍，再发正式版。
5. **打标签并推送**（标签必须指向 main 上的提交）：

   ```bash
   git fetch origin main
   git tag -a v0.2.0 -m "中书 0.2.0" origin/main
   git push origin v0.2.0
   ```

6. **看运行**：

   ```bash
   gh run watch "$(gh run list --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')"
   ```

   `build` 在自托管 runner 上测试、构建、签名、公证、检查安装包，用钥匙串里的私钥签 `.pkg` 和 appcast。`ci` 同时在 GitHub 托管的机器上等 main 上这个提交的 CI 通过（`Scripts/wait-for-ci.sh`，最多一小时）。两个都成功后，`publish` 在 GitHub 托管的机器上创建 Release、更新 `appcast` 发布里的 `appcast.xml`，并等到公开地址返回新文件为止（最多 5 分钟）。

7. **检查结果**：

   ```bash
   gh release view v0.2.0
   ```

   ```bash
   curl -sL https://github.com/iTvX/scribe/releases/download/appcast/appcast.xml | head -30
   ```

   Release 里有 `Scribe-0.2.0.pkg`，说明是 CHANGELOG 那一节加安装包的 SHA-256；appcast 第一项是 0.2.0，之前的版本都还在。已安装旧版的中书在一天之内会收到通知，也可以在输入法菜单里选「检查更新…」马上看到。

第一步就会挡住的情况：标签格式不对（只接受 `vX.Y.Z` 和 `vX.Y.Z-alpha.N` / `-beta.N` / `-rc.N`）、版本号和 `MARKETING_VERSION` 不一致、标签不在 main 上、CHANGELOG 没有这一节、`SPARKLE_PUBLIC_KEY` 为空。

### 出错了

- `publish` 失败（比如 GitHub 暂时出错）：在 Actions 页面对这次运行选 Re-run failed jobs。已经建好的 Release 会被覆盖上传（`--clobber`），appcast 同样。
- `ci` 失败：什么都还没发布，日志最后写着原因和要用的命令。
  - CI 被取消（main 上又有了新的推送）或者偶然出错：先重新跑这个提交的 CI（`gh run rerun <CI 的运行号>`），再对这次发布选 Re-run failed jobs（`gh run rerun <发布的运行号> --failed`）。它会等新跑的这次 CI，`build` 的产物接着用。main 上正在跑别的 CI 时，等那次结束再重新跑，不然会取消它。
  - CI 没有测这个提交：标签打在了只改文档的提交上，或者不是一次推送里的最后一个提交。照下一条删掉标签，打到 CI 测过的提交上。
  - CI 真的不通过：照下一条处理。
- `build` 失败：什么都还没发布。修好后合并到 main，删掉远端和本地的标签（`git push --delete origin v0.2.0`、`git tag -d v0.2.0`），在新的 main 上重新打标签推送。已经发布的标签不要删，出了问题就发下一个版本号。
- 已经发布了更新的版本之后，不要再重跑旧的发布：它的 appcast 是当时生成的，会把新版本从更新源里去掉。

## 只验证，不发布

发布用的 runner 只运行 `v*` 标签，而且标签指向的提交要在 main 上（它的关卡脚本见 [`development.md`](development.md)）。对 main 或别的分支手动运行，会在第一步之前就被拒绝。所以只能拿已经发布过的版本来验证，比如换了证书或者动过 runner 以后，看发布流程还能不能走通：

```bash
gh workflow run release.yml --ref v0.3.1
```

用的是那个标签里的代码和工作流，不是 main 上的。不要关掉 `validate_only`，那样会把旧版本重新发布一遍。

还没有打标签的代码，没法只签名、公证而不发布。想先检查打包，用下面的本地无签名构建，CI 的 `Package` 任务也会做一遍；想要签好名的包，就发一个测试版。

`validate_only` 默认为真：完整地构建、签名、公证、检查，用 `Scripts/make-appcast.sh` 生成 appcast（扩展当前公开的 appcast，第一次发布前公开地址是 404，就新建），但不创建 Release、不上传 appcast。产物 `Scribe-<版本>-<构建号>-validation` 保留 7 天，里面有 `Scribe-<版本>.pkg`、`appcast.xml` 和 `release-notes.md`。

验证运行用钥匙串里的真密钥签名，产物和正式发布的一样，只是不发布。

临时密钥只用于 CI 和本地的无签名构建：app 和 appcast 都只信任这把用完即删的密钥，所以这样的包可以拿来检查，但不要装着日常用，它永远收不到真正的更新。本地这样走一遍同样的流程（不需要证书）：

```bash
Scripts/release-tool.sh key new > /tmp/scribe-key && chmod 600 /tmp/scribe-key
```

```bash
SPARKLE_FEED_URL=https://github.com/iTvX/scribe/releases/download/appcast/appcast.xml SPARKLE_PUBLIC_KEY="$(Scripts/release-tool.sh key public < /tmp/scribe-key)" Scripts/build-release.sh --unsigned
```

```bash
APPCAST_EXISTING=Tests/Fixtures/appcast/published.xml SPARKLE_KEY_FILE=/tmp/scribe-key Scripts/make-appcast.sh build/release/Scribe-*.pkg build/release/publish
```

## 测试版

1. `MARKETING_VERSION` 写成带后缀的版本号，比如 `0.3.0-beta.1`，`CHANGELOG.md` 加 `## 0.3.0-beta.1` 一节。
2. 打标签 `v0.3.0-beta.1` 推送。

测试版发成 GitHub 预发布，appcast 里这一项带 `<sparkle:channel>beta</sparkle:channel>`，只有选择接收测试版的用户会收到：

```bash
defaults write io.github.itvx.inputmethod.Scribe BetaUpdates -bool YES
```

下次检查时生效。收到测试版的用户之后照样会收到正式版（构建号是提交时间，之后合并的正式版总是更新）。

## 更新签名密钥

已安装的中书只接受用这把密钥签名的 appcast 和安装包。私钥只存在发布用的 Mac 上（发布用的钥匙串，和 Developer ID 证书在一起），但**必须另外备份**：丢了它，已安装的中书就再也收不到更新，只能让用户手动重装新版。

发布用的 runner 和钥匙串属于单独的用户 `ci-release`，Max 自己的用户读不了，这是有意分开的。所以下面的命令要由 Max 在「终端」里通过 `sudo` 以 `ci-release` 的身份运行，要密码时输入 Max 自己的登录密码。先进入仓库的目录，把这个函数粘贴进去，同一个窗口里就能一直用：

```bash
release_keychain() {
  (cd / && sudo -H -u ci-release /bin/bash -c '
    set -euo pipefail
    setting() { sed -n "s/^$1=//p" /Users/ci-release/actions-runners/scribe/.env; }
    KEYCHAIN_DB="$(setting KEYCHAIN_DB)"
    KEYCHAIN_PASSWORD="$(cat "$(setting KEYCHAIN_PASSWORD_FILE)")"
    security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN_DB"
    '"$1")
}
```

它从 runner 的 `.env` 里读出钥匙串的路径（`KEYCHAIN_DB`）和密码文件，解锁钥匙串，再运行交给它的命令。读私钥的命令后面一定要接管道，否则私钥会显示在屏幕上。

### 现在的密钥

- 2026-10-23 经 Max 同意生成，存在发布用的钥匙串里（`KEYCHAIN_DB`，和 Developer ID 证书在同一个钥匙串）。runner 每次运行时用 `.env` 里的密码文件解锁它，和 `build-release.sh` 一样。
- 钥匙串项：generic password，service `https://sparkle-project.org`，account `io.github.itvx.inputmethod.Scribe`，名称 `Scribe Sparkle EdDSA key`。用 `-T /usr/bin/security` 把 `security` 加进了访问控制，runner 读取时不弹授权框。
- 内容是 base64 编码的 32 字节 Ed25519 种子（`Scripts/release-tool.sh key new` 生成，也就是 `sign_update --ed-key-file` 读的格式）。生成和存入时私钥只经过管道，没有显示、记录或写进任何文件：

  ```bash
  printf 'add-generic-password -s https://sparkle-project.org -a io.github.itvx.inputmethod.Scribe -l "Scribe Sparkle EdDSA key" -T /usr/bin/security -w %s %s\n' "$(Scripts/release-tool.sh key new)" "$KEYCHAIN_DB" | security -i
  ```

- 公钥就是 `release.yml` 里 `SPARKLE_PUBLIC_KEY` 的值。从钥匙串重新算一遍来核对，只会显示公钥：

  ```bash
  release_keychain 'security find-generic-password -s https://sparkle-project.org -a io.github.itvx.inputmethod.Scribe -w "$KEYCHAIN_DB"' | Scripts/release-tool.sh key public
  ```

### 备份

由 Max 做一次，私钥不在屏幕上出现。先用上面核对公钥的命令确认能读到密钥；用 Maccy 这类剪贴板历史工具的话，先让它暂停记录。

1. 把私钥复制到剪贴板：

   ```bash
   release_keychain 'security find-generic-password -s https://sparkle-project.org -a io.github.itvx.inputmethod.Scribe -w "$KEYCHAIN_DB"' | pbcopy
   ```

2. 在密码管理器里新建一项（比如「中书 Scribe Sparkle 更新签名密钥」），粘贴进去。
3. 从密码管理器里再复制出来，确认算出来的是 `release.yml` 里的值：

   ```bash
   pbpaste | Scripts/release-tool.sh key public
   ```

4. 清空剪贴板：

   ```bash
   pbcopy </dev/null
   ```

### 恢复

钥匙串丢了或者换了发布用的 Mac 时：先重新建好发布用的钥匙串，`.env` 换了地方就改函数里的路径。然后从密码管理器把私钥复制到剪贴板，把它存回钥匙串（同样只经过管道），再清空剪贴板：

```bash
pbpaste | release_keychain 'key="$(cat)"; printf "add-generic-password -s https://sparkle-project.org -a io.github.itvx.inputmethod.Scribe -l \"Scribe Sparkle EdDSA key\" -T /usr/bin/security -w %s \"%s\"\n" "$key" "$KEYCHAIN_DB" | security -i >/dev/null 2>&1'
```

```bash
pbcopy </dev/null
```

然后用上面核对公钥的命令确认算出来的还是 `release.yml` 里的值。

### 换密钥

不能直接换：已安装的中书只信任旧公钥。要换就得先用旧密钥发一个带新公钥的版本，等用户都更新到这一版之后，再改用新密钥签名。没有特别的理由（比如私钥泄露）就不要换。
