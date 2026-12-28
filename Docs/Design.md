# 蕉记界面规范

从 [DesignTokens.swift](../App/Design/DesignTokens.swift) 调整全局样式，Mac、iPhone 和菜单栏快捷记录共用这一份定义。原生编辑器也直接读取这些颜色。插画和应用图标的源文件见[视觉资产](Artwork.md)。

## 图片、视频与卡片

每个场景各选取了 20 件 Dribbble 作品，逐项记录适用的细节和取舍。

- [在编辑器添加附件](EditingInspiration.md)时沿用原生输入区，缩略图独占一行。移除按钮留在缩略图上，避免挡住光标和输入法候选词。
- [在时间线回看](PreviewInspiration.md)时，照片与视频按添加顺序排列。视频先显示静帧和时长，点开才播放。相邻的文字记录保持原有间距。
- [把记录做成卡片](CardInspiration.md)时，山岚沿用首页的手绘风景，杏笺适合短句，夜读用深青底衬出浅色文字。可在[官网切换三种纸张](https://banana-journal.pages.dev/#cards)。

## 颜色与排版

| 需要调整的部分 | 对应定义 | 用法 |
| --- | --- | --- |
| 窗口、侧栏、输入区 | Color.canvas、panel、paper | 由底色到前景分层。浅色用暖白，深色用蓝灰。 |
| 正文、说明、占位文字 | Color.ink、quiet、hint | 正文和链接在纸面、底色上都要可读。 |
| 选中、链接、悬停 | Color.selection、leaf、linkHover | 菜单高亮、正文链接和鼠标悬停共用绿色系。 |
| 警示和异常 | Color.caution、cautionPanel | 用图标和说明传达问题，保留文字对比度。 |
| 主操作、记录按钮 | Color.pine 与 onPine、honey 与 onHoney | 背景与前景成对使用，深色主题会同时切换。 |
| 字号与字重 | JournalStyle.TypeStyle | 日期、页标题、段标题、正文、辅助信息和数字分别定义。 |
| 间距与圆角 | JournalStyle.Space、Radius | 间距以 4、8、12、16、24、32 点为基础。区分工具、行、按钮、卡片和编辑框。 |
| 响应式布局 | JournalStyle.gutter、windowInset、topicSplit、readingWidth | 按可用内容宽度分栏。Mac 窗口变窄时也使用单栏。 |
| Mac 侧栏 | JournalStyle.sidebar、compactSidebar、compactRowHeight、compactRowSpacing | 展开 228 点，收起 76 点，留出 Mac 窗口控制按钮的位置。最小窗口 760 × 535 下，紧凑栏应完整显示待办和待整理两行。 |
| 图标和心情 | JournalIcon、JournalMood | 图标取自 SF Symbols。心情保留原始 emoji，显示名称用于辅助功能。 |

外观默认跟随系统，也可在设置里固定浅色或深色。外观、专注字号和字体偏好只在本机保存。调整颜色时，检查系统和应用分别处于不同模式的情况。输入法组词时应保留候选区、选区和撤销历史。

## 共享控件

[Appearance.swift](../App/Views/Appearance.swift) 统一管理菜单、搜索和弹窗。菜单内容保留系统原生行为，弹窗沿用日记纸面的浅深色配色。

| 操作 | 组件 | 交互约定 |
| --- | --- | --- |
| 选择菜单 | `JournalMenuLabel`、`.quietMenu()` | 只显示一枚下拉箭头。使用内嵌 Picker 表示当前选择。模型等长值可填满整行，超长时保留首尾。 |
| 工具按钮 | `ToolButton`、`JournalMenuIcon` | 图标按钮与图标菜单共用尺寸、悬停和选中反馈。纯图标提供明确的无障碍标签。 |
| 搜索框 | `JournalSearchField` | 统一放大镜、焦点描边、清空键和键盘行为。在 Mac 按 Esc 清除条件并退出焦点。 |
| 弹出内容 | `.journalPopover()`、`JournalMoodPicker` | 日期与心情弹出内容四周留 16 点空白。快速记录和行内编辑共用心情选择器。 |
| 面板 | `JournalSheetHeader`、`.sheetSize()` | 单页标题靠左，关闭按钮靠右，iPhone 显示系统拖动手柄。多步面板保留上一级入口。 |
| 数量 | `JournalCount` | 圆角数字徽标使用等宽数字，选中行切换前景和背景色。 |

## 日期与输入

`JournalStyle.CalendarMetrics` 分开定义日期圆直径、整格行高与字号。星期和日期共用七列。数字采用等宽数字字形，居中放在圆内。圆下方间隔 2 点，再为 3 点记录标记预留固定空间。无记录时保持空位，悬停和选中只改变圆的填色。

| 位置 | 圆直径 | 行高 | 数字字号 |
| --- | --- | --- | --- |
| Mac 侧栏 | 24 | 32 | 13 |
| Mac 日期弹窗 | 30 | 38 | 14 |
| iPhone | 34 | 44 | 15 |

日记列表沿用系统滚动条。侧栏、日期面板、原生输入框与预览隐藏内部滚动条，保留滚动和光标跟随。Mac 上短草稿将滚轮交给外层日记列表，长草稿滚动时保持可用行宽。

让系统按可用空间决定日期面板弹出方向。高度不足时先缩减星期标题留白，再允许滚动。日期点击区域保持原尺寸。当前月份由面板保存，避免从五行翻到六行时跳回本月。Mac 展开侧栏日历后会滚动到日历位置，底部的回收站和设置保持固定。

设置页的外观选项用同一套颜色画出缩略图，选中时用勾和描边共同标识。参考 Jordan Hughes 的 [Appearance settings](https://dribbble.com/shots/24366677-Appearance-settings-Untitled-UI) 和 Keitoto 的 [Workedin](https://dribbble.com/shots/22132381-Workedin-Job-Board-Mobile-App-Application-Form) 的选择器与表单布局。图形使用 SwiftUI 原生绘制。

单行输入框与搜索使用 `.journalField(focused:)`，最小高度为 Mac 38 点、iPhone 44 点。写作区共用 `.paperSurface(focused:radius:)`，聚焦时描边向内加粗，保持文本、选区和工具栏的位置。密钥仍由原生 SecureField 接收。

## 导航与写作

- Mac 侧栏按钮固定在窗口左上方，独立于滚动正文和日期标题。收起后可直接进入常用页面，在图标上悬停查看名称，点搜索可展开并定位到搜索框。专注写作时隐藏整栏。
- 日记页会显示当前生效的搜索词和心情。点单个条件可单独清除，空结果页的「清除筛选」保留所在日期、专题或回收站。
- 标签管理、知识图谱、发现共用主窗口的导航区域。返回日记时保留当前筛选和草稿。在窄屏查看标签详情时，顶部返回键先回标签列表。
- 井号表示标签，链环表示双链。含有两种引用的条目会列出各自数量，记录总数按条目去重。标签列表和详情可独立滚动。
- [日记引用](References.md) 将一条记录连接到另一条记录。查找、预览和返回原文时保留正在写的内容。
- 取景框进入专注写作，左箭头返回。加减号仅调整字号，「字体」菜单调整字形，「Aa」打开 Markdown 工具。Mac 系统全屏使用窗口绿钮。关闭按钮只用于临时面板。
- 「发现」分组在本机生成。卡片显示关联依据、记录数和时间跨度。查看原文、加星标、换一组都在本机完成。点「关联洞察」后进入发送前的选择页，必须再明确点击发送才会发起请求。

## 修改后验证

先用合成日记检查浅色与深色、空库与大量主题、Mac 窄窗、iPhone 键盘弹出和长标题。再运行 `swift test`、`Scripts/test-editor.sh --ios` 和 BananaJournalIOS 界面测试。界面测试只在模拟器上运行，以临时库演练回收与恢复。请勿在真实日记库上执行删除测试，截图也只用虚构内容。
