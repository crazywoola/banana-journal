<p align="center"><img src="Site/assets/mark.png" width="72" alt="蕉记"></p>
<h1 align="center">蕉记 · Banana Journal</h1>
<p align="center">把一天里的零散想法写下来，再顺着引用找回它们。</p>
<p align="center"><strong>简体中文</strong> · <a href="README.en.md">English</a> · <a href="https://banana-journal.pages.dev/#demo">在线试写</a> · <a href="https://banana-journal.pages.dev/#video">观看视频（1:03）</a> · <a href="https://github.com/crazywoola/banana-journal/releases/latest">下载 Mac 版</a> · <a href="Docs/Guide.md">使用手册</a></p>

![山景与小屋](Site/assets/hills.png)

蕉记是一款原生 Mac 和 iPhone 日记应用。每天一份 Markdown，离线可用，无需注册。SQLite 为日记建立可重建的搜索索引。需要换设备时，可以连接自己的 iCloud 云盘。

## 最新功能 · [v1.4.1](https://github.com/crazywoola/banana-journal/releases/tag/v1.4.1)

- **日历**　写过日记的日期下方有小圆点。整格都能点，iPhone 上也能选到跨六周月份的最后一天。
- **外观**　在设置里选择跟随系统、浅色或深色，立即预览效果。
- **编辑器**　工具栏与正文分开，写作和搜索时更容易看清当前输入位置。

[观看《从河边的一次散步说起》](https://banana-journal.pages.dev/#video) · [下载 MP4](https://banana-journal.pages.dev/assets/intro-zh.mp4)

## 安装

- **Mac**　支持 macOS 14 及以上，兼容 Apple 芯片和 Intel。[下载 1.4.1 通用安装包](https://github.com/crazywoola/banana-journal/releases/download/v1.4.1/BananaJournal-1.4.1-universal.dmg) 和 [SHA-256 校验文件](https://github.com/crazywoola/banana-journal/releases/download/v1.4.1/BananaJournal-1.4.1-universal.dmg.sha256)。在下载目录运行 `shasum -a 256 -c BananaJournal-1.4.1-universal.dmg.sha256`，确认结果为 OK。退出旧版，打开 DMG，将「蕉记」拖入「应用程序」。
- **更新**　1.3 及以前的版本须手动安装一次。1.4 起，从「蕉记 → 检查更新…」获取 GitHub 正式版本，也可开启「自动检查更新」。自动检查默认关闭，安装需确认。
- **iPhone**　支持 iOS 17 及以上，目前通过 Xcode 安装。下方有[模拟器及真机步骤](#从源码运行)。

## 写下第一条

1. 选「先在本机使用」，或在 iCloud 云盘创建私人日记库。另一台设备选择「连接已有文件夹」并选中同一目录。
2. 输入「午后绕湖走了一圈，想再来看看落日。#散步 [[湖边]]」。点「记录」或按 ⌘ Return 保存。回车换行，点铅笔原位编辑。
3. 写下一条时，点「引用日记」，搜索“落日”。保存后从「引用」回看原文，从「被引用」查看后续。主题页和知识图谱可以按话题浏览。

| 想做的事 | 从这里开始 |
| --- | --- |
| 随手记和专注写作 | Mac 菜单栏快速记录，⌘N 回到输入框，⇧⌘F 进入专注模式，⌘+ 和 ⌘− 调字号。支持系统输入法、听写与 Markdown 预览。 |
| 找回一条记录 | ⌘F 搜索，按日期、心情、星标或主题筛选。标签管理支持分层、批量去标签和移入回收站。 |
| 迁入 Logseq | 「设置 → 导入 Logseq 日记」，选库或 journals 文件夹，核对预览再导入。支持 Markdown 和 Org，原库保持不变。 |
| 从旧记录中发现联系 | 「发现」在本机推荐相关日记。「关联洞察」可选 OpenAI 或 DeepSeek，逐条确认后发送。 |
| 恢复或迁移 | [使用手册](Docs/Guide.md) 介绍 Markdown、JSON、SQLite、索引重建、iCloud 和历史备份。 |

## 你的文件与隐私

- 每日 Markdown、本地 SQLite 和导出文件均为明文。iCloud 目录按设备保存 `Journals/`、`Database/` 和 `Backups/`，最多保留最近三份变更前的数据库快照。请选择私人目录。
- 「设置 → 关联洞察」为两家供应商分别保管本机钥匙串密钥。可选择预设、手动输入模型 ID 或获取账户可用的文本模型候选。获取模型不发送日记。仅在核对并确认发送后，所选日期和正文才交给对应供应商，可能产生费用。
- 「设置 → 重置工作区」可先导出 JSON。输入 `RESET` 后确认会永久清除本机日记、回收站、草稿和索引，并断开 iCloud。云端和其他设备保留原数据，重新连接会导回记录。可另选移除本机 API 密钥。

## 从源码运行

打开 [BananaJournal.xcodeproj](BananaJournal.xcodeproj)。首次构建需联网下载 Mac 端的 Sparkle 更新框架。无需 API 密钥。工程已生成，修改工程结构时才需要 XcodeGen。

| 目标 | Xcode 方案与操作 |
| --- | --- |
| Mac | 选择 BananaJournalMac 和 My Mac，按 ⌘R。也可运行 `Scripts/build-mac.sh` 构建本机版。 |
| iPhone 模拟器 | 选择 BananaJournalIOS 和已安装的 iPhone 模拟器，⌘R 运行，⌘U 测试。 |
| iPhone 真机 | 在 Xcode 登录 Apple 账户，连接并信任设备，开启开发者模式。为 BananaJournalIOS 选择自动签名和自己的 Team，必要时换用唯一的 Bundle ID，再选中手机按 ⌘R。个人设置见[签名说明](Docs/Release.md)。 |

```sh
swift test
Scripts/test-workspace.sh
Scripts/test-editor.sh
python3 Scripts/check-secrets.py --all
```

[参与开发](CONTRIBUTING.md) · [版本改进与测试](Docs/Changes-1.4.md) · [设计规范](Docs/Design.md) · [安全与隐私](SECURITY.md) · [发布流程](Docs/Release.md) · [MIT](LICENSE) · [Sparkle 许可证](Docs/Sparkle-LICENSE.txt)
