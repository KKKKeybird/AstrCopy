<img src="docs/images/icon.png" width="112" alt="AstrCopy">

# AstrCopy

简体中文 · [English guide](#english)

在 Finder 里选中文件，右键打开 **服务 → AstrCopy…**，把目标文件夹拖到窗口上方，点「开始复制」。大文件中断后能复用已写好的部分，完成后可在应用内复查目标或导出 SHA-256 清单。

**1.0.0 正式版** · macOS 14+ · SwiftUI 与 AppKit · 中文界面 · [MIT](LICENSE)

[下载正式版](https://github.com/KKKKeybird/AstrCopy/releases/tag/v1.0.0) · [变更记录](CHANGELOG.md) · [反馈问题](https://github.com/KKKKeybird/AstrCopy/issues)

> 支持 Apple Silicon 和 Intel。安装包使用临时签名，未经 Apple 公证。如果 macOS 提示无法验证开发者，请看[首次打开](#首次打开)。也可以用 Homebrew 在本机编译，无需付费开发者账号。

默认复制，遇到同名会询问。移动默认严格校验，整批复制成功后需要再次确认，确认清理将永久移除来源。覆盖默认保留旧版。重要资料请保留独立备份，首次试用移动请使用有副本的普通文件。

<p>
  <img src="docs/images/prepare.png" alt="任务准备窗口，展示文件清单、目标目录、同名策略与校验设置" width="49%">
  <img src="docs/images/progress.png" alt="深色传输窗口，展示复制进度、校验进度、复用量与吞吐量" width="49%">
</p>

*界面用原生视图和示例数据渲染，传输速度仅作演示。*

## 安装

选择一种方式即可。已有可用版本的用户无需更换渠道。

**直接下载**　打开[正式版 DMG](https://github.com/KKKKeybird/AstrCopy/releases/download/v1.0.0/AstrCopy-1.0.0-universal-adhoc.dmg)，将 AstrCopy 拖入「应用程序」。发布页提供 [SHA256SUMS](https://github.com/KKKKeybird/AstrCopy/releases/download/v1.0.0/SHA256SUMS) 供核对。

**Homebrew 安装包**　使用预编译的通用版本，无需安装 Xcode。

```sh
brew install --cask KKKKeybird/tap/astrcopy
```

**Homebrew 源码版**　需要能运行 Xcode 26 或更高版本的 Mac。Homebrew 下载对应正式版源码，核对 SHA-256，使用本机架构编译。第二条命令启动应用。

```sh
brew install --formula KKKKeybird/tap/astrcopy-source
astrcopy-source
```

用 `astrcopy-source --reveal` 在 Finder 中定位应用，再将它拖到程序坞。应用由 Homebrew 管理，请勿复制一份到「应用程序」。两个渠道的[升级与切换方法](docs/install.md#升级与切换)不同。

### 首次打开

从「应用程序」启动安装包版，源码版运行 `astrcopy-source`。若提示无法验证开发者或无法检查恶意软件，请先核对下载来源。**仅在确认可信且文件完整时**，到「系统设置 → 隐私与安全性」找到 AstrCopy，选择「仍要打开」并确认。若提示已损坏或会损害电脑，请停止安装。[完整指引](docs/install.md) · [Apple 说明](https://support.apple.com/zh-cn/102445)

## 开始使用

启动一次 AstrCopy。可以在 Finder 中右键选中项，从「服务」进入，或直接打开应用。菜单未出现时，在系统设置的「键盘 → 键盘快捷键 → 服务」中检查 AstrCopy。也可以直接拖文件到窗口。

1. **添加来源。** 「来源」一行或文件清单都可以接收多个文件和文件夹。点击「移出」只修改本次清单。
2. **选择目标。** 直接把一个文件夹拖到「目标」一行，可再次拖入更换。也可以浏览或选最近位置。选择目标不会开始传输。
3. **确认参数。** 选择复制或移动，再选同名策略。更多选项提供限速、保留修改时间、防止空闲睡眠和全部成功后关窗。
4. **开始传输。** 点击按钮或按 ⌘↩。独立任务可以并行。关窗后任务继续，退出应用后再次打开可以手动恢复。
5. **检查结果。** 复制进度和校验进度分开显示。点击计数查看失败或跳过项。右键结果行可定位文件或复制 SHA-256。完成后可以在「历史」中重新打开结果。

## 设置与 Finder

点工具栏的齿轮，或按 **⌘,** 打开设置。也可以通过菜单栏摘要中的齿轮进入。

- **通用** 调整并发上限、关窗后的程序坞图标、进度标记和成功提示音。
- **传输** 分别设置复制与移动的默认校验方式，选择限速、同名策略和文件属性。已添加来源的任务保留原来的参数。
- **Finder** 提供系统设置入口和刷新服务列表按钮。右键入口由 macOS「服务」提供。需要启用时，前往「系统设置 → 键盘 → 键盘快捷键 → 服务 → 文件和文件夹」，勾选「AstrCopy…」。
- **记录** 管理最近的目标文件夹和本机历史。**关于** 提供版本信息、更新和问题反馈入口。

<p>
  <img src="docs/images/settings-arrow.left.arrow.right.png" width="47%" alt="默认传输及属性设置">
  <img src="docs/images/settings-folder.png" width="47%" alt="Finder 服务设置">
</p>

## 菜单栏与后台传输

点击 Mac 屏幕顶部的双文档图标，查看每项任务的综合进度、速度、阶段和最近完成记录。也可在应用前台按 ⇧⌘T 打开摘要。标准和严格模式的百分比包含复制与校验，其他模式按复制进度计算。

<img src="docs/images/menu.png" width="352" alt="菜单栏摘要中有一个正在传输和一个暂停的任务，以及最近完成的文件">

- 点任务名回到详情，点右侧按钮暂停或继续。遇到同名、失败或待确认移动时，图标会提示处理。
- 点红色关闭按钮或按 ⌘W 后，默认隐藏主窗口和 Dock 图标，菜单栏图标保留。传输继续。点击「任务中心」或从 Finder 再次调用服务即可回到主窗口。
- 如需结束后台进程，在摘要中点「退出」，或在主窗口按 ⌘Q。重新打开后，未完成的传输等待手动继续。

## 任务中心

- 左栏显示草稿、传输进度、速度、等待原因及历史。点选切换任务，右键暂停、继续或让排队任务优先执行。点左上角的「…」可全部暂停或继续。按 ⌃⌘S 收起或展开侧栏。
- 在「设置 → 通用」中可选择同时运行 1–4 个任务，默认 2 个。调低上限不会打断已有任务。目标目录重叠、读写路径交叉、写入同一网络共享时会排队。并发单位是任务，每个任务内部按顺序处理文件。
- 主窗口打开时还可以右键 Dock 中的应用图标查看任务状态并跳转。
- **⌘N** 新建空白任务。选中任务后按 **⌘D** 或右键选「按原设置新建」，可复用来源、目标、操作、校验和同名参数。会重新检查目标，兼容写入需再次确认，草稿不会自行启动。历史中的「重新扫描」会另建复制草稿并恢复同名询问。
- 在历史中搜索来源或目标，右键选择「文件日志…」，或在任务详情中点「文件日志…」。可按操作、结果、路径和原因组合筛选，查看新增、覆盖、保留两份、跳过、忽略和失败的文件。点击数字可切换操作筛选。旧记录缺少的操作会标为「旧版未记录」。

<img src="docs/images/log.png" alt="逐文件操作、结果与原因" width="620">

## 移动与覆盖

<p>
  <img src="docs/images/move.png" alt="移动与条件覆盖" width="49%">
  <img src="docs/images/conflict.png" alt="同名冲突的大小与时间比较" width="49%">
</p>

**移动分两步。** 点「开始移动」会先复制，校验按所选方式执行，默认严格。有失败或跳过时整批保留来源。全部成功后可稍后从历史处理，或在「确认移动…」中选择保留来源。清理时需要其他任务先结束或暂停。

**确认永久移除会绕过废纸篓。** 确认后会核对清单、文件身份、大小、修改时间与重要扩展属性。严格模式还会重读两端，标准模式会按已记录的摘要复查目标。**选择不校验或仅校验大小时，不再比对文件内容，无法发现等长损坏。**整批核对通过后逐项检查身份和变化记录，再移除来源文件，仅删除已空的来源目录。清理中断后可能只有部分来源已移除，应用不会自动续删。请查看明细并检查两端。文件系统无法保证跨卷清理的原子性，操作期间请关闭可能同时改写这些目录的应用。移动不适用于需要保留完整权限或所有元数据的场景。

**同名处理。** 可以询问、跳过、保留两份、覆盖，或仅在来源更新、来源更大、大小不同时覆盖。冲突时可比较修改时间和大小，将决定用于本轮其余同类冲突。选择覆盖类策略时同名文件夹合并，其他策略可单独勾选合并。合并保留目标内其他文件及原有目录属性。

**覆盖仅适用于支持原子交换的卷和普通单链接文件。** 新文件写入并完成所选检查后才与原目标交换。默认在同目录保留带「旧版」标记的副本，关闭备份后旧文件将被移除。交换或备份失败时请检查任务明细和隐藏残片，不要手动批量清理。兼容写入不允许覆盖。

## 复制与校验

复制与移动都可以选择下列四档。所有模式都会检查读写错误、记录断点和确认文件身份。即使选择不校验，续传前也要核对已写分块，避免复用损坏的残片。

点「更多选项」整行展开文件属性。修改日期和扩展属性默认开启。POSIX 权限默认关闭，开启后只复制用户、组、其他人的读写执行位。原所有者、特殊权限位、ACL 和创建时间不在复制范围内。关闭扩展属性后不复制普通标签等元数据，仍保留资源分支和隔离标记。

| 场景 | 行为 |
|---|---|
| APFS 等支持排他改名的目标 | 在目标目录新建随机隐藏的 `.part` 文件。完成所选检查后才以正式名称提交。另一程序抢先创建同名文件时不会覆盖它 |
| 不支持排他改名的目标 | 例如部分 SMB 共享和 exFAT 盘。需要逐次勾选「允许本次使用兼容写入」。只独占新建和追加，**文件会在完成前以正式名称可见**，中途结束时应按任务清单检查 |
| 不校验 | 不另行回读内容，只执行写入与提交的必要检查 |
| 仅校验大小 | 提交后再核对来源、清单和目标的文件长度，不生成内容摘要 |
| 标准校验 | 每 8 MiB 记录一次 SHA-256，写完回读目标并比较。重启后先检查任务、设备和残片，复用通过检查的数据 |
| 严格校验 | 再读取源文件核对。适合重要迁移。源在 NAS 上时会产生额外网络读取 |
| 来源或设备变化 | 检查可用的卷、共享与文件身份、长度和时间。证据不足时停止，不会按同名磁盘猜测 |
| 文件系统差异 | 保留隐藏项和空目录。属性取决于任务选项和目标卷的支持情况 |

传输前应停止写入正在复制的文件。标准模式只能证明目标匹配各块被读取时的数据，不提供目录或文件快照。校验回读可能经过缓存，不能保证突然断电后所有设备都已持久写入。兼容模式不修补已变化的可见字节。

本版不跟随符号链接，不复制活动资料库、应用包、特殊文件和嵌套挂载点。普通文件按内容复制，不保留硬链接关系和稀疏布局。特殊项目请检查失败明细。不要用它迁移系统、可执行程序或依赖这些属性的完整工作环境。

## iCloud 云盘与其他云盘

<img src="docs/images/cloud.png" width="580" alt="任务草稿标记仅在云端的文件和云盘目标">

- **选择时** 只预估本地可读的目录。预览线程会请求系统禁止自动下载，遇到仅有占位信息的目录会延后统计。缺少完整清单时不显示估算总大小。
- **开始后** 由系统按需载入云盘目录。在决定同名处理方式后，才会为需要复制的文件请求下载。iCloud 报告尚未下载或本地版本过期时会显示等待状态。下载失败、版本冲突或等待约两分钟仍未就绪时，任务会暂停。在 Finder 中确认下载或处理冲突后再点「继续」。如果下载改变了文件身份或修改时间，请核对后重新扫描。
- **复制到云盘** 时，可用空间是本机磁盘容量。复制和校验完成只表示本机阶段完成，不保证云端已上传，也不检查云端剩余配额。
- **移动** 需要额外小心。清理前，如果系统明确报告 iCloud 目标仍在上传、上传失败或存在冲突，AstrCopy 会停止清理，保留待确认状态。云盘来源的删除可能同步至其他设备。无法读取同步状态时，请在 Finder 或云盘客户端确认后再移除来源。重要资料建议先复制并保留独立备份。

支持范围包括系统标记的占位文件、iCloud 及常见的 `~/Library/CloudStorage` 目录。第三方云盘由其 File Provider 或客户端负责下载和同步，等待系统文件访问返回时，暂停可能有延迟。未接入服务商账号或云端 API，不支持云端直传、远端哈希核验或自动释放下载。

参考 Apple [占位文件技术说明](https://developer.apple.com/documentation/technotes/tn3150-getting-ready-for-data-less-files)和 [iCloud 云盘文件操作](https://support.apple.com/zh-cn/guide/mac-help/mchl1a02d711/mac)。

## 断线、暂停与清理

- NAS 由 Finder 挂载。部分网络错误由系统先处理，系统调用返回前，暂停可能需要等待。应用识别到断线后会有限次退避重试。可以在 Finder 重新挂载并点「继续」。网络目标缺少稳定卷标识时，暂停后用「重新定位 → 确认原目标文件夹…」重新选择原目录。
- 如果挂载目录由 `照片` 变为 `照片-1`，暂停后点「重新定位」。来源请选择原来包含所选项目的上级文件夹，目标请选择原目标文件夹。两端都可以重新定位，应用会核对设备及文件身份。不能仅凭同名接着写。
- 已经提交的文件保留。剩余空间或配额不足时腾出空间再继续。目录被修改或更换时，应核实差异后单独新建任务。
- **暂停与继续** 保留断点，按「继续」恢复同一任务。**取消任务** 可在传输中直接点击，确认后会停止传输，并按选择保留或清理本任务的隐藏残片。兼容写入留下的可见文件不会自动删除。已有完整扫描清单的取消任务会保留日志，尚未记录完成结果的文件列为「忽略」。取消后不能从原任务继续。
- 进入永久移除来源阶段后，可用「停止清理」阻止后续移除，无法撤回已经完成的操作。
- 历史与任务数据库在 `~/Library/Application Support/SafeCopy/Tasks`。完成历史通常保留最近 20 条，正在查看、待确认移动或清理中断的任务例外。最近目标另存为本机偏好。两者均可从菜单清空。应用没有账号、遥测或自建云端。

## 完成后的复查

使用标准或严格校验时，在完成窗口或「历史」里点「复查目标…」。应用按本次保存的整文件 SHA-256 重新读取目标，即使来源已离线也能复查。它只检查本次已校验文件的数据内容，跳过项、额外文件和元数据不在范围内。复查不会更改目标或原始报告。最多显示前 100 项异常。

在「文件日志 → 导出」选择全部结果或当前筛选的 JSON。标准和严格校验还支持 SHA-256 清单。JSON 包含完整路径、文件状态和错误，分享前先检查隐私。校验清单只包含已校验文件，使用相对路径。在目标文件夹中执行以下命令即可核对。

```sh
shasum -a 256 -c "/path/to/AstrCopy.sha256"
```

导出时请选择本地支持排他改名的目录和新文件名。文件名含换行、回车或反斜杠时请用 JSON。

## 从源码构建

在 macOS 上准备 Swift 6.2 或更高版本、带 macOS 26 或更新 SDK 的 Xcode 和 Python 3。应用仅依赖系统框架与 SQLite。编译缓存和测试数据放在 `/private/tmp`。

```sh
scripts/check.sh
scripts/build.sh
scripts/package.sh --local
```

构建脚本末行会打印应用位置。默认构建 Apple Silicon 与 Intel 通用程序。若只需要当前机器架构，运行 `UNIVERSAL=0 scripts/build.sh`。带 `adhoc` 的包使用临时签名，未经 Apple 公证。

[验证记录与实机清单](docs/validation.md) · [发布流程](docs/release.md) · [开发路线](docs/roadmap.md) · [选型调研](docs/research.md)

## English

AstrCopy copies files on macOS 14 or later. If a transfer stops, it checks existing chunks before reusing them. After a verified copy you can disconnect the source and check the destination again against the saved SHA-256 hashes.

[Download for Apple Silicon and Intel](https://github.com/KKKKeybird/AstrCopy/releases/latest) · [Report a problem](https://github.com/KKKKeybird/AstrCopy/issues) · [MIT license](LICENSE)

The interface is in Simplified Chinese. The universal build is ad hoc signed and has no Apple notarization. Check the release source and SHA256SUMS before opening it. You can also install the prebuilt app with `brew install --cask KKKKeybird/tap/astrcopy` or build locally with Xcode 26 or later using `brew install --formula KKKKeybird/tap/astrcopy-source`.

### Try a resumable copy

1. Launch AstrCopy once. Select a test file in Finder and choose **Services → AstrCopy…** or drag the file into the app.
2. Drop a folder onto **目标** (destination). Choose **复制** (copy) and **标准校验** (standard verification). Press ⌘↩.
3. Choose **暂停** (pause), then **继续** (resume). After quitting and reopening, resume manually. Cancelling ends the task.
4. Open **历史** (history) and choose **复查目标…** to recheck verified files. To check an exported manifest independently, run `shasum -a 256 -c "/path/to/AstrCopy.sha256"` from the destination folder.

![Copy and verification progress with sample data](docs/images/progress.png)

Standard mode reads back the destination. Strict mode also rereads the source. Keep source files unchanged during transfer. On some SMB shares and exFAT disks, compatibility mode exposes unfinished files under their final names. For cloud folders, verification covers the local copy only.

**Moving files can permanently delete the originals.** Cleanup requires a separate confirmation and bypasses the Trash. Keep an independent backup. Use ordinary files for testing. App bundles, symlinks and live libraries are outside the supported scope.

[Back to the Chinese guide](#astrcopy)
