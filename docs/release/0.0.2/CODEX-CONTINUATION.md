# Codex 续接：0.0.2（107）的最小剩余工作

当前为 **HOLD：11 PASS、6 PARTIAL、1 NOT_RUN**。产品 revision 固定为 `67dbc199de948c3a7a1b02cb0b0223470856b3ef`。
继续原 PR #40、原分支；签封候选和工程 draft 已存在，身份见 [最终候选说明](FINAL-CANDIDATE-67.md)。
后来的纯文档 HEAD 不改变产品 revision，不因此重新构建、签名或公证。

## 依据与现场

最终原始证据保存在[私有工程 draft](https://github.com/haohongfei2001-png/nearpane/releases/tag/untagged-71cda8669266a56a627a)的 asset **822178175**；ZIP SHA-256 `7ba397ac5f8347ed2312db70d4cacbbace03e1d17b4ae4b1cf41e78f4097be68`。该快照包含 1,204 份原件及私有续接现场，归档时文档 HEAD 为 `d231aef3`，产品仍为 67。

以私有证据 `evidence/current/final-67dbc/acceptance-final67/MINIMUM-REMAINING.md`、`generation-receipt.json` 和同目录 `acceptance.json` 为准。
具体现场进程、同一隔离 home、已准备命令及唯一输出目录从私有 `CODEX-RESUME-67.md` 读取；不要把其中用户名、资料路径或短期 URL 写入公共 Git。
系统本人认证是**当前唯一阻塞 GUI 的步骤**：私有 100 基线的 Sparkle 已到 macOS SecurityAgent，等待用户本人完成系统认证（当前为管理员密码提示）。
保留现有基线、更新器和授权状态；不取消、不重启等待中的认证，不代输凭据，也不绕过系统授权。
已完整缓存的更新 ZIP 为 **24,895,181 bytes**，SHA `b2b5f47ee76ac116b5dcfdaeade17a80e05ceb6c20b429d5c957486a13242d64` 已匹配本次 source67 的最终候选。
feed 后来过期不表示该缓存无效，不自动重新下载或重做升级准备；若原操作失败，先查实际回执和当前状态。

## 1. 先闭合当前私有 100→107 升级

1. 用户完成系统认证后，观察原 Sparkle 操作继续；使用“退出时安装”并正常退出。
2. 独立核对安装后的 107 磁盘包、source67、签名和原封包身份；不以手动复制替代此次 Sparkle 安装。
3. 按私有续接记录中的**同一 home** 普通重开，核对本次拥有的内容、profile generation、模块选择、全屏偏好和更新偏好。
4. 保留实际安装、退出、重开和资料比较回执后，才补齐 `application_automatic_update` 与 `restart_and_data_preservation` 的剩余范围。

## 2. 只补尚缺的实际输入范围

- 一次真实 Finder 两文件→托盘：使用已有自有语料及严格 fresh pins；观察源拖拽影像/内容与目标反馈，再以 TrayFileStorage 中两个准确原文件的哈希证明收录。
- 一次托盘→原有自有未发送草稿的原生拖出：确认实际附加、原附件与源文件保留、不自动发送。此前点击附加不替代拖出。
- Finder 当前结论仍为 `INCONCLUSIVE_INPUT_TO_PRODUCT_HANDOFF`；已发事件、变化的 drag pasteboard、旧同名文件及截图资产数量都不是此次导入成功证明，也未证明产品缺陷。复用已准备的一次性诊断，不盲目重试或放宽 guards。
- 补用户本人真实触控板连续往返、惯性与主观手感回执；现有模拟输入明确为 `physicalTrackpad=false`。
- 将“全屏时 AX 不可用→可见设置入口→恢复权限后重新读到窗口”合为一次操作，覆盖首次启动/权限两项缺口；先查是否已有准确命名通过回执，不重跑全套 TCC 组合。
- 只有缺少准确命名通过回执时，补**一张全屏截图模式实际成图**与**一份本次自有原图的主动删除/恢复**；已有窗口/区域图不能冒充这两项。

## 3. 保持已经通过的范围

不重跑五张 26–30、实际 X 取消、新图到达/操作格合成画面、空 52pt/有内容 144pt、自然到期原图保留、模拟历史往返、不同原图连续附加、107 模块下载/删除恢复及准确 67 干净安装 CI。
已命名通过的音乐播放/暂停/seek/切换、歌词封面、组合、四边明暗、避让与资源健康按现有范围继承。
旧实装模块是 101；其与新 107 的 14 份资源字节一致，支持已审路径继承，不为封装版本变化重跑整个浏览器/JS 矩阵。
保留原 FAIL、UNKNOWN、NOT_RUN 与工具拒绝；新增回执只关闭其真正覆盖的缺口。不新建分支、不重新研究项目或寻找旧四张原图。

## 4. 沿既有发行顺序完成

1. 先使 **17 项 prepublish 门槛**通过；使用原 `scripts/public-release.py gate … --prepublish` 与本次真实 acceptance。
2. 发布准确 Host 成品并把网站置于 **READY**；107 不可变模块已发布且核验过，不再发布或覆盖它们。
3. 匿名完整下载 107 成品及 manifest，核对准确字节、签名和来源，再运行原 **18 项 gate**，取得 **GO**。
4. GO 后发布原流程的签名 feed 与网站 GO，完成公开读回；此前官网、Host latest 和 feed 保持 105。
5. 随后完成实际正式 **105→107** 升级与日常资料保留回执。生产升级发生在 GO/feed 之后，不作为私有资格的循环前置条件。
6. 将最终回执、发行结果和准确 PR HEAD 持久化到原 PR；若仍有不可执行项，只移交准确最小缺口，不以准备好命令代替成功。
