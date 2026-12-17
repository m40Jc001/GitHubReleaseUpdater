# GitHubReleaseUpdater

**让不在 Mac App Store 上架的 macOS app 直接从 GitHub Releases 自动更新。不需要苹果开发者帐号、不需要公证、不需要 appcast、不需要签名密钥。**
一个小巧的 Swift Package，可以代替 Sparkle，适合 ad-hoc 签名或 Developer ID 签名的 app、菜单栏小工具，以及在 GitHub Releases 上发 `.zip` 的个人项目。

[![CI](https://github.com/m40Jc001/GitHubReleaseUpdater/actions/workflows/ci.yml/badge.svg)](https://github.com/m40Jc001/GitHubReleaseUpdater/actions/workflows/ci.yml)
[![Swift versions](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fm40Jc001%2FGitHubReleaseUpdater%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/m40Jc001/GitHubReleaseUpdater)
[![Platforms](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fm40Jc001%2FGitHubReleaseUpdater%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/m40Jc001/GitHubReleaseUpdater)
[![License: MIT](https://img.shields.io/badge/License-MIT-lightgrey.svg)](LICENSE)

[English](README.md)

<p align="center"><img src="docs/images/update-flow.gif" width="560" alt="菜单显示「Update to 1.0.1」，用户确认后 app 以 1.0.1 重新启动"></p>

```swift
// 存在 app delegate 的属性里，让它和 app 活得一样久
updates = UpdateController(configuration: .init(repository: "you/YourApp"))
updates.makeMenuItems().forEach(menu.addItem)   // 版本号、「检查更新…」、自动检查开关
updates.start()                                  // 每天在后台查一次，不抢焦点
```

发一个 tag 为 `v1.2.0` 的 release，附上 `YourApp.zip`。已经装好的每一份 app 都会提示更新，显示下载进度，核对之后替换并重新启动。

## 为什么要再做一个更新库

大多数 macOS 自动更新库默认你的 app 用付费的 Developer ID 签名。很多小工具不是：用 `swift build` 编译、`codesign -s -` 做 ad-hoc 签名，再把 zip 放到 GitHub Releases。这类 app 往往只能自己写更新逻辑，下载时跟着跳转走，什么都不核对。

GitHubReleaseUpdater 用 **GitHub 给每个 release 附件公布的 sha256 digest** 作为信任依据，所以 ad-hoc 签名的 app 也能安全地自我更新。如果你的 app 有 Developer ID 签名，更新包还必须满足已安装 app 的 designated requirement（同一个团队，由 Security 框架做密码学校验）。

和其他方案的比较见[英文说明](README.md#why-another-updater)。

## 功能

- **安全下载**：只走 HTTPS，每次跳转都必须留在 `github.com` / `*.githubusercontent.com`，文件必须和 release 附件的 sha256 `digest` 一致。
- **安全解压**：zip 里不能有 `..` 或绝对路径；`.app` 和可执行文件不能是符号链接；`.app` 里的符号链接不能指到外面。
- **对的 app、对的版本**：bundle id 必须相同，`CFBundleShortVersionString` 必须等于 tag 的版本，代码签名必须有效（严格模式、所有架构、内嵌代码）。Developer ID 的 app 还要满足 designated requirement。
- **能在这台 Mac 上跑**：新版的 `LSMinimumSystemVersion` 高于用户的 macOS，或可执行文件没有这颗 CPU 的架构（Rosetta 也算），就不装，因为替换后没有旧版可退。
- **原子替换**：所有动作都在 app 旁边的临时目录里做，解压时不带隔离标记，全部检查通过才替换。替换前任何一步失败，已安装的 app 都不会动。
- **挑对 release**：跳过草稿、预发布、别的产品的 tag、没有你这个附件的 release；最多读 1,000 个 release（10 页、每页 100）。
- **不抢焦点**：后台检查到新版本时，只在菜单栏图标加一个小圆点、把菜单项改成「更新到 1.2.0…」，并发一条通知。用户点了才弹确认框。
- **进度与提示**：菜单里显示「正在下载更新… 42%」，重启后提示「已更新到 1.2.0」。
- **`updater-doctor`**：在用户遇到坏掉的 release 之前，先帮你检查。
- 内置英文、简体中文和巴西葡萄牙语界面文字，每一句都可以替换。

## 安装

Swift Package Manager：

```swift
.package(url: "https://github.com/m40Jc001/GitHubReleaseUpdater.git", from: "0.3.0")
```

target 依赖选 `GitHubReleaseUpdaterUI`（现成的菜单项、对话框、通知），或者只要 `GitHubReleaseUpdater`（核心 API，没有界面）。Xcode：*File › Add Package Dependencies…* 粘贴上面的网址。

各版本的改动见 [CHANGELOG.md](CHANGELOG.md)。

## 快速开始

![示例 app 的更新流程：菜单项、确认对话框、重启后的新版本](docs/images/update-flow.png)

*截图来自 [`Examples/MenuBarDemo`](Examples/MenuBarDemo)，检查到本仓库的 `demo-v1.0.1` release，最后一张是 1.0.1 版的菜单。界面文字可以换成 `.simplifiedChinese`。*

### 1. 加上更新菜单

```swift
import GitHubReleaseUpdater
import GitHubReleaseUpdaterUI

updates = UpdateController(configuration: UpdaterConfiguration(repository: "you/YourApp"),
                           strings: .simplifiedChinese)
updates.statusItem = statusItem            // 可选：有新版本时图标加小圆点
updates.makeMenuItems().forEach(menu.addItem)
updates.start()
```

`UpdateController` 要用属性保存起来，不然会被释放，什么都不会发生。

### 2. 发布 release

```sh
ditto -c -k --keepParent YourApp.app YourApp.zip
gh release create v1.2.0 YourApp.zip --notes "更新内容"
```

只有这几条规范：

| 规范 | 默认值 | 怎么改 |
|---|---|---|
| tag 是前缀加版本号 | `v1.2.0`（也接受 `v1.2`、`v1.2.0-beta.1`） | `tagPrefix: ""` 用 `1.2.0`；一个仓库放多个 app 时用 `tagPrefix: "myapp-v"` |
| 附件文件名 | `<CFBundleExecutable>.zip`，通常就是 `<App 名>.zip` | `assetName: "Whatever.zip"`；文件名每版都不同时用 `{version}` 或 `{tag}`：`"YourApp-{version}.zip"` 对应 `YourApp-1.2.0.zip` |
| zip 里恰好一个 `.app` | 放在最外层，或一层文件夹里 | — |
| bundle id 和已安装的 app 相同 | 必须 | — |
| `CFBundleShortVersionString` 等于 tag 的版本 | 必须，预发布版也要带上 `-beta.1` | — |
| 正式发布，不是草稿或预发布 | 必须 | `includePrereleases: true` |

sha256 `digest` 是 GitHub 上传附件时自动生成的，你什么都不用做。2025 年 6 月以前上传的附件没有 digest，要重新上传到新的 release。GitHub Actions 发布范本见 [`Templates/release.yml`](Templates/release.yml)。

### 3. 用 `updater-doctor` 检查 release

下载预编译的 universal 二进制（Apple 芯片和 Intel 都能跑，macOS 12+）：

```sh
curl -fsSL https://github.com/m40Jc001/GitHubReleaseUpdater/releases/latest/download/updater-doctor-macos-universal.tar.gz | tar xz
./updater-doctor --repo you/YourApp --asset YourApp.zip --bundle-id com.you.YourApp --download
```

这个二进制没有经过公证。像上面这样用 `curl` 下载可以直接运行；如果是用浏览器下载的，先执行 `xattr -d com.apple.quarantine updater-doctor` 去掉隔离标记。在本仓库的 clone 里，也可以用 `swift run updater-doctor --repo you/YourApp --asset YourApp.zip --bundle-id com.you.YourApp --download`。

最常见的错误是 tag 改了版本号、`CFBundleShortVersionString` 却忘了改，这会让每个用户的更新都失败。doctor 会直接指出来。

## 常见问题

**更新后用户要重新授权吗？** ad-hoc 签名的 app 可能要。macOS 把辅助功能、屏幕录制、麦克风这些权限绑在代码签名上，而 ad-hoc 签名每次编译都会变，所以更新后系统可能会再问一次。有 Developer ID 签名的 app 不受影响。

**能用在 SwiftUI 吗？** 可以。在 `NSApplicationDelegateAdaptor` 里建一次 `UpdateController`，调用 `start()`，再用 `Button("检查更新…") { updates.checkForUpdates() }`。想在自己的界面显示状态，设 `updates.onStateChange` 或读 `updates.state`。完整写法见 [`Examples/SwiftUIDemo`](Examples/SwiftUIDemo)。

**有 Developer ID 签名的 app 能用吗？** 能。更新包必须满足已安装 app 的 designated requirement，实际上就是同一个团队、同一种证书。在 ad-hoc 签名里手填一个 Team ID 是过不了的。

**什么时候该用 Sparkle？** 需要增量更新、DMG 或 PKG 安装包、多个发布渠道，或者更新不放在 GitHub 上时。

## 安全模型

替换已安装的 app 之前会核对：

1. 附件网址和每一次跳转都是 `github.com` 或 `*.githubusercontent.com` 上的 HTTPS。
2. 下载文件的 sha256 等于 GitHub API 给这个附件的 `digest`。没有 digest 的 release 会直接报错，不会悄悄跳过、改装旧版。
3. zip 条目没有绝对路径或 `..`；解压后 app 和可执行文件不是符号链接、都在临时目录里，app 里也没有指到外面的符号链接。
4. bundle id 和版本号相符，代码签名有效。有 Developer ID 签名的 app，更新包还要通过 `SecStaticCodeCheckValidity` 检查已安装 app 的 designated requirement，伪造的 Team ID 字段会被拒绝。
5. 更新包能在这台 Mac 上跑：`LSMinimumSystemVersion` 不高于目前的 macOS，可执行文件有这颗 CPU 的架构。

读取 release 列表之前，还会核对仓库是不是第一次检查更新时的那一个。第一次检查会把仓库在 GitHub 的数字 ID 存进 app 的 `UserDefaults`（`GitHubReleaseUpdater.repositoryID.<owner/name>`）；之后如果 `owner/name` 指向 ID 不同的仓库，例如作者改名或删号后被别人注册了同名仓库，检查会直接报错。仓库改名不会改变 ID，更新会跟着 GitHub 的跳转继续。每次检查多一个 API 请求，不需要任何设置。

防不住的情况：对 ad-hoc 签名的 app，能控制你 GitHub 帐号（或有发布权限的 token）的人，可以发一个 digest 正确的恶意 release。这和用户第一次从 GitHub 下载你的 app 时信任的对象是一样的。Developer ID 的 app 还有 designated requirement 这一关，攻击者还得拿到你的签名证书。请给帐号开两步验证，并限制能发布 release 的 token。

仓库 ID 核对是「首次使用即信任」：如果某份已安装的 app 第一次检查更新之前名字就已经被抢走，或 app 的偏好设置被删掉后重新记录，这一关就挡不住。仓库转移后 ID 不变，所以接手的人可以发布更新。

限制：

- 替换前不会试跑新版，也没有自动回滚。如果某个 release 一启动就崩溃，请再发一个修好的版本；旧版不会保留。
- 解压用的是 `ditto`，上面没检查到的文件权限和扩展属性会照 zip 里的原样保留。

不支持：沙盒 app（不能替换自己的 bundle），以及装在用户没有写入权限位置的 app。从「下载」文件夹直接运行（App Translocation）时，会提示用户先把 app 移到「应用程序」文件夹。

## 搭配 AI 编程助手

仓库里有 [`llms.txt`](llms.txt)，用精简的方式写了 API 和 release 规范，给 Claude、ChatGPT、Copilot、Cursor 这类工具读。可以直接这样告诉你的助手：

> 用 https://github.com/m40Jc001/GitHubReleaseUpdater 帮我的 macOS app 加上自动更新，先读它的 llms.txt。

## 示例

[`Examples/MenuBarDemo`](Examples/MenuBarDemo) 是一个完整的菜单栏 app。`./build-app.sh 1.0.0` 会编出 ad-hoc 签名的 `MenuBarDemo.app` 和 release 用的 zip。

[`Examples/SwiftUIDemo`](Examples/SwiftUIDemo) 是普通窗口的 SwiftUI 版：`UpdateController` 放在 `NSApplicationDelegateAdaptor` 里，「Check for Updates…」在 app 菜单中，再用一个小小的 `ObservableObject` 把更新状态和自动检查开关显示在界面上。

## 谁在用

- [GUI4OCRMyPDF](https://github.com/pddd/GUI4OCRMyPDF)：OCRmyPDF 的 SwiftUI 图形界面（自动更新由 [@eduardomozart](https://github.com/eduardomozart) 接入）

你的 app 也用了 GitHubReleaseUpdater？欢迎发 PR 加到这里。

## 参与贡献

欢迎提 issue 和 PR。提交前请先跑 `swift test`，详见 [CONTRIBUTING.md](CONTRIBUTING.md)。使用上的问题或想分享你接入的 app，请到 [Discussions](https://github.com/m40Jc001/GitHubReleaseUpdater/discussions)。安全问题请走[私下报告](https://github.com/m40Jc001/GitHubReleaseUpdater/security/advisories/new)。

如果这个库帮你省下了自己写更新器的时间，点个 ⭐ 能让更多人找到它。

## 授权

MIT，见 [LICENSE](LICENSE)。

这是独立的开源项目，与 GitHub, Inc. 或 Apple Inc. 没有关联，也没有得到它们的背书；GitHub、macOS、Mac App Store 是各自所有者的商标。

如果这个库帮你省下了自己写更新逻辑的时间，点个 ⭐ 能让更多人找到它。
