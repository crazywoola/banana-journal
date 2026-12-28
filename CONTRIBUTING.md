# 参与开发

请用虚构内容测试。提交界面截图前检查日记正文、文件路径、用户名和通知。签名和隐私注意事项见 [SECURITY.md](SECURITY.md)。

## 本地验证

使用 Xcode 和 Python 3。直接打开 `BananaJournal.xcodeproj` 即可开发。构建和自动化测试都无需 OpenAI API 密钥。修改目标、文件清单或构建设置时，先更新 `project.yml`，再用 XcodeGen 生成工程，检查并一并提交工程改动。保留共享方案，排除个人的 `xcuserdata`。

```sh
swift test
python3 Scripts/test-secrets.py
Scripts/test-editor.sh
Scripts/test-workspace.sh
Scripts/test-media.sh
xcodebuild -quiet -project BananaJournal.xcodeproj -scheme BananaJournalMac -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -quiet -project BananaJournal.xcodeproj -scheme BananaJournalIOS -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

可用 `Scripts/test-editor.sh --ios` 在已启动的模拟器上补跑 UIKit 原生输入检查。界面测试使用隔离的模拟器日记库。在 Xcode 中选择 BananaJournalIOS 和已安装的 iPhone 模拟器，按 ⌘U。命令行可按下列方式运行，设备名按本机安装情况替换。

```sh
xcodebuild test -project BananaJournal.xcodeproj -scheme BananaJournalIOS \
  -destination 'platform=iOS Simulator,name=iPhone 17' -parallel-testing-enabled NO
```

修改编辑器时，请在两端手测中文组词、换行、光标位置和系统听写。调整导入或同步时，请覆盖重复导入、离线编辑和数据冲突。测试 OpenAI 和 DeepSeek 集成时请使用模拟响应和合成数据，不向 CI 提供真实密钥，不在日志里输出请求头或日记。请在 PR 中列出验证结果和未测项。

## 签名和发布

团队选择使用 Git 忽略的 `Config/Signing.local.xcconfig`。请勿将个人团队标识写入共享的 Xcode 工程。签名、Apple 公证、验证和 GitHub Releases 的流程见[发布说明](Docs/Release.md)。工作区重置检查使用一次性目录和内存偏好，会演练重启、失败恢复和过期的索引请求。

## 数据库兼容性

日记在 [JournalMarkdownStore](Sources/JournalCore/JournalMarkdownStore.swift) 写入每日 Markdown 及私有元数据。[JournalDatabase](Sources/JournalCore/JournalDatabase.swift) 将它们写入本机 SQLite，随时可以重建。增加需要跨设备保留的字段时，同步更新记录模型、元数据读写、数据库绑定、同步合并和快照往返测试。只写入搜索缓存的字段会在重建时丢失。

SQLite 使用 application_id 0x424A4E4C。纯文字快照为 user_version 1，有附件的快照为版本 2。media 表只保存记录到文件名的引用，原件始终在 Media 目录。entries.id 是记录 UUID，日期按写作时的日历日保存。时间列使用自 2001-01-01 UTC 起的秒数。topics 将记录 ID 与主题关联。导入时读取记录并从正文重新提取主题，未知版本拒绝导入。修改表结构时保留旧版本的读取路径，先在内存中转换和验证，避免原地修改来源文件。更新分词规则时要重建本机索引。

跨设备兼容性测试见[数据库往返](Tests/JournalCoreTests/JournalDatabaseTests.swift)、[导入冲突与重建](Tests/JournalCoreTests/JournalTransferTests.swift)和[文件夹同步](Tests/JournalCoreTests/FolderSyncTests.swift)。

## 全文检索性能

以下命令在临时目录中建立 5,000 篇合成日记的索引，修改其中一篇，测量 19 次检索并逐一比对直接查找的结果。样本含重复段落，计时不包括界面等待、Markdown 文件处理和结果核对。结束后自动清理测试库。

```sh
mkdir -p .local
xcrun swiftc -O -target "$(uname -m)-apple-macosx14.0" Sources/JournalCore/*.swift Tests/SearchBenchmark/main.swift -o .local/benchmark-search
.local/benchmark-search
```

## 提交前

从仓库根目录运行以下命令，确认暂存区只包含预期改动。

```sh
git diff --cached --stat
git diff --cached --check
python3 Scripts/check-secrets.py
```

如需每次提交自动检查，可先审阅 [pre-commit](.githooks/pre-commit) 和 [检查脚本](Scripts/check-secrets.py)，然后执行 `git config --local core.hooksPath .githooks`。这个设置会替换当前仓库使用的钩子目录。已有钩子时，可在原有的 pre-commit 中调用检查脚本并传递失败状态。

GitHub Actions 对拉取请求和推送至 main 的代码执行全索引检查、密钥拦截测试、原生编辑器检查、核心测试和双端构建。可用 `python3 Scripts/check-secrets.py --all` 在本地复查整个索引。密钥拦截测试使用独立临时仓库和合成样本。
