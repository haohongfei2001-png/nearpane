# 108 工程候选签名原件

干净提交 `a3074b2d57c787ff0e9f524d1ea608ffe2c2ecac` 完成原生 Release 构建及同源码六件测量工具签名。测量工具清单 SHA-256 为 `cd590e2ef309af572b89218b0f222d95b6f0b7da1fd139aa6a6b1f53d80cddc9`。公开宿主源为 0.0.1（105），PR #40 预留 107。此批次未完成整包签署，Apple 公证提交数为零。

两次准备在 `NearpaneOrdinaryWindowController` 的 `codesign` 返回 1 后停止。原工具仅输出退出码。将同一 helper 复制到单独路径以及完整部分包克隆中，各完成一次实际 Developer ID 时间戳签署。对原工具入口开启异常输出采集后，另一次准备在资源模块 `Riftlet.nearmodule` 处取得明确错误 `A timestamp was expected but was not found.`。该错误发生时，模块自身的签名目录已有三份文件，各自的长度及 SHA-256 见 [原文件清单](partial-resource-signature.json)。前两次 helper 错误的具体系统原因未取得。[资源模块原错误](resource-module-timestamp.stderr.log.gz)

独立组件验证先重放这条错误和上述三份原文件，再对同一夹具实际请求签名。原 Developer ID 团队为 `ZB9D4T66QB`。恢复后的 Riftlet 组件通过严格验证和原标识、团队、时间戳检查，CDHash 为 `139f3c38bca380409e9db4b42f9e942c1776f474`，安全时间戳为 2026-12-02 23:01:59（北京时间）。[单组件收据](single-module-replay.json)

原构建、三份部分包和六件真实签名工具保存在私有目录 `/private/tmp/nearpane-r4-candidate-a3074b2/build/`。本目录保存签名故障的原始输出、此前的网络失败、原生构建日志和测量工具清单，供原 PR 回查。
