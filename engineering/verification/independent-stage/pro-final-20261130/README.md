# PR #16：本轮源码与原生验证收据

统一开发接续入口为 [`R4-CODEX-FINAL.md`](../../../handoff/R4-CODEX-FINAL.md)。
本目录保存实际执行收据，不把源码测试、云端真实窗口实验与正式发行资格合并为一个 PASS。

## 精确候选

- 初始：`0c4ec763e1d537075d372c6035814865dcc5f12e`。
- 主线增量集成：`b17c1fd27de0cecf340ce79f0a51baa565dacffd`。
- 受控比较及第一轮 full：`f6a0493eb179a48c5dde44e4aae0df0b262e7a5c`。
- 最后生产修复：`98f2bce1`，原 min-HIDE ticket 期限内最多一次完整只读重采样；不改变正常切换路线。
- 最终源码验证候选：`f722655d08c3a3710e122a76267f0a4a1bbdd3a4`，包含横向生产布局、测试夹具修复及上述最小化修复。
- 性能比较控制：`37efb713b2935ae16ada042007b4a77f0d72cf09`，原 0c4 加相同测量和精确成员入口。

## Mac 完整配置回归

当前连接 Mac 使用 CLT Swift 6.4。所有开发在 `/tmp/nearpane-pr16-final-20261130` 隔离工作树内完成；原安装包及正在运行的日常应用未被替换。

| 收据前缀 | 源码 | 实际结果 |
| --- | --- | --- |
| `nearpane-r4-final-p01` | c219dd34 | 编译发现 metadata attestation 跨模块访问级别错误，修复为 package。 |
| `nearpane-r4-final-p01-v2` | c219dd34 + 精确 69e6967d 修复 | 定向115项通过。 |
| `nearpane-r4-final-integration` | 80ad3ed2 | CLT缺少SwiftUIMacros，测试未运行；新增主线视图改用既有公开State包装器别名。 |
| `nearpane-r4-final-integrated-v2` | 26797d09 | 编译通过；179项中两个参数化测试产生25条问题：浮点精确相等和测试时钟受并发调度影响。 |
| `nearpane-r4-final-full-host` | f6a0493e | 借用的依赖缓存相对链接不适用于新目录；在隔离目录重新生成已锁定来源的桥接链接，没有改pin或上游源。 |
| `nearpane-r4-final-full-host-v2` | f6a0493e | 完整宿主所有模块编译通过；277项/27 suites，只有一次原生panel等待失败。 |
| `nearpane-r4-final-ui` | e0e34a0c | 15项/4 suites全部通过：真实生产四边卡片容器、投影、目录边界及原生panel重排。 |
| `nearpane-r4-final-regression` | f722655d | 完整宿主307项/33 suites全部通过，测试执行14.537秒，含构建229.793秒。 |

这里的测试数量沿用 Swift Testing / xUnit 的 test case 口径；参数化函数另含多个参数实例，不将所有实例重新相加。不同批次有重叠，不累计为独立覆盖量。

测试夹具修复没有放宽生产100ms目录时效、真实窗口几何或事务权限。原生panel helper只在末次休眠返回后检查一次当前frame，没有延长期限。原来的单次失败没有被回溯宣称为已证实某个根因；最终更完整批次已通过。

`mac/*.json` 是实际命令、HEAD、退出码及墙钟回执；对应日志和XML无损压缩保存。SwiftPM生成的未跟踪 `Package.resolved` 不构成源码修改；Yams仍按Package.swift中的确切revision解析，未把新锁文件当作产品变更提交。

## 云端验证

### f6a0493e

- [full 46390443757](https://github.com/haohongfei2001-png/nearpane/actions/runs/46390443757)：Rust198通过、Swift499通过/1跳过、FFI/worker检查和完整Release构建通过。
- 引擎：FOREIGN_ENGINE_PASS，包括初始与循环后黄色最小化、跨应用/同应用独立窗口、焦点与最终归还。
- 产品：前15次R4双物理确认、组合/拆分、精确组内成员通过；第16次黄色恢复失败。原HIDE已成功，首次Host隐藏分类不完整先触发安全归还；恢复输入发生在之后。
- 三窗最终归还双确认、原worker终态及CI创建桌面清理通过。后续Mission Control、窗口生命周期、正常退出与崩溃资格没有因此通过。
- [ABBA 46390436701](https://github.com/haohongfei2001-png/nearpane/actions/runs/46390436701)：40/40确认和严格清理通过，COMPARABLE。详细指标及原始重放见 [`cloud-f6a0493e`](../cloud-f6a0493e/README.md)。

### f722655d

[最后一次受影响 full 46395982999](https://github.com/haohongfei2001-png/nearpane/actions/runs/46395982999) 验证新增最小化重采样。
本节在该运行终态后补齐；正常切换ABBA不因这一专用退休路径变化重复。

## 保存与核验

`packet-manifest.json` 记录所有保存文件的原始SHA-256、原始长度、保存长度与保存SHA-256。`.gz` 使用确定性头部，解压字节与原artifact完全一致。实际App、编译中间二进制、fixture私有App副本没有写入git；其完整CI成品仍由对应Actions artifact保存。

Linux侧已运行的计时8项、比较14项、生命周期runner18项Python回归均通过；旧证据重放验证40个选择间隔。新原始ABBA和trace的重放另由同目录脚本完成，不以派生摘要替代原始失败。
