<p align="center"><img src="Site/assets/mark.png" width="72" alt="蕉记 · Banana Journal"></p>
<h1 align="center">蕉记 · Banana Journal</h1>
<p align="center">
  <a href="https://github.com/crazywoola/banana-journal/releases/latest">下载 Mac 版</a> · <a href="https://banana-journal.pages.dev/#demo">在线试写</a> · <a href="https://banana-journal.pages.dev/#video">观看视频（1:03）</a> · <a href="Docs/Guide.md">使用手册</a><br>
  <a href="https://github.com/crazywoola/banana-journal/releases/latest">Download for Mac</a> · <a href="https://banana-journal.pages.dev/?lang=en#demo">Try the demo</a> · <a href="https://banana-journal.pages.dev/?lang=en#video">Watch with subtitles</a> · <a href="README.en.md">English README</a>
</p>
<p align="center"><a href="https://buymeacoffee.com/pinkbanana">☕ 请我喝杯咖啡 · Buy Me a Coffee</a></p>

**蕉记（Banana Journal）** 是一款专为 Mac 和 iPhone 开发的原生 Markdown 日记应用，免费使用，以 [MIT 许可证](LICENSE) 开源。无需注册，离线就能写作和搜索。每天的记录保存在本机的一份 Markdown 文件里，跨天的想法可以用引用和反向链接串起来。

**Banana Journal (蕉记)** is a free, open-source Markdown journal app built natively for Mac and iPhone. It’s available under the [MIT license](LICENSE). Write and search offline without an account. The app saves one Markdown file per day on your device. Link entries across days and follow backlinks to see how an idea developed.

![山间小屋 · A cottage in the hills](Site/assets/hills.png)

## 安装 · Installation

应用界面目前为简体中文。英文说明保留了按钮的中文名称。在线试写的内容刷新后会清空。<br>
The app interface is in Simplified Chinese. These instructions use the labels you’ll see on screen. Reloading the web demo clears its entries.

