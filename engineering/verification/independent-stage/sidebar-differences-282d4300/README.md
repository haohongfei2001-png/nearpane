# 首次 hosted 侧栏差分

[Run 46417312453 / job 141843190473](https://github.com/haohongfei2001-png/nearpane/actions/runs/46417312453/job/141843190473) 在 `282d4300298b8cfce715a08c9ef7fd98c738fbf3` 完成，工作流结论为 **FAIL**。测试使用完整 Debug 候选及隔离测试资料。

- 随手记原生 Host 正常退出，`native-quick-notes-receipt.json` 的 usage 模式 23/23 通过。外层 runner 查找 `closing-last-open-task-list-idles-board`；原生实际执行的检查名为 `closing-last-task-list-idles-board`。修订后的回归会回放同一份原生收据，并验证缺少该检查时仍判失败。
- 竖向 1280×720 与横向 1920×1080 均进入 0 组阶段，独立文档应用已确认该阶段有零个自己的窗口。候选分别在 `right-0-0` 和 `top-0-0` 返回 `no fresh ordinary desktop`。两份原生收据的 scenes 均为空。runner 观察到显示模式恢复为 1024×768。压力、滚动、托盘行数和暂停语音在本次没有样本。
- 这次候选只记录了组合判定失败，未区分普通桌面 UUID、读取能力、快照新鲜度与目录完整性。另一台 hosted runner 的[原始工作区记录](../cloud-f722655d/raw-full/independent-runtime/runtime/ci-workspace-state.json)显示初始普通桌面 UUID 为空，系统 Mission Control 新建的桌面具有 UUID，结束时原清单恢复。修订后的 runner 在观察布局前验证实际桌面身份，操作后校验原清单，同时保留读回谓词供定位。首次失败的具体拒绝谓词仍未知。

[原始 artifact 15378580163](https://github.com/haohongfei2001-png/nearpane/actions/runs/46417312453/artifacts/15378580163) 的 SHA-256 为 `4c7d90957e2d58924d0999ae036b79eb9514008ea7a042164c1b0f0a5543d660`。[原始 JSON 与日志](raw-receipts.zip) 保留其中全部 33 个 JSON/log 条目的原始路径和字节。该归档 SHA-256 为 `ed26529a2a2ff68de552121aa5c93e9a36896a4e07b78af7cb6d9288a1fc7465`。
