# 冻结 0.0.7 视图实现的单轮持拖对照

2026-12-09，使用 [0.0.7 的 `TraySurface.swift`](https://github.com/haohongfei2001-png/nearpane/blob/454d67e0e26c2c8efcc51f3129ac598c5c95177f/Sources/NearpaneTray/TraySurface.swift)（包含完整旧 `ThumbnailHit.HitView`）与 [`TrayWarehouseScroll.swift`](https://github.com/haohongfei2001-png/nearpane/blob/454d67e0e26c2c8efcc51f3129ac598c5c95177f/Sources/NearpaneTray/TrayWarehouseScroll.swift)，完成一次真实按住拖动时插入库存／重载缓存的 Guard Malloc 对照。

**观察到旧来源离开视图层级，但其对象仍活跃、原图成功送达、没有 Guard Malloc fault。历史首次堆破坏仍未定位。** 完整回执及原始／适配后源码 SHA-256 见 [JSON](held-drag-historical-view-comparison.json)。

## 对照构造

为避免重新构建整个历史工程，冻结的两份 UI 文件直接参与独立 fixture 编译，链接与 [当前六轮诊断](held-drag-guardmalloc-cb6.md) 相同的一组现成后端 Debug 对象。仅添加 `@testable import NearpaneTray`，并将同形的两字段 `TrayWarehouseAnchor` 值类型桥接到现有 `TrayModule` 属性类型；旧拖动及 collection 方法体没有改动。原始和适配后文件哈希逐一保存并核对。

两侧使用同一个 fixture、合成 PNG 字节、实际 QueueStore 插入／thumbnail cache 清空与重载、原生接收器、nonactivating auxiliary panel，以及进程限定的 GuardMalloc／StackLogging 配置。这里是**冻结旧 UI 机制接入当前后端**，不是完整 0.0.7 签名二进制。

## 直接观察

| 读回 | 冻结旧 UI，单轮 | 当前 UI，六轮 |
|---|---|---|
| 持拖期间第一次库存／原生 collection | 6 → 7 | 6 → 7，后续逐次到 12 |
| 原 source 仍在视图层级 | **false** | **true** |
| 弱观察得到的原 source 仍活跃 | **true** | **true** |
| 原件剪贴板与持有鼠标 | 均保持 | 均保持 |
| 独立接收器 | 接受原图，验证完成 | 接受轮原图均完整 |
| 原图身份 | 1347 字节、320 × 180、SHA 与当前相同 | 相同 |
| Guard Malloc | 无 fault | 无 fault |
| 清理 | 来源与接收器均 exit 0 | 正常结束 |

原图 SHA-256 为 `d3cf734da7739214b0e570b46782cccf2a647a56209e88941f7caf93026e48c8`。旧 collection 的 `reloadData()` 确实造成了这轮来源离开层级；当前增量更新避免了该替换。**脱离层级不等于已释放，也不等于 use-after-free。** 这一轮没有观察到 source 释放或 preview 提前释放，更没有捕获到首次非法写入。

旧入口搭配当前后端的持拖更新忙态为 `false`，当前整条入口为 `true`。旧入口也没有新入口的原件使用登记，因此不能以此机制组合对照隔离归因到 getter 的那一行；getter 缺失由单独的 `TrayDomainTests` 回归处理。

本次只做一轮旧实现对照，没有继续追加压力样本。它证实视图替换差异，也限制了因果结论：既有 source／preview 自持、原图登记和增量更新可以分别验证其行为，不能据此声称历史 malloc 首次破坏已找到或已经被证明修复。
