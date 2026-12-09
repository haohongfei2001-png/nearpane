# 0.0.9：正确安装身份的登录启动注册与注销

**结果：PASS。** 原始 Developer ID 签名 Stable 0.0.9（129）、源 `acf4177d1b8826e6dd83f0e0d1a85e8d374f1ec8`，安装到一次性云端 Mac 的 `/Applications/Nearpane.app`，由正常 LaunchServices `open` 启动。没有直接执行 Host、CFFIXED home、测试入口、改包或代替应用调用登录服务。

[实际 run 48254033713](https://github.com/haohongfei2001-png/nearpane/actions/runs/48254033713) / job `148131199019`，macOS 26.7.2（25G332），arm64。原签名包 ZIP SHA-256 为 `d4ae0de4b2ab42e76235ac88ff426202c2ad6acf7387b90055afa9c327accb92`；已安装 Host SHA-256 为 `dad86093fd76cace9875408322267341e9162e9c2e64e91f63a6bcea0aa21f99`。复制后通过 `codesign --verify --deep --strict`。

## 真实操作与结果

所有开关操作均为辅助功能定位、系统命中核对后的真实 HID 点击；没有用写入 AXValue 或直接修改偏好冒充服务注册。生产设置在操作完成后读取 `SMAppService.mainApp.status`，重新进入页面再次读取真实服务状态。

| 阶段 | 开关值 | 可操作 | 系统批准提示／操作错误／错误安装提示 |
| --- | ---: | --- | --- |
| 初次正常启动，PID 1412 | 0 | 是 | 均无 |
| 点击注册并完成状态读回 | 1 | 是 | 均无 |
| 离开通用页，返回后重新读回 | 1 | 是 | 均无 |
| 点击注销并完成状态读回 | 0 | 是 | 均无 |
| 正常退出后重新从 Applications 启动，PID 1625 | 0 | 是 | 均无 |

两次正常退出都在请求之前订阅精确 PID 的内核退出事件，收到 exit status 0。没有强退，最终登录项为关闭。截图 [registered.png](registered.png) 对应实际已注册状态；完整动作、状态及退出事件见 [receipt.json](receipt.json)，各阶段原始 AX 树与包身份也一并保留。

## 原失败与范围

第一轮 [run 48253087716](https://github.com/haohongfei2001-png/nearpane/actions/runs/48253087716) 已确认正常安装后的开关可操作且没有错误移动提示，但随后一个额外的 `sfltool dumpbtm` 只读诊断在 25 秒超时，注册动作尚未发生。该轮原始 FAIL 及 NOT_RUN 范围保留在 [round1](../login-installed-acf4177-round1.json)。第二轮移除这个无关诊断前置，继续使用生产界面对真实服务状态的读取；不是修改产品或放宽注册、注销、重开断言。退出验证也保留 AX 返回，同时以先订阅的精确 PID 内核事件判定是否真的退出。

`MainWindowGeneralSettings.swift` 从签名源 `acf4177` 到 `e1180795` 未变化，可继承本条组件结果。此验证不代表用户 Mac 已替换安装、不等于完整版本验收或公证，也没有声称实际重新登录后自动启动已测试。它覆盖本问题剩余的正确安装身份注册、状态读回和注销。

产物 ID `16259497697`，ZIP 为 120,842 字节，SHA-256 `2622b68b723d3ba8ae4df9b65ccf8702182cfc45bbe0d2ccddfae5eb0340eb07`；八个原始文件已逐字节核对，见 [workflow.json](workflow.json)。
