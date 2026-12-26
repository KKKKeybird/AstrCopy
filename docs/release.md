# 构建与发布

## 当前产物

1.0.0 是 GitHub 正式版。应用包标识为 `top.keybird.SafeCopy`，版本 1.0.0，构建号 100。最低部署版本为 macOS 14。使用 Xcode 当前 SDK 分别编译两种架构，合并后检查每个切片的 SDK 版本不低于 26。打包时包含 MIT 许可文本，不依赖用户安装 rsync 或其他运行时。

运行 `scripts/check.sh --blocks 128 --small-files 3000` 后使用 `scripts/package.sh --local`，在 `releases/AstrCopy-1.0.0-universal-adhoc/` 得到 ZIP、DMG 和 SHA256SUMS。脚本拒绝覆盖同名产物目录。需要重新打包时先移走旧产物，保留其原始校验清单。

打包时会解压 ZIP 并只读挂载 DMG，验证两种架构的签名、Finder 服务、资源、Applications 链接和两份应用文件的一致性。可用 `python3 scripts/validation/verify-package.py 路径.zip 路径.dmg` 复查这一步。

默认发布使用临时签名的通用包，同时提供可复核的源码构建。日常发版无需付费开发者账号。签名完整性检查只能验证包是否完整，无法确认开发者身份。发布说明和安装提示均需写明公证状态，链接到[首次打开指引](install.md#首次打开)。不要在安装时移除隔离属性或改动系统安全设置。

## GitHub 与 Homebrew

1. 让版本号和正式标签一致，例如 `1.0.0` 和 `v1.0.0`。在已验证的提交上创建标签，发布 DMG、ZIP 和 SHA256SUMS。下载公开附件复查摘要，已发布的版本不重新打包或移动标签。
2. [Homebrew tap](https://github.com/KKKKeybird/homebrew-tap) 对同一正式版维护两个包。`astrcopy` 使用发布页的通用 ZIP 和 GitHub 提供的 SHA-256。`astrcopy-source` 使用对应标签的源码归档，单独计算并固定 SHA-256。现有同步流程跳过草稿和预发布，将两个配方放在同一提交里。若同版本的归档校验失败，先检查标签和内容，不要自动接受新摘要。
3. 在 tap 中运行 `ruby tests/test_astrcopy_sync.rb`，再运行两次 `.github/scripts/sync-casks.sh astrcopy`，确认第二次没有变化。核对两个配方的版本、下载地址和摘要。执行安装包的在线审核，并在有 Xcode 的 Mac 上编译、启动和测试源码版。
4. 源码配方用 Homebrew 的构建沙盒，避免 Swift 系统宏重复创建沙盒。编译前将「关于」里的升级命令改成源码渠道的命令。若调整 `scripts/build.sh` 或相应界面，同时检查 [Formula](https://github.com/KKKKeybird/homebrew-tap/blob/main/Formula/astrcopy-source.rb) 的构建步骤。

## 可选的 Developer ID 签名和 Apple 公证

需要有权使用的 Developer ID Application 签名身份和已配置的 notarytool 钥匙串配置。参考 Apple 的[打包指南](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution)及[公证说明](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)。

1. 确认项目名称、应用标识、许可和版本号，检查发行说明及[实机清单](validation.md)。检查工作区和测试不包含用户数据或凭据。
2. 用 `security find-identity -v -p codesigning` 核对可用的 Developer ID Application。仅使用开发者自己的身份。凭据保存在钥匙串，配置文件和秘钥不得提交到仓库。
3. 只有在确定要把构建提交给 Apple 后，才运行以下命令。参数是签名身份的显示名称和本机钥匙串配置名称。

```sh
SIGN_IDENTITY='Developer ID Application: YOUR NAME (TEAMID)' \
NOTARY_PROFILE='your-keychain-profile' \
scripts/package.sh --notarize
```

4. 该模式先签名应用并提交 ZIP，等待 Apple 返回，装订并验证应用票据，再创建、签名并公证 DMG。检查日志、下载后启动体验和新装的右键入口。它不会发布 GitHub Release。
5. 在对应产物目录运行 `shasum -a 256 -c SHA256SUMS`。分发时确保 ZIP、DMG 和摘要属于同一次构建。不要把 adhoc 包改名当作公证产物。

目前只验证了临时签名路径，GitHub 正式版附件没有经过 Apple 公证。发布构建会在签名前剥离调试映射，打包检查会拒绝含本机用户目录或构建目录路径的可执行文件。

## 源码归档

从与构建一致的干净提交导出源码，包含测试、构建脚本、许可证和文档。已忽略的产物目录不会进入源码包。源码归档与本地试用版放在一起时，可以在同一份 SHA256SUMS 里追加它的摘要。

```sh
git archive --format=zip --prefix=AstrCopy-1.0.0/ HEAD -o /private/tmp/AstrCopy-1.0.0-source.zip
```

## 维护者检查

- `scripts/validation/render-previews.sh` 使用原生视图和虚拟数据在离屏窗口渲染文档图片。只在具备图形会话的 Mac 上运行。
- `xcrun swift-format lint --recursive Sources Tests` 检查格式。
- 常规构建、测试和发布脚本把中间产物放在 `/private/tmp`。运行单独的 `scripts/build.sh` 时，产物路径在输出末行，可将其中的应用复制到应用程序目录。
- 使用旧版任务实测恢复后再修改持久化格式。未完成任务由本机数据库与目标残片共同构成。不要通过清空应用数据解决普通重试问题。
