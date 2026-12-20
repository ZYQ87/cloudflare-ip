# 老家电视转发（iPhone 未签名 IPA，胖哥自签）

老家没 NAS：胖哥回老家时 iPhone 与电视同局域网（或电视连手机热点），
App 填电视 IP，把电视 ADB 端口经跳板转发出来，蛋蛋远程操作电视。
双路切换：**大阪跳板**（保底，默认）/ **NAS直连**（IPv6 通时快）。

## 方案选型与理由

- 开源 frp 官方源码（Apache-2.0）嵌入，锁定 **v0.65.0**，与大阪现有
  frps 同版本；不用砸壳/盗版包。Go 桥接层 `bridge/` 用 gomobile bind
  成 XCFramework，SwiftUI 壳纯简体中文、大按钮、日志可读。
- `proxyBindAddr` 是 frps **全局**设置，大阪现有 frps（7000，哪吒等
  在用）不能改成 127.0.0.1，否则现有转发全断。所以大阪路也单独起
  **第二个 frps 实例**（17000），与现有实例完全隔离；NAS 新装一个
  同配置 frps。两个实例都设 `proxyBindAddr = "127.0.0.1"` +
  `allowPorts` 只开 15555 + `maxPortsPerClient = 1`：
  **ADB 转发端口只绑跳板机本机回环，公网扫不到**，蛋蛋 SSH 进跳板机
  后连 `127.0.0.1:15555`。不用 stcp：stcp 还要在跳板机再跑 visitor
  frpc，多一层多一个故障点，localhost 绑定已满足安全要求且可验证
  （`ss -tlnp` 看 15555 只监听 127.0.0.1）。
- 传输加密 `UseEncryption = true`；专用 token（不复用大阪现有 token），
  仓库里只有占位，编好 IPA 后本地注入再给胖哥自签。IPA 被人拿到
  token 也能吊销：换 token 改两台 frps 配置重启即可。
- App 必须前台运行：界面明示别锁屏，运行中自动防锁屏
  （`isIdleTimerDisabled`）。iOS 后台杀进程是系统限制，无解，靠提醒。
- 界面启动前自动探活电视 ADB 和所选线路并写日志；frp 日志写沙盒
  文件，界面每 2 秒轮询展示，出现 `proxy added` 状态变「已通」。
- 电视 IP/端口/线路用 `@AppStorage` 记住上次填的。

## 文件清单

- `bridge/bridge.go` — gomobile 桥接层（Start/Stop/IsRunning/LastError/Version）
- `go.mod` — 锁 frp v0.65.0
- `ios/LaojiaBridge/ContentView.swift` — 界面（电视 IP、端口 5555、双路切换、开始/停止大按钮、状态、日志）
- `ios/LaojiaBridge/BridgeConfig.swift` + `bridge-config.json`（占位配置）
- `ios/LaojiaBridge/Info.plist` — 含 `NSLocalNetworkUsageDescription`（连局域网电视必需）
- `ios/project.yml` — XcodeGen 工程定义（未签名、iOS 16+、包名 com.pangge.laojiabridge）
- `.github/workflows/build-ipa.yml` — macOS runner：gomobile bind → xcodegen → 未签名编译 → 打 IPA 并验包结构
- `server/osaka-frps-bridge.toml.template` / `server/nas-frps-bridge.toml.template`
- `scripts/inject-config.sh` — 把真实 token 注入 IPA（环境变量传入，不落仓库）

## 部署清单（主助手确认后执行，本子任务未执行任何一步）

### 1. 生成专用 token
```bash
openssl rand -hex 24   # 存好，只进服务器配置和注入脚本环境变量，不进聊天/仓库
```

### 2. 大阪第二 frps 实例（不动现有 7000 实例）
```bash
# 复用现有 frps v0.65.0 二进制（先确认路径与版本）
which frps; frps --version
# 模板替换 __BRIDGE_TOKEN__ 后落盘，权限 600
install -m 600 frps-bridge.toml /etc/frp/frps-bridge.toml
# systemd 新服务 frps-bridge（ExecStart 指向现有 frps 二进制 + 新配置），开机自启
systemctl enable --now frps-bridge
ss -tlnp | grep 17000
```
防火墙：甲骨文安全列表放行 TCP 17000 入站 + 大阪机 iptables 同步放行
（参照现有 7000 的放行方式，先保留旧规则再加新规则）。

