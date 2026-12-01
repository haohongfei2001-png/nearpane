# 0.0.1（105）已知错误歌词：只读来源审查

**状态：SOURCE_REVIEW_ONLY；尚无 105 真实运行 PASS。**

目标源码：`c5190db78b9a28c0df351dbe742332e803e84868`。本审查仅读取源码、既有历史收据和普通 profile 中目标歌曲的索引项及关联文件；未启动应用、操作播放器、修改资料或设置，也未请求在线服务。最后一次文件只读核对时间为 `2026-11-30T21:43:51Z`。未保存或公开个人完整 profile 路径、索引正文及歌词正文。

## 当前样本不是本地歌词绑定

普通 profile 中，**Good To Go / Josh Woodward / The Simple Life** 的受保护绑定和自动缓存均为 `lrclib / 10481852`，都包含已证实错误的正文：

```text
正文及原始数据 SHA256
1a1e9582dea796caea064c5228a81fdbe3ad3b7af05bb49198dcd7f8d0ce2319

相对于当前 generation 的文件位置
Nearpane/Lyrics/Bindings/223b33776473f8ff6e58310090cb8d04491b4f3d9fc97850cd8e937c48ad99bb.json
Nearpane/Lyrics/Automatic/223b33776473f8ff6e58310090cb8d04491b4f3d9fc97850cd8e937c48ad99bb.json
```

两份文档均为 `lyricsfileV1Draft`，30 句、原始数据 3849 字节；当前录音没有用户 rejection，校准量为 0。受保护 Binding 文件 SHA256 为 `6ac9a0292c82d33e50d20c392f1e8ee7987a2a1d3a435f08c46e97e610312806`，Automatic 文件 SHA256 为 `c223c289cd87a2ec0cb4d754803257b30535d5bb4e75dbd77ada18dd5287da46`。两份旧文档都没有 `matchedRecording`。

磁盘偏好中 `onlineLyrics=true`；这是磁盘读取结果，不是 105 进程内状态的证明。历史导入用的 `media/good-to-go-selected-sourceclock.lrc` 仍存在，345 字节、SHA256 `5a3476b4e917b567ec57ab6533ffa8eca384ed1ec13af89c5dc865239802c96d`，但它不是普通 profile 的当前绑定。

历史依据：[实际在线正文错配](../public-release-0.0.0/native/2026-11-29/real-music-lyrics-source-mismatch-9e53cd4.json)及[独立的本地导入恢复](../public-release-0.0.0/native/2026-11-29/local-import-recovery-9e53cd4.json)。本地导入成功没有撤销原在线错配结论。

## 精确拒绝路径

[LyricContentPolicy.swift](../../../Products/LyricTile/Sources/LyricServices/LyricContentPolicy.swift) 的内置隔离键是 **provider ID + record ID + 原始正文 SHA256**，不是歌曲名称。已知 `lrclib` 指纹如下：

| Record ID | 格式 | 正文 SHA256 |
|---|---|---|
| `10481852` | lyricsfile | `1a1e9582dea796caea064c5228a81fdbe3ad3b7af05bb49198dcd7f8d0ce2319` |
| `28965523` | lyricsfile | `9ca43c667e20d9eb9a65ae5d3b7b71e5f90b944b7ec4b6e03f2e4a9a8b616b2f` |
| `10481852`、`28965523` | LRC | `b5bc861edfa25dcebdea463326fdfbe127d15f4434848c6158e1ae57e981f8d3` |
| `10481852`、`28965523` | 纯文本 | `c5a65bf3dc43d732f6ab870a0d7f1ed31f4d649c761c98f7c877c701ac08a177` |

1. [LyricRepository.resolve](../../../Products/LyricTile/Sources/LyricServices/LyricRepository.swift) 优先读取受保护 Binding。目标文件能通过原始数据完整性校验，随后命中内置隔离键，被跳过；该分支不删除绑定文件，也不移除绑定索引。
2. 后续旧 Automatic 缓存因缺少 `matchedRecording`，会先在自动来源身份校验中失效。**它被淘汰不能单独证明正文指纹拒绝已经执行。** 对本样本，受保护 Binding 的跳过才是需要实际观察的独立路径。
3. [LRCLIBProvider](../../../Products/LyricTile/Sources/LyricServices/LRCLIBProvider.swift) 的 `exact`、`search` 和 `fetch` 均调用 `Record.isExcluded`。返回记录的任一格式仍含被拒正文时，整条记录会被排除，防止改用另一种编码重新显示相同错误内容；`fetchAndCache` 还会再次检查解析后的文档。
4. Record ID 没有被永久封禁。若返回记录中所有已知坏格式都已修正，新正文哈希可以重新进入匹配流程。精确字节隔离不构成对未知歌词正文语义正确性的普遍保证。

用户手动 rejection 另按录音保存同样的来源版本键，跨重启保留；本地导入不受在线来源隔离影响。现有来源恢复测试覆盖持久拒绝、清理自动缓存后仍拒绝、异步旧请求失效和修正版内容，但这些测试不替代最终签名应用的真实运行证据。

## 最小实际验收及恢复边界

无需为验收解绑、重导入或直接修改歌词数据库。发行负责人可在保存原播放器状态后，切到既有目标录音，让签名 105 自然经过受保护坏绑定、旧自动缓存和在线查找路径；随后查看真实音乐板及「选择歌词版本…」，只搜索、不选择候选，再恢复原播放器状态。

若在线服务仍是历史返回，错误的两条记录应被排除；历史剩余 `38985016` 存在 Instrumental 版本冲突，不应自动采用，也不能预先称为可信替代。本轮没有新网络结果。正常无可接受歌词时，音乐板应保留歌曲、封面和控制；播放时可能显示「暂无歌词」，暂停时可能仅显示「已暂停」。自动隔离没有设置手动拒绝标记，不能以必须出现「已停用这份歌词」作为预期。网络失败须单独保留未完成范围。

验收后应核对受保护 Binding 的索引指向及文件哈希保持原值，并保留原始画面和绑定到实际进程、窗口及歌曲身份的观察。观察器列出的索引来源可能仍是这份受保护坏文档；**索引中存在它不等于应用正在显示它**。产品正常淘汰 Automatic 缓存无需用整份索引回滚。

「选择歌词版本」的搜索会绕过绑定和缓存偏好，但点击候选会持久绑定，不是临时预览。手动「停用这份歌词」也没有撤销入口；不应为覆盖按钮而拒绝正确来源。已知坏源在 105 中本就不应呈现，本次最小验收不需要操作该按钮。

**待完成：最终签名 105 对该已保存坏来源的实际拒绝、实际在线返回的过滤结果，以及原生画面与播放器业务恢复。此报告不将任何一项标记为运行 PASS。**
