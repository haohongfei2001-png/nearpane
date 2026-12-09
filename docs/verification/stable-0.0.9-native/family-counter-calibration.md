# 累计子进程 CPU 探针校准

2026-12-09，本机只读 `FamilyCounters.swift` 与 `sample-family.py` 完成编译、真实子进程生命周期校准及 2 秒采样烟测。它们补充现成 `footprint.c` 未输出 child CPU 的能力，未改其既有 7 列接口。原始快照、校准程序和烟测回执见 [JSON](family-counter-calibration.json)。**这里没有 Nearpane 正式候选的 75 秒资源样本。**

## 计数口径

[Apple XNU 的 `update_rusage_info_child`](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/kern_resource.c) 将退出子进程自身及其已回收后代的 CPU 累计入父进程；[`kern_exit.c`](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/kern_exit.c) 在回收时调用此操作。因此每个采样点的覆盖累计量为：

`Host own + Host reaped-child + 当前仍挂在其下的每个后代 own + 该后代 reaped-child`。

窗口 CPU 是这项累计量的首末差。**不把历次看见过的 child CPU 再相加**：子进程被回收时，原来的当前子进程桶下降、父进程回收桶上升，二者必须一起计算，才能避免双计。

探针递归读取真实子进程关系，在每层读取前后核对 PID 出生秒／微秒、内核 start time、父进程、UID 和累计 child 计数。如果遍历期间发生回收或结构变化，整个快照重试；8 次仍不稳定则明确失败，不输出部分总量。未回收的 zombie 的最终 CPU 也计入；[`PROC_PIDTBSDINFO` 的 arg 非零才查询 zombie](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/proc_info.c)。其退出时缓存的 RSS 排除在当前活进程内存总量之外。

[`task_power_info_locked`](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/task.c) 使用 `rm_time_mach`；[`fill_task_rusage`](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/bsd_kern.c) 将其传入 `ri_user_time`／`ri_system_time`。探针输出原始 ticks 和本机 `mach_timebase_info`，采样器据此转换为秒，未假设原始字段就是纳秒。RSS（`ri_resident_size`）与 physical footprint（`ri_phys_footprint`）分别报告，不混为一项。

## 实际校准

独立合成父进程依次持有一个已经消耗 CPU 的活子进程、让其退出但暂不 wait、随后回收；另一个短命子进程完全在两次探针读数间出生并被回收。独立 `getrusage(RUSAGE_CHILDREN)` 以秒核对累计值。

| 检查 | 实测结果 |
|---|---|
| 本机 Mach timebase | `125 / 3` |
| `getrusage` 子进程累计 CPU | **0.384878 秒** |
| 探针子进程累计 CPU | **0.384879625 秒**，差约 **1.625 微秒** |
| 活子进程 → 已回收后的 family 变化 | **0.000880917 秒**；没有重新重复加入约 0.19 秒的整个子进程累计 |
| 完全漏过进程枚举的短命子进程 | 父累计仍捕获 **0.195480042 CPU 秒** |
| 未回收 zombie | 出现在子树中，退出标识非零，最终 CPU 可读 |
| `/bin/sleep` 烟测 | **3 份快照／2.01359325 秒**；自身与子树 CPU 均为 0，无重试 |
| 烟测最大读取跨度 | **0.00021375 秒** |

## 正式样本的使用边界

最终签名候选的 60–90 秒样本必须在构建、GUI 操作与其他原生诊断结束后单独静置执行，并记录真实模块开关、窗口／侧栏、资料规模、source SHA 和签名身份。此探针已就绪，不能将工具校准冒称产品开销已通过。

子树读取不是一个全局原子内核快照，报告中保留实际读取跨度。launchd／XPC、WindowServer 与已被重新托管到其他父进程的活后代不在此 ancestry 范围；发现过的子进程出生数仍是下界。内存仅为采样时活进程的数值，短命 helper 的峰值不会从 child CPU 累计中恢复；多个进程的内存相加也不等于去重后的物理内存。本样本不用于跨版本因果收益结论。