| 平台 · Platform | 简体中文 | English |
| --- | --- | --- |
| **Mac** · macOS 14+ | [下载通用版 DMG](https://github.com/crazywoola/banana-journal/releases/download/v1.5.0/BananaJournal-1.5.0-universal.dmg)，支持 Apple 芯片和 Intel。退出旧版，打开 DMG，把「蕉记」拖入「应用程序」。 | [Download the universal DMG](https://github.com/crazywoola/banana-journal/releases/download/v1.5.0/BananaJournal-1.5.0-universal.dmg) for Apple silicon or Intel. Quit the previous version, open the DMG and drag 蕉记 into Applications. |
| **iPhone** · iOS 17+ | 目前需在 Mac 上用 Xcode [从源码安装](#从源码运行)。 | Use Xcode on a Mac to [build and install the iPhone app](#从源码运行). |

**校验下载 · Verify the download**<br>
把 [SHA-256 校验文件](https://github.com/crazywoola/banana-journal/releases/download/v1.5.0/BananaJournal-1.5.0-universal.dmg.sha256) 和 DMG 放在同一目录。安装前在该目录运行以下命令，确认结果为 `OK`。<br>
Save the [SHA-256 checksum](https://github.com/crazywoola/banana-journal/releases/download/v1.5.0/BananaJournal-1.5.0-universal.dmg.sha256) next to the DMG. Run this command in that folder and look for `OK` before installing.

```sh
shasum -a 256 -c BananaJournal-1.5.0-universal.dmg.sha256
```

**Mac 更新 · Mac updates**<br>
1.3 及更早版本需要手动安装一次。从 1.4 起，选择「蕉记 → 检查更新…」即可查看 GitHub 正式版本。自动检查默认关闭，安装前会请你确认。<br>
If you’re on 1.3 or earlier, install once by hand. From 1.4 onward, choose 蕉记 → 检查更新… to check GitHub Releases. Automatic checks are off by default. Installation requires confirmation.

## 写下第一条日记 · Write your first entry

| 简体中文 | English |
| --- | --- |
| **1. 选存储位置。** 选「先在本机使用」即可离线写作，之后随时可以连接 iCloud 云盘。 | **1. Choose storage.** Select 先在本机使用 to start offline. You can connect iCloud Drive later. |
| **2. 记录一个想法。** 输入 `下次来湖边看落日。#散步 [[湖边]]`，点「记录」或按 ⌘ Return 保存。回车换行，点铅笔原位编辑。 | **2. Save a thought.** Type `Next time, catch the sunset here. #walk [[Lake]]`. Tap 记录 or press ⌘ Return to save. Return adds a line break. Tap the pencil to edit. |
| **3. 回到那条记录。** 下次写「今天终于看到了」时，点「引用日记」，搜索“落日”并选中原文。保存后，点「引用」回到原文，点原文下的「被引用」看后续。 | **3. Link a follow-up.** When you write “Finally caught it today,” choose 引用日记, search for “sunset” and select the earlier entry. Save, then follow 引用 to the original. Its 被引用 list links back to the follow-up. |

## 写作与回顾 · Writing and review

| 简体中文 | English |
| --- | --- |
| **快速记录**　从 Mac 菜单栏随手写一句。在主窗口按 ⌘N 定位输入框。按 ⇧⌘F 进入专注模式后，用 ⌘+ 和 ⌘− 调整字号。支持系统听写和 Markdown 预览。 | **Quick capture** · Write from the Mac menu bar. Press ⌘N to focus the editor in the main window. Press ⇧⌘F to enter focus mode, where ⌘+ and ⌘− resize the text. System dictation and Markdown preview are available. |
| **全文搜索**　按 ⌘F 或点放大镜，输入多个词查找同时包含它们的记录。可以叠加日期、心情、星标和主题筛选。 | **Full-text search** · Press ⌘F or tap the magnifying glass. Separate words with spaces to match all of them. Filter by date, mood, star and topic. |
| **主题与知识图谱**　点 `#散步` 或 `[[湖边]]` 查看相关日记。图谱会连接在同一条记录里出现的主题。「标签管理」支持分层标签、批量移除标签和移入回收站。 | **Topics and knowledge graph** · Open `#walk` or `[[Lake]]` to find related entries. The graph connects topics that appear together. Use 标签管理 to manage nested tags, remove tags in bulk or move entries to Trash. |
| **一周回顾**　以 `- [ ]` 开头的事项会进入待办列表。打开「一周回顾」，查看过去七天的记录、主题和待办。 | **Weekly review** · Start a task with `- [ ]` to add it to your to-do list. Open 一周回顾 to revisit the past seven days of entries, topics and tasks. |

## 常见问题 · FAQ

### 如何在其他编辑器里打开日记？ · How do I edit my Markdown files?

蕉记把正文按天写入本机的 `YYYY-MM-DD.md` 文件。用于搜索的 SQLite 索引可以随时重建。在 Mac 上选「设置 → 日记与迁移 → 在访达中打开日记」。在 iPhone 上前往「文件 → 我的 iPhone → 蕉记 → Journals」。修改正文时请保留记录间的 HTML 注释，再点「重新读取 Markdown」。

Banana Journal saves each day’s entries in a local `YYYY-MM-DD.md` file. You can rebuild the SQLite search index at any time. On Mac, choose 设置 → 日记与迁移 → 在访达中打开日记 to open the folder in Finder. On iPhone, go to Files → On My iPhone → 蕉记 → Journals. Keep the HTML comments between entries when editing, then choose 重新读取 Markdown to reload your changes.

### 如何在 Mac 和 iPhone 之间同步？ · How do I sync Mac and iPhone?

在一台设备上选[「在 iCloud 创建日记库」](Docs/Guide.md#icloud-文件与历史版本)，选择私人目录。在另一台设备上选「连接已有文件夹」，选中同一个「蕉记」文件夹。两端通过 `Database/` 中的 SQLite 快照合并记录。iCloud 中 `Journals/` 里的 Markdown 是单向备份，外部编辑请用本机文件。`Backups/` 为每台设备保留最近三份变更前的快照。

Choose [在 iCloud 创建日记库](Docs/Guide.md#icloud-文件与历史版本) on one device and pick a private iCloud Drive location. On the other, choose 连接已有文件夹 and select the same 蕉记 folder. Devices merge SQLite snapshots in `Database/`. The Markdown files in iCloud’s `Journals/` folder are one-way backups. Make edits in your local files. Each device keeps up to three previous snapshots in `Backups/`.

### 可以导入 Logseq 日记吗？ · Can I import Logseq journals?

可以。在[「设置 → 导入 Logseq 日记」](Docs/Guide.md#文件与迁移)选择笔记库或 `journals/` 文件夹，核对预览后确认。支持 Markdown 和 Org 日记，每个顶层块对应一条记录。蕉记保留原文件，不会复制附件或下载远程图片。

Yes. In [设置 → 导入 Logseq 日记](Docs/Guide.md#文件与迁移), choose your graph or its `journals/` folder. Review the entries before confirming the import. Each top-level block in a Markdown or Org journal becomes an entry. The importer leaves the original files untouched. It skips attachments and remote images.

### 哪些内容会发给 AI？ · What does the app send to AI providers?

「发现」在本机推荐相关日记，无需 API 密钥。可在[「设置 → 关联洞察」](Docs/Guide.md#发现与关联洞察)里配置自己的 OpenAI 或 DeepSeek 密钥。两家密钥分别保存在本机钥匙串。选择预设、手动输入模型 ID 或获取模型列表都不会发送日记。只有核对并确认发送后，所选记录的日期和正文才会发给对应供应商，可能产生 API 费用。

发现 (Discover) finds related entries on your device without an API key. For optional AI insights, enter your OpenAI or DeepSeek key in [设置 → 关联洞察](Docs/Guide.md#发现与关联洞察). Each key stays in a separate local Keychain item. You can choose a preset, enter a model ID or fetch a list of models without sending any entries. The app sends the dates and text of selected entries to your provider only after you review and confirm them. API charges may apply.

### 如何备份和迁移日记？ · How do I back up or move my journal?

**蕉记不会加密日记文件、SQLite 数据库或导出文件，请将它们保存在私人目录。** 在「设置 → 日记与迁移」点「导出整库 ZIP」，一次带走原始 Markdown、媒体原件、SQLite 快照和回收站。换设备时解压，选择「从解压的整库文件夹恢复」。通过「从 BAK 找回旧版本」恢复的正文会另存为副本。

**The app does not encrypt journal files, SQLite databases or exports. Keep them in a private folder.** Choose 设置 → 日记与迁移 → 导出整库 ZIP to save your Markdown originals, media, SQLite snapshot and Trash in one archive. Unzip it and choose 从解压的整库文件夹恢复 to merge it into a library. Restoring a previous version with 从 BAK 找回旧版本 adds a copy and keeps the current entry.

### 重置会删除 iCloud 备份吗？ · Does resetting delete iCloud backups?

不会。在「设置 → 重置工作区」可先导出整库 ZIP。输入 `RESET` 并确认后，本机日记、受管理的媒体、回收站、草稿和索引会永久清除。可另选移除本机 API 密钥。重置会断开 iCloud，保留云端和其他设备的数据，重新连接会合并旧记录。

No. You can export a library ZIP first in 设置 → 重置工作区. Typing `RESET` and confirming permanently clears local entries, managed media, Trash, drafts and the index. You can also remove local API keys. Reset disconnects iCloud and leaves cloud copies and other devices intact. Reconnecting merges the old entries back in.

## 最新功能 · What’s new in [v1.5.0](https://github.com/crazywoola/banana-journal/releases/tag/v1.5.0)

- **图片与视频**　点编辑器里的照片按钮，可以只保存图片或视频。原件放在与 `Journals/` 并列的 `Media/` 目录，Markdown 以相对路径引用。请先将同步设备都升级到 1.5。
- **[分享卡片](https://banana-journal.pages.dev/#cards)**　点单条记录「更多操作 → 分享卡片」，选择山岚、杏笺或夜读。可改摘录、隐藏日期、选封面，分享一张 PNG。
- **整库打包**　「设置 → 日记与迁移 → 导出整库 ZIP」一次备份。解压后可以直接打开原文，也可以[恢复到另一台设备](Docs/Guide.md#搜索与整库迁移)。

- **Photos and video** · Attach originals even without a caption. Markdown uses relative links to `Media/` alongside `Journals/`. Update all devices to 1.5 before syncing attachments.
- **[Share cards](https://banana-journal.pages.dev/?lang=en#cards)** · Select 分享卡片 in an entry’s menu. Edit an excerpt, pick a cover or hide the date, then share a PNG in one of three styles.
- **Library ZIP** · One export includes daily Markdown, originals, SQLite and Trash. Unzip the archive to read your notes or restore them on another device.

<p align="center"><a href="https://banana-journal.pages.dev/#cards"><img src="Site/assets/card-hills.webp" width="29%" alt="山岚 · Hills"> <img src="Site/assets/card-apricot.webp" width="29%" alt="杏笺 · Apricot"> <img src="Site/assets/card-ink.webp" width="29%" alt="夜读 · Night"></a></p>

[从河边的一次散步说起](https://banana-journal.pages.dev/#video) · [A walk by the river](https://banana-journal.pages.dev/?lang=en#video) · [下载视频 / MP4](https://banana-journal.pages.dev/assets/intro-zh.mp4) · [英文字幕 / English subtitles](https://banana-journal.pages.dev/assets/intro-en.vtt)

<a name="从源码运行"></a>

## 从源码运行 · Build from source

打开 [BananaJournal.xcodeproj](BananaJournal.xcodeproj)。首次构建需要联网下载 Mac 更新框架 Sparkle。构建无需 API 密钥，修改工程结构时才需要 XcodeGen。

Open [BananaJournal.xcodeproj](BananaJournal.xcodeproj). The first build downloads Sparkle for Mac updates. You can build without API keys. You only need XcodeGen when changing the project structure.

| 目标 · Target | 简体中文 | English |
| --- | --- | --- |
| Mac | 选择 BananaJournalMac 和 My Mac，按 ⌘R。也可运行 `Scripts/build-mac.sh`。 | Select BananaJournalMac and My Mac, then press ⌘R. Alternatively, run `Scripts/build-mac.sh`. |
| iPhone 模拟器 · Simulator | 选择 BananaJournalIOS 和已安装的 iPhone 模拟器，⌘R 运行，⌘U 测试。 | Choose BananaJournalIOS and an installed iPhone simulator. Press ⌘R to run or ⌘U to test. |
| iPhone 真机 · Device | 在 Xcode 登录 Apple 账户，连接并信任设备，开启开发者模式。为 BananaJournalIOS 启用自动签名，选择自己的 Team，必要时换用唯一的 Bundle ID。选中手机，按 ⌘R。 | Sign in to Xcode with your Apple Account, connect and trust the phone, then enable Developer Mode. Enable automatic signing for BananaJournalIOS, select your team and use a unique bundle ID if needed. Select the phone and press ⌘R. |

把个人签名设置保存在 Git 忽略的 `Config/Signing.local.xcconfig`，详见[签名说明](CONTRIBUTING.md#签名和发布)。<br>
Keep your local signing settings in `Config/Signing.local.xcconfig`, which Git ignores. See the [signing guide](CONTRIBUTING.md#签名和发布).

```sh
swift test
Scripts/test-workspace.sh
Scripts/test-editor.sh
python3 Scripts/check-secrets.py --all
```

[参与开发 / Contributing](CONTRIBUTING.md) · [更新说明 / Release notes](https://github.com/crazywoola/banana-journal/releases/tag/v1.5.0) · [设计 / Design](Docs/Design.md) · [安全与隐私 / Security](SECURITY.md) · [发布流程 / Releases](Docs/Release.md) · [MIT](LICENSE) · [Sparkle 许可证 / License](Docs/Sparkle-LICENSE.txt)
