# 发布 macOS 安装包

## 发布前

- 从干净的工作树构建。修改版本时同时更新 `project.yml` 中的 MARKETING_VERSION 和 CURRENT_PROJECT_VERSION，并运行 `xcodegen generate`。提交生成的共享工程和方案。
- 按 [CONTRIBUTING.md](../CONTRIBUTING.md) 运行测试。核对暂存内容，运行 `git diff --cached --check`、`python3 Scripts/check-secrets.py --all`，确认没有日记、数据库、密钥、签名材料和本地路径。
- 在钥匙串安装当前团队的 Developer ID Application 证书及对应私钥。将本机 Team ID 写入 `Config/Signing.local.xcconfig`，例如 `DEVELOPMENT_TEAM = 你的团队编号`。该文件已被忽略，项目通过可选 include 加载。发布脚本只使用与 Xcode Release 设置匹配的有效证书。
- Apple 公证使用钥匙串中的 notarytool 配置。首次使用可在本机交互运行 `xcrun notarytool store-credentials BananaJournal`，在提示时输入凭据。不要把密码作为命令行参数、环境变量或 GitHub 日志内容。

## 构建和验证

```sh
Scripts/release-mac.sh package
NOTARY_PROFILE=BananaJournal Scripts/release-mac.sh notarize
Scripts/release-mac.sh verify
```

第一步从 Xcode 归档生成双架构应用，签名并创建带「应用程序」快捷方式的 DMG。已有通过 Xcode 导出的签名应用时，可改用 `Scripts/release-mac.sh package /path/to/BananaJournal.app`。脚本检查双架构、应用标识、版本、团队、时间戳、加固运行时及沙盒权限。输出位于 `dist/`，不会覆盖同名文件。

第二步提交最终 DMG，等待 Apple 接受，再将公证票据附加到磁盘映像。第三步校验签名、公证、Gatekeeper 和挂载后的应用，计算附票后文件的 SHA-256。若提交中断，先检查 Apple 返回的任务 ID 和状态，已接受的任务可用 `xcrun stapler staple` 对原 DMG 附票，然后重新执行 verify。发布前请在隔离环境试装并确认可以打开。

## GitHub Releases

在本机公证和验证通过后，将已经检查的提交推送到默认分支，等待该提交对应的 CI 通过。创建指向同一提交的附注标签，检查版本与安装包一致。使用 GitHub CLI 创建草稿，仅上传 DMG 和同名校验文件。审核版本说明、资产和校验值后再公开发布。不要覆盖已有标签或静默替换发布资产。已发布版本如需变更，递增版本重新构建、签名和公证。

参考 [Apple 分发包说明](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution) 和 [notarytool 钥匙串配置](https://developer.apple.com/documentation/technotes/tn3147-migrating-to-the-latest-notarization-tool)。
