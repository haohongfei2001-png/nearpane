# 原生证据索引

所有图片均为正式0.0.9（129）原生界面的实际系统截图，没有重画UI。主要观察窗口为2026-12-09 20:15:46–20:46:38北京时间。源码固定 ef3ba8739587fe2cc17217132878a9bd9b20d6f9。2倍像素截图与文档中的逻辑pt不要混用。

| 图片 | 内容与用途 |
|---|---|
| [01](01-first-launch-modules.png) | 新资料首次主窗口进入模块 |
| [02](02-five-modules-note.png) | 五模块启用时的四常用+更多与纯正文记事本比例 |
| [03](03-narrow-screenshot-target.png) | 自建资料20×340 pt截图拟合成极窄可点击图像 |
| [04](04-screenshot-failure-feedback.png) | 在不支持网页附加的TextEdit场景触发失败后的灰色微小反馈；不是网页功能失败证据 |
| [05](05-file-position-before.png) / [06](06-file-position-return.png) | 资料20附近切页后返回资料40顶端 |
| [07](07-disabled-note-destination.png) | 停用记事本标题实际打开截图仓库 |
| [08](08-music-settings.png) | 音乐设置中所见权限及分组；无真实播放/歌词复核结论 |
| [09](09-top-sidebar.png) | 顶部布局；此前截图按2分钟暂存设置退出板面，空板不是数据丢失 |
| [10](10-fullscreen-note.png) | TextEdit原生全屏中的Nearpane记事本 |
| [11](11-long-task-warehouse.png) | 长待办编辑末尾仅见6–10行，主窗大片空间未用于该内容 |
| [12](12-accumulated-tasks-sidebar.png) | 长未完成条目与已完成历史占据侧栏首屏，新短未完成在后 |

结构化证据：

- note-undo-summary.json：跨表面正文与Undo状态。
- task-delete-observation.json：合成条目删除及实际撤销结果。
- task-filter-observation.json：未完成筛选离页返回变全部。
- file-position-observation.json：返回前后可见文件与几何。
- module-entry-observation.json：停用memo后误跳、常用替换及恢复。
- capture-default-observation.json：默认改区域后仍为三个显式模式；未把合法模式选择当错误。
- top-layout-observation.json：顶部板面逻辑几何。
- system-stage-1.json、system-fullscreen.json、system-fullscreen-note.json、system-return.json：小竖栏、临时展开、全屏进入/退出及正文保留。
- tasks-accumulation.json、task-sidebar-observation.json、tasks-snapshot-summary.json：真实UI建立24条合成任务，20完成/4未完成；正文增量仍可能位于journal，单看快照空正文不能判数据丢失。
- file-collection-summary.json：41原件与41保存副本全部哈希一致。
- session-summary.json：成品身份、时间、运行环境及最终恢复情况。
- resource-summary.json：短工况36次采样的数值与适用范围。

原始AX树与工具请求留作本轮临时操作记录；公开材料只使用相关且合成的内容。不公开私人浏览器草稿、真实下载或个人歌曲数据。所有“操作成功”均以对应UI/内容变化为准，不仅依赖事件投递或AX返回0。
