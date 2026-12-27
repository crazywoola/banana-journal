<p align="center"><img src="Site/assets/mark.png" width="72" alt="Banana Journal"></p>
<h1 align="center">Banana Journal · 蕉记</h1>
<p align="center">Jot down a thought today. Follow its links to see where it takes you.</p>
<p align="center"><a href="README.md">简体中文</a> · <strong>English</strong> · <a href="https://banana-journal.pages.dev/?lang=en#demo">Try the demo</a> · <a href="https://banana-journal.pages.dev/?lang=en#video">Watch the video (1:03)</a> · <a href="https://github.com/crazywoola/banana-journal/releases/latest">Download for Mac</a> · <a href="Docs/Guide.md">Detailed guide in Chinese</a></p>

![Hills and a small house](Site/assets/hills.png)

Banana Journal is a native journal for Mac and iPhone. Write offline without an account. Each day lives in a readable Markdown file. A rebuildable SQLite index powers search. Connect your own iCloud Drive folder to use the same library on another device. The app interface is currently in Simplified Chinese.

## What’s new in [v1.4.1](https://github.com/crazywoola/banana-journal/releases/tag/v1.4.1)

- **Calendar** · A dot marks each day with an entry. Tap anywhere in a date’s cell, even in the sixth row on iPhone.
- **Appearance** · Preview Light, Dark, or System while Settings is open.
- **Editor** · The toolbar sits apart from your text, and the active field is easier to spot as you write or search.

[Watch *A walk by the river* with English subtitles](https://banana-journal.pages.dev/?lang=en#video) · [Download MP4](https://banana-journal.pages.dev/assets/intro-zh.mp4) · [English subtitles](https://banana-journal.pages.dev/assets/intro-en.vtt)

## Install

- **Mac** · Requires macOS 14 or later on Apple silicon or Intel. Download the [1.4.1 universal disk image](https://github.com/crazywoola/banana-journal/releases/download/v1.4.1/BananaJournal-1.4.1-universal.dmg) and its [SHA-256 checksum](https://github.com/crazywoola/banana-journal/releases/download/v1.4.1/BananaJournal-1.4.1-universal.dmg.sha256). In your download directory, run `shasum -a 256 -c BananaJournal-1.4.1-universal.dmg.sha256` and look for OK. Quit any previous version, open the DMG and drag 蕉记 into Applications.
- **Updates** · Users of 1.3 or earlier must install once by hand. Starting with 1.4, choose 蕉记 → 检查更新… to check GitHub Releases. Enable 自动检查更新 for periodic checks. Automatic checks are off by default, and installation requires confirmation.
- **iPhone** · Requires iOS 17 or later and Xcode. See [Build from source](#build-from-source) below.

## Write your first entry

1. Choose 先在本机使用 for local storage, or create a private journal folder on iCloud Drive. On a second device, choose 连接已有文件夹 and select the same folder.
2. Type “Walked around the lake at sunset. #walk [[Lake]]”. Press ⌘ Return or tap 记录 to save. Return inserts a line break. Use the pencil to edit in place.
3. In another entry, choose 引用日记 and search for “sunset”. Save, then follow 引用 to the source and 被引用 to later mentions. The topic view and knowledge graph show connections across entries.

| Task | Where to start |
| --- | --- |
| Capture a thought | Use the Mac menu bar, ⌘N for the composer or ⇧⌘F for focused writing. Use ⌘+ and ⌘− to change type size. Native text input, system dictation and Markdown preview are supported. |
| Find a note | Press ⌘F and filter by date, mood, star or topic. Manage nested tags, remove a tag from many entries or move selected entries to Trash. |
| Import Logseq | In settings, select 导入 Logseq 日记. Choose the graph or its journals folder. Review the proposed changes before importing. The original Markdown and Org files stay untouched. |
| Revisit a thought | 发现 suggests connections locally. Optional 关联洞察 lets you review the selected text before sending it to OpenAI or DeepSeek. |
| Migrate or recover | Export Markdown for reading. Use JSON or a SQLite export to preserve entry IDs, links and Trash. Restore a BAK as copies while keeping the current versions. Rebuild the index after editing Markdown externally. |

## Files and privacy

- Markdown, SQLite and exports are plain text. Choose a private folder. iCloud keeps daily files in `Journals/`, per-device database snapshots in `Database/` and up to three previous snapshots per device in `Backups/`. Sync merges snapshots. Edit local journals and preserve the comment separators.
- In 设置 → 关联洞察, each provider has a separate local Keychain item and model choice. Select a preset, enter a model ID or fetch text model candidates from the provider. Fetching models sends no entries. Only after your confirmation do the selected dates and text go to the chosen provider. API charges may apply.
- In 设置 → 重置工作区, export a JSON backup first if needed. Typing `RESET` and confirming permanently removes the current device's entries, Trash, drafts and index. It disconnects iCloud and leaves cloud copies and other devices intact. Reconnecting restores entries. You can also opt to remove local API keys.

## Build from source

Open [BananaJournal.xcodeproj](BananaJournal.xcodeproj). The first build downloads Sparkle for Mac updates. Development requires no API keys. XcodeGen is only needed when changing the project structure.

| Target | Scheme and steps |
| --- | --- |
| Mac | Choose BananaJournalMac and My Mac, then press ⌘R. Alternatively run `Scripts/build-mac.sh` for a local build. |
| iPhone Simulator | Select BananaJournalIOS and an installed iPhone simulator. Press ⌘R to run or ⌘U to test. |
| Physical iPhone | Sign in to Xcode, trust the connected device and enable Developer Mode. Enable automatic signing for BananaJournalIOS, select your team and use a unique bundle ID if necessary. Select the phone and press ⌘R. Keep team settings in the ignored `Config/Signing.local.xcconfig`. |

```sh
swift test
Scripts/test-workspace.sh
Scripts/test-editor.sh
python3 Scripts/check-secrets.py --all
```

[Contributing](CONTRIBUTING.md) · [Release changes and tests](Docs/Changes-1.4.md) · [Design](Docs/Design.md) · [Security](SECURITY.md) · [Release process](Docs/Release.md) · [MIT](LICENSE) · [Sparkle license](Docs/Sparkle-LICENSE.txt)
