# 发布 macOS 安装包

## 发布前

- 从干净的工作树构建。修改版本时同时更新 `project.yml` 中的 MARKETING_VERSION 和 CURRENT_PROJECT_VERSION，并运行 `xcodegen generate`。项目用 Swift Package Manager 解析锁定版本的 Sparkle。提交生成的共享工程、方案和 Package.resolved。更新两份 README 与 Site/index.html 的下载地址和版本文案，再运行 `python3 Scripts/test-distribution.py`。
- 按 [CONTRIBUTING.md](../CONTRIBUTING.md) 运行测试。核对暂存内容，运行 `git diff --cached --check`、`python3 Scripts/check-secrets.py --all`，确认没有日记、数据库、密钥、签名材料和本地路径。
- 在钥匙串安装当前团队的 Developer ID Application 证书及对应私钥。将本机 Team ID 写入 `Config/Signing.local.xcconfig`，例如 `DEVELOPMENT_TEAM = 你的团队编号`。该文件已被忽略，项目通过可选 include 加载。发布脚本只使用与 Xcode Release 设置匹配的有效证书。
- Apple 公证使用钥匙串中的 notarytool 配置。首次使用可在本机交互运行 `xcrun notarytool store-credentials BananaJournal`，在提示时输入凭据。不要把密码作为命令行参数、环境变量或 GitHub 日志内容。

## 构建和验证

```sh
Scripts/release-mac.sh package
NOTARY_PROFILE=BananaJournal Scripts/release-mac.sh notarize
Scripts/release-mac.sh verify
Scripts/release-mac.sh appcast .local/release/notes.txt
```

第一步从 Xcode 归档生成双架构应用，签名并创建带「应用程序」快捷方式的 DMG。已有通过 Xcode 导出的签名应用时，可改用 `Scripts/release-mac.sh package /path/to/BananaJournal.app`。脚本检查双架构、应用标识、版本、团队、时间戳、加固运行时及沙盒权限。输出位于 `dist/`，不会覆盖同名文件。

第二步提交最终 DMG，等待 Apple 接受，再将公证票据附加到磁盘映像。第三步校验签名、公证、Gatekeeper 和挂载后的应用，计算附票后文件的 SHA-256。若提交中断，先检查 Apple 返回的任务 ID 和状态，已接受的任务可用 `xcrun stapler staple` 对原 DMG 附票，然后重新执行 verify。发布前请在隔离环境试装并确认可以打开。

## Sparkle 更新

从 1.4 起，Mac 应用菜单提供手动检查和自动检查开关。旧版用户需要手动安装一次。设置页的版本号和构建号读取自应用包，手动检查与 Mac 菜单共用同一实例。iPhone 通过 GitHub 最新正式版的跳转目标检查源码版本，要求标签为 `v主版本.次版本.修订号`。Mac 检查更新访问 [最新正式版本的更新列表](https://github.com/crazywoola/banana-journal/releases/latest/download/appcast.xml)。列表中的下载地址固定到具体标签。每次正式发布均需包含 `appcast.xml`。

- 在本机用 Sparkle 附带的 `generate_keys --account com.crazywoola.BananaJournal -p` 核对现有公钥。只有最初设置独立项目时才需要运行不带 `-p` 的命令生成密钥。发布私钥保存在钥匙串中，妥善保留安全备份。已有用户依赖 `Config/Mac.plist` 中的公钥，不可随意替换。
- `appcast` 子命令先重新验证安装包，核对发布密钥，使用 `sign_update` 对附票后的 DMG 和更新列表分别签名并验签。可选的最后一个参数是公开版本说明的纯文本文件，省略时不嵌入说明。如使用自定义 Derived Data 目录，将 `SPARKLE_BIN` 设为其下 `SourcePackages/artifacts/sparkle/Sparkle/bin`。不要修改已签名的 XML 或重新打包 DMG。
- 使用自己 GitHub 仓库分发的派生项目，需更换 Bundle ID、签名公钥、更新源、发布脚本与网站里的链接，避免向用户推送其他项目的更新。

参考 [Sparkle SwiftUI 集成](https://sparkle-project.org/documentation/programmatic-setup/)、[沙盒要求](https://sparkle-project.org/documentation/sandboxing/) 和 [更新发布](https://sparkle-project.org/documentation/publishing/)。

## GitHub Releases

在本机公证和验证通过后，将已经检查的提交推送到默认分支，等待该提交对应的 CI 通过。创建指向同一提交的附注标签，检查版本与安装包一致。使用 GitHub CLI 创建草稿，上传 DMG、同名校验文件和已签名的 appcast.xml。审核版本说明、资产和校验值后再公开发布。发布后从 GitHub 重新下载三份文件，核对 SHA-256、公证票据和签名，再通过应用检查更新。不要覆盖已有标签或静默替换发布资产。已发布版本如需变更，递增版本重新构建、签名和公证。

参考 [Apple 分发包说明](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution) 和 [notarytool 钥匙串配置](https://developer.apple.com/documentation/technotes/tn3147-migrating-to-the-latest-notarization-tool)。


## 静态官网

[官网](https://banana.verismo.work/) 使用 [Site/](../Site) 中的静态资源。Cloudflare Pages 项目为 `banana-journal`，生产分支为 `main`。只上传这一目录，请勿把仓库根目录作为部署目录。

- 更新官网和中英文 README 的「最新功能」、版本号与发布说明链接。运行 `python3 Scripts/test-distribution.py` 核对链接、资源与双语字幕时间码。
- 先用独立预览分支验证中英文页面、试写、导出和正式下载链接。打开 `/#video` 和 `/?lang=en#video`，确认点击前不加载 MP4，播放后可拖动进度，英文字幕随页面语言切换。
- 替换视频时仅使用演示数据，同时更新封面、两份 WebVTT 字幕和页面标注的时长。播放器点击后将完整视频加载到浏览器以支持快进，请保持文件轻量。

```sh
npx wrangler@4 pages deploy Site --project-name banana-journal --branch preview
npx wrangler@4 pages deploy Site --project-name banana-journal --branch main
```

使用指定的 Cloudflare 账户，先通过 Wrangler 验证当前身份。若配有独立认证配置，可在本机设置 `CLOUDFLARE_AUTH_PROFILE`。不在仓库中保存账户信息、API 令牌或凭据文件。