### 3. NAS frps（新装，放蛋蛋文件夹）
```bash
mkdir -p /vol1/1000/蛋蛋/frp-bridge
# 下载 frp v0.65.0 linux_amd64 官方 release，取 frps 放该目录
# 模板替换 token 后落盘 frps.toml，权限 600
chmod 600 /vol1/1000/蛋蛋/frp-bridge/frps.toml
nohup /vol1/1000/蛋蛋/frp-bridge/frps -c /vol1/1000/蛋蛋/frp-bridge/frps.toml >/dev/null 2>&1 &
ss -tlnp | grep 17000   # 应监听 :::17000
```
飞牛防火墙放行 TCP 17000；开机自启按 NAS 现有方式加（参照哪吒探针
`@reboot` 做法）。注意 NAS 重启后 frps 是否自恢复要实测，别默认。

### 4. 编译 IPA（二选一，需胖哥点头才 push）
- GitHub Actions：把本目录推到胖哥仓库（建议私有仓），手动触发
  workflow「编译未签名 IPA」，下载 artifact。仓库里只有占位 token。
- 或任何一台 Mac 本地跑 workflow 里同样的命令。

### 5. 注入真实配置 → 胖哥自签
```bash
BRIDGE_TOKEN=<专用token> ./scripts/inject-config.sh LaojiaBridge-unsigned.ipa
# 产物 LaojiaBridge-unsigned-injected.ipa 发胖哥自签安装
```

### 6. 验证（部署后逐项实测，别跳）
1. 大阪/NAS：`ss -tlnp | grep 15555` 在手机未连时应无监听；
   手机连上后只监听 `127.0.0.1:15555`，公网 `nc -vz <大阪IP> 15555` 必须不通。
2. 手机分别切两条线路启动，日志出现 `proxy added`；
   蛋蛋 SSH 进对应跳板机 `adb connect 127.0.0.1:15555 && adb devices` 能看到电视。
3. 电视连手机热点模式再测一遍（IP 段不同）。
4. 锁屏/切后台确认转发断开行为与界面提醒一致。

## 安全说明

- token：专用、可轮换；只存在两台 frps 配置（600）和注入后的 IPA
  配置文件里；不进仓库、不进聊天。IPA 配置可被解包读出，这是自签
  工具的固有取舍，靠 localhost 绑定 + allowPorts 单端口 + 可吊销兜底。
- remotePort 15555 只绑 127.0.0.1，ADB 不对公网开放；frps 17000
  对公网开放但有 token 鉴权，且只能开 15555 一个端口。
- 本目录代码无真实密钥（已 grep 自检）。

## 自检结果（本机已做）

- 功能对照：电视 IP 记住上次、端口默认 5555 可改、双路切换默认大阪、
  开始/停止大按钮、状态与日志、别锁屏提醒、服务器参数预置不用填 —— 齐。
- 入口走查：配置缺失/占位时界面明说并拦下启动；IP 为空、端口非法有
  提示；运行中 IP/端口/线路锁定防误改；停止恢复防锁屏设置。
- 产物验证：`gofmt` 干净；bridge-config.json / Info.plist / 两个 YAML
  解析通过；注入脚本 `bash -n` 通过；grep 确认无真实 token。
- frp API 对照：v0.65 时代 `ServiceOptions{Common, ProxyCfgs}` 形式
  经 pkg.go.dev 历史版本核对；字段名（Auth.Token、TCPProxyConfig、
  ProxyBackend、Heartbeat 等）对照 frp 源码文本核对。

## 残留缺陷 / 未实测（明说）

- **未编译、未真机实测**：本机 Linux 无 Xcode，未能编 IPA；GitHub
  Actions 流程未经实际运行验证，gomobile bind 与 XcodeGen 环节可能
  需要一两轮报错修正（尤其 gomobile 版本与 Go 版本搭配）。
- 本机克隆的 frp 源码触发了执行风险检查，未在本机 build/test 它；
  桥接层只做了源码文本对照 + gofmt，未做 `go vet`/编译验证。
  实际编译前建议主助手/胖哥确认走官方 release 依赖（go.mod 锁版本，
  CI 从 Go 模块代理拉取）这一路。
- frp v0.65.0 的 `client.NewService` 精确签名以 CI 编译结果为准；
  若该版本已切到 ConfigSourceAggregator 形式，按报错改 bridge.go
  十几行即可（新形式已核对：source.NewConfigSource + ReplaceAll +
  NewAggregator）。
- NAS IPv6 入站稳定性以胖哥手机实测为准（他反馈基本都通）；
  NAS frps 开机自启、飞牛防火墙放行方式未实测。
- 电视 ADB 首次连接可能弹授权确认，需胖哥在电视上点允许；
  部分电视重启后 ADB 开关会关、端口可能变化，界面端口可改已兜底。
- App 图标未做（默认占位），不影响功能。
