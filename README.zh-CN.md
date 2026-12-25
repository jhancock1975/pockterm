<div align="center">

<img src="pockterm/Assets.xcassets/AppIcon.appiconset/icon-1024.png" width="120" alt="Pockterm 图标">

# Pockterm

**适用于 iPhone / iPad 的后量子 SSH 与 SFTP 客户端。原生、免费、开源，无需账号，没有任何追踪。**

[English](README.md) | 简体中文

[![在 App Store 下载](https://img.shields.io/badge/%E4%B8%8B%E8%BD%BD-App%20Store-0D96F6?logo=apple&logoColor=white)](https://apps.apple.com/cn/app/pockterm/id6789968094)
[![许可证：Apache 2.0](https://img.shields.io/badge/%E8%AE%B8%E5%8F%AF%E8%AF%81-Apache%202.0-blue)](LICENSE)

</div>

---

做 Pockterm 是因为当时没有一个免费的 iPhone 终端能满足我的需求。全屏的终端程序，比如 `vim`、`htop`、`tmux`，以及任何画 TUI 界面的程序，在这里都能正常显示，而不是变成一堆乱码。

## 为量子计算机时代准备好的 SSH

别人今天就可以录下你的加密流量，先存着，等足够强大的量子计算机出现后再解密。这就是“先收集，后解密”，经典的密钥交换对此无能为力。**Pockterm 可以应对，就在你口袋里的手机上，而且免费。**

| | 功能 | 版本 |
|---|---|---|
| 🔐 **会话** | 混合的 **ML-KEM-768 + X25519** 密钥交换（`mlkem768x25519-sha256`），OpenSSH 10 的默认算法。攻击者必须同时攻破两者。 | 1.18 |
| 🗝️ **登录** | **ML-DSA-44 + Ed25519** 密钥（`ssh-mldsa44-ed25519`），可在手机上生成，也可从 `ssh-keygen` 导入。 | 1.19 |
| 🛡️ **看得见** | 每个会话都有盾牌图标：绿色为后量子，灰色为经典算法，点一下可查看具体算法。 | 1.18 |
| ⛔ **不妥协** | 为主机开启“要求后量子”，Pockterm 就会拒绝以其他方式连接。 | 1.18 |

不需要任何设置。服务器运行 OpenSSH 10 的话，连上就能看到绿色盾牌；服务器太旧时会回退到经典密钥交换，并显示灰色盾牌。

<sub>说明：后量子密钥交换需要 iOS 26，服务器需要 OpenSSH 9.9 或更高版本。后量子登录密钥需要 OpenSSH 10.6。历次更新见 [CHANGELOG.md](CHANGELOG.md)（英文）。</sub>

## 功能

**连接**
- SSH 支持密码登录，或 Ed25519 / RSA 密钥登录
- 后量子密钥交换（ML-KEM-768 + X25519），适用于 OpenSSH 9.9 及以上的服务器；盾牌图标显示每个会话的加密方式，每台主机可单独开启“要求后量子”
- 主机密钥校验：服务器的密钥一旦变化就会提醒你
- 同时开多个会话；把一个最小化后，可以从标签栏切回来
- 可设置 keep-alive，空闲的会话也不会断
- mosh：给主机打开"使用 Mosh"后，在 Wi-Fi 和蜂窝网络之间切换、手机锁屏休眠，会话都不会断。Pockterm 会通过 SSH 帮你启动 mosh-server，服务器上只需要装好 mosh。mosh 是 GPLv3 协议，所以这里的协议是用 Swift 从头独立实现的
- SSH 断线后会自动重连；如果之前在 tmux 里，会回到同一个 tmux 会话

**大屏**
- 接上 VITURE、XREAL 这类视频眼镜，或者显示器、电视，终端会全屏显示在外接屏上
- 手机保留键盘和快捷键栏，原来显示终端的地方会显示当前会话的文件
- 外接屏有单独的字号设置、粘贴按钮，可以用 PgUp/PgDn 翻看回滚历史
- 手机还可以当触控板，控制外接屏上的鼠标指针；tmux、htop、vim 这类支持鼠标的程序可以直接点击

**传输**
- 任何已保存的主机都可以直接打开完整的 SFTP 文件浏览器，不用额外设置
- 上传下载分块传输，大文件也不会占满内存
- 可以直接从 iCloud 云盘上传，下载的文件可以存回"文件" App

**管理**
- 主机可以分组、嵌套，组里的凭据和设置会被子项继承
- 可以从 `~/.ssh/config` 导入主机
- 可复用的命令片段
- 生成 SSH 密钥，或导入自己的密钥，保存在 iOS 钥匙串里
- Secure Enclave 密钥：私钥永远不离开手机，每次使用都要 Face ID
- 本地、远程和动态（SOCKS）端口转发

**AI 助手**（可选，默认关闭）
- 针对终端输出提问，获得命令建议
- 使用你自己的 API key，或者用 Ollama、llama.cpp 运行你自己的模型
- 中国大陆 App Store 版本不包含 AI 助手

## 隐私

没有账号。没有 Pockterm 服务器。没有数据统计，没有追踪，没有广告。

凭据和密钥保存在 iOS 钥匙串里，连接数据只留在你的设备上。唯一的网络流量是发往你自己配置的服务器（以及你主动开启 AI 助手时，你所提供密钥对应的服务商，或者你自己的模型服务器）。代码全部在这里，这些说法不需要只凭我一句话。

完整的隐私政策（英文）：[docs/privacy-policy.md](docs/privacy-policy.md)

## 系统要求

iOS 18.0 或更高版本，iPhone 或 iPad。后量子密钥交换需要 iOS 26 或更高版本；更早的系统使用经典密钥交换。

## 从源码构建

### 需要什么

- 一台装有 **Xcode 26.5 或更高版本** 的 Mac。测试目标需要 iOS 26.5 SDK，最低版本就是这么来的。
- 不需要别的。没有 CocoaPods，没有 Homebrew 依赖，也没有需要先运行的构建脚本。Xcode 会自己拉取十二个 Swift 包，版本锁定在 [`Package.resolved`](pockterm.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) 里。
- **只有** 想装到真机上时才需要 Apple 开发者账号。模拟器不需要账号，也不需要改签名。

### 在模拟器里运行

```bash
git clone https://github.com/jhancock1975/pockterm.git
cd pockterm
open pockterm.xcodeproj
```

1. 等 Xcode 拉完依赖包，第一次大约需要一分钟。
2. 在窗口顶部的目标菜单里随便选一个 iPhone 模拟器。
3. 按 **⌘R**。

第一次构建会报错：*Plugin "SwiftTermBuildInfoPlugin" from package "SwiftTerm" must be enabled before it can be used.* 这是终端模拟器 [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) 里的一个构建插件，它只是把 SwiftTerm 自己的 git 标签和提交号写进一个生成的 Swift 文件。在问题导航器里点这个错误，在弹出的对话框里点 **Trust & Enable**，然后再按一次 **⌘R**。

### 或者用命令行构建

```bash
xcodebuild build -project pockterm.xcodeproj -scheme pockterm \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -derivedDataPath build/DerivedData \
  -skipPackagePluginValidation

xcrun simctl boot 'iPhone 17'
open -a Simulator
xcrun simctl install booted build/DerivedData/Build/Products/Debug-iphonesimulator/pockterm.app
xcrun simctl launch booted John-Hancock.pockterm
```

`-skipPackagePluginValidation` 就是命令行版本的 **Trust & Enable**，无界面运行时没有别的办法跳过这个提示。模拟器名称可以换成 `xcrun simctl list devices available` 列出的任何一个。

### 连一台真正的服务器试试

模拟器和 Mac 共用网络，所以最顺手的服务器就是这台 Mac 自己。打开 **系统设置 → 通用 → 共享 → 远程登录**，然后在 Pockterm 里添加主机：`localhost`，端口 `22`，填你的 Mac 用户名和密码。在自己的 Mac 上跑 `htop`、`vim` 和 `tmux`，就能很好地测试终端。

### 装到自己的 iPhone 上

1. **Xcode → 设置 → 账户**：添加你的 Apple ID。免费账号也可以，但这样装的 App 七天后就打不开了，要重新构建。
2. 选中 **pockterm** 目标，打开 **Signing & Capabilities**：
   - **Team**：选你自己的。
   - **Bundle Identifier**：把 `John-Hancock.pockterm` 改成你自己的，比如 `com.yourname.pockterm`。原来的属于我的团队，Xcode 不会给别人签名。
3. 在 iPhone 上打开 **设置 → 隐私与安全性 → 开发者模式**，连上 Mac，选它作为目标设备。
4. 按 **⌘R**。用免费账号的话，第一次启动会被拦下，要先在 **设置 → 通用 → VPN 与设备管理** 里信任你的证书。

提交 pull request 时，请不要带上你对 Team 和 Bundle Identifier 的修改。

### 运行测试

```bash
scripts/test.sh --build   # 编译后运行单元测试（冷启动约 2 分钟）
scripts/test.sh           # 用上次的构建重新运行（几秒钟）
```

测试使用 Swift Testing。有这个脚本是因为直接跑 `xcodebuild test`，经常在测试 *跑完之后* 还要卡上十分钟。脚本能识别这种情况，并且大约一分钟就让卡住的测试失败，而不是等 iOS 十分钟的看门狗。请以它的 **退出码** 为准，而不是看输出：如果用管道接到 `tail`，失败也会显示成通过。

测试在名为 *iPhone 17* 的模拟器上运行。如果你没有这个模拟器：

```bash
TEST_DESTINATION='platform=iOS Simulator,name=iPhone 16' scripts/test.sh --build
```

## 代码结构

架构图和各目录说明见 [英文 README](README.md#how-its-put-together)。

终端模拟基于 [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm)，SSH 基于 [Citadel](https://github.com/orlandos-nl/Citadel)。

## 参与贡献

欢迎通过 [Issues](https://github.com/jhancock1975/pockterm/issues) 提交 bug 报告和 pull request，中文也可以。

- **提交 PR 前请运行 `scripts/test.sh --build`**，如果修复的问题不依赖网络就能测试，请顺便加一个测试。
- **在这里添加依赖是件大事。** 这个 App 保存着用户的服务器凭据和私钥，所以每个依赖包都必须来自经过审查的来源。请先阅读 [docs/dependency-policy.md](docs/dependency-policy.md)（英文），`scripts/routine-update` 会强制执行这条规则。
- 新的界面文字请加到 `Localizable.xcstrings` 里。如果不会翻译，保留英文就好，其他十四种语言我来处理。

## 状态

免费，并且会一直免费。仍在积极开发中，后续计划见 [docs/backlog.md](docs/backlog.md)（英文），bug 和需求请提到 [Issues](https://github.com/jhancock1975/pockterm/issues)。

## 许可证

Apache License 2.0，见 [LICENSE](LICENSE)。第三方组件及其许可证列在 [NOTICE](NOTICE) 里，全部是 Apache-2.0 或 MIT。
