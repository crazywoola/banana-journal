<p align="center"><a href="README.md">简体中文</a> · <strong>English</strong></p>
<p align="center"><img src="Site/assets/mark.png" width="68" alt="Banana Journal"></p>

# Banana Journal

**Banana Journal (蕉记) is an open-source Markdown journal for Mac and iPhone.** Jot down a thought and the app saves it in a daily file on your device. Write and search offline without an account. Import existing Logseq journals and optionally sync through iCloud Drive.

**[Download for Mac](https://github.com/crazywoola/banana-journal/releases/download/v1.6.2/BananaJournal-1.6.2-universal.dmg)** · [Try it online](https://banana.verismo.work/?lang=en) · [Watch the 63-second demo](https://banana.verismo.work/?lang=en#video)

## Start with one entry

> Bring binoculars next time I walk by the river. I want a closer look at that egret. #walks [[Birding]]

Tap Record (记录) or press **⌘ Return** to save. Return inserts a new line. Tap the pencil to edit in place, or press **⇧⌘F** to write in focus mode. You can also capture a mood with a photo or video.

When the egret returns, choose Reference Entry (引用日记) and search for “binoculars” to link your new observation to the original. A backlink takes you from that first thought to the follow-up. Tap `#walks` to revisit past walks or open the graph to see which topics appeared alongside `[[Birding]]`.

To add a task, write `- [ ] Send the weekly report` in an entry. In Tasks (待办事项), pick today, tomorrow or a week from today, or choose a date on the calendar and turn on Set Time (指定时间). You can also append `SCHEDULED: 2026-12-31 09:30` to the line. Check it off when you’re done.

## Installation and updates

The app interface is currently in Simplified Chinese on both platforms.

| Platform | How to install |
| --- | --- |
| Mac · macOS 14 or later | Open the universal DMG and drag 蕉记 into Applications. Supports Apple silicon and Intel. From 1.4 onward, choose 蕉记 → 检查更新… to check for updates. |
| iPhone · iOS 17 or later | Build from source with Xcode on a Mac. |

**[1.6.2 release notes and checksum](https://github.com/crazywoola/banana-journal/releases/tag/v1.6.2)**

- Weekly Review (一周回顾) on Mac fits four topics without scrolling. On smaller iPhones, the button to start a weekly entry stays in view as you scroll.
- Tap anywhere in a day’s column on the weekly chart, even above the bar, to open that day’s entries.
- To connect an iPhone to an existing library, go to Browse → iCloud Drive → 蕉记 and tap Open in the upper right. The app also recognizes the library’s parent folder. Skip `Journals/`.
- Scrollbars stay clear of the text when you add entries to Insights, set an API key or follow references. The buttons at the bottom have more space around them.

## Frequently asked questions

### Where are entries stored? Can I edit them outside the app?

Banana Journal writes one local `Journals/YYYY-MM-DD.md` file for each day with entries. Relative links point to original photos and videos in `Media/`. SQLite provides full-text search with a rebuildable index.

On Mac, open the local folder from Settings → Journal and Migration (日记与迁移). Keep the HTML comments between entries and the media paths intact. Choose Reload Markdown (重新读取 Markdown) when you return.

### How do I import Logseq journals?

In Settings, choose Import Logseq Journals (导入 Logseq 日记), select your graph or its `journals/` folder and review the preview. Each top-level block in a Markdown or Org journal becomes an entry. The importer leaves your source files intact. Move attachments and remote images separately.

### How do I sync my Mac and iPhone?

1. To set up a library, choose Create Library in iCloud (在 iCloud 创建日记库) and pick a private iCloud Drive folder. The app creates or reuses a subfolder named 蕉记 inside it.
2. On the other device, choose Connect Existing Folder (连接已有文件夹) and select the same 蕉记 folder. On iPhone, go to **Browse → iCloud Drive → 蕉记** and tap Open in the upper right. If you created the library inside another folder, open that folder first.

You can also select the folder that directly contains 蕉记. The app will find the library inside. Avoid selecting `Journals/`, which holds only the Markdown files.

Devices merge entries using SQLite snapshots in `Database/`. The Markdown copies in iCloud are one-way backups. Make edits in your local files. `Backups/` keeps up to three previous snapshots per device.

**Update every synced device to 1.5 or later before adding photos or videos.** Earlier versions cannot read snapshots containing media.

### How do I back up or move my library?

Save your drafts, then export the library ZIP (导出整库 ZIP) from Journal and Migration. Unzip it on the new device, choose Restore from Extracted Folder (从解压的整库文件夹恢复) and select the folder containing `BananaJournal.json`. The archive includes Trash and original media. Drafts and API keys stay on the device. Keep journal files, databases and ZIP archives private. They are unencrypted.

### Does Banana Journal send entries to AI providers?

Discover finds related entries locally. For optional AI insights, supply an OpenAI or DeepSeek key. Each key stays in the local Keychain. Only after you review and confirm does the app send the dates and text of your selected entries to that provider. API charges may apply.

You can write without setting up AI. Prefer your own AI tool? If it supports local folders, point it at `Journals/` to read your Markdown files directly. Check what the tool uploads, or copy just the entries you want to share into a separate folder.

The [user guide in Chinese](Docs/Guide.md) covers share cards, restoring previous versions and resetting a workspace.

<details>
<summary>Build from source and contribute</summary>

Open `BananaJournal.xcodeproj` in Xcode. The first build downloads Sparkle for Mac updates. No API key is required to build.

- For Mac, select `BananaJournalMac` and `My Mac`, then press ⌘R.
- For iPhone, select `BananaJournalIOS` and an installed simulator. Press ⌘R to run or ⌘U to test. For a physical device, enable Developer Mode, choose your own development team and enable automatic signing.
- Keep personal signing settings in the Git-ignored `Config/Signing.local.xcconfig`. Run `swift test` to check the core.

Banana Journal uses the MIT license. You can [contribute](CONTRIBUTING.md) or [buy me a coffee](https://buymeacoffee.com/pinkbanana).

</details>
