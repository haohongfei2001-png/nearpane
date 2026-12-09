# 文件筛选删除与 Finder 废纸篓恢复

## 本轮结果

授权 Mac（macOS 27.0，Swift 6.4）对完整生产依赖编译成功；19 tests／3 suites 全过。范围为 FileArchiveManagementTests、FileArchiveIndexTests、NativeActionButtonTests。主机上的所有文件均为本轮自造资料，原外部文件逐字保留。[完整通过日志](test.log) · [源码摘要、命令与退出码](state.json)

跨筛选删除修复清除上一个查询的选择；全选替换当前范围；列表只接纳与当前查询和库存修订一致的异步结果，删除前再次限制到该结果。原生回归实际收录 Alpha／Beta／Keep 三文件，先选 Alpha、搜索 Beta、全选并删除，重新打开存储仍保留 Alpha 与 Keep，三个外部原件不变。原故障的真实主窗口证据继续保留在 ISSUE_CENTER；整合签名候选的主窗口复验随后补充，不能把本轮状态／磁盘测试称为已完成该实际 UI 复验。

废纸篓改为移动保存的文件本身，顶层保留用户可识别的文件名。原 UUID 目录与身份、日期、来源元数据保留，供 Finder「放回原处」回到原保存路径。成功移入废纸篓的空目录不报损坏；恢复文件后消费暂存标记；元数据修复失败仍展示有效文件并报告部分读取问题。原生测试覆盖恢复后同一身份／日期／来源、真正不可写目录、删除失败回滚、恢复后再出现意外缺失、两份同名文件互不影响和外部原件不变。

## 真正 Finder 放回原处

2026-12-09 16:20:51–16:20:52（北京时间），直接编译本轮未替换的 TrayFileStore 与 TrayFileFingerprint，调用生产 `trash` 及系统 `FileManager.trashItem`。Finder 的废纸篓顶层将唯一自造条目显示为 `NP009-Restore-90689986-5ECE-4949-BD24-1BC2326CF9F9.txt`，原生 AX 类型为文件图标，选中身份与该文件名一致；其启用的「放回原处」菜单实际返回 AXError 0。只保存了这一份自造条目和菜单的读回，未收集其他废纸篓资料。[原始 Finder 动作](finder-putback-native.json)

随后独立存储读回确认：同一 UUID、同一物理路径、完全相同收录时间、同一来源、字节与外部原件一致、废纸篓副本消失、库存读取无错误。[最终核验与范围说明](finder-putback-reconciled.json) · [逐项原始检查](verify-diagnostic.json)

首次复合验证器把标准化后的来源 `/tmp` 与调用方拼写 `/private/tmp` 直接比较，因路径别名将已完成的真实恢复报为失败。该原始失败和逐项诊断保留；只改验证器的期望为保存契约实际使用的标准化来源，并对同一已恢复文件重新只读核验，没有第二次 Finder 操作、没有修改生产实现。[原来源别名反证](verify-original-source-alias-failure.json)

## 可追溯性与未掩盖的失败

TrayFiles.swift SHA-256：`5b6e5dca96e9f4a1a93cebaa016b84720795f80b1f5e3c29097ff3feed60acd4`。其他生产文件及最终测试摘要见 state.json。测试前第一次依赖抓取超过三分钟无进展，停止的是本轮自有构建子进程，随后复用既有固定依赖；未退出用户应用。两轮测试夹具的 `/var`／`/private/var` URI 直接相等断言也保留失败状态；最终分别严格核对 UUID、日期、来源与解析后的物理文件路径，19 项全过。没有把前置未完成或夹具失败当作生产通过。
