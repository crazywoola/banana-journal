<p align="center"><strong>简体中文</strong> · <a href="README.en.md">English</a></p>
<p align="center"><img src="Site/assets/mark.png" width="68" alt="蕉记"></p>

# 蕉记

**蕉记（Banana Journal）是一款为 Mac 和 iPhone 开发的开源 Markdown 日记应用。** 随手写几句，按天存成本地文件。无需注册，离线也能记录和搜索。你可以从 Logseq 导入旧日记，按需通过 iCloud 云盘同步。

**[下载 Mac 版](https://github.com/crazywoola/banana-journal/releases/download/v1.6.2/BananaJournal-1.6.2-universal.dmg)**　[官网试写](https://banana.verismo.work/)　[看 63 秒演示](https://banana.verismo.work/#video)

## 从一条记录开始

> 下次来河边，带上望远镜看看那只白鹭。#散步 [[观鸟]]

点「记录」或按 **⌘ Return** 保存。回车换行，点铅笔就能原位修改。想写长一点，按 **⇧⌘F** 进入专注模式。也可以配上心情，或只存一张照片、一段视频。

过几天再看见白鹭，点「引用日记」搜“望远镜”，把新发现和上次的念头连起来。打开原文就能看到后续。点 `#散步` 回看每次散步，或在知识图谱里查看和 `[[观鸟]]` 一起出现过的主题。

想提醒自己做件事，就在日记里写下 `- [ ] 写周报`。在「待办事项」里可以选「今天」「明天」或「一周后」，也可以在月历里选日期、打开「指定时间」。习惯用 Markdown 的话，直接在行尾加上 `SCHEDULED: 2026-12-31 09:30`。做完后勾选即可。

## 安装与更新

两个平台的应用界面目前均为简体中文。

| 平台 | 安装方式 |
| --- | --- |
| Mac · macOS 14 及以上 | 打开通用版 DMG，把「蕉记」拖进「应用程序」。支持 Apple 芯片和 Intel。1.4 起可在「蕉记 → 检查更新…」升级。 |
| iPhone · iOS 17 及以上 | 目前需在 Mac 上用 Xcode 从源码构建。 |

**[1.6.2 更新说明与校验文件](https://github.com/crazywoola/banana-journal/releases/tag/v1.6.2)**

- Mac 的「一周回顾」可以一屏看完四个主题，无需滚动。小屏 iPhone 上，滚动查看主题时仍能点底部按钮写周记。
- 想回看某天的记录，点回顾图里当天那一列的任意位置即可，包括柱子上方的空白。
- iPhone 连接已有库时，进入「浏览 → iCloud 云盘 → 蕉记」，点右上角「打开」。选「蕉记」的上一级目录也能识别已有库，请勿选 `Journals/`。
- 添加关联记录、设置 API 密钥或查看日记引用时，滚动条靠近面板边缘，底部操作按钮周围也多了些留白。

## 常见问题

### 日记保存在哪里？能用其他编辑器打开吗？

每个有记录的日期对应本机一份 `Journals/YYYY-MM-DD.md`。图片和视频原件保存在 `Media/`，正文使用相对路径引用。SQLite 负责全文搜索，索引可以重建。

在 Mac 的「设置 → 日记与迁移」打开本机文件夹。外部编辑时保留记录间的 HTML 注释和附件路径，回到蕉记后点「重新读取 Markdown」。

### 如何把 Logseq 日记导入蕉记？

在「设置 → 导入 Logseq 日记」选择笔记库或 `journals/` 文件夹，核对预览后确认。支持 Markdown 和 Org 日记，每个顶层块成为一条记录。原文件保持不变，附件和远程图片需要另行迁移。

### Mac 和 iPhone 如何同步？

1. 首次建库时，选「在 iCloud 创建日记库」，再选一个私人的 iCloud 云盘目录。应用会在里面创建或使用名为「蕉记」的子文件夹。
2. 在另一台设备上点「连接已有文件夹」，选中同一个「蕉记」文件夹。在 iPhone 上，依次点「浏览 → iCloud 云盘 → 蕉记」，再点右上角「打开」。若「蕉记」位于其他目录内，先打开该目录。

也可以直接选包含「蕉记」的上一级目录，应用会识别其中的日记库。请勿选择库内的 `Journals/`，它只存放 Markdown 日记。

两端通过 `Database/` 中的 SQLite 快照合并记录。云盘里的 Markdown 是单向备份，外部编辑请使用本机文件。`Backups/` 为每台设备保留最近三份历史快照。

**添加图片或视频前，请将所有同步设备升级到 1.5 或更高版本。** 旧版无法读取含附件的快照。

### 怎样备份或换设备？

先保存草稿，在「设置 → 日记与迁移」导出整库 ZIP。到新设备解压后，选择「从解压的整库文件夹恢复」，打开含 `BananaJournal.json` 的目录。备份包含回收站和媒体原件，不含草稿和 API 密钥。日记、数据库和 ZIP 均未加密，请妥善保管。

### 日记会发给 AI 吗？

「发现」在本机查找相关日记。「关联洞察」可选用 OpenAI 或 DeepSeek，密钥分别保存在本机钥匙串。只有核对并确认发送后，选中记录的日期和正文才会发给所选供应商，可能产生 API 费用。

写日记无需配置 AI。如果更喜欢自己的 AI 工具，可以在支持本地文件夹的工具中打开 `Journals/`，直接读取 Markdown。授权前请确认工具会上传哪些内容。只想分享几篇时，可单独复制出来。

更多操作见[使用手册](Docs/Guide.md)，包括分享卡片、找回旧版本和重置工作区。

<details>
<summary>从源码运行与参与开发</summary>

用 Xcode 打开 `BananaJournal.xcodeproj`。首次构建需要联网下载 Mac 更新框架 Sparkle。构建无需 API 密钥。

- Mac 选择 `BananaJournalMac` 和 `My Mac`，按 ⌘R。
- iPhone 选择 `BananaJournalIOS` 和已安装的模拟器，按 ⌘R 运行或 ⌘U 测试。真机需开启开发者模式，选择自己的开发团队并启用自动签名。
- 个人签名设置放在 Git 忽略的 `Config/Signing.local.xcconfig`。运行 `swift test` 检查核心功能。

蕉记采用 MIT 许可证。欢迎[参与开发](CONTRIBUTING.md)或[请我喝杯咖啡](https://buymeacoffee.com/pinkbanana)。

</details>
