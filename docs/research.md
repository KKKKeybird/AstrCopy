# SafeCopy 调研与实验记录

2026-12-26 · [开发计划](roadmap.md) · [当前实现的实测结果](validation.md)

交互上采用从 Finder 右键唤起的单任务窗口。技术调研还要回答一个问题，从 Finder 已挂载的 NAS 把大文件复制到 SSD，进程退出后，能否少读 NAS、少写 SSD，同时知道目标是否还等于当前源文件？

**结论**　建议首版用原生分块复制。对已经写好的块，本地可以验证并复用。若 SMB 未提供可信的版本证明，要确认源前缀仍然相同，就得再次验证源。界面应分别显示复用量、传输量及校验读取量。

## 0.2 的交互调整

参考 [TeraCopy 侧栏](https://support.codesector.com/en/articles/9902488-sidebar)、[同名文件处理](https://support.codesector.com/en/articles/8789948-file-replace-dialog)和[工具栏](https://support.codesector.com/en/articles/9902525-toolbar)，将运行任务与历史合并到同一侧栏，增加按时间和大小处理冲突、重新扫描。SafeCopy 的任务并发上限、交换前校验、保留旧版与移动二次确认由本项目自行设计。下文保留早期选型记录。

## Windows 版 TeraCopy 的窗口逻辑

这里研究的是 Explorer 右键新建清单的路径。依据 Code Sector 的 Windows 帮助、产品页和 [3.17 界面截图](https://cellphones.com.vn/sforum/teracopy)。未在 Windows 上运行客户端，版本间按钮位置可能有差异。

| 环节 | Windows 版的处理 | SafeCopy 的选择 |
|---|---|---|
| [右键入口](https://support.codesector.com/en/articles/8789942-copying-and-verifying-files) | 右键选中项创建文件清单。官方示例中可先按 Copy 或 Move 再选目标。另有接管拖放和复制粘贴的流程 | 只取选中项入口。按本项目要求，把开始放在选目标和配置之后 |
| [主窗口](https://support.codesector.com/en/articles/8789947-main-screen)和[操作面板](https://support.codesector.com/en/articles/9902442-operation-panel) | 准备和完成时有操作面板，传输时换成进度面板。来源、目标、文件数量和空间都能快速查看 | 同一个窗口换阶段，保留文件清单和当前选中行。避免连续弹窗 |
| [目标选择](https://support.codesector.com/en/articles/9902397-target-tab) | 最近目录、收藏、文件管理器已打开目录、手输路径 | 先做最近目录、系统选目录和拖入。列出 Finder 窗口涉及自动化权限，后置 |
| [选项](https://support.codesector.com/en/articles/9905589-options-tab) | 任务可调整属性、时间戳、校验及完成后动作 | 同名策略和校验放在首屏。时间戳、防休眠和完成后动作折叠。先不做脚本、缓冲区调优 |
| [进度](https://support.codesector.com/en/articles/9902730-progress-panel) | 显示吞吐量、剩余时间和计数，可暂停、停止，展开查看文件 | 进度与清单同窗，可收起明细。区分复制、校验和等待 NAS |
| [文件清单](https://support.codesector.com/en/articles/9902683-file-list-tab)和[出错重试](https://codesector.com/teracopy) | 每个文件有状态和原因，可单独筛出失败或跳过项 | 错误跟着文件显示，重试不重跑成功文件，跳过项需明确选择 |
| [侧栏](https://support.codesector.com/en/articles/9902488-sidebar) | 切换当前任务和历史任务 | 单任务时隐藏，多任务再显示队列。右键新建草稿，不把新文件并入运行中的任务 |

**原型验收**　冷启动右键选三项，改两次目标，再取消。目标目录应无写入。再次发起，选定目标，确认开始，暂停后恢复，遇到重名保留两份，结束后筛选失败项再重试。全程不依赖剪贴板内容。

## 按操作流程筛选现有项目

2026-12-26 核对了产品说明和公开源码，未安装这些应用或执行飞牛 SMB 断线测试。判断时分开看三个动作。右键后应带入所选源文件，拖入目标栏只设目录，点开始才传输。运行中暂停、重启后接着写、SMB 重挂后避免重读已完成部分，也分别判断。

| 项目 | 对得上的部分 | 缺口或待验证项 |
|---|---|---|
| [Copyr](https://twoplus11.com/copyr/) | 原生 SwiftUI、简中、个人免费。Finder 右键、预检、目标和参数、队列、校验、文件内续传 | 官网页尾网络问答明确将 SMB 重连列为尽力支持。未确认目标栏能否拖入。移动按文件清理，未见开源仓库 |
| [MacCopy](https://github.com/Nojikoko/MacCopy) · MIT | [准备窗口](https://github.com/Nojikoko/MacCopy/blob/main/MacCopy/src/MacCopyApp/Views/QuickStartView.swift#L202-L271)区分来源和目标拖放，支持手动开始。SwiftUI、中文，适合参考 | [Finder 服务](https://github.com/Nojikoko/MacCopy/blob/main/MacCopy/src/MacCopyService/ServiceDelegate.swift)只记日志。[复制引擎](https://github.com/Nojikoko/MacCopy/blob/main/MacCopy/src/MacCopyKit/Engine/CopyEngine.swift)中见到恢复管理器配置，未见该管理器用于实际传输。未找到 GitHub Release |
| [CopyPlus](https://github.com/alpay35/copyplus/releases/tag/v2.3.1) · GPL-3.0 | [Finder 快速操作](https://github.com/alpay35/copyplus/blob/master/src/shell_integration.cpp#L400-L411)传入选中项，空闲时[预填任务](https://github.com/alpay35/copyplus/blob/master/src/gui_main.cpp#L635-L666)，再手动开始。有 Mac 安装包、校验和失败重试 | [窗口拖放](https://github.com/alpay35/copyplus/blob/master/src/gui_main.cpp#L491-L517)统一追加为源，运行时还可能追加到当前队列。未确认跨 SMB 断线续传 |
| [SwiftCopy](https://github.com/WZY1023/SwiftCopy/releases/tag/v1.3.0) | 中文、[目标拖入和源拖入分开](https://github.com/WZY1023/SwiftCopy/blob/main/Sources/Interface.swift#L425-L466)、先预览再执行、可选校验 | 未确认右键接收和文件内断点恢复。仓库公开，未见明确授权许可 |
| [mCopy](https://github.com/pritamsay/mCopy) | Finder 扩展、[NAS 等待和重试](https://github.com/pritamsay/mCopy/blob/main/Sources/MoverCore/NetworkRecovery.swift)、后台校验、持久化任务 | 使用复制或剪切后到目标粘贴的流程。[恢复时逐块读源与目标已有部分](https://github.com/pritamsay/mCopy/blob/main/Sources/MoverCore/TransferFiles.swift#L158-L178)，能少写目标，不能据此推断少读 NAS |

项目选择独立实现。参考这些工具的公开交互和功能边界，未合并它们的源码或资源。

## 1　同类工具已经解决了什么

下表来自公开说明，未做竞品实机可靠性排名。

| 参照 | 已有能力 | 对 SafeCopy 的启发 |
|---|---|---|
| [Finder](https://www.macrumors.com/how-to/pause-copying-file-resume-it-later-monterey/) | 用户中止部分复制时可以保留副本，稍后继续 | 普通暂停就能续传已不足以体现差异。重点测强退、重挂和校验结果 |
| [TeraCopy for Mac](https://codesector.com/teracopy-for-mac) | 读取 Finder 打开的目录、快捷键、复制后哈希、导出清单 | 把目标目录选择放在 Finder 操作附近 |
| [Copyr](https://twoplus11.com/copyr/) | 厂商说明包含文件内续传、等盘、临时文件、校验、队列和报告，移动按文件校验后删除 | 最接近的体验参照。SafeCopy 可以让整批源文件保留到全批确认，并公开故障测试 |
| [RapidCopy](https://apps.apple.com/us/app/rapidcopy/id975974524?mt=12) | 差异复制、单独校验、日志、文件名处理 | 将独立校验做成可复用功能 |
| [RsyncUI](https://github.com/rsyncOSX/RsyncUI) | 用 SwiftUI 管理 rsync 任务和参数 | 已有成熟的 rsync 管理方案。新项目优先缩短一次性迁移路径 |

名称暂作代号。已有名为 [safecopy](https://sourceforge.net/projects/safecopy/) 的坏盘数据恢复命令，公开发布前另查应用名、命令名与 Cask 冲突。

## 2　本机实验

环境为 Apple Silicon、8 GiB 内存、macOS 27.3.1、Swift 6.4.4、Xcode 27.3，默认开发目录指向 Command Line Tools。实验使用本机 APFS 和合成文件，放在独立的 `/private/tmp` 子目录。最初比较 rsync 时没有挂载 SMB 卷。后续原生引擎的 SMB 实验另见[验证记录](validation.md)。以下数字描述一次功能实验，不能当作 NAS 测速或断电保证。

### 2.1　rsync 的匹配量和源读取量

本机 `/usr/bin/rsync` 自报 openrsync，协议 29，兼容 2.6.9。实际解析参数时接受 `--partial-dir` 和 `--no-whole-file`，拒绝 `--append-verify` 与 `--info=progress2`。另从 [rsync 3.5.2 发布页](https://github.com/RsyncProject/rsync/releases/tag/v3.5.2) 下载源包，按 [Homebrew 配方](https://formulae.brew.sh/formula/rsync) 核对 SHA-256 后临时编译，关闭可选的 xxHash、OpenSSL、LZ4、Zstd、IDN，未安装到系统。

在每个全新的目标目录中放入 `.partial/source.bin`，内容是同一随机 32 MiB 源文件的前 24 MiB。分别执行 `rsync -rt --stats --partial-dir=.partial source.bin 目标目录/` 和追加 `--no-whole-file` 的版本。四次结果均另用 SHA-256 与原文件比对通过。

| 程序 | 本地路径模式 | 匹配字节 | 未匹配字节 | 额外测得源 read 字节 |
|---|---|---:|---:|---:|
| 系统 openrsync | 默认 | 0 | 33,554,432 | 未测 |
| 系统 openrsync | 强制差分 | 25,165,216 | 8,389,216 | 未测 |
| rsync 3.5.2 | 默认 | 0 | 33,554,432 | 33,554,432 |
| rsync 3.5.2 | 强制差分 | 25,165,272 | 8,389,160 | 33,554,432 |

最后一列用单独的计数构建复测。在 3.5.2 的 `fileio.c` 中，记录 `map_ptr` 内对源文件 inode 每次成功 `read` 返回的字节数并求和，匹配量与原构建一致。它反映应用读取量，缓存、预读和 SMB 协议均可改变实际网络流量。

[rsync 手册](https://rsync.samba.org/ftp/rsync/rsync.html)说明，两端都传本地路径时默认启用 whole-file，包括把已挂载共享当路径传给本机进程的用法。强制差分后，发送端仍需寻找匹配块。在 NAS 上直接运行发送端可以改变读取发生的位置。不要把 `--append-verify` 用于任意残片，也不要用 `--remove-source-files` 实现整批移动。

### 2.2　正常中断与强退

分别以 `-rt --partial-dir=.partial --bwlimit=4096` 复制到空目录，观察到临时文件超过 2 MiB 后，对本次实验独立进程组发信号。

| 过程 | 系统 openrsync | rsync 3.5.2 |
|---|---|---|
| SIGINT | 退出码 20，留下 `.partial/source.bin` | 退出码 20，留下 `.partial/source.bin` |
| SIGKILL | 目标目录中留下 `.source.bin.<随机后缀>` | 目标目录中留下 `.source.bin.<随机后缀>` |

强退时没机会整理临时文件。不要靠猜文件名认领残片。应在写入前登记任务、私有临时名和预期位置，创建后再记录实际文件身份。

### 2.3　分块恢复与严格校验的边界

临时 Python 探针用 `pread/pwrite`、SQLite WAL、`synchronous=FULL` 和 SHA-256 模拟。32 MiB 分成 8 块，每块 4 MiB。每块写完先同步数据，再提交摘要。在第 7 块同步后、记录摘要前强制结束子进程。三次重启均看到临时文件 28 MiB、记录仅覆盖 24 MiB。

| 恢复前操作 | 复制阶段源读取 / 目标重写 | 目标与历史块摘要 | 目标与当前完整源 |
|---|---:|---|---|
| 无改动 | 8 / 8 MiB | 一致 | 一致 |
| 改临时文件首块 1 字节 | 12 / 12 MiB | 修复后一致 | 一致 |
| 改源首块 1 字节并还原 mtime，长度相同 | 8 / 8 MiB | 一致 | **不一致** |

每行另有目标块复查和最终两端全读，未计入复制阶段。第三行刻意只依赖历史摘要，未使用 ctime 等辅助信号，用来验证该简化方案的缺陷。结论是历史摘要能证明已存数据与当时读到的相符。要判断源现在是否一致，还需当前源的证据。第三行只作为严格模式的测试。日常复制遇到可见的源变化就暂停，正常重连可复用已确认的块。若源被改动且所有可见变化信号都失效，标准模式可能发现不了，不能据此自动删源。

### 2.4　本机 APFS 提交能力

临时 C 探针在目录文件描述符下实测。已有同名文件时，`renameatx_np(..., RENAME_EXCL)` 返回 EEXIST，旧内容仍在。空名提交成功。`RENAME_SWAP` 交换后两个文件内容均在。`O_NOFOLLOW` 打开末级符号链接得到 ELOOP。临时文件的 `fsync`、`F_FULLFSYNC` 与父目录 `fsync` 均返回成功。

可对照本机 `man 2 rename`、`man 2 fcntl`、`man 3 copyfile` 和 [Apple 文件系统能力位](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/man/man2/getattrlist.2)。以上未测试真实断电、父目录被替换、SMB、exFAT、USB 桥接或 NAS 缓存。原子改名解决名称切换问题，跨设备持久性需独立验证。

## 3　macOS 交互和系统约束

目标栏在主应用内部实现。[AppKit 拖放接口](https://developer.apple.com/documentation/appkit/nsdraggingdestination/draggingentered%28_%3A%29)可以处理目录。当前实现采用 [SwiftUI 拖放](https://developer.apple.com/documentation/swiftui/adopting-drag-and-drop-using-swiftui)，用 NSItemProvider 读取单个文件 URL，验证为普通、可写的目标目录。目标栏只更新任务草稿。异步查询 SMB 容量，丢弃上一目标迟到的结果。无法确认权限时可改用系统选目录面板。此流程不需要读取通用剪贴板或控制 Finder。

- [系统服务](https://support.apple.com/guide/mac-help/use-services-in-apps-mchlp1012/mac)与 [NSServices](https://developer.apple.com/documentation/bundleresources/information-property-list/nsservices) 适合读取 Finder 的选中项。重点测试冷启动时是否完整收到选中的源文件。首版无需知道 Finder 当前目标目录。
- [Finder Sync 指南](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/Finder.html)明确了同步目录用途。[空白处菜单](https://developer.apple.com/documentation/findersync/fimenukind/contextualmenuforcontainer)存在，但[目标 URL](https://developer.apple.com/documentation/findersync/fifindersynccontroller/targetedurl%28%29)在管理范围外可能为空。仅在用户指定目录试验，避免默认注册整个文件系统。
- 后续如加增强粘贴，[文件 URL 读取选项](https://developer.apple.com/documentation/appkit/nspasteboard/readingoptionkey/urlreadingfileurlsonly)可以排除普通文本。[剪贴板访问规则](https://developer.apple.com/documentation/appkit/nspasteboard/accessbehavior-swift.enum/ask)要求注意粘贴意图。实测自定义服务是否触发提示，禁止后台轮询。若需用 Apple Events 查询 Finder，说明[自动化权限](https://developer.apple.com/documentation/bundleresources/information-property-list/nsappleeventsusagedescription)，拒绝后仍可选目录。[⌥⌘V 已是 Finder 移动](https://support.apple.com/en-lb/102650)，不要占用。
- [volumeIdentifier](https://developer.apple.com/documentation/foundation/urlresourcekey/volumeidentifierkey) 不保证跨重启持久，[volumeUUIDString](https://developer.apple.com/documentation/foundation/urlresourcekey/volumeuuidstringkey) 可能缺失。重挂后必须综合多个信号，尤其注意相同卷名、新挂载路径与 SMB 会话变化。
- [SQLite WAL](https://www.sqlite.org/wal.html) 要求协作进程在同一主机。库放本机 Application Support，明确设置[同步级别](https://sqlite.org/pragma.html#pragma_synchronous)。数据库和目标文件之间没有共同事务。
- [CryptoKit SHA-256](https://developer.apple.com/documentation/cryptokit/sha256/init%28%29) 支持流式更新。防空闲睡眠可使用 [PreventUserIdleSystemSleep](https://developer.apple.com/documentation/iokit/kiopmassertiontypepreventuseridlesystemsleep)。首版用 ProcessInfo 活动选项实现相同目的，允许显示器休眠。
