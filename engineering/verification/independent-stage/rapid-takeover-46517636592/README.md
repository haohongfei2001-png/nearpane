# 三次快速选择与原生全屏接管

[GitHub Actions 46517636592](https://github.com/haohongfei2001-png/nearpane/actions/runs/46517636592) 在独立 hosted macOS runner 上从 `e1613173bd87d091f1bf037e920ff18de82d5f27` 完整构建 Release，使用正式侧栏 AX 按钮、隔离资料和已登记的三个窗口。本项通过。全部 61 个上传文件在 manifest.json 中登记了原路径及 SHA-256。

- 输入依次选择原 #52、#54、#55。B、C 实际接受时，前一任务仍在执行，分别重叠 54.746 和 377.381 ms。接受到出队分别为 4.277、54.954、377.589 ms。旧 completion 保留新 pending，C 结束只清自己的 pending。
- C 的选定成员为原 #55。两份独立物理读数确认了其前台焦点、目标及其他组窗口的实际位置。随后 C 进入原生全屏，Host 记录系统接管并归还另外两扇原窗。16 份入场样本保留了每次判断。全屏目录中原 #16/type4 出现两次，原始记录保留。
- C 退出全屏后，当前桌面回到原 #12，完整目录精确回到原来的九个 Space。独立读回两次均确认三个原窗、原 frame、原 home 双向 membership、原 worker 消失以及原目录。worker 仅创建和销毁 #13、#14、#15，三个销毁均返回 0。Host、两夹具正常退出，CI 桌面归还。
- 本轮没有留下额外 type3 Space，未触发针对旧样本的 cursor 归因读数。运行 46511337501 的双读目录差异仍有独立原件。

本项记录为 RAPID_TAKEOVER_OBSERVED，整体状态 INCOMPLETE，qualificationGranted=false。该场景没有取得物理三指证据。
