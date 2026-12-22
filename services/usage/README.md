# Nearpane 使用统计 · 0.0.19

## 统计口径

面向所有者的估算。统计单位是同一份本地设置中自愿加入的随机标识，不能据此推算所有下载者或自然人数。一人多机、清空设置、关闭后重开均可能重复计入。累计参与只计首次参与后七日内成功送达的标识，长期离线后首次送达可能漏计。统计不用于订阅、付款、反作弊或精确审计。

按北京时间自然日计算。运行包含后台常驻。活跃表示点开截图、记事本、待办、dot 等入口或触发已接入的内容交互，不保证实际完成操作。音乐自动出现不计。首次参与日取同意日期。7 日、30 日活跃按窗口内至少一次去重，深度使用按 7 天内至少 3 天活跃。功能分布统计近 30 日使用过各功能的安装，允许重叠。版本按近 30 日最后运行日的最高构建号归类。留存用最近 30 个到期的参与日分组，排除今日到期者，第 1、7、30 天当天有主动使用才计回访。分母为空显示横线。

## 数据边界

默认不开启。只有已有对应部署记录、干净、正式签名且在标准应用目录的 Stable 才显示设置。排除调试、测试参数、独立实例、非主配置、被动屏、CI 及指定开发机。开发或验收机应在首次启动前执行 `defaults write com.holdsnow.nearpane.usage excludeThisMac -bool true`。发给外测者的包用非发行渠道，不与正式包共用放行标志。正常安装的正式包无法自动推断持有人是否在测试。

加入后产生本地随机 UUID。客户端只发送协议、渠道、该标识、首次参与日、最近 7 天的日期、构建号和 5 位功能标记。没有正文、截图、窗口标题、曲名、输入内容或设备序列号。网络服务商处理连接所需的 IP 和请求头。应用没有写 IP 日志，禁用 Worker 可观察性，数据库只存标识摘要。仍属可关联的假名数据。上线前核对供应商保留设置、隐私披露和账号访问范围。

每个自然日最多尝试一次，延后约 90 秒，禁用重定向、缓存、Cookie、受限和高成本网络。失败不在当天重试，后续最多携带前 6 日补录。当天发送后的动作要等下次成功补录，短时退出或不再打开可能漏计。关闭会取消待发请求、删除本机标识和窗口，无法撤回已送达的数据。D1 每天北京时间 00:21 清理 90 个自然日外的行，另保留无标识累计数。检查定时任务执行及平台备份窗口。公开写入接口限制字段、大小、版本和同标识频率，不能证明请求来自真实用户。

## 本机验证

在仓库根目录用 Node 22.13+、Swift 和 Wrangler 4.176.2。设置 WRANGLER 为可执行文件绝对路径。以下联调只在临时目录启动回环服务。编译的临时副本仅替换目标地址，使用真实 Swift 传输层，重复发送、待机、越界字段、测试渠道和只写路由都需通过。图表测试不调用系统身份验证。

```sh
export WRANGLER_SEND_METRICS=false
node --test services/usage/worker.test.mjs
python3 -B scripts/test-public-release.py
mkdir -p .build/metrics
python3 -B services/usage/verify-local.py .build/metrics/sample.json
swiftc -parse-as-library -D OWNER_TEST services/usage/Owner.swift -o .build/metrics/check-owner
.build/metrics/check-owner .build/metrics/sample.json .build/metrics/chart.png
bash services/usage/install-owner.sh
```

单独安装到当前用户的 Applications。没有生产配置时只能查看显式演示。查看真实报表需要安装者 UID、系统身份验证和 Cloudflare 授权，切出应用后锁定。查看器只执行固定聚合查询，无公网读路由，不打包进 Nearpane。系统管理员、有权读取 D1 的云账号成员或已获授权的工具仍可能直接访问数据。只有在核实云账号权限后才能声称仅所有者有权访问。

## 启用前的独立步骤

1. 通过 Wrangler 官方登录验证正确的个人 Cloudflare 账户。核实 workers.dev 子域、成员和令牌权限，确认服务费用，单独创建 nearpane-usage D1。禁止复用反馈库。将固定版 Wrangler 安装到查看器专用目录。
2. 仅在确认数据库标识后运行以下命令。配置文件只保存在开发机。先检查 dry-run 以及写入目标，再应用 schema 并发布 Worker，最后重新安装查看器。更新构建号时保留仍受支持的旧版列表。

```sh
owner="$HOME/Library/Application Support/NearpaneOwner"
mkdir -p "$owner" && chmod 700 "$owner"
npm install --prefix "$owner" --save-exact wrangler@4.176.2
w="$owner/node_modules/.bin/wrangler"
c=services/usage/wrangler.production.json
python3 services/usage/configure.py "$DB_UUID" "$CF_ACCOUNT" --builds 140
"$w" deploy --config "$c" --dry-run
"$w" d1 execute nearpane-usage --config "$c" --remote --file services/usage/schema.sql
"$w" deploy --config "$c"
bash services/usage/install-owner.sh
```

3. 在隔离测试库验证写入、去重、到期清理与汇总。生产只用无效载荷确认拒收并检查累计数不变，验证身份验证取消、失焦锁定和未授权访问。不得发模拟有效记录至生产。若账号权限、域名、服务状态或隐私披露尚未确认，保持关闭。
4. 验收通过后再单独审查并提交 services/usage/verified.json。内容只含数字字段 build 和字符串字段 endpoint，必须与打包脚本相同。没有这个文件不会下发正式统计标识。后续每个新构建均须单独核对。停用时先关闭服务入口，移除部署记录，验证已发客户端不会继续入库。
