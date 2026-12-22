# 原生黄钮后的 AX responder 实验

[GitHub Actions 46515702800](https://github.com/haohongfei2001-png/nearpane/actions/runs/46515702800) 运行于 `4237465725aded722764ee5d3589e2afb3b5485a` 的独立 hosted 夹具。运行返回 INCOMPLETE。完整上传物的 31 个文件按原路径与 SHA-256 登记在 manifest.json，大于 4 KiB 的文件用 gzip 无损保存。

原 FixtureA 进程 PID 2313，birth 1796073725115523，原窗口 51。正常可见时已绑定文档的 AXTextField。用户黄钮夹具取得两份原窗、最小化和 home 读数。唯一一次将原 AXMinimized 置 false 返回 0。紧接着完整 Space 目录从 [1,4,5,6,7,8,9,11,12,14,15] 变为 [1,4,5,6,7,8,9,11,12,14,15,17]，试验在此终止。原进程首尾 PID/birth 一致，前台 AXFocusedWindow 前读为 noValue（−25212），后读为 cannotComplete（−25204）。中止后的被动读取再次见到原目录。此读数仅说明后来恢复。

普通 HIDE、独立 F18 和对 AXFocused 的写入次数均为 0，此次没有 responder 转移结论。Controller 归还原三窗后两轮读取均通过，没有遗留 owned Space。两个夹具进程正常退出，CI 桌面还原。运行未获得产品资格。

另设的 freshVisibleKeyNoYellow 来源从原本可见且为 key 的文档开始，须在自己的全新会话中独立确认普通 HIDE 后同一原窗口收到带标记的 F18。该来源不经过上述原生黄钮序列。
