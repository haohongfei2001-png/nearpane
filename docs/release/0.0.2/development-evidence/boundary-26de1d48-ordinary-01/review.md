# 26de 原签名窗口避让：第一轮实际验收

**原结果保持 FAIL，6 项检查实际通过。** 候选为 0.0.2（107）、源码 `26de1d48713d110eb5b4c1ceffdf440b2bd979f2`；runner 源码为 `d8b6d9f0d78af59b64a177eec4ecfeca2a64fd82`。Host 未重新签名、未注入参数，通过正常 Launch Services 打开新的隔离资料。未改日常 105 偏好、恢复 journal 或任何窗口几何。

## 已实际通过的范围

| 原检查 | 对应结果 |
| --- | --- |
| 原签 Host 与自有 helper 身份 | 实际 Host PID 25950，CDHash 与原 26de 候选相同 |
| 启动前排除外部普通窗口 | 明确授权的临时 hide，并按原进程身份记录待恢复对象 |
| 正常无参数启动、独占新资料 | 正常 Host 取得本次私有 profile 的 writer lock |
| 实际窗口避让与原始 journal 一致 | 两窗原框正确保留；实际 AX/CG 等于 applied；两条 `pendingFrames` 均为空 |
| 真实 App Exposé | 系统总览实际进入/退出，恢复记录保留，返回后几何仍一致 |
| 真实 Mission Control | 同上，原始双窗口恢复记录未被系统过渡几何清除 |

`023`/`024` 保存避让成功时的 journal 与 AX/CG。App Exposé 与 Mission Control 的进入、Dock 正向状态、journal、退出和返回几何原件分别保留在 `original/`；原 receipt 的六个 PASS 不被扩大为完整窗口恢复 PASS。

## 最小化命令确实成功，失败在观察资格

075 的 `minimize-first` 命令已被正确 nonce/命令 ID 的自有 target 接收。最终 target 原件中有一次真实 `windowDidMiniaturize`：uptime `1111572.25147675`，WID `133219`，`minimized=true`、`visible=false`。该命令 ID 与 075 完全相同。直到正常 target 退出，第一窗仍为 minimized，整个事件序列没有 `windowDidDeminiaturize`。

最小化前 069/070 的独立 Dock 观察均为 ordinary；073 的两个普通窗口 AX/CG 已恢复为 applied。没有证据表明系统仍停在 Mission Control，也没有证据表明 Host 取消了最小化。

真正阻断是旧 native observer：076 为 `ownedAXWindowsUnavailable`；077–099 共 23 次为 `ownedAXWindowIdentityChanged`。旧 helper 在取得具体 AX pid/role/subrole 资格前就返回拒绝，没有保存失败字段或该阶段的精确 CG 行。runner 把这些拒绝笼统改写成了 “The owned first window did not actually minimize”。**这个原始错误文本保持原样，但不能据此认定产品最小化失败。** 缺失的 AX 字段不作事后猜测。

## 仍未验证的恢复结果

108 仍保留原两条 journal；隔离设置中显式关闭避让后，109 变空。第二窗的 target AppKit frame 回到 original；第一窗仍最小化，其 AppKit frame 仍报告 applied。因为没有走到取消最小化后的 AX/CG 读回，这既不能证明隐藏的恢复框正确，也不足以单独证明生产恢复逻辑错误。

本轮执行的正常 Host Quit 是 **cleanup**，之前已经通过唯一设置窗口显式关闭了本次隔离 profile 的避让。它不等于尚未完成的“避让仍启用 → 单次普通 Quit → 自有窗口取消最小化 → 两窗原始 AX/CG 几何一致”验收。

## 清理与系统状态恢复

Host 正常退出的 kernel `waitStatus=0` 原件为 111；target 也正常退出。原先临时隐藏的 PID 966、62872、87774 均完成稳定可见读回，`externalVisibilityIssues={}`。本次 profile 的 writer lock 另经只读 `lsof` 确认没有持有进程。

台前调度通过真实 Control Center checkbox 从原 ON 暂时切到 OFF；清理完成后用同一真实控件恢复 ON，UI 值和只读偏好值均为 1，随后关闭 Control Center。最终只读原件确认 Host/target 列表为空、Control Center AXWindows success/count=0、没有对应 onscreen 窗口；Music 仍为原 PID 71702且无 onscreen 窗口。没有操作 Music 界面或播放控制；本轮未额外读取歌曲或歌词内容。

GUI 独占权已明确归还 root。之后只进行了原文件读取、源码诊断和归档，没有重跑或再次操作界面。

## 下一次的窄修与复测边界

同一原签名 26de App 可继续复测，无须因 harness 变化重新构建产品。新 observer 保存具体 AX 属性值与错误码、元素身份、manifest 窗口号对应的精确 CG 行；失效对象最多重新获取一次 fresh AXWindows。每次仍核对原进程代际、唯一 ID/title 匹配、同 PID、AXWindow/AXStandardWindow 和最终进程身份。未知角色不会被当成成功。

runner 现在保留全部实际观测拒绝原因并报“无法验证最小化窗口”，不再把观测失败误写成没有最小化。恢复通过条件没有减弱：仍须实际正常 Quit、再取消自有 target 的最小化，读回两窗原始 AX/CG 几何。

这一 harness 修正已通过 Python 编译、原有离线负例/路径/导航检查及独立静态审阅；尚未做新的 Mac 原生编译或复测。原始 FAIL 从未被改写为 PASS。

本目录保存 32 份原字节文件，共 46,447 字节，逐项核对 SHA；其余原件的路径、大小与 SHA 列在 manifest。没有个人窗口图像或文档内容。
