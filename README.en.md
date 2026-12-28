<p align="center"><img src="Site/assets/mark.png" width="72" alt="Banana Journal"></p>
<h1 align="center">Banana Journal · 蕉记</h1>
<p align="center">
  <a href="README.md">中英对照 · Bilingual README</a> · <a href="https://github.com/crazywoola/banana-journal/releases/latest">Download for Mac</a> · <a href="https://banana-journal.pages.dev/?lang=en#demo">Try the demo</a> · <a href="https://banana-journal.pages.dev/?lang=en#video">Watch the video (1:03)</a> · <a href="Docs/Guide.md">Guide in Chinese</a>
</p>
<p align="center"><a href="https://buymeacoffee.com/pinkbanana">☕ Buy Me a Coffee</a></p>

**Banana Journal (蕉记)** is a free, open-source Markdown journal app built natively for Mac and iPhone. It’s available under the [MIT license](LICENSE). Write and search offline without an account. The app saves one Markdown file per day on your device. Link entries across days and follow backlinks to see how an idea developed.

![A cottage in the hills](Site/assets/hills.png)

## Installation

The app interface is in Simplified Chinese. These instructions use the labels you’ll see on screen. Reloading the web demo clears its entries.

- **Mac · macOS 14+** — [Download the universal DMG](https://github.com/crazywoola/banana-journal/releases/download/v1.5.0/BananaJournal-1.5.0-universal.dmg) for Apple silicon or Intel. Quit the previous version, open the DMG and drag 蕉记 into Applications.
- **iPhone · iOS 17+** — Use Xcode on a Mac to [build and install the iPhone app](#build-from-source).

**Verify the download** · Save the [SHA-256 checksum](https://github.com/crazywoola/banana-journal/releases/download/v1.5.0/BananaJournal-1.5.0-universal.dmg.sha256) next to the DMG. Run this command in that folder and look for `OK` before installing.

```sh
shasum -a 256 -c BananaJournal-1.5.0-universal.dmg.sha256
```

**Mac updates** · If you’re on 1.3 or earlier, install once by hand. From 1.4 onward, choose 蕉记 → 检查更新… to check GitHub Releases. Automatic checks are off by default. Installation requires confirmation.

## Write your first entry

1. **Choose storage.** Select 先在本机使用 to start offline. You can connect iCloud Drive later.
2. **Save a thought.** Type `Next time, catch the sunset here. #walk [[Lake]]`. Tap 记录 or press ⌘ Return to save. Return adds a line break. Tap the pencil to edit.
3. **Link a follow-up.** When you write “Finally caught it today,” choose 引用日记, search for “sunset” and select the earlier entry. Save, then follow 引用 to the original. Its 被引用 list links back to the follow-up.

## Writing and review

- **Quick capture** · Write from the Mac menu bar. Press ⌘N to focus the editor in the main window. Press ⇧⌘F to enter focus mode, where ⌘+ and ⌘− resize the text. System dictation and Markdown preview are available.
- **Full-text search** · Press ⌘F or tap the magnifying glass. Separate words with spaces to match all of them. Filter by date, mood, star and topic.
- **Topics and knowledge graph** · Open `#walk` or `[[Lake]]` to find related entries. The graph connects topics that appear together. Use 标签管理 to manage nested tags, remove tags in bulk or move entries to Trash.
- **Weekly review** · Start a task with `- [ ]` to add it to your to-do list. Open 一周回顾 to revisit the past seven days of entries, topics and tasks.

## FAQ

### How do I edit my Markdown files?

Banana Journal saves each day’s entries in a local `YYYY-MM-DD.md` file. You can rebuild the SQLite search index at any time. On Mac, choose 设置 → 日记与迁移 → 在访达中打开日记 to open the folder in Finder. On iPhone, go to Files → On My iPhone → 蕉记 → Journals. Keep the HTML comments between entries when editing, then choose 重新读取 Markdown to reload your changes.

### How do I sync Mac and iPhone?

Choose [在 iCloud 创建日记库](Docs/Guide.md#icloud-文件与历史版本) on one device and pick a private iCloud Drive location. On the other, choose 连接已有文件夹 and select the same 蕉记 folder. Devices merge SQLite snapshots in `Database/`. The Markdown files in iCloud’s `Journals/` folder are one-way backups. Make edits in your local files. Each device keeps up to three previous snapshots in `Backups/`.

### Can I import Logseq journals?

Yes. In [设置 → 导入 Logseq 日记](Docs/Guide.md#文件与迁移), choose your graph or its `journals/` folder. Review the entries before confirming the import. Each top-level block in a Markdown or Org journal becomes an entry. The importer leaves the original files untouched. It skips attachments and remote images.

### What does the app send to AI providers?

发现 (Discover) finds related entries on your device without an API key. For optional AI insights, enter your OpenAI or DeepSeek key in [设置 → 关联洞察](Docs/Guide.md#发现与关联洞察). Each key stays in a separate local Keychain item. You can choose a preset, enter a model ID or fetch a list of models without sending any entries. The app sends the dates and text of selected entries to your provider only after you review and confirm them. API charges may apply.

### How do I back up or move my journal?

**The app does not encrypt journal files, SQLite databases or exports. Keep them in a private folder.** Choose 设置 → 日记与迁移 → 导出整库 ZIP to save your Markdown originals, media, SQLite snapshot and Trash in one archive. Unzip it and choose 从解压的整库文件夹恢复 to merge it into a library. Restoring a previous version with 从 BAK 找回旧版本 adds a copy and keeps the current entry.

### Does resetting delete iCloud backups?

No. You can export a library ZIP first in 设置 → 重置工作区. Typing `RESET` and confirming permanently clears local entries, managed media, Trash, drafts and the index. You can also remove local API keys. Reset disconnects iCloud and leaves cloud copies and other devices intact. Reconnecting merges the old entries back in.

## What’s new in [v1.5.0](https://github.com/crazywoola/banana-journal/releases/tag/v1.5.0)

- **Photos and video** · Attach originals even without a caption. Markdown uses relative links to `Media/` alongside `Journals/`. Update all devices to 1.5 before syncing attachments.
- **[Share cards](https://banana-journal.pages.dev/?lang=en#cards)** · Select 分享卡片 in an entry’s menu. Edit an excerpt, pick a cover or hide the date, then share a PNG in one of three styles.
- **Library ZIP** · One export includes daily Markdown, originals, SQLite and Trash. Unzip the archive to read your notes or restore them on another device.

<p align="center"><a href="https://banana-journal.pages.dev/#cards"><img src="Site/assets/card-hills.webp" width="29%" alt="山岚 · Hills"> <img src="Site/assets/card-apricot.webp" width="29%" alt="杏笺 · Apricot"> <img src="Site/assets/card-ink.webp" width="29%" alt="夜读 · Night"></a></p>

[Watch *A walk by the river* with English subtitles](https://banana-journal.pages.dev/?lang=en#video) · [Download MP4](https://banana-journal.pages.dev/assets/intro-zh.mp4) · [English subtitles](https://banana-journal.pages.dev/assets/intro-en.vtt)

## Build from source

Open [BananaJournal.xcodeproj](BananaJournal.xcodeproj). The first build downloads Sparkle for Mac updates. You can build without API keys. You only need XcodeGen when changing the project structure.

| Target | Scheme and steps |
| --- | --- |
| Mac | Select BananaJournalMac and My Mac, then press ⌘R. Alternatively, run `Scripts/build-mac.sh`. |
| iPhone Simulator | Choose BananaJournalIOS and an installed iPhone simulator. Press ⌘R to run or ⌘U to test. |
| Physical iPhone | Sign in to Xcode with your Apple Account, connect and trust the phone, then enable Developer Mode. Enable automatic signing for BananaJournalIOS, select your team and use a unique bundle ID if needed. Select the phone and press ⌘R. |

Keep your local signing settings in `Config/Signing.local.xcconfig`, which Git ignores. See the [signing guide](CONTRIBUTING.md#签名和发布).

```sh
swift test
Scripts/test-workspace.sh
Scripts/test-editor.sh
python3 Scripts/check-secrets.py --all
```

[Contributing](CONTRIBUTING.md) · [Release notes](https://github.com/crazywoola/banana-journal/releases/tag/v1.5.0) · [Design](Docs/Design.md) · [Security](SECURITY.md) · [Release process](Docs/Release.md) · [MIT](LICENSE) · [Sparkle license](Docs/Sparkle-LICENSE.txt)
