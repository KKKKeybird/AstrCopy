# 安装与首次打开

AstrCopy 支持 macOS 14 及以上版本、Apple Silicon 和 Intel。使用和编译都不要求付费 Apple 开发者账号。选一个渠道即可。各版本使用相同的 Finder 服务和任务目录，同时运行可能导致服务打开错误的副本。

| 希望怎样安装 | 选择 |
| --- | --- |
| 下载后拖入「应用程序」 | [GitHub 正式版](https://github.com/KKKKeybird/AstrCopy/releases/latest)的通用 DMG |
| 交给 Homebrew 安装和升级 | `brew install --cask KKKKeybird/tap/astrcopy` |
| 已有 Xcode，希望在本机编译 | `brew install --formula KKKKeybird/tap/astrcopy-source` |

Homebrew 可能先询问是否信任第三方软件源。检查仓库为 [KKKKeybird/homebrew-tap](https://github.com/KKKKeybird/homebrew-tap)，确认信任后再安装。可以先查看[安装包配方](https://github.com/KKKKeybird/homebrew-tap/blob/main/Casks/astrcopy.rb)或[源码配方](https://github.com/KKKKeybird/homebrew-tap/blob/main/Formula/astrcopy-source.rb)。

## 检查下载

Homebrew 会核对所选版本的 SHA-256。手动下载时，请在发布页选择同一版本的 DMG 和 `SHA256SUMS`。例如在「下载」文件夹核对 1.0.0 的 DMG，可以在终端运行

```sh
shasum -a 256 "$HOME/Downloads/AstrCopy-1.0.0-universal-adhoc.dmg"
```

将结果与 [1.0.0 校验清单](https://github.com/KKKKeybird/AstrCopy/releases/download/v1.0.0/SHA256SUMS) 中 **.dmg** 对应行逐字对照。摘要不同请停止安装。摘要相同说明文件与发布清单一致，无法独立验证发布者身份。

## 首次打开

1. **安装包版**　使用 DMG 时，把应用拖到「应用程序」再推出磁盘映像。从安装目录打开 AstrCopy。**源码版**　用下方的启动命令。
2. 本版使用临时签名，未经 Apple 公证。若系统仅提示无法验证开发者或无法检查恶意软件，先确认文件来自本项目、下载完整且你信任它。之后可在尝试启动后进入「系统设置 → 隐私与安全性」，找到 **AstrCopy** 的提示，选择「仍要打开」并确认。受管理的 Mac 可能不允许此操作。
3. 若系统提示已损坏、含恶意软件或会损害电脑，停止安装，重新核对来源和摘要。不要关闭系统安全保护。参见 [Apple 的说明](https://support.apple.com/zh-cn/102445)。
4. 应用启动后，在 Finder 选中文件，右键选「服务 → AstrCopy…」。菜单缺失时按 ⌘,，在「Finder」页点「刷新服务列表」，并检查「系统设置 → 键盘 → 键盘快捷键 → 服务 → 文件和文件夹」。

## 使用源码版

安装完整的 Xcode 26 或更高版本，并先打开一次完成组件安装。如果系统无法运行所需版本的 Xcode，请选用预编译包。源码配方按正式版标签下载源码，只编译当前架构，使用本机临时签名。首次构建需要一些时间。

1.0.0 的源码配方还包含一处 Swift 6.3 编译兼容补丁，修正「同时运行」选择器的绑定方式。它保留 1–4 的任务上限和原有设置，应用内「关于」页显示源码版升级命令。原始 DMG 和 ZIP 保持不变。

```sh
brew install --formula KKKKeybird/tap/astrcopy-source
astrcopy-source
```

运行 `astrcopy-source --version` 查看版本，运行 `astrcopy-source --reveal` 在 Finder 中定位应用。可将应用拖到程序坞。请让 Homebrew 保管应用本体，手动复制的副本不会跟着升级。如果升级后程序坞图标失效，请重新定位并添加。

## 升级与切换

等传输结束或暂停，使用菜单栏的「退出」或 ⌘Q 完全退出。只关闭窗口时传输仍会继续。通过 Homebrew 安装的用户先运行 `brew update`，再按原来的渠道升级。

| 渠道 | 升级 | 切换前卸载 |
| --- | --- | --- |
| 安装包版 | `brew upgrade --cask KKKKeybird/tap/astrcopy` | `brew uninstall --cask KKKKeybird/tap/astrcopy` |
| 源码版 | `brew upgrade --formula KKKKeybird/tap/astrcopy-source` | `brew uninstall --formula KKKKeybird/tap/astrcopy-source` |
| 手动安装的 DMG | 拖入新版替换应用 | 只移走安装的 AstrCopy.app |

**只有切换渠道时才需要先移除旧版。** 想保留历史和断点时，请保留 `~/Library/Application Support/SafeCopy/Tasks` 和传输目标内的隐藏分片。切换后启动新版本一次，检查 Finder 服务和未完成的任务。升级后系统可能再次询问权限。

[返回使用手册](../README.md) · [报告问题](https://github.com/KKKKeybird/AstrCopy/issues)
