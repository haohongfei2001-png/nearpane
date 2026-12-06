# 0c4ec763 原生证据复核（2026-11-30）

这是已完成的旧基线原生结果；**不是本轮新增修复的性能结果，也不授予正式资格**。
PR #16 当时 HEAD 为 `0c4ec763e1d537075d372c6035814865dcc5f12e`。
[Actions 46307261266](https://github.com/haohongfei2001-png/nearpane/actions/runs/46307261266)
整体失败，但代码 ABBA job `141485349930` 完整成功。不能把此前“仍待结果”的状态继续当作当前事实。

## 已取得的受控代码比较

比较 A=`d9031822c6917081fd38daa5edf19cff8a5cc936`，B=`0c4ec763e1d537075d372c6035814865dcc5f12e`。
ABBA 同一 runner、同一次 boot，每轮新 profile/fixture，双方 diagnostic trace。
四轮各 10/10 次真实双物理确认；四轮 strict cleanup 均为真。原始比较状态为 `COMPARABLE`。

| 原始指标 | A | B | 说明 |
| --- | ---: | ---: | --- |
| warm 双物理确认中位数 | 1691.058 ms | 1305.763 ms | 各 18 次，下降 385.296 ms / 22.784% |
| warm p95 / 最大值 | 2070.714 ms | 2801.650 ms | B 尾部变差，不能声称普遍提速 |
| cold 双物理确认中位数 | 2576.041 ms | 2250.381 ms | 各 2 次，样本很少 |

这些计时从真实外部 AX press 到两次可见性、几何、原进程身份和焦点确认，**不包含后续全部事务收尾**。
它们不能代表点击反馈、首个屏幕变化或第一帧呈现。旧数据没有完整六阶段可比口径。
runner 为 VirtualMac2,1 arm64 / macOS 26A434，SIP disabled；不能外推为普通实体 Mac 的最终体验或资格。
原始 product switching 状态为 `MEASUREMENT_COMPLETE`，更外层 `INCOMPLETE` 及 `qualificationGranted=false` 原样保留。

## 仍然占主要时间的代码路径

`analysis.json`、`per-selection.json` 从四份完整原始 trace 重算。
warm 定义为每轮排除首次输入；每个间隔从 `navigation-dequeue` 至对应 job 的 `navigation-user-activity-end`。
下表为每次选择相应阶段累计值的中位数；嵌套项互相重叠，**不可相加成总延迟**。

| 每次 warm 选择 | A | B |
| --- | ---: | ---: |
| 导航 job 总时间 | 2040.440 ms | 1519.576 ms |
| witness 次数 | 13 | 13 |
| witness 累计时间 | 1448.959 ms | 969.366 ms |
| opening directory | 444.318 ms | 320.012 ms |
| closing directory | 391.721 ms | 330.830 ms |
| physical-window 阶段 | 536.198 ms | 263.918 ms |
| 完整 directory 读取数 | 26 | 26 |
| directory native 累计（嵌套） | 594.601 ms | 509.076 ms |
| permit 次数 | 168 | 168 |
| permit/session 累计（嵌套） | 435.948 ms | 259.881 ms |
| 原生 session query 数 | 13 | 8.5 |
| 原生 session query 直接耗时（嵌套） | 6.020 ms | 2.209 ms |
| worker command 数 | 11 | 11 |
| worker command 累计 | 328.149 ms | 329.346 ms |
| foreground presentation 发布数 | 26 | 1 |

完整目录依然反复读取；直接 session 原生查询耗时远小于 permit 等待。
这些数据支持继续审查相邻 witness 目录边界、warm activation 重复读和事务串行成本。
它们不单独证明某个新的重构会提速。相同代码 trace ABBA 的既有小幅差异仍不可冒充代码优化结果。

重放校验（只读，不运行原生操作）：

```sh
python3 engineering/verification/independent-stage/cloud-0c4ec763/analyze_phases.py --check
```

## FAST/FULL：精确成员请求遗漏，而非完整调度通过

FAST `141485350053` 已完成 6/6 次真实调度确认；FULL `141485350080` 已完成 12/12。
两者恢复组合窗口组后，下一次 `exactMember` 请求均以 `realExternalR4ButtonNotAccepted` 失败。
外部 helper 返回 `buttonMissingOrAmbiguous` / matchingButtons=0。

FAST 最后请求只有 `current-desktop-window:9799:56`。当时实际组合卡成员使用
`native-space-window:2109FE05-700B-4D86-963C-08B091DE5E60:12:9799:56`。
物理恢复在 uptime 447.1282218 已确认，合并后的 UI 发布稍晚至 447.4163088，job 在 447.41649396 收尾。
验收读取尚未发布的 `feed.snapshot`，目标仍缺席，于是构造一个永久不含真实组合成员 ID 的请求；外部等待六秒也不会修复这个请求。

定位：`Sources/NearpaneUI/IndependentStageAcceptance.swift` 的 `selectR4`；生产成员 ID 在
`Sources/NearpaneUI/NativeSpaceNavigator.swift` 的 `NativeWindowGroupCard`。
修复采用已经验证的原 R4 display、fixture 原 native home 与精确 PID/window 来命名待出现的成员按钮。
不接受 group 按钮替代精确成员，不更改外部原进程身份校验、AX press 成功证据和双物理读回。
修复仍需原生验收；旧 FAIL 保持不变。

此后等待期间还发生另一问题：原 AX 窗口目录暂态 `-25204`，被动 health 重试后 closing scope 失败并冻结 owner。
FAST 首次失败窗口 55/PID9632，约 234.852 ms，后续重试开始相隔约 750 ms；FULL 窗口 54/PID41971，约 218.446 ms，间隔约 825 ms。
这发生在错误 exact-member 请求之后，不能倒置因果，把第一次按钮遗漏归于后来的 health freeze。
对应 worker 与 Host 原始片段分别保存在 `fast/`、`full/`。

两个失败样本的正常结束外部读回均证实三窗归还、cleanup=true；不能据此宣称 crash/restart 全面通过。
0c4 的 source 汇总为 Swift 474 pass / 1 skipped，Rust 198 pass，candidate build 成功；与产品资格分开记录。

## d9031822：最小化动画中 usable area 回摆

[原 run 46306141799](https://github.com/haohongfei2001-png/nearpane/actions/runs/46306141799)
FAST 原日志片段保存在 `d903-fast/`，原 source 行号记录在 manifest。

1. AX mini 通知 window50/PID11831：uptime 530.207780。
2. usable height 679→680：530.280472；物理屏幕仍为 1024×768、rotation0、scale1、separateSpaces=true。
3. mini 拓扑确认并提升至 sequence27：530.772624。
4. native retire/clear-min op14 开始：530.938159。
5. clear-min 动画期间 usable height **680→679**：531.536254。
6. screen-parameters watch 在 531.536773 立即触发 system takeover；op14 在 531.561968 退出 status2，接着 minimize-drain-rejected。

这是已知的同屏幕工作区微变误撤权证据。修复应区分物理拓扑和 usable-area 暂态，同时保留真实身份、权限、所有权与 native desktop 变化的撤权。
原 yellow 字段仍为 `NOT_RUN`，但事件流确已进入第 10 个 `yellowButtonRestore` 输入并失败；不能只看汇总标签说完全没有尝试。
此前 9 次真实确认有效，最终三窗归还有效，yellow 恢复失败仍待实机确认修复。

## 证据边界与存储

`manifest.json` 列出四个原 artifact 的 URL、字节数、SHA-256、ZIP CRC 校验结果及每个保留文件的原始/存储 SHA-256。
原比较、四轮 summary、comparison-run、product result、原始 trace 和最终 lifecycle 原样保存；大文件仅做可逆 gzip，mtime=0。
FAST/FULL/d903 仅保留必要原报告、精确失败请求/响应、原始日志连续片段；片段标明原完整文件摘要和行号。
不保存 app、签名成品、图片、巨量诊断或原 ZIP。文件不会提升原始资格标签。
