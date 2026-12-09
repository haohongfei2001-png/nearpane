# 持拖期间插入库存、重载缩略图：原生 Guard Malloc 诊断

2026-12-09，冻结 `cb6fc0afa5236011566b8b5871b919bfe3c81d9e` 的实际 `TraySurface`、`ThumbnailHit.HitView`、`TrayModule`、`NSCollectionView` 完成一次有界原生诊断。六次真实 `NSDraggingSession` 均结束，未观察到 Guard Malloc fault；**历史 `NP-TRAY-DRAG-CRASH-001` 的首次内存破坏仍未定位**。详细记录见 [逐轮 JSON](held-drag-guardmalloc-cb6.json)。

## 范围与方法

独立 ad-hoc fixture 链接本轮已编译的实际 cb6 Debug 模块，使用合成 PNG 和真实 `QueueStore.importAsset`，由另一原生接收 app 读取真实文件 URL 并独立计算字节、尺寸和 SHA-256。没有替换产品拖动函数，也没有替换 AppKit 会话。fixture 对活跃来源只保留弱观察引用，避免以观察器本身延长来源生命周期。

每次鼠标仍按住、实际 native source 会话与拖放剪贴板原件一致时，fixture 新增一条记录，清空真实 thumbnail cache，调用实际刷新并重新请求 ImageIO 缩略图。读回同时确认新增记录已进入原生 collection，随后才允许控制器松开或取消。

仅来源 fixture 进程设置 `DYLD_INSERT_LIBRARIES=/usr/lib/libgmalloc.dylib`、`MallocStackLogging=1`、`MallocScribble=1`。本机 Apple `libgmalloc(3)` 手册与 arm64e 库切片已核对，启动日志明确显示 GuardMalloc 已加载。guard allocator 为释放后的缓冲区撤销映射，默认按 16 字节对齐；本次未改变其默认对齐。签名 Host、系统权限和全局环境没有改变。

实机 Stage Manager 已开启。两个普通 fixture 窗口初始不能同时保持可命中，首个控制请求在输入前返回 8，没有计入拖动结果；来源改为 nonactivating auxiliary panel 后，独立来源与接收器均经原生 AX 命中确认。没有关闭或改动 Stage Manager。

## 逐轮事实

全部使用同一来源 UUID `93E4E2F5-0489-423F-B723-DA4C9CC94B92`：

| 轮次 | 实际接收结果 | 持拖时库存／原生 collection | 会话结束后更新忙态 |
|---|---|---|---|
| 1 | 接受，原图完整 | 6 → 7 | 已释放 |
| 2 | Escape 取消，接收器 `notPerformed` | 7 → 8 | 已释放 |
| 3 | 接受重复 | 8 → 9 | 已释放 |
| 4 | 接受重复 | 9 → 10 | 已释放 |
| 5 | 明确拒收，`receiverRejected` | 10 → 11 | 已释放 |
| 6 | 拒收后再次接受，原图完整 | 11 → 12 | 已释放 |

第 3、4 轮前用于切换接收器的物理点击只取得焦点，实际模式读回仍为 `true`，因此两轮按接受重复记录。随后通过接收器真实 checkbox 的 AXPress 并检查其实际状态，补齐第 5 轮拒收及第 6 轮恢复接受，不把未生效的配置写成拒收通过。

六轮持拖读回均为：活跃 native source 存在、原件剪贴板一致、鼠标未释放、同一来源视图仍在层级内、新记录同时进入投影和原生 collection、更新忙态为 `true`。结束后对应忙态全部为 `false`。

四次接受都收到同一 **1347 字节、320 × 180** PNG，完整 SHA-256 为 `d3cf734da7739214b0e570b46782cccf2a647a56209e88941f7caf93026e48c8`。来源正常退出时记录 `clean=true / rounds=6`，来源和接收器进程随后均不存在。

## 结论边界

这补齐了原先没有覆盖的“实际拖动仍按住，同时新增库存并清空／重载缩略图”路径，也对 cb6 的拖动更新忙态修复给出成功、取消和拒收后的真实释放证据。它是实际产品模块的原生诊断，不是完整签名 Host 的自动截图收录验收。

Guard Malloc 改变堆布局和时序，默认对齐内的小幅越界也未必触发 guard page。本轮有限样本没有 fault，不能倒推 0.0.7 单次 malloc 崩溃的首次破坏已被解释。忙态修复解决更新安装与活跃拖动的协调，不是该历史堆损坏的已证实根因。检错配置下的时间和内存也不能用于生产资源开销比较。
