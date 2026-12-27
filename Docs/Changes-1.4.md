# 蕉记 1.4 · 功能与验证

[中文首页](../README.md) · [English](../README.en.md) · [引用与设计来源](References.md) · [界面规范](Design.md)

## 12 个问题修复

先在 1.3.0 的独立测试库复现下列问题，再将用例加入 [JournalCore 测试](../Tests/JournalCoreTests)。可用 `swift test --filter 用例名` 单独验证。所有输入均为合成数据。

| 场景 | 现在的行为 | 回归用例 |
| --- | --- | --- |
| 1. 同步快照名的设备 UUID 改为小写 | 按编号识别并原位更新，避免同步失败 | `testOwnSnapshotWithLowercaseReplicaIDUpdatesInPlace` |
| 2. 另一连接更新 SQLite 后缓存过期 | 检测数据库版本变化，重新核对增量索引 | `testIncrementalIndexRechecksCacheAfterAnotherHandleCommits` |
| 3. 索引表还在但缺失部分行 | 重开时发现并修复缺漏，检索可找回原文 | `testReopenRepairsPartialSearchIndex` |
| 4. 批量保存途中外部改写私有索引 | 提交前复核，保留外部修改和恢复日志 | `testExternalIndexEditDuringBatchCommitIsNotOverwritten` |
| 5. 长日记超过预览限制后待办消失 | 即使预览简化，仍逐行识别待办 | `testLongJournalStillAppearsInTaskReview` |
| 6. Logseq 同行三反引号吞掉后续块 | 区分同行代码和跨行围栏 | `testInlineTripleBackticksDoNotSwallowFollowingBlocks` |
| 7. 代码样例中的 id:: 被当成 Logseq 块编号 | 只读取代码之外的属性 | `testCodeSampleIDDoesNotConnectIndependentBlocks` |
| 8. id:: 位于块首行时，移动编辑后重复导入 | 追踪稳定来源编号，兼容旧记录 | `testPropertyFirstBlockRetainsIDWhenMovedAndEdited` |
| 9. 未配对的反引号遮蔽标签 | 保留后续普通文本中的标签 | `testUnpairedTicksCannotHideSubsequentTags` |
| 10. 移除标签误删带嵌套括号的 URL 锚点 | 保留完整 Markdown 链接 | `testRemovingTagKeepsNestedParenthesesInMarkdownLink` |
| 11. 多行代码示例产生虚假的图谱边 | 排除示例内双链，只分析正文 | `testOnlyProseAroundMultilineCodeCreatesEdges` |
| 12. 缩进示例里的双链被计入批量删除 | 预览和批量操作排除代码示例 | `testIndentedExamplesAreExcludedFromBulkTopicActions` |

## 交互改进

1. 收起侧栏时切换成 76 点图标栏。展开按钮和日期标题各自定位，专注写作时隐藏导航。
2. 在 760 × 535 的最小 Mac 窗口中直接访问常用页面，紧凑栏无需滚动。悬停可读操作名称。
3. 统一下拉箭头、选中状态和菜单间距。模型下拉框整行可点。
4. 弹窗共用标题、关闭按钮、边距和滚动区，长内容可滚动，底部操作保留。
5. 搜索框统一清除操作。侧栏收起或键盘收起后仍可从筛选区解除条件。
6. 侧栏和正文的日期选择使用相同的日历控件，心情筛选与记录使用同一套图标及名称。
7. 在编辑器里按日期或正文搜索原记录，直接插入引用，行内编辑隐藏当前条目。
8. 自动汇总「引用」与「被引用」，从详情逐层返回，保留原来的筛选和草稿。
9. 供应商切换时清除未保存的密钥输入，恢复各自的模型选择。可以刷新模型列表或手动填写。
10. 核对页明确展示模型、收件方和计费提示，发送前能调整条目和模型。
11. 选择待分析的记录时，将搜索移到后台并丢弃过期结果，连续输入时只展示当前查询。
12. 主题筛选过渡期间禁用失效的批量操作。图谱根据可用高度和宽度选择布局。

## 验证路径

- [原生输入检查](../Tests/NativeEditor) 覆盖组词、选区、撤销、编辑器链接与预览交互。
- [工作区检查](../Tests/Workspace/main.swift) 覆盖断开备份、重建索引、重置与恢复、反向引用和供应商偏好。
- [模拟器测试](../Tests/iOSUI) 覆盖写作、整理、引用与回链、图谱、发现、密钥切换、标签删除与恢复、重置和重启。
- [供应商测试](../Tests/JournalCoreTests/InsightProviderTests.swift) 使用模拟网络响应检查模型筛选、接口选择、错误处理与重定向。测试不会向外部服务发送日记。
- Mac 更新通过签名的 [Sparkle 订阅源](https://github.com/crazywoola/banana-journal/releases/latest/download/appcast.xml) 读取最新正式版本，见[发布流程](Release.md)。

### 一次本地验证

在 1.3.0 的合成库上复现了上面 12 个问题。1.4.0 的本地检查覆盖 168 项核心测试、90 项工作区检查、80 项 Mac 编辑检查、27 项 iPhone 原生编辑检查和 8 项模拟器界面测试。供应商请求使用模拟响应，未使用付费账户。

使用 [SearchBenchmark](../Tests/SearchBenchmark/main.swift) 检查 5,000 条合成记录，19 组搜索结果与逐条匹配一致。本机首次建索引用时 1.87 秒，单条编辑后增量更新用时 36 毫秒，检索中位耗时 1.18 毫秒。不同设备、正文长度与搜索条件会影响结果。
