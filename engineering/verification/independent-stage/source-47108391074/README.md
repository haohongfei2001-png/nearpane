# Swift 源码门禁 47108391074

标准云端 `full` 在 `646e9114b230d7f98ae834d0cadeb1940baf88e9` 的 17 项源码检查中有 16 项通过，含 Rust 224 项、worker 构建与协议、证据和窗口身份检查。Swift 完成编译，73 个 suites 的 532 项中 530 通过、1 跳过、1 失败。失败集中在 `aSlowWindowNumberHintDoesNotBlockTheInputActor` 的单条复合断言，运行 9.719 秒。同 suite 验证慢提示期间发布权威读取、停止后丢弃过期结果的测试通过。

`f7339561` 的前一场完整源码作业也记录了同一测试、同一断言的唯一失败。该提交早于 `646e9114` 的 Dock 改动。失败原件只给出复合布尔条件，没有逐项布尔结果。原断言要求指纹读取在非主线程等待时，输入 actor 须在 2 秒内获得调度；正式产品在两个版本中都用相同的 detached utility 任务读取指纹。

修订后的测试以进入和放行两个事件证明输入 actor 在同步指纹读取仍待返回时可运行。主线程误执行将直接失败；取消会唤醒等待读取。用注入的指纹和桌面快照定向运行 2 项通过。原云端 FAIL 和跳过项原样保存，未重跑云端源码或桌面验收。

[原始 full 作业](https://github.com/haohongfei2001-png/nearpane/actions/runs/47108391074/job/144260217721) · [前一场作业](https://github.com/haohongfei2001-png/nearpane/actions/runs/47107457354) · [成品及逐文件摘要](manifest.json) · [原始检查收据及本次定向回归](source-evidence.zip)
