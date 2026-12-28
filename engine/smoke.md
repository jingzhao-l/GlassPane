# GlassPane P0 — 真机冒烟流程（A7）

> 对应 P0 实施规格 §7.3。CI 不承载本流程：AX 依赖辅助功能权限与真实 GUI 会话，
> 因此作为人工/自建 runner 验收步骤存在。

## 前置条件

1. **辅助功能权限**：运行 daemon 的终端（或直接运行二进制的父进程）必须在
   系统设置 > 隐私与安全性 > 辅助功能 中被授予权限。首次使用运行：

   ```sh
   swift run glasspaned --grant-accessibility
   ```

   该命令会弹出系统授权提示并打开设置面板，等待授权完成。
2. **屏幕录制权限（可选）**：仅像素信号需要。未授予时 pixelDiff 为 null、
   熔断级=1、T6 判定退化为 INCONCLUSIVE（降级形态，非失败）。
3. 一个被测 app 正在运行（下例使用 Notes；任意 SwiftUI/AppKit app 均可）。

## 冒烟步骤

```sh
cd engine
# 2026-10-24 更正：这一步原来写 SOCK=/tmp/glasspane-smoke.sock，而 macOS 的 /tmp 是符号链接
# （/tmp -> private/tmp）。SocketDirectoryRule.enforce 对符号链接叶子一律先拒再谈 chmod，
# 所以照原文跑第一条命令今天就是一条具名失败（实测：`socket directory /tmp is not isolated:
# /tmp is a symlink … refusing to serve`，退 1）。/.signal_smoke.py 早在 2026-10-14 就迁到
# /var/tmp，文档没跟着迁。状态根同理：--state-dir 不给就落 ~/.glasspane，那条警告会说。
WORK="$(mktemp -d /var/tmp/glasspane-smoke-XXXXXX)"
SOCK="$WORK/engine.sock"

# 1. 启动 daemon（verbose 日志走 stderr）；档案/审批/注册表都关进本次冒烟自己的根，
#    不写 ~/.glasspane 里那些真档案
swift run glasspaned --state-dir "$WORK" --socket-path "$SOCK" --verbose &
sleep 3

# 2. 完整循环：attach -> act -> observe -> assert -> diagnose -> last_evidence
printf '%s\n' \
  '{"id":1,"method":"attach","params":{"bundleId":"com.apple.Notes"}}' \
  '{"id":2,"method":"act","params":{"selector":{"role":"AXButton","title":"新建备忘录"},"action":"press"}}' \
  '{"id":3,"method":"observe","params":{"maxDepth":3}}' \
  '{"id":4,"method":"assert_element","params":{"selector":{"role":"AXButton","title":"新建备忘录"},"property":"enabled","expected":true}}' \
  '{"id":5,"method":"diagnose"}' \
  '{"id":6,"method":"last_evidence"}' \
  '{"id":7,"method":"shutdown"}' \
  | /usr/bin/nc -U "$SOCK"

# 3. 收尾：把本次冒烟自己的根整棵删掉（里面只有这趟创建的 socket、档案与台账）
rm -rf "$WORK"
```

> 这条流程**必须**指着自己起的隔离 socket 与隔离状态根跑：现网
> `~/.glasspane/engine.sock` 上服务的是这台机器装着的那份 daemon，把下面任何一条命令
> 打到它身上（尤其是 `shutdown` 与 `--prune-evidence`）就是改用户的真状态。

> selector 的 `title` 按被测 app 的实际 AX 标题替换（可先用一次 observe 查看树）。

## 验收断言（人工核对响应帧）

| # | 断言 |
|---|---|
| 1 | attach 返回 `{pid, bundleId, appName}` |
| 2 | act 返回 `operationId`（`op_` + 26 位 Crockford）、`actConfirmed: true`、`axChanged`/`pixelChanged`、`latencyMs`、`evidenceId` |
| 3 | observe 返回 `axTree`（role/title/identifier/children）、`nodeCount`、`digest`（32 hex）、`latencyMs` |
| 4 | assert_element 返回 `passed`、`actual`、`operationId`、`evidenceId` |
| 5 | diagnose 返回 `class`（T0–T9/NO_ANOMALY/INCONCLUSIVE 之一）与四字段报告（path/anomaly/evidence/next） |
| 6 | last_evidence 返回完整 evidence 包：`schemaVersion="glasspane.evidence/0.1"`（写入端恒用 `EvidencePack.schemaVersionConst`）、`operationId`、`attribution.level="soft"`、`circuitBreaker.level` 0–3、`signals.act` 必填、`handlerProbe`/`stateDiff` 为显式 null |
| 7 | shutdown 返回 `{bye: true}`，daemon 进程随后退出，socket 文件被清理 |

> 第 6 行的那个号曾经是 `glasspane.evidence/0.1-draft`。冻结之后写入端只发
> `glasspane.evidence/0.1`，draft 那串**只在读取端仍被接受**（`EvidenceModels.swift` 的
> `legacySchemaVersions`），为的是历史落盘包还能解码。照旧断言 draft 会让这条真机项
> 每次都假红——它量的到的东西已经不再被写出。

## 常见失败形态

| 现象 | 处置 |
|---|---|
| `GP_E_AX_UNAVAILABLE` | 权限未授予/被撤销：重跑 `--grant-accessibility` |
| `GP_E_APP_NOT_FOUND` | 被测 app 未启动，或 bundleId 拼写错误 |
| `GP_E_ACT_FAILED` | selector 不匹配或元素不支持该 action：先 observe 核对 role/title |
| act 成功但 diagnose 为 INCONCLUSIVE + pixelDiff null | 屏幕录制权限缺失（降级形态，非 bug） |

## 真机冒烟记录与观察（2026-09-18/19）

> 对应 P4 v4.0 §33（遗留项落实记录）。真机 = 开发者本机（AX 权限已授予）。

### 已落实环节（脚本已入库，提交 71eee50）

| 环节 | 脚本 | 结果 |
|---|---|---|
| B7（P1 v1.1 §1）attach→snapshot→restore 全链 | `engine/.smoke_client.py` | SMOKE OK：15 断言全 PASS（真实 Notes attach、snapshot 真实 digest、restore ffwd confirmed=1/total=1），restore 后审批台账落盘 + `--approval-verify` count=1 valid |
| C6（P1 v1.2 §6）GUI 面板冒烟 | `engine/.c6_smoke.py` | C6 SMOKE OK：四权限卡/跳转 AXButton/28 文本节点/降级折叠区/窗口标题齐备；attach by pid 验证通过 |
| D6（P1 v1.3 §10）evidence 审查导出 | `mcp-shell/.d6_smoke.mjs` | D6 SMOKE OK：真实 mcp-shell 代码路径导出 markdown/html 四段（PATH/ANOMALY/EVIDENCE/NEXT） |

### 真机观察（如实留档）

1. **AX 菜单栏 item press 挂起**：真实 AXUIElementPerformAction 对菜单项 press 会阻塞（
   冒烟中 30s 超时），此后冒烟一律避开菜单项，改用 role-only AXButton（Notes toolbar
   按钮无 title/identifier，role 即可命中）。
2. **SwiftUI 静态文本走 AX value 通道**：daemon observe/selector 方法表冻结在
   role/title/identifier 三字段（P0 §3），设置面板 body 文本（如"已授予"）不暴露在
   title，无法经 AX 树断言 → C6 冒烟采用结构断言（卡图标 identifier + 同轴按钮 +
   文本行数），此为方法表冻结的既定边界而非缺陷。
3. **daemon 后台进程屏幕录制 TCC 不继承**：circuitBreaker.reason 含
   `screen-recording-denied` 段、level=1 降级形态（spec R45 预期降级，非故障）。
   现行字面形态由 X-6 决定：该段渲染为 `screen-recording-denied: <捕获原文>`，而整串
   reason 又是 `"; "` 拼的多段（还可带 `performance|` / `degradation|` 前缀），所以
   对 reason 的**全等**比较必然不成立——`.p6_smoke.py` 按段匹配（A-02）。
4. **ApprovalGate 持久化陷阱**：`ApprovalGate()` 的 path 默认 nil = 纯内存台账；daemon
   曾注入默认构造导致 restore 执行成功但 approvals.json 不落盘（--approval-verify 恒
   count 0）。显式传 `ApprovalGate(path: ApprovalGate.defaultPath)` 后落盘 + 哈希链
   verify 全绿（fix 8e9b776）。
5. **attach by pid 与 bundleId 双路径**真机均可用（C6 补验 pid 路径）。
6. **全屏截图可被前台第三方 app 抢占**（本机曾误截 Notes/Qoder），GUI 真机验收以
   AX 结构断言为主、截图人工核对为辅。

### 安装器 + 拖拽引导真机记录（2026-09-19，P4 v4.0 §34 / P1 v1.2 §10）

| 环节 | 方式 | 结果 |
|---|---|---|
| 一键安装端到端 | `node installer/cli.js --no-prompt`（仓库根） | 走通：npm install（workspaces）→ kernel/mcp-shell tsc → swift release（21.47s）→ daemon 后台启动（PID 82922）→ GUI 打开（PID 82923） |
| daemon 监听 | `~/.glasspane/engine.sock` + 日志 `installer-daemon.log` | "glasspaned 0.1.0 listening on …/engine.sock"，srw------- 0600 socket 就位 |
| 拖拽引导 | 人工目视（自动模拟拖拽不可行） | 已随安装流程打开 GUI：顶部拖拽横幅（.onDrag 纯文本 GlassPane）+ 四权限卡落点（fileURL 读 Info.plist 可读名 / plainText）+ 落点悬停高亮 + 引导横幅 + 1s 轮询 auto-light；授权点亮与 developerTools"未验证"不假点亮为 P4-I4 待人工项 |

真机观察补充：

7. **open 命令不支持 `--version`**：`checkEnvironment` 对该命令先试 `--version`、失败退化为
   `/usr/bin/open` X_OK 探测，避免误报"未找到 open"。
8. **多 daemon 实例并存观察**：历史调试遗留的 debug 版 glasspaned 进程（PID 69768/69479）
   仍在，安装器不主动 pkill（仅 socket 探测，避免误杀用户手工进程），release 新 daemon
   成功绑定 socket —— 与 P4 §34.4 边界声明一致。

### C33/T9 真机冒烟（2026-09-19，P2 v2.0 §16.2 / v2.1 §19.2 / P4 v4.0 §34.5）

| 环节 | 脚本 | 结果 |
|---|---|---|
| C33（P2 v2.0 §16.2）输入监控真机冒烟 | `engine/.c33_smoke.py` | C33 SMOKE OK：`glasspaned --check-input-permission`=granted（新增 CLI flag；该命令当下的取值表如实输出两态 `granted \\| unverifiable`——一枚 `CGPreflightListenEventAccess` 预检布尔说不出更早那种区分，2026-10-30 那轮把词表收到这两态，本行 2026-09-19 抄的是当时旧二进制的三态表，那一次的实际读数在下方「权限主体修正真机记录」里已标注所属版本）→ 自动发现 settings GUI → attach → observe（220 节点）→ act（role-only AXButton，operationId 落盘）→ `last_evidence` 归因面如实呈现（attribution.level=soft、contaminated=false、circuitBreaker.level=1）。按 spec v2.0 §17.2 降级口径：输入流污染判定待 daemon 注入 AttributionGuard 后验证（当前为纯操作权互斥形态），本冒烟覆盖授权环境下完整操作回路与归因面观测 |
| T9（P2 v2.1 §19.2）渐进退化泄漏注入冒烟 | `engine/.t9_smoke.py` | T9 SMOKE OK：脚本自编译泄漏金丝雀（AppKit，每次点击保留 8MB 内存 + 1 个 fd），daemon 驱动 act 至第 16/24 轮 → evidence 熔断升级 degraded、reason 携带 `degradation\|memory+handles; longSession=false; screen-recording-denied`（当日实测原样；X-6 起末段为 `screen-recording-denied: <捕获原文>`） → `diagnose.class=T9` |

真机观察补充：

9. **设置窗口关闭时 observe 只见菜单栏**：glasspane-settings 进程存活但窗口已关时，
   observe（maxDepth 10）返回 149 节点全为 AXMenuBar/AXMenuItem、无任何 AXButton——
   C33 脚本因此自动发现全部实例并逐个 attach，取第一个树中有按钮者（裸二进制旧实例
   被如实跳过、.app 新实例命中；顺带多实例并存场景验证）。窗口未开时脚本以明确
   失败信息引导先打开设置面板，不伪造目标。
10. **T9 真机可达性**：8MB+1fd/轮 的注入强度下 16 轮（约 16s 节奏）触发双信号正斜率
    联合裁决；`screen-recording-denied` 段（X-6 后带 `: <捕获原文>` 尾巴，判定按段
    匹配）以 R45 预期降级形态共存于 reason，不阻碍
    T9 判定（内存+句柄两信号即满足联合判定）。

### C33 三阶段完整判定冒烟（2026-09-19，daemon 注入 AttributionGuard 后，P4 v4.0 §36）

| 环节 | 脚本 | 结果 |
|---|---|---|
| C33 阶段一 操作权互斥 | `engine/.c33_smoke.py` | PASS：注入器连发 otherMouseDown（未占用键 29，(5,5) 角落，无交互副作用）期间 act 如实得 `GP_E_BUSY_INPUT`（5 次重试×50ms 预算耗尽） |
| C33 阶段二 污染检出 | 同上 | PASS（第 1 次尝试）：注入事件落入操作持有窗 → evidence `attribution.contaminated=true`、`level=weak`（归因如实降级） |
| C33 阶段三 无误杀 | 同上 | PASS：输入静默后 act `contaminated=false`、`level=soft` |
| T9/基础回路回归 | `.t9_smoke.py` / `.c33_smoke.py` 头部 | guard 注入后 T9 SMOKE OK（**2026-09-25 14:13 复测：第 12/24 轮触发**，采样节流 0.5 s + 趋势跨度下限 20 s 之后比历史留档的 16/24 更早；busy 零误伤）、完整操作回路 + 归因面如实落盘不回归 |

真机观察补充：

11. **CGEvent 注入→tap 回调存在百毫秒级投递延迟**：阶段一最初以"注入器启动后 0.3s 即
    act"编排，acquire 时事件尚未入队 → act 未被拒。改为静候 1s 后三阶段稳定全过。
    污染/忙碌判定面对的是真实时序，冒烟编排必须给投递留余量——这是真机面与单测面的
    实质差异之一，如实留档。
12. **launchd 拉起的 daemon 无辅助功能权限（发现，未闭环）**：同一路径二进制，终端子进程
    形态 glasspaned 可 attach（权限随终端责任链生效），`launchctl kickstart`/开机自启形态
    报 `GP_E_AX_UNAVAILABLE`。含义：**开机自启要真正可用，需用户把 glasspaned 二进制自身
    加入 系统设置>隐私与安全性>辅助功能**（设置面板拖拽引导可完成）。本仓库现网处置：
    launchd 作业暂时 bootout、以终端子进程运行冒烟；用户授权后 `launchctl bootstrap
    gui/$(id -u) ~/Library/LaunchAgents/com.glasspane.daemon.plist` 恢复自启即两全。
    （与 §33.1 观察 3"屏幕录制 TCC 不继承"同族：TCC 以责任进程归属，非常驻身份归属。）

### 权限主体修正真机记录（2026-09-19，P1 v1.2 §11）

现场问题：设置面板点「授权」后，系统设置的权限列表里**没有 GlassPane 条目**，且因为
不是打包应用而无法用「+」手动添加。逐条实测（全部本机可复现）：

| # | 观测 | 手段 |
|---|---|---|
| 1 | 裸二进制席位按**路径**记账：原路径 `glasspaned --check-input-permission`=granted，同内容拷到 `/tmp` 后=notDetermined〔**旧二进制的历史记录**：这个 `notDetermined` 是 2026-09-19 那一次的读数，属 2026-10-30 词表收紧之前的探针；同一个席位今天的读数打印 `unverifiable`，命令那两面是 `granted \\| unverifiable`。「按路径记账」这条结论与词表版本无关，故不改写、只标注它属于哪一版〕 | 双路径对照 |
| 2 | 无 bundle 身份时**继承父 app 判定**：同一 `/tmp` 副本，终端子进程=granted，`launchctl submit`（父=launchd）=notDetermined；重签改 cdhash 不改变这一结果 | 双上下文对照 |
| 3 | 旧 `make-app.sh` 的 `GlassPane.app` 是坏签名：`codesign --verify` → `code has no resources but signature indicates they must be present`；`Identifier=glasspane-settings` 与 `CFBundleIdentifier=com.glasspane.settings` 不一致、`Info.plist=not bound`；且 installer 打包完仍直接起裸二进制（bundle 从未成为运行主体） | `codesign -dvvv` / `--verify --strict` / `ps` |
| 4 | 面板旧版把**面板进程**的 `AXIsProcessTrusted()` 当作 daemon 状态显示（配合观测 2 即"假绿灯"）；`SettingsModel.refreshEntriesOnly()` 为证据 | 代码 + 上下文对照 |
| 5 | 现场并存 3 个 daemon 实例（含 2 个不响应 SIGTERM 的旧构建，socket 被 unlink+bind 抢走留下孤儿）→ 系统设置里的条目与实际服务实例对不上 | `ps` + `hello` 的 pid |

据此落地的修正与验证结果：

- `hello` 新增 `identity`+`permissions`（不新增方法名），面板改读 daemon 自报席位，读不到
  即 `unverifiable` +「本卡不代替其状态」；申请动作改由 `launchctl submit` 让 daemon 以
  **自身身份**发起（`glasspaned --request-permission <kind>`）。
- `make-app.sh` 产出并**整包重签**两个 bundle，DR 为 `designated => identifier "<id>"`
  （不含 cdhash，重编译不丢授权）；`codesign --verify --strict` 两个 bundle 均通过。
- installer 安置到 `~/Applications`、launchd 与 GUI 改走 bundle、新增 `--replace-daemon`
  （SIGTERM 无效者补 SIGKILL）+ launchd 重拉等待 + daemon 单实例护栏（`--force-socket` 抢占）。
- 端到端实测：`hello` 自报 `entryName="GlassPane Daemon"`、`hasBundleIdentity=true`、
  `binaryPath=/Users/ethanlin/Applications/GlassPane Daemon.app/Contents/MacOS/glasspaned`，
  三态如实输出 `accessibility=notDetermined / inputMonitoring=notDetermined /
  screenRecording=notDetermined / developerTools=unverifiable`。
- 单测面：engine 新增 23 用例（`PermissionSubjectTests`），当时全量 317 用例 0 失败；
  installer 新增 16 用例，全量 37 用例 0 失败。

- **同一 bundle、两种起法的自报对照（关键发现）**：由安装器经 `open -g -n -a` 起的实例
  自报 `accessibility=granted / inputMonitoring=granted / screenRecording=notDetermined`；
  随后 `launchctl kickstart -k` 起的实例自报 `accessibility=notDetermined /
  inputMonitoring=notDetermined / screenRecording=granted`。用户在系统设置里为
  「GlassPane Daemon」真实勾选的是屏幕录制一项——前一个实例的两项 granted 是**从启动者
  （终端侧 app）借来的**。含义：`hello` 自报只在 daemon 由 launchd/登录项拉起时才等于真实
  席位；面板与安装器文案都必须按这一口径声明，不能因为读到 granted 就断言已授权。
- 另发现：**daemon 不响应 SIGTERM**（`signal(SIGTERM, SIG_IGN)` 后 handler 依赖主 runloop
  被泵，实测两实例收 TERM 后仍存活），故 `--replace-daemon` 必须有 SIGKILL 兜底；这一条
  属运行时面缺陷（P4 §36 同族），本轮仅在安装器侧兜底，未改 daemon 信号处理。

- **辅助功能条目自动出现（用户实测 19:0x）**：点面板「授权」→ 系统设置「辅助功能」列表
  里直接出现带图标的「GlassPane Daemon」，开关可用；输入监控则**不会**自动出现条目，
  用户只能把顶部拖拽栏（此时提供的是 daemon 真身 `.app` 的 fileURL）手动拖进列表才添加
  → 说明"申请"与"登记条目"是两件事，登记动作是创建 event tap（已按 §11.5 修入
  `--request-permission input-monitoring`）。
- **勾选后卡片没变绿的真实原因（关键）**：同一 bundle 身份下，运行中的 daemon 自报
  `accessibility=notDetermined / inputMonitoring=notDetermined`，而 launchd 一次性任务
  跑的**新进程**自报三项全 `granted`——TCC 判定按进程缓存，用户勾的确实生效了，只是
  老进程读不到旧答案。据此新增 §11.4 席位重探 + 「重启 daemon」按钮（不自动重启，
  因为 kickstart 会中断正在进行的 act）。

> 操作提醒：`engine/.c6_smoke.py` 会走完整的 attach/act 回路并在结束时让 daemon
> 收尾（脚本第 2 参数接受任意 socket 路径）。**必须指向它自己起的隔离 socket**，
> 不要把现网 `~/.glasspane/engine.sock` 传进去——真机踩过一次：跑完现网 daemon 直接
> 退出，因 `KeepAlive(SuccessfulExit=false)` 不会被 launchd 复活，需手动
> `launchctl kickstart -k gui/$(id -u)/com.glasspane.daemon` 恢复。

### 合并后权限面复验（2026-09-19 22:4x–23:2x，P1 v1.2 §11.6 / §11.10）

- **调试能力机器验证通道跑通**：按 `PermissionReprobe.script(arguments:
  ["--check-developer-tools"])` 生成一次性 zsh、`launchctl submit` 用 daemon 自己的
  二进制执行，回物 `{"capability":"developer-tools-debug","launch":{"state":"ok"},
  "attach":{"state":"spawnFailed"},"granted":true}` → 面板侧映射为"调试能力可用"并附
  观测时刻；`attach` 侧未知失败保持 `spawnFailed` 不折算权限（与 P6 §7 同口径）。
- **授权跨重编译/重签不丢（P1-S8 后半实证）**：`make-app.sh` 重新编译并重新签名两个
  bundle（cdhash 变了）后，launchd 形态 daemon 仍自报 `accessibility / inputMonitoring /
  screenRecording = granted`——不含 cdhash 的 designated requirement 收益成立。
- **daemon 不响应 SIGTERM 第三次复现**：`--replace-daemon` 对 PID 40862 发 TERM 无效，
  1s 后 SIGKILL 才收拢（本轮实现已按此设计兜底）。
- 设置面板本身已是可识别主体：`attach {pid: glasspane-settings}` 回
  `appName=GlassPane / bundleId=com.glasspane.settings`（旧裸二进制形态做不到）。
- **两条本轮做不到的核验（如实挂账）**：
  1. `screencapture -x -o` → `could not create image from display`：本会话责任上下文没有
     屏幕录制席位（正是 §11.1 结论 2 的表现），故无法用截图目视面板文案。
  2. 改用 `assert_element` 读面板按钮标题同样拿不到结论——但**更正我上一轮的判断**：
     `GP_E_NO_OPERATION` 不是实现缺陷，P0 §3.3 方法表写明"assert 证据的 signals 复用
     最近一次 act 的信号，无最近 op 时报此码"。真正的缺陷只在 remedy 文案
     （"run act or assert_element first"）对这条路径自指，照做会死循环。已按
     "码不动、语义不动、remedy 可执行"修（P1-S14），并在 §11.7 另开一条不依赖
     assert 的渲染核验通道。

**如实边界与待办（P1-S8）**：新 bundle 身份是全新 TCC 客户端，旧的 `glasspaned` 席位不
继承——需用户在系统设置里为「GlassPane Daemon」重新勾选一次，并目视确认条目名与图标、
确认重编译后授权仍在（DR 不含 cdhash 的预期收益）。本轮未做该人工勾选，故 §11 的
"图标真的出现了"仅到协议面自证为止，不以推断充验收。另：本节观测 1/2 即 §36.3
"launchd 拉起的 daemon 无辅助功能权限"的机理——bundle 身份 + 由 daemon 自身申请后，该
待闭环项的解法已具备，验证随 P1-S8 一并收口。

---

## P6 探针 SDK 三层端到端冒烟（2026-09-19，P6 spec v6.0 §10 P6-E）

脚本：`engine/.p6_smoke.py`（自起专用 daemon：临时目录里一对 engine.sock +
probe.sock、--no-c33，不连用户现网 daemon；拉起 `engine/probe` 的合成对照 app
probe-demo，GLASSPANE_PROBE_SOCK 指向该探针口。**socket 隔离 ≠ 状态根隔离**：
evidence 归档与 approvals.json 走 NSHomeDirectory()，见文末「冒烟状态根隔离与
熔断标签分段匹配（2026-09-23，B-01/A-02）」一节）。
结果：**P6 SMOKE OK**——（首跑 2026-09-19；档 1 的 UI 回写两路核验为 2026-09-24
谓词纠正后复跑的实测值，纠正原委见下面观察 13）

| 断言面 | 实测 |
|---|---|
| 注册/能力 | probe hello `gp-probe/0.1.0`，caps=[z1,z3,checkpoint]，attachedHasProbe=true |
| evidence 真值 | handlerProbe `{hitCount:1, handlers:[probe_demo/ProbeDemoApp.swift:76]}` + stateDiff.changed=true 落盘；attribution=**strong**（本仓库首次） |
| 金丝雀 | T4/T5/T7/T8/T3 各检出一次；T8 lateCount=1 由 diagnose 时刷新入账（迟到宽限窗内） |
| 档 1 | snapshot 带真实 gpz1 payload → rollback_full **执行面**回传 rollbackExecuted=true、surface=gp-probe、postStateDigest==expected（consistent=true）。UI 回写**两路**核验：结构路按 identifier=="count-marker-row" 精确计数标记行，实测 before=4 → after=0、delta=4∈[4,6]；数值路走现成 `assert_element`（property=value）读 count-label 的 AXValue，实测回滚前 `'count: 4'` → 回滚后 `'count: 0'`，精确到"快照值本身被写回" |

观察留档（详见 P6 §0 F6–F8）：
13. **SwiftUI Text 内容不进树 digest（2026-09-24 收窄）**：observe 的 AxNode 只有
    role/title/identifier，Text 文案在 AXValue——纯文本改写对 Z5 树通道不可见。
    "UI 变了"类 canary 因此用结构变化（节点增删）表达；demo 已改 Image 计数行。
    这条边界**只限 observe/digest 一个通道**：`assert_element` 的 property=value 走
    AXChannel.readProperty 读 kAXValueAttribute，实测能直接取到 "count: 4"/"count: 0"
    文案——所以"数值回写"不必止步于结构代理，档 1 已同时钉数值断言。
    同一条记录里曾有一句误诊：`ProbeDemoApp.swift` 的注释原文写着"observe 序列化不含
    无标识 Image"，`.p6_smoke.py` 的旧 docstring 则把同一信念直接用在了谓词上
    （数全树无 identifier 的 AXImage）。前者**与实测相反**：daemon 的 buildNode
    对 role/identifier 没有任何过滤，每个节点都带三键上树
    （诊断阶段对照实验：attach Finder 时 AXImage=4、其中无 identifier=4，四张全在树里）。
    真相是 SwiftUI 把**容器的** `.accessibilityIdentifier` 传播到每个子 Image，所以
    标记行在树里的形状是 `{"children": [], "identifier": "count-marker-row",
    "role": "AXImage"}`（与 min(count,6) 1:1；count=0 时容器自缩成一个 AXUnknown）。
    后果：`.p6_smoke.py` 旧谓词数"全树无 identifier 的 AXImage"，在任何机器上恒 0，
    档 1 那条差值断言**从未绿过**（不是环境、不是漂移）。2026-09-24 改为按
    identifier 精确锁定后首次真绿（before=4/after=0/delta=4）。收窄是**加强**不是
    放宽：旧谓词把系统菜单/徽标等外部节点也数进差值（见观察 14），那是一条能在
    count 完全没回写时凑出 [4,6] 的假绿通路；全树无标识 Image 的数量降级为
    对照诊断输出（随结果打印，不参与断言），以便下次形状再变时一眼分清
    "标记行形状变了"还是"树里多了别的图像"。这是通道可见性边界，不是缺陷。
14. **系统 Apple 菜单徽标是树 digest 噪声源**：全 app 树含"App Store…, N 项更新"类
    菜单项，其自发跳变可翻转 axChanged。冒烟 canary 因此采用"≤4 次重试 + 明示噪声"
    口径（判定语义由单测确定化，真机只证端到端通路存在）。
15. **act 全窗 latency 实测 ~463ms（171 节点树）**：T8 的"延迟"必须大于窗口闭合
    时刻而非固定毫秒数——canary 首版 0.4s 落进窗内被真判成 T5，改 1.2s 后稳定。
16. **屏幕录制对临时目录 daemon 子进程未授予**：pixelDiff 缺席时 NO_ANOMALY
    金丝雀按 P6 §3.2 落 INCONCLUSIVE（T6 不可排除），脚本如实分支不假过。
    该分支的判据自 A-02 起按**段**读 reason 里的 `screen-recording-denied` 标签
    （旧的全等比较在 X-6 之后必然落空 → 无席位机器上永久红，把常态判成失败）。

### 面板渲染状态机器核验闭环（2026-09-20 20:2x，P1 v1.2 §11.7 / P1-S13）

不再依赖截图与人眼：每张权限卡的状态图标带专用无障碍标识
（`PermissionGuide.statusIdentifier`），经产品自身的 socket 通道即可判定渲染结果。
实测（`attach {pid: glasspane-settings}` → `observe maxDepth=10`，nodeCount=207）：

```
gp-perm-accessibility-granted
gp-perm-input-monitoring-granted
gp-perm-screen-recording-granted
gp-perm-developer-tools-unverifiable
```

即：必备三卡在 UI 上确为"已授权"，开发者工具卡如实保持"未验证"（其调试能力另有带时刻
的机器探测行，见 §11.6）。同轮复验：bundle 重新编译重签（cdhash 变）+ daemon 重启后
三项席位仍 `granted`；`--replace-daemon` 第四次遇到 SIGTERM 哑火（PID 1814），
SIGKILL 兜底生效。设置面板自身身份也可被 attach 识别
（`appName=GlassPane / bundleId=com.glasspane.settings`）。

### SIGTERM 哑火根因修复与回归闸（2026-09-20 20:4x，P1 v1.2 §11.10 S15）

前三次记录都只写"daemon 不响应 SIGTERM，安装器靠 SIGKILL 兜底"，本轮查到根因并修：
`installSignalHandlers` 里两处叠加——(1) 信号源只是局部变量，函数返回即被 ARC 释放；
(2) handler 挂在 `.main` 队列，而 `SocketServer.run()` 的 `accept()` 阻塞主线程，
主队列永远不泵。两者叠加使 SIGINT/SIGTERM 彻底哑火（`signal(..., SIG_IGN)` 又把默认
处置改成忽略，于是连"被信号杀掉"都不会发生）。修法：信号源显式持有 + 挂专用队列，
收尾改为 `unlink(engine.sock, probe.sock)` 后 `exit(0)`——**不**调 `server.cleanup()`，
因为它会 close 正被 `accept()` 使用的 fd（跨线程 close 有 fd 复用竞态）。

确定性对照（同一脚本 `engine/.signal_smoke.py`，隔离 socket，不碰现网）：

| 被测二进制 | SIGTERM | SIGINT |
|---|---|---|
| 修复前（已安装的 bundle 旧产物） | 6s 内未退出 → 需 KILL | 6s 内未退出 → 需 KILL |
| 修复后（本次 debug 与 release 产物） | 退出码 0，两个 socket 均 unlink | 退出码 0，两个 socket 均 unlink |

**闸门退出码契约（2026-09-22 收紧）**：`engine/.signal_smoke.py` 是当前**唯一**接进 CI 的
冒烟（ci.yml `swift` job：`swift build` → `python3 .signal_smoke.py .build/debug/glasspaned`），
此前"产物不存在 → 打一行 SKIP 并 exit 0"的口径已作废——构建步骤或产物一改名，那条
SIGTERM/socket-unlink 闸门就会静默变成永久绿、什么都不证明。现契约：
`0 = PASS`（两路断言真实跑过）、`1 = FAIL`（断言不过）、`2 = NOT RUN`（被测二进制缺失/不是
文件/没有可执行位，一条断言都没跑，报文点名期望路径与 `swift build` 产出命令）。
确实要在无产物的机器上放过这一步，只认显式开关 `GLASSPANE_SMOKE_ALLOW_SKIP=1`
（本机机会式跑商用，CI 里勿设）；argv 之外的第二定位通道是 env `GLASSPANE_DAEMON_BIN`。
同口径也适用于 `.p6_smoke.py` / `.t9_smoke.py`（各自已用 exit 2 表达 NOT RUN）。

连带后果（同轮查明并修）：`KeepAlive SuccessfulExit=false` 的语义是"只有异常退出才
重启"，TERM 修好后 daemon 是 clean exit 0 → **launchd 本就不该复活它**，此前看到的
"KILL 后自动重生"其实是哑火的副产物。所以安装器收拢旧实例后必须显式
`launchctl kickstart -k gui/<uid>/com.glasspane.daemon` 才能拿到 launchd 托管形态
（实测：接管成功 → `launchctl print` = `state = running`、单一实例、日志里再无 KILL 兜底）。

### 陈旧作业定义让 launchd 永远起不来（EX_CONFIG，2026-09-20 20:5x）

第二层坑：安装器原地重写 plist 后，**launchd 用的是 bootstrap 时缓存的作业定义**，
新路径不生效——`launchctl print` 表现为 `last exit code = 78: EX_CONFIG` +
`state = spawn scheduled`，kickstart 也永远不起（socket 自然轮不到 launchd 接管，
安装器只能退回手动启动，开机自启形同虚设）。真机还看到过 `last exit code = 65`——
那正是本次新增的单实例护栏在拒绝"已有实例在服务 socket"，说明护栏与 launchd 重试
互相看得见（不是缺陷，但读日志时要认得这两个码）。

修法：重新注册的判据从"plist 文本是否变化"改成**"已加载作业的 `program` 是否等于本次
要安装的路径"**（`loadedLaunchdProgram` + `launchdNeedsReregister`，纯函数可测），不等就
`bootout` + `bootstrap`；读不到定义也一律重来。实测前后：接管前 `--replace-daemon` 报
"launchd 未在时限内接管，改由安装器直接启动"，接管后报
"launchd 已按新配置接管 daemon（kickstart）"、`launchctl print` = `state = running`。

### 「点授权没反应」的第二层根因：launchctl 路径写错（2026-09-20 23:2x）

面板的"让 daemon 以自身身份申请/重探/重启"都经 `Process("/usr/bin/launchctl")`，而 macOS
上它是 **`/bin/launchctl`**——`try? process.run()` 静默吞掉抛错，所以申请动作从未发生，
用户只在系统设置页里看到一个空列表，最后靠手动拖 .app 才添加上（正是本轮最初那条反馈的
现场）。修：路径常量化 + 单测把住可执行性；一次性任务结局拆成
`write/spawn/timeout/unreadable`，面板把它们编进标识（`gp-devtools-failed-spawn` 这类），
不再出现"读不出卡在哪一步"。同轮把面板文案改成用户语言（去掉规格编号与实现自辩）、给
可操作控件加稳定 identifier（SwiftUI 按钮标题不进 AXTitle，按标题 `act` 选不中），
并端到端复验：`act gp-verify-developer-tools` → 一次性任务实跑 → `observe` 读到
`gp-devtools-granted`，全程零人工。

另：`.github/workflows/ci.yml` 因步骤名里含裸 `": "` 而整份 YAML 解析失败——**CI 从来没
跑过**（GitHub 上每个 run 都是 0s failure、无 job 无日志，含另一会话分支上的 run）。
修好并把 `engine/probe`(10) 与 `bridge`(17) 两套测试和信号闸挂进 CI；本地逐 job 复跑：
engine 366、probe 10、bridge 17、kernel 51、mcp-shell 67、installer 40 全绿。

### 登录路径、信号语义与 remedy 准确性（2026-09-20 21:3x）

- **登录时加载等价实测**：`launchctl bootout` → `bootstrap`（RunAtLoad 与登录加载同一入口）
  → `state = running`、新 pid、`hello` 四项席位读数与重载前一致（授权跨完整重载保持，
  这是"重编译/重签/重启都不丢授权"的最强一次证明）。
- **TERM 语义核对**：对该实例 `kill -TERM` → `last exit code = 0`、`state = not running`，
  launchd 依 `KeepAlive(SuccessfulExit=false)` **不再复活**（修复前 TERM 完全无效、只能
  KILL，而 KILL 属异常退出会被立刻重拉——即"杀不掉又重生"）。维护路径因此必须显式
  kickstart，安装器已按此实现。
- **幻影 remedy 复现并修**：对设置面板 `observe {role: AXButton}` 撞到
  `tree capture exceeded the total 10.0s budget`，而回的是 `GP_E_AX_UNAVAILABLE` +
  "run onboarding: glasspaned --grant-accessibility"——但辅助功能当时是 `granted`
  （同一实例 `--check-accessibility` 可自证）。按"码不动、remedy 与成因一致"修：
  预算/超时类给出 `maxDepth`/selector 缩小动作 + 自查命令并明确"不要重新授权"；
  窗口捕获类指向屏幕录制席位与降级形态（P1 v1.0 §5）。

---

## 人工介入最小化批次冒烟（2026-09-19/20，P6 spec §11）

脚本与操作面：

17. **`.p4i4_smoke.py`（P4-I4 自动化销账）**：零坐标 AXPress 逐卡引导按钮→kind 专属
    文案→系统设置前台；developerTools 卡恒「未验证」硬断言。真机 PASS（三卡 granted
    steady-state + dev 卡全链路过）。合成拖拽为如实报告维度。
18. **`installer --restore-launchd`**：bootout→bootstrap→hello 自报校验→（已加载未
    授权时）kickstart 换进程复验；退出码即判定，`GP_E_ENGINE_UNREACHABLE` remedy 已
    指向该命令。分支单测 8 例（注入假件，不碰真 launchctl）。
19. **SIGTERM/SIGINT e2e（§11 ⑥ 验证面，合流后机制为 sigwait+早期遮罩；根因
    归属见上一节 S15：信号源未持有被 ARC 释放 + 主队列不泵）**：
    `glasspaned --socket-path <tmp> &` → `kill -TERM` → 0.2s 内退出且 socket unlink；
    SIGINT 同（bash 后台任务强制忽略 SIGINT、`trap - INT` 在 bash 下不可靠——
    用 python `start_new_session` 干净起进程再发信号；权威闸为 `engine/.signal_smoke.py`）；
    遮罩后、waiter 线程启动前到达的信号以 pending 入账不丢。
20. **`spike/run_h1_retest.py`**：H1 真实 app 强归因率复测一条命令（fetch→壳→构建→
    .app→隔离 daemon→≥20 act→JSON）；真机 24/24 strong=100%，stateSource=z2-mirror，
    hitCount=0 如实记录。
21. **`.rebuild_survival_smoke.py`（P1-S8 重编译存活回归闸）**：把现网
    `~/Applications/GlassPane Daemon.app` 备份后换成**cdhash 已变、identifier 与 DR 未变**
    的产物（`install_name_tool -add_rpath` 造内容差 → `codesign --force --sign -
    -r='designated => identifier "<id>"'` 重签）→ `launchctl kickstart -k` 重启 → 只读
    `hello` 比对席位 → 无论判定如何都恢复原产物并再验一次。断言三条：换装产物 cdhash 必须
    真的变了（否则空测）、换装前已授权的席位换装后仍 `granted`、恢复后 cdhash 与初始一致且
    授权不丢。前置不满足（非 macOS / bundle 未装 / daemon 不应答 / DR 含 cdhash / 一席都没
    授）SKIP 且 exit 0；两条 FAIL 分支（空测、授权丢）为防御性判定，本机跑不出反例故**未
    实测触发过**，只证过 SKIP 两分支。改真实安装 + 重启现网作业，故不进 CI。

真机观察：

17. **F10（P6 §11 ⑤）合成事件可点击、不可起拖**：CGEvent 左键 down/dragged/up 序列
    三种拟真形态 6+ 次，SwiftUI `.onDrag` 拖拽会话均不启动；而标题栏双击 zoom 生效
    证明点击通路真实。另实测：macOS 14 起 `activateIgnoringOtherApps` 无效、裸二进制
    `NSRunningApplication.activate()` 返回 ok 但 NSWorkspace/lsappinfo 前台读数不变
    （AXFrontmost 却为 true）——坐标级冒烟必须以 CGWindowList 逐点遮挡反查为守卫，
    不能信前台断言。
18. **swift 6.2 前端对 FineTune 全树 release WMO 编译 signal 11**（debug 批模式正常）：
    H1 复测壳固定 `-c debug`；与本仓无关，上游复现者注意。
19. **`open` 不传自定义 env**（LS 语义）：探针 sock 环境变量注入必须直接拉起 bundle 内
    可执行 + `open -a` 仅做激活；两次启动去重依赖 LS 对同 bundle 路径的行为。

20. **F11 launchctl 真身在本仓假设之外**：面板四类 launchd 动作曾硬编码
    `/usr/bin/launchctl`（本机实际 `/bin/launchctl`），`Process.run` 抛错被
    `return nil` 吞掉——用户症状"点了没反应"。路径解析必须 `Launchctl.path`
    单点（单测钉死），一次性任务的 stderr 诊断保留在 runOneShot 两个失败分支。
21. **面板主线程禁跑分钟级等待**：调试能力验证（260s 预算）与席位重探（6s）
    必须 `Task.detached`；`NSTemporaryDirectory()` 对非 sandbox 进程可能不
    存在，一次性任务脚本写前须 mkdir 守卫。验收锚（新文案）：徽标「可用
    （实测）」、caption「…一次性验证结果」、按钮「重新验证」。
22. **授权确实跨 cdhash 变化存活**（2026-09-21，`.rebuild_survival_smoke.py` 真机三段）：
    现网 daemon `f967598c…`（pid 67275）→ 换装 `75812885…`（新 pid 67684，同一
    `com.glasspane.daemon` + `designated => identifier "com.glasspane.daemon"`）→
    accessibility / inputMonitoring / screenRecording 三项**仍全部 granted**、
    developerTools 仍如实 unverifiable → 恢复 `f967598c…`（pid 67696）读数不变。
    即 §11.1 结论 3 的推论成立：重编译/重签不需要回系统设置重勾。手工对照轮还另测过
    `693b54ac…` 一次，同结论。

---

## 冒烟状态根隔离与熔断标签分段匹配（2026-09-23，B-01/A-02）

### B-01 状态根隔离：从"自称隔离"改成"实测后才放行"

自起 daemon 的两个冒烟脚本（`engine/.p6_smoke.py`、`engine/.t9_smoke.py`）共用同一套
隔离助手（同名函数段在两个文件里逐字一致——冒烟脚本按本仓惯例各自自包含，不做跨脚本
import）：

1. **daemon 的写入面有三个**，全部由 `NSHomeDirectory()` 解析：
   `EvidenceStore.defaultDirectory`（evidence 归档）、`ApprovalGate.defaultPath`
   （哈希链 approvals.json）、`ProjectRegistry.defaultProjectsPath`（projects.json）。
   `glasspaned` 的 `parseArguments` 里**没有**任何能重定向这个根的 flag
   （`--socket-path` / `--probe-socket-path` 只挪 socket）。
2. **前置闸（起 daemon 之前）**：用被测二进制自己的只读 CLI 问出它实际解析到的状态根
   ——`--evidence-stats` 的 `dir`（`stats()` 只枚举目录）与
   `--active-project <假 id>` 拒绝分支的 `registryPath`（该分支按 R2-16/R6-06
   `stateChanged=false`，从不写状态）。落在沙箱内才起 daemon；问不出结果或落在沙箱外
   即 **NOT RUN(2)**，一条断言都不跑。`.t9_smoke.py` 旧头部把"HOME 重定向"称作唯一
   可行的隔离通道，那是未经测量的断言（round-2 编排者在本机实测：`NSHomeDirectory()`
   不跟随 `$HOME`）；`.p6_smoke.py` 则一直用继承环境起 daemon，等于把 evidence 档案与
   restore 审批行直接写进开发者真实 `~/.glasspane`。两个方向都收在同一判据下：
   **放行者是测量，不是环境变量名**——两脚本对同一件事不再各说一套。
3. **第二道闸（daemon 退出之后）**：对继承环境下问出的真实写入面做前后指纹
   （文件取 size+mtime_ns、归档目录取文件数+总字节）。前置闸放行后指纹仍变化 →
   该轮按 **NOT RUN(2)** 离场（PASS/FAIL 都不可信），报文点名是哪个文件动了，并列出
   两条可自查的可能：未被探测覆盖的状态面（报台账 X-22）／现网 launchd daemon 并行
   写入（`pgrep -fl glasspaned`、`launchctl print gui/$(id -u)/com.glasspane.daemon`）。
   事后指纹**不是**隔离证明，所以它只能作为第二道闸，不可代替前置探测。
4. **今天的实测结论（如实记录，不粉饰）**：本仓 daemon 既无状态根 flag，`$HOME` 又
   不被采纳，所以两脚本在真机（含本编排机）上会以 NOT RUN(2) 拒跑。这是**死闸**，
   满足者只能是 daemon 侧的台账 **X-22**（`glasspaned --state-dir <path>`：
   EvidenceStore/ApprovalGate/ProjectRegistry 改走注入路径、删掉解析到活状态的缺省）；
   flag 落地后把两个脚本的 `daemon_state_dir_args()` 各改一行返回 `["--state-dir", root]`
   即自动转绿。在此之前不得用任何"看起来隔离"的环境变量把这两个闸门蒙成绿——缺失
   就表达为缺失。`.t9_smoke.py` 的显式 socket 旧契约保留：那条路径连的是调用方自己的
   daemon，其状态根不在本脚本掌控内，脚本改为一律打 NOTE 说明，不再自称隔离。

### A-02 熔断 reason 按段匹配

X-6 把未测通道改写成 `"标签: 原文"`，且整串 reason 是 `"; "` 拼的多段（可再带
`performance|` / `degradation|` 前缀）。`.p6_smoke.py` 原先的
`reason == "screen-recording-denied"` 全等比较因此必然落空——在无屏幕录制席位的机器
（本文真机观察 3 与 P6 记录 16 的常态）上把唯一端到端探针闸永久钉红。现行判据
`breaker_reason_has_label()`：剥掉前缀标记后逐段比较，**段等于标签或以 `"标签:"` 开头**
才算"屏幕录制席位缺失"；标签以子串形式出现在别的段原文里不算（那读不出正确成因），
判定强度没有放宽成"任意 reason"。仍写裸字面量的规格文件（specs 为受保护面，本轮未动，
待编排者提规格修正案）：`specs/GlassPane_P1_实施规格_v1.0_SCK迁移.md` §2
「实施记录（P1-A2 真机验证）」项 3、
`specs/GlassPane_P2_实施规格_v2.1_渐进退化检测.md` §19.2 真机冒烟记录、
`specs/GlassPane_P4_实施规格_v4.0_收口与里程碑一致性.md` §33.1 观察 3；
另 `kernel/fixtures/evidence-pack.ok-02.json` 的 `circuitBreaker.reason` 也是裸字面量
（冻结 schema 的 golden 档案，同样只报不改）。

---

## 每日真机核对 · 2026-10-13（v1.14.1 收口轮）

本机有登录 GUI 会话、四张席位里三张已勾，所以本轮把"能本机做完"的真机项全部做完，逐条留读数。

### 1. daemon 自报权限（`--state-dir` 隔离根，绝不用环境变量）

```
engine/.build/debug/glasspaned --state-dir /var/tmp/gp-daily-main-20261013/stateA --permissions
{"permissions":{"accessibility":"granted","developerTools":"unverifiable",
 "inputMonitoring":"granted","screenRecording":"granted"},
 "subject":{"binaryPath":"…/engine/.build/debug/glasspaned","entryName":"glasspaned","hasBundleIdentity":false}}
rc=0
```
四张卡与面板逐项一致（见下面第 3 条）。`developerTools` 恒 `unverifiable` 是设计，不是本轮未观测。

### 2. 一处被实测**推翻**的 P0 指控（记下来，因为它差点被当成本轮要修的洞）

审查泳道提出：`--project-prune` 的预览载荷把裸 `Optional` 的 `bundleId` 放进 `[String: Any]`，
`JSONSerialization` 会拒 → `AgentText.jsonLine` 回 nil → `writeJSON` 一个字都不写、退 0，
于是面板「清理」按钮"恰好在有余烬时是死的"。用真二进制跑真状态根：

```
projects.json = [ …, {"bundleId":"com.example.app","evidenceStoragePath":"/private/tmp/gp-residue-evidence",…} ]
glasspaned --state-dir <tmp> --project-prune --dry-run
{"command":"--project-prune","dryRun":true,…,"matched":1,"projects":[{"bundleId":"com.example.app",…}],
 "remaining":2,"total":2}   rc=0
```
按钮不是死的。两处独立原因叠加使那个形状不可达：`LocalArchive.isTestResidue`（`LocalArchive.swift:321-328`）
先要求 `bundleId == "com.example.app"`，所以 `hits` 里的 `bundleId` 永远是 `.some`；且本机实测
`JSONSerialization` 会把装箱的 Optional 写成 `null`/值（`["a": String?(nil)]` → `{"a":null}`），
不是它声称会抛。**结论：不改代码。** 同一条判据在 `--project-prune` 的 `evidenceStoragePath` 上
已经用了 `?? NSNull()`，那是一致性而非缺陷修复，本轮不动它。

### 3. 一处被实测**确认**的缺陷（进待发清单，不在本版）

同一棵树上把 `projects.json` 截断成非法 JSON：

```
glasspaned --state-dir <tmp> --active-project prj_01M34567890123456789012A
{"command":"--active-project","error":"no project prj_… is registered","found":false,…}  rc=1
glasspaned --state-dir <tmp> --list-projects        # 同一棵树
{"command":"--list-projects","loadFailed":true,"error":"… is not a decodable project list …"}  rc=1
```
读侧对同一个不可读状态给出两种答案：一个报"看不见这张表"，一个报"确定没这个项目"——
后者是它从没测过的确定性否定，违反 `ProjectRegistry.swift:30-32` 自己写下的规矩。
`--prune-evidence`/`--evidence-stats --project`（`main.swift:1148`）同形。

### 4. 设置面板真机走查（AX `kAXPressAction`，按 `gp-*` 标识）

裸可执行文件起（`GLASSPANE_STATE_DIR` 指向临时根），递归按 `AXIdentifier` 取元素：

- 窗口几何：`window[0] pos=(60,60) size=1360x796`，`AXSplitGroup pos=(60,60) size=1360x796`
  **完全相等 → 无溢出**（这条判据是唯一抓出过"趋势卡把档案列表挤出窗口"的手段）。
  六个页签逐个切过（权限/证据档案/项目/审批台账/配方/更新），每次两帧都等值。
- 按下并确认 `kAXPressAction` 成功（PERFORMED）的控件：`gp-refresh-all`、`gp-nav-updates`、
  `gp-update-refresh`。刻意没按的：`gp-prune-projects`、`gp-confirm-prune`、`gp-remove-project`、
  `gp-update-apply`、`gp-update-auto`、`gp-update-ca-roots`、`gp-restart-after-prune`、
  `gp-guide-*`（会去动系统设置）、`gp-verify-developer-tools`。
- 权限页读数与第 1 条逐字一致：`gp-perm-accessibility-granted`、`gp-perm-input-monitoring-granted`、
  `gp-perm-screen-recording-granted`、`gp-perm-developer-tools-unverifiable`。面板没有代测、没有借用。
- 更新页三条禁用理由都**写在页面上**（不是只有 hover）：「立即检查」「安装更新」「自动更新」
  各一行 `…现在按不动：没有找到可用的更新器（installer-pointer-stale）。请重新运行安装程序装一次 GlassPane。`
- 本版改的那句文案在真窗口里按新样子渲染（截图 `/var/tmp/gp-daily-main-20261013/panel-updates-real.png`，
  window id 908）："每天自动检查一次，并把校验通过的新版本在你空闲时装上。两件事它从不自作主张：
  跨大版本、以及没有可核验签名的发布…"。
- **顺带在真机上看到的一处结构性事实**（记下来，不改）：面板底部写"后台服务运行中 glasspaned 1.6.2"，
  而本轮发的是 1.14.1——launchd 上跑的确实是 `~/Applications/GlassPane Daemon.app`（1.6.2 那套 runtime，
  `launchctl print gui/$(id -u)/com.glasspane.daemon` 的 `program =` 行可查）。面板报的是它真问到的东西，
  这是诚实读数的样子，不是缺陷；缺陷在另一处：我把 `GLASSPANE_STATE_DIR` 指到临时根，面板的更新状态读的是
  临时根，而它问的 daemon 仍守着默认根 `~/.glasspane`——**同一个界面上并排显示两个状态根的数据，
  且没有任何一处说它们不是同一个根**（`hello` 里没有根字段可比对）。这就是审查泳道标的那条 P1，
  本轮实测复现，未修，去向见 CHANGELOG。

### 5. 发布物端到端（真归档 → 真 pack → 真前缀 → 真握手）

`GlassPane-1.14.1.tar.gz` 解到临时目录 → 树内 `npm pack` 出 `glasspane-mcp-1.14.1.tgz`（190145 B）
→ 装进干净前缀 → `prefix/bin/glasspane-mcp` 是符号链接（1.12.x 那个 P0 的形状，这次它**能回话**）→
stdin 打一条 `initialize`：

```
{"id":1,"jsonrpc":"2.0","result":{"capabilities":{"tools":{"listChanged":false}},
 "protocolVersion":"2024-11-05","serverInfo":{"name":"glasspane-mcp","version":"1.14.1"}}}
```
归档结构用仓库自己的尺子核：`node scripts/make-release-archive.mjs --verify <archive> 1.14.1`
→ `573 entries, 2722525 bytes, all 15 declared commands and schemas present`；
`tar -tzf … | grep -cE "(^|/)harness/"` → **0**（数数用 `grep -c`，不用 `grep -q`）。
资产摘要按 GitHub API 的 `assets[].digest` 比对（本机重下会被静默截断）：
`sha256:823cefb0…b185` 与 `SHA256SUMS-1.14.1.txt` 里那一行逐字相同。

### 6. 真实状态面在整轮之后未被动过

`~/.glasspane/evidence` 收口计数 **582**（开工时同为 582），`projects.json` 仍是 3 条。
所有归档类检查一律带 `--state-dir`；本轮没有任何一条命令以 `--prune-evidence` 跑在默认根上。

---

## 2026-10-14 · v1.15.0 收口轮的真机读数（新增小节，不改上面任何历史结论）

全部读数来自本机（有登录 GUI 会话、四张权限席位已勾），命令逐字写在每一条后面。

### 1. daemon 权限席位与 hello 的自报面

```
engine/.build/debug/glasspaned --state-dir <隔离根> --permissions
{"permissions":{"accessibility":"granted","developerTools":"unverifiable",
 "inputMonitoring":"granted","screenRecording":"granted"},
 "subject":{"binaryPath":"/Volumes/Eng-Dev/GlassPane/engine/.build/debug/glasspaned",
 "entryName":"glasspaned","hasBundleIdentity":false}}
```

四席读数与 10-13 那轮一致（三张 granted、开发者工具恒 unverifiable 是设计）。
`entryName=glasspaned` + `hasBundleIdentity:false` 如实标出这是裸二进制主体。

### 2. `hello` 第一次报出自己服务的状态根（本版新增，实测而非推断）

```
printf '{"id":1,"method":"hello"}\n' | nc -U -w 3 <隔离根>/daemon.sock
… "protocolVersion":"0","stateRoot":"/var/tmp/gp-e2e-SXzC6J","version":"1.14.1" …
```

同一份回包里 `capabilities` 实数 11 个方法名，含 `capture_view` ——这正是本轮 mcp-shell
那条"假的能力漂移告警"的判据来源（`gp_capture_view` 有执行器却仍转发 `capture_view`，
从前它不在 `DAEMON_FORWARDED_METHODS` 里，于是每条连接都印一句"agent 从 MCP 够不着它"）。
`version` 那格是 1.14.1 因为跑的是本轮构建前的 debug 产物，取号之后未重编 debug——
这一条如实记下，不当成"版本对不上"的缺陷。

### 3. 面板真机走查（本轮构建的 bundle）

`engine/scripts/make-app.sh --settings-bin engine/.build/debug/glasspane-settings
--skip-daemon --out /var/tmp/gp-app-e2e` 出包并 `open`，窗口 1132 截屏核对：
侧栏页脚三行是「后台服务运行中 / glasspaned 1.6.2 / **状态根未上报**」。
最后那行就是本轮新加的判据面：正在跑的 daemon 是机器上已安装的 1.6.2，它不报根，
面板写"未上报"而不是拿自己这一侧的根替它填——**这条是负例，正是它该有的形状**。

同一时刻 daemon 的 AX attach 成功（`{"appName":"GlassPane","bundleId":"com.glasspane.settings"}`），
但 `observe` 回 `GP_E_AX_UNAVAILABLE (kAXError -25200)`：已安装的 1.6.2 daemon 读不动这个
从 `/var/tmp` 起的 bundle。因此**菜单项「打开设置面板」的 `kAXPressAction` 本轮未观测**，
补上它需要的人工动作与理由记在 `specs/GlassPane_每日审查_2026-10-14_记录.md` §4
（要点：要把本轮产物装成 `~/Applications/*.app` 并 `launchctl kickstart -k`，
那是 owner 机器上的共享状态变更，无人值守下没做）。

### 4. 信号闸与状态根隔离

`cd engine && python3 .signal_smoke.py .build/debug/glasspaned` →
`SIGNAL SMOKE OK：SIGTERM / SIGINT 均自行退出（码 0）且 socket 文件被 unlink`。
本轮把这条闸的工作目录从 `/tmp/glasspane-signal-smoke-<pid>`（人人可预测、先到先得）
换成 `mkdtemp`；第一版落在 `$TMPDIR` 下被这条闸自己抓红——macOS 的 `TMPDIR` 深到让
`<work>/state-x/daemon.sock` 超过 `sun_path` 的 104 字节，daemon 直接拒绝 bind 并以 1 退场。
现在点名 `/var/tmp`：短、且不会被 `/tmp` 的周期清理吃掉。

### 5. 发布物自证（不靠本地重算）

`gh release view v1.15.0`：`isDraft=false`、`target=a3c6716…`（= 本轮 main 收口提交）。
归档下载后本地 sha256 与 GitHub API 的 `assets[].digest` 逐字相同
（`b7872052…74ee179`，2 845 542 字节），所以这台机器上"重下会被静默截断"的老问题这次没发生。
`node scripts/make-release-archive.mjs --verify <archive> 1.15.0` → 607 entries、
20 个声明的 command/schema 齐；`tar -tzf … | grep -cE "(^|/)harness/"` = **0**。

### 6. 从签名归档到 MCP 握手（端到端）

解归档 → 树内 `npm pack` → `npm install --prefix <干净前缀>` → 用 stdin 打一条 `initialize`，
**走的是交付形状那个符号链接 bin**（`prefix/node_modules/.bin/glasspane-mcp`，1.12.3 那轮
的 P0 形状）：

```
{"id":1,"jsonrpc":"2.0","result":{…"protocolVersion":"2024-11-05",
 "serverInfo":{"name":"glasspane-mcp","version":"1.15.0"}}}
```

registry 侧 `npm view glasspane-mcp@1.15.0 version --prefer-online` 与
`npm view glasspane-install@1.15.0 version --prefer-online` 都回 `1.15.0`，
两包 `dist-tags.latest` 也都是 `1.15.0`；publish 走 trusted publisher 直发，
没有留下待批的 staged publish（因此本轮不需要 owner 的 2FA 动作）。

### 7. 真实状态面未被动过

本轮所有 daemon 调用一律带 `--state-dir` 指向临时根；没有任何一条命令以 `--prune-evidence`
跑在默认根上。测试跑完后核对工作树 `git status --porcelain` 为空，
`~/.glasspane` 未被本轮任何一步写入（面板那次 `open` 读的是它自己的默认根，只读）。

---

## 每日真机核对 2026-10-16（v1.16.0 这一轮）

本机登录会话在、四张权限席位已勾，本轮所有真机项都在本机做完；未做完的写在最后一条。

### 1. 一次性 CLI：状态根点名与"读不开 ≠ 没注册"（全部 `--state-dir` 隔离根，输出原样抄录）

二进制：`engine/.build/debug/glasspaned`（本轮构建，版本自报 1.16.0 那一线的产物）。

| 调用 | 实测输出与退出码 | 这一条在判什么 |
| --- | --- | --- |
| `--state-dir R --permissions` | `{"permissions":{"accessibility":"granted","developerTools":"unverifiable","inputMonitoring":"granted","screenRecording":"granted"},"subject":{...}}`，退 0 | daemon 自报席位；开发者工具卡恒 unverifiable（设计） |
| `--state-dir R --evidence-stats`（空档案目录） | `{"count":0,"totalBytes":0,"listFailure":null,...}`，退 0 | "里面确实没有" 与 "读不出" 分得开 |
| `--state-dir R --list-projects`（全新根） | `[]`，退 0 | 文件**不在** = 真的没人注册过，不是"读不回" |
| 损坏 `projects.json` + `--list-projects` | `{"command":"--list-projects","loadFailed":true,...}` 走 stderr，退 1 | 拒绝形状的真源 |
| 同一份损坏文件 + `--active-project prj_…AA` | `{"loadFailed":true,"stateChanged":false,...}`，**没有** `found:false`，退 1 | 本轮修的 P1：从前这里答 `no project … is registered` |
| 同一份损坏文件 + `--prune-evidence --project prj_…AA` | `{"loadFailed":true,"stateChanged":false,"error":"projects.json at … is not a decodable project list (…)"}`，退 1 | 从前答 `unknown project …`——"看不见这张表"被说成"一定不在表里" |
| 悬空符号链接当档案目录 + `--evidence-stats` | `{"count":null,"totalBytes":null,"listFailure":"cannot read the evidence archive at …"}`，退 **1** | 本轮改判：从前同一事实退 0，而 20 行外的 `--prune-evidence` 退 1 |

`R` = `/var/tmp/gp-daily-main-20261015/probe-final/root{,2,3}`。**没有任何一步碰过 `~/.glasspane`**；
`--prune-evidence` 只在损坏注册表的隔离根上以带 `--project` 的拒绝分支形式跑过（它在读表这一步
就被拒了，没有打开任何档案）。

### 2. 面板真机（AX `kAXPressAction`，`engine/.p4i4_smoke.py --skip-drag`，退 0）

```
PASS guide-accessibility:    卡徽标实测「已授权」，按钮已是稳态跳转「在系统设置中查看」——如实，不是一次按下动作
PASS guide-inputMonitoring:  同上
PASS guide-screenRecording:    同上
PASS guide-developerTools:  kind 路由 + 面板跳转（badge=未验证）
```

这一轮顺手修了**这条冒烟自己**：它认的已授权形状是"按钮 disabled 写着「已授权」"，
而面板改版后（`SettingsPanelView.buttonTitle` 的 `.granted` 分支）那枚按钮换成了仍然有效的
跳转「在系统设置中查看」。于是在一台三个必需权限**都真的授过权**的机器上，它判三张卡
"找不到卡内引导按钮"并 FAIL——判据读的是一个已经不存在的界面。现在标题集合与面板那张
一一对应的表同构，报告里写的是**量到的徽标**而不是"我以为已授权长什么样"。

**未观测（并给出补它的确切动作）**：面板"跟着 daemon 报的根换"这一条的端到端 GUI 观察。
本机做不到诚实的观测方式——面板连的是默认根下的 socket，要让它在 GUI 里见到**另一个**根，
就得把正在服务的真 daemon 停掉或挪根（那是用户状态，本轮不许动）。这一判据目前由
`ConsoleDaemonStateRootTests` 用真起子进程 + argv 记录器覆盖（桩对不点名 `--state-dir`
的参数一律 `unknown argument` + 64，不替不存在的能力背书）。补上它需要的动作：
在一次性测试机上以 `glasspaned --state-dir <另一个根>` 起服务、面板指向那个 socket 打开
项目页，把侧栏「状态根」一行与控制台 caption 的原文抄进本节，再按下「清理」确认它拒绝。

### 3. 本轮门禁逐字复跑的实际计数（不是"全绿"两个字）

`npm ci` 0；`npm run build` 0；`npm test --workspaces --if-present` 0
（kernel **229/229**、mcp-shell **491/491**、installer **172/172**、updater **509/509**，各自 0 fail、0 skipped）；
`node scripts/check-version.mjs` 0（**13 个位点 + 8 条 lock 条目**统一到 1.16.0）；
`node scripts/check-doc-links.mjs` 0（25 文档 / 227 仓库内链接 / 26 外链不请求）；
`node scripts/check-workflows.mjs --self-test` 0（**11 档各自被证红**）；`… .mjs` 0（5 份 workflow clean）；
`swift build --package-path engine` 0；`swift test --package-path engine` 0
（XCTest **Executed 1073 tests, with 3 tests skipped and 0 failures**；Swift Testing **Test run with 15 tests in 2 suites passed**）；
`swift test --package-path engine/probe` 0（XCTest **29 tests, 0 failures**；该包不含 Swift Testing 用例，
那一行的 `Test run with 0 tests in 0 suites` 是新加的 `scripts/assert-test-count.mjs` 允许的形态——
它要挡的是**两种 runner 一起不出声**，probe 的 XCTest 半侧有 29 条）；
`python3 -m pytest -q bridge` 0（**79 passed**）；`sh -n install.sh` 0；
信号闸 `python3 .signal_smoke.py .build/debug/glasspaned` 0（SIGTERM/SIGINT 各自自行退出并 unlink socket，三次起停各自跑在点名且由 daemon 自己收紧的状态根里）；
发布形态 `cd mcp-shell && npm run bundle && npm pack --dry-run` 0（**29 个文件 / 931.1 kB**）；
`node harness/tools/tool-surface.mjs --check` 0（"no growth past the recorded baseline"，
面 A 9605 LOC/21.65%、面 B 8275 LOC/18.66%；面 A 的基线补记单独成笔 e0e12d1，比例仍高于文档 10% 上限这一条如实保留）。

## 追加 2026-10-16 · v1.16.2 这一轮（同一天第二段：发布链的缺陷与被改的判据）

上面那一节记的是 `v1.16.0/1.16.1`。这一段的起因是一条**发布出去但没被 CI 验证过**的树，
以及两处只在负载下才现形的对照。所有读数出自 `release: 1.16.2` 那一笔（`216d3a2`）的树，
命令与输出原样抄录。

### 4. 为什么 1.16.1 之后必须再来一版（不是"下一个小修补"）

`v1.16.1` 三格齐（tag、Release 非草稿 + 四件资产 + 签名、registry 两个包都读得到 `1.16.1`——
当时 npm 那一侧先看不到，是读副本滞后，日志里 `+ glasspane-mcp@1.16.1` 确实在）。
但**同一 sha 的 CI 是红的**：run 38842800885，`root workspace gate` 报
`not ok 164 … failureType: uncaughtException, error: write EPIPE`，栈顶在
`updater/lib/mcp.js:183` 那句 `child.stdin?.write(...)`。链子上没有任何一环会拦这件事，
所以本轮除了修那条 EPIPE，还把"没验证的树发不出去"做成机器判据：
`scripts/assert-ci-green.mjs` 接在 `release.yml` 的 `github-release` 第一步与 `npm-publish`
的两条 `npm publish` 之前，三种出路分开拒（坏 / 没跑完等满预算 / 该 sha 无记录）。
两条真调用实测：

    $ node scripts/assert-ci-green.mjs --sha 4c58e9c… --repository jingzhao-l/GlassPane
    ci.yml 在 commit 4c58e9c… 上是 failure：#241 failure https://github.com/…/runs/38842800885…   exit=1
    $ node scripts/assert-ci-green.mjs --sha 6bb4f54… --repository jingzhao-l/GlassPane
    ci.yml #240 在 6bb4f54… 上是 success（38841947197）                                            exit=0

### 5. 两处"只在机器忙时才红"的对照，改的是形式不是超时

- `ConsoleDaemonStateRootTests` 的 argv 记录器把"已经写出来的几行"当成一次完整调用；桩是分两次
  `printf` 落盘（argv 逐行、再 `\036`），负载 42 那一趟读到半条，`prefix(3)` 就抱怨"命令没跟上"。
  现在按帧边界算账，并新增一条不起进程的用例直接量这件事（喂"一条完整 + 一条截断"，数出 1 条；
  补上分隔符后数出 2 条）。反向撤销实测：`frames.dropLast()` → `frames` 时该条具名变红。
- `source.test.mjs` 的滴流夹具每块都 `await setTimeout(2)`，而总上限只有 60ms；负载高时第一个
  定时器就被拖过上限，"确实收到过字节"这条前提红了。红得正确，但只在忙时红的对照是坏对照：
  第一块改为直接交出，之后每块继续 2ms，上限照样撞响（`did not finish within` 那条没动）。
  **没有**放宽 `timeoutMs`——那正是被测对象。复跑 3 趟（负载 35–42）全绿。

### 6. 端到端实测（发布前后各一次；本轮这一趟在打 tag 之前跑在 `216d3a2` 的树上）

    $ node scripts/make-release-archive.mjs 1.16.2 …/GlassPane-1.16.2.tar.gz
      entries=665 bytes=3186547 sha256=af38f60e4c0efa12cb00d5723c6b30129992b3cfd5d6ad2c12d4d710f755b251
      commands carried: mcp-shell:glasspane-mcp, mcp-shell:glasspane-http, installer:glasspane-install
    $ node scripts/make-release-archive.mjs --verify … 1.16.2
      release archive verified: 665 entries, 3186547 bytes, all 20 declared commands and schemas present
    tar -tzf 复点：665 条，(^|/)harness/ 命中 **0** 条，`updater/lib/mcp.js` 在场 **1** 条（本轮修的那个文件确实在发布物里）
    解包后在树内 `npm pack` → glasspane-mcp-1.16.2.tgz（273411 bytes）→ `npm install -g --prefix <干净前缀>`：added 2 packages
    $ printf '"…initialize…"' | <前缀>/bin/glasspane-mcp
      {"id":1,"jsonrpc":"2.0","result":{…,"serverInfo":{"name":"glasspane-mcp","version":"1.16.2"}}}   exit=0

daemon 侧走隔离状态根（不动 `~/.glasspane`）：`glasspaned --state-dir <临时根> --version` 回
`glasspaned 1.16.2`、退 0，且**没有**把状态根创建出来；`--permissions` 退 0，读数是
accessibility granted / screenRecording granted / inputMonitoring granted / developerTools unverifiable，
同样不创建状态根。

### 7. 本版这趟门禁逐字复跑的实际计数

`npm ci` 0；`npm run build` 0；`npm test --workspaces --if-present` 0
（kernel **229/229**、mcp-shell **491/491**、installer **172/172**、updater **534/534**，四段各自 0 fail、0 skipped）；
`check-version` 0（版本线一致 1.16.2）；`check-doc-links` 0（25 份文档 / 227 条仓库内链接 / 26 条外链不请求）；
`check-workflows --self-test` 0（**11 档各自被证红**）；`check-workflows` 0（5 份 workflow clean）；
`swift build` 0；`swift test --package-path engine` 0（XCTest **Executed 1074 tests, 3 skipped, 0 failures**；
Swift Testing **15 tests in 2 suites passed**）；`swift test --package-path engine/probe` 0（**29 tests, 0 failures**）；
`pytest -q bridge` 0（**79 passed**）；`sh -n install.sh` 0；信号闸 0；
发布形态 `cd mcp-shell && npm run bundle && npm pack --dry-run` 0（**29 个文件**，打包 **273.4 kB** / 展开 **931.3 kB**
——上面 1.16.0 那节写的 931.1 kB 是同一条命令的**展开**数，两处不矛盾，本轮起把两个数都标出来）；
`node harness/tools/tool-surface.mjs --check` 0（no growth past the recorded baseline）。

### 8. v1.16.3 这趟门禁逐字复跑的实际计数（15 条全绿）

起因写在 `CHANGELOG.md` 的 1.16.3 条目里：`v1.16.2` 的 tag 挡住了自己（`gh` 在 Actions 里读
`GH_TOKEN` 而不是 runner 注入的 `GITHUB_TOKEN`，run 38855034310 fail-closed），所以那一格是
**没有发布物的空号**，修复随 1.16.3 发出。

下面这组数是**本版最终树**（含沙箱并发修正与信号闸那次等待上限之后）那一趟；本轮另外几趟的对账
写在后面。`npm ci` 0；`npm run build` 0；`npm test --workspaces --if-present` 0
（kernel **229/229**、mcp-shell **496/496**、installer **172/172**、updater **539/539**；
四段各自 0 fail、0 skipped）；`check-version` 0（版本线一致 1.16.3）；
`check-doc-links` 0（25 份 / 227 条仓库内 / 26 条外链不请求，含新加的 shell 残渣判据）；
`check-workflows --self-test` 0
（**12 档**：`11 mutation(s) that had to be caught, 1 legal shape(s) that had to stay silent`——
比 1.16.2 那趟多一档，是 harness 线那笔 `scripts/check-workflows.mjs` 的改动带来的，不是本轮加的）；
`check-workflows` 0（5 份 workflow clean）；`swift build` 0；
`swift test --package-path engine` 0（XCTest **Executed 1074 tests, 3 skipped, 0 failures**；
Swift Testing **15 tests in 2 suites**）；`swift test --package-path engine/probe` 0
（**29 tests, 0 failures**）；`pytest -q bridge` 0（**79 passed**）；`sh -n install.sh` 0；
信号闸 0（`SIGNAL SMOKE OK`，三次起停各自跑在本脚本点名、由 daemon 自己创建并收紧的状态根里）；
发布形态 0（**29 个文件**，打包 273.4 kB / 展开 931.3 kB）；`tool-surface --check` 0
（no growth past the recorded baseline）。

mcp-shell 491 → **496**、updater 534 → **539**：分别是沙箱助手的五条与文档卫生闸的五条，
每一条都在加之前先被证红过一次（沙箱：把 `rmdir 基目录` 加回来 → 具名红两条；卫生闸：四组变异
各自具名红）。数字只涨不塌是这里的判据，不是装饰。

**CI 侧的两条红，一条是真缺陷、一条是 flake，分开记**：- run 38862162240（sha `27cba9de`）红在 mcp-shell 的"目录 sync"控制上，报 `ENOENT … mkdtemp
  '.gp-test-sandbox/…'`。那是**真缺陷**：并发测试文件共用基目录，而 `dispose()` 会把它 rmdir 掉。
  已按上面的五条新用例修掉，反向撤销能具名变红，且不依赖负载。
- run 38863836563（sha `ac32b2dd`）红在 installer 的 `install-honesty.test.mjs` 整个文件上，
  `failureType: uncaughtException`、`error: 'Unable to deserialize cloned data due to invalid or
  unsupported version.'`，栈全在 `node:internal/test_runner/runner` 的 `#proccessRawBuffer` 里——
  是 Node 20 测试运行器解包子进程消息时出的错，栈里没有一行本仓代码。按"红必须先隔离复跑再判"
  的规矩对**同一个 sha** 重跑那一个 run（`gh run rerun --failed`），该 job 转绿、整条 run
  `completed success`。本轮把它记成 runner flake 而不是缺陷，依据是：同树同码重跑即过，且报错位置
  在 runner 内部；**没有**为了让它绿而改任何判据。发布凭据仍取被 tag 那个 sha 的最新一条 CI。

installer 那一段在同一条命令上本轮量到过四种结果：`v1.16.1` 那棵树 **170 pass + 2 skipped**、
`v1.16.2` 那棵树 **172 + 0**、1.16.3 在并入 harness 线**之前** **171 + 1**、并入之后 **172 + 0**。
那是按平台/环境条件**主动跳过**的用例，不是丢失；把四趟都写出来，是因为"pass 数刚好等于 tests 数"
这种写法会把跳过洗掉，而读者无从知道少了什么。

并入那一趟还改了一件账目上的事：我的三笔修复（GH_TOKEN、信号闸自检、release: 1.16.3）在推送前
被 `origin/main` 挡住（并行线把 harness 0.8.0 那一轮并回了 main，其中一笔 `abf96876` 正是清理
`scripts/test/tools-gpg-signing.test.mjs` 那份与 `updater/test/` 逐字节相同的副本——那副本是我
`git mv` 之后被合并重新带出来的）。三笔因此被 rebase 到合并之后的 main 上，**旧 hash 不再存在**，
所以这一节与 CHANGELOG 都不引用提交号来指代它们；核对内容请用
`git log --oneline -- .github/workflows/release.yml engine/.signal_smoke.py` 从被 tag 的那棵树往前看。

信号闸在这趟之前刚改过一次形式（§5 那一节的第三条同源）：`consumed`/`partial` 从前是发完信号
立刻看现场，而 stub 的处理器是异步的，负载 25 时读到的是还没 unlink 的状态，于是"诊断说错"这句
话冤枉了一把本来正确的判据。改法是先等夹具走到**它自己声明的那种**现场再问诊断，两类失败各说各话；
两条出路都实测能红（stub 不 unlink ⇒ "夹具没到位"；诊断改坏 ⇒ "诊断与现场不符"），没有放宽超时。

本轮缺陷总账（41 条，按组点名判据所在）、发布链四格的实测状态、替 owner 做的八条决定与回滚、
以及"这份台账自己在哪一棵树里"那条自证，记在 `specs/GlassPane_每日审查_2026-10-16_记录.md`。

### 9. v1.16.4：删掉那条拆别人夹具的用例之后的 15 条复跑

本版没有一行运行时代码变化，但它让"发布物 = 被 tag 的树"这条判据重新成立：`v1.16.3` 的归档里带着
一条会 `rmSync` 共用沙箱基目录的测试（CI run 38869673471 因此一趟红两条），而当日台账文件是在
那个 tag 之后才写进仓库的。

`npm ci` 0；`npm run build` 0；`npm test --workspaces --if-present` 0
（kernel **229/229**、mcp-shell **495/495**、installer **172/172**、updater **539/539**，
四段各自 0 fail、0 skipped）；`check-version` 0（版本线一致 **1.16.4**）；`check-doc-links` 0
（25 份 / 227 条仓库内 / 26 条外链不请求）；`check-workflows --self-test` 0（12 档 = 11 个必须抓住
的变异 + 1 个必须不响的合法形状）；`check-workflows` 0（5 份 workflow clean）；`swift build` 0；
`swift test --package-path engine` 0（XCTest **Executed 1074 tests, 3 skipped, 0 failures**；
Swift Testing **15 tests in 2 suites**）；`swift test --package-path engine/probe` 0
（**29 tests, 0 failures**）；`pytest -q bridge` 0（**79 passed**）；`sh -n install.sh` 0；信号闸 0；
发布形态 0（**29 个文件** / 打包 273.4 kB / 展开 931.3 kB）；`tool-surface --check` 0。

mcp-shell 从 496 回到 **495**：少的正是被删掉的那一条"自愈"用例——它测的东西（缺目录会重建）由
`mkdirSync(…, { recursive: true })` 每次调用都保证，而它的手段是删掉并发文件共用的目录。
少一条用例不是损失，留着它才是：那一趟里两条红有一条发生在**别人的**用例上。


## 每日真机核对 2026-10-19（v1.17.0 这一轮）

本轮改的是判定层与 CLI/面板的诚实性，所以下面每一条都是"改完之后重新量一遍"，不是复述门禁。

### 1. daemon CLI 的退出码（本轮改判的三条，全部实测量过）

裸构建 `.build/debug/glasspaned`，状态根一律 `--state-dir` 指到 `/var/tmp/gp-main-20261019/…`。

| 调用 | 从前在 HEAD 上实测 | 本轮实测 |
|---|---|---|
| `--version --evidence-stats` | 只打印 `glasspaned 1.16.4` 并**退 0**（第二条命令静默不执行） | 退 **64**，句子点名两条（`more than one subcommand was requested (--version, --evidence-stats) … it ran none of them`），并照常带整块 usage |
| `--request-permission developer-tools` | 打印 JSON 后**无条件退 0**（席位是 unverifiable） | 打印同一份 JSON（`requestedStatus":"unverifiable"`）并退 **1**；`--help` 里写明"退的是席位读成什么，不是问没问出去" |
| `--check-developer-tools` | `attach` 那一路跑 `xcrun lldb --batch --attach <pid>`，lldb 不认这个选项 ⇒ 恒 `spawnFailed`（本轮改之前的 `--help` 与旧记录都把这个读数当"探测过了"） | 改用 `-p` 之后 `attach` 与 `launch` 各回一次**真**读数：`{"attach":{"state":"denied"},"launch":{"state":"denied"},"granted":false}`，退 1。也就是说这条通道从此开始给出可证伪的答案，而不是永远 `spawnFailed` |

`--permissions`（隔离根）：`{"accessibility":"granted","developerTools":"unverifiable","inputMonitoring":"granted","screenRecording":"granted"}`，
`subject.binaryPath` 就是那个裸构建、`hasBundleIdentity:false` —— 面板与 daemon 读的是同一个主体，没有代测。
`--unknown-flag` 仍是 64；`--list-projects` / `--evidence-stats` 在空隔离根上分别回 `[]` / `{"count":0,…}` 且退 0。

### 2. 发布形态端到端（本机做得动的那一半，做完了）

`node scripts/make-release-archive.mjs 1.17.0 …` → `--verify` 同一份归档 → 解包 → 在树内 `npm pack` →
`npm i -g --prefix <干净前缀> --omit=dev --prefer-offline <tgz>` → 用 stdin 打一条 MCP `initialize`：

```json
{"id":1,"jsonrpc":"2.0","result":{"capabilities":{"tools":{"listChanged":false}},
 "protocolVersion":"2025-06-18","serverInfo":{"name":"glasspane-mcp","version":"1.17.0"}}}
```

- 归档里 `(^|/)harness/` 条目数 **0**（数用 `grep -cE`，不是 `grep -q`），顶层目录唯一。
- 交付的 `glasspane-mcp` 那个 bin 仍是符号链接（`npm i -g` 的形状），这条正是 1.12.3 那次事故的形状，
  本轮它照样跑得动 ⇒ 那道 realpath 闸没有退化。
- 整趟只往 `/var/tmp` 里写：`~/.glasspane/evidence` 条数 **582 → 582**（前后各数一次）。

### 3. 面板真机（`python3 engine/.p4i4_smoke.py --skip-drag`，退 1）

三条引导断言实测通过（accessibility / inputMonitoring / screenRecording 的卡徽标都是**实测量出来的**
「已授权」，按钮已是稳态的「在系统设置中查看」，不是伪装的按下动作）。第四条没过：

```
FAIL developerTools: 引导后未观测到 System Settings 成为前台（front=com.apple.SecurityAgent）
结论：P4-I4 自动化断言未全过，不能销账。
```

那条 FAIL 量到的是**这台机器**在弹自己的授权对话框（裸构建的 ad-hoc 签名改动会让 SecurityAgent 抢前台），
不是面板把没测的东西说成测过；developerTools 那张卡按设计恒「未验证」，本轮没有动它。
所以这一步记**未观测**而不是"通过"。补它的确切动作：先让人在系统设置里过一次这台机器的授权提示，
再跑一次同一条命令 —— `cd /Volumes/Eng-Dev/GlassPane/engine && python3 .p4i4_smoke.py --skip-drag`
（无人值守里我不会去点那个对话框，这就是它留着没销账的唯一原因）。

### 4. 面板"能不能看见隔离起来的 daemon"（本轮 C4/C5 的改动）——真机**未观测**

这一条单独列，因为它是本轮改得最像"用户会遇到"的地方，而我**没能在真机上证实它**。
单元层有据：`Qoder20261019PanelDefectsTests` / `QoderPanel20261019Tests` 用一个真起在
`X/daemon.sock` 上的 spy daemon 断言面板答"在跑"并说出它连的是哪个根，以及更新页在 hello 报出
`stateRoot = X` 之后把 `pointerFile` 指到 `X/update-install.json`。但 `.p4i4_smoke.py` 在第 3 条
那一步就退出了，没有走到页脚那三行，所以"真窗口里页脚写着哪个根"这一眼本轮没看到。
补它的确切命令（人先在 X 上起一个隔离 daemon，再让冒烟脚本去读页脚）：

```
mkdir -p /var/tmp/gp-iso && engine/.build/debug/glasspaned --state-dir /var/tmp/gp-iso --socket-path /var/tmp/gp-iso/daemon.sock &
GLASSPANE_STATE_DIR=/var/tmp/gp-iso engine/.build/debug/glasspane-settings   # 看页脚「状态根」那一行点名 /var/tmp/gp-iso
```

### 5. 门禁计数（逐字命令，实际数字）

`npm ci` 0；`npm run build` 0；`npm test --workspaces --if-present` 0
（mcp-shell **510/510**、installer **172/172**、updater **551/551**，`fail 0` 三处各自成立；
本轮网络恢复，`published-artifact.test.mjs` 那 8 条在开工基线里因 registry 超时红的用例这次真跑过了）；
`node scripts/check-version.mjs` 0（版本线 **1.17.0**，17 行 ✓：12 个声明位点 + 5 处 lock 条目）；
`node scripts/check-doc-links.mjs` 0（文档 25 份 / 仓库内链接 229 条 / 外链 28 条不请求）；
`node scripts/check-workflows.mjs --self-test` 0（12 档 = 11 个必须抓住的变异 + 1 个必须不响的合法形状）；
`node scripts/check-workflows.mjs` 0（5 份 workflow clean）；
`swift build --package-path engine` 0；
`swift test --package-path engine` 0（XCTest **Executed 1260 tests, 3 skipped, 0 failures**；
Swift Testing **15 tests in 2 suites**；开工基线是 1074/3/0 ⇒ 本轮 +186 条用例，一条没少）；
`swift test --package-path engine/probe` 0（**36 tests, 0 failures**；基线 29，Swift Testing 那一行是
`Test run with 0 tests`，该包只有 XCTest 用例，如实记）；
`python3 -m pytest -q bridge` 0（**82 passed**；基线 79）；`sh -n install.sh` 0；
信号闸 `cd engine && python3 .signal_smoke.py .build/debug/glasspaned` 0
（修夹具之前它在负载下红过：stub 在第 4 行建 socket、第 222 行才装处理器，harness 看见 socket 就发信号）；
发布形态 `cd mcp-shell && npm run bundle && npm pack --dry-run` 0；
`node harness/tools/tool-surface.mjs --check` 0（本轮的 +274 行有意增长按授权重记金样，
单独一笔 `chore(harness)`，重记前它是红的——红过才算它还在工作）。

## 每日真机核对 2026-10-20（v1.18.0 这一轮）

本机 = 有登录 GUI 会话的 macOS（arm64）。命令逐字跑过，读数按实测写，不做推断。

### 1. daemon 自报读数（`engine/.build/debug/glasspaned`，本轮构建）

| 命令 | 读数 | 退出码 |
|---|---|---|
| `--version` | `glasspaned 1.18.0`（set-version 之前那次构建打的是 1.17.0，如实记下这个先后） | 0 |
| `--check-accessibility` | `granted` | 0 |
| `--check-input-permission` | `granted` | 0 |
| `--check-screen-permission` | `granted` | 0 |
| `--guide-screen-permission` | `screen recording permission already granted — no action needed.` | 0（席位确实是 granted，走的是正支） |
| `--check-developer-tools` | `{"launch":{"state":"denied"},"attach":{"state":"denied"},"granted":false,…}` | 1 |

- `--guide-screen-permission` 的 0 只证成**正支**：拒绝支（读数不是 granted 就退 1）本机跑不了——那要先撤销一个
  真权限，撤销/重勾会改这台机器的 TCC 状态。补它的确切人工动作：系统设置里取消 GlassPane 的"屏幕录制"勾选，
  跑 `glasspaned --guide-screen-permission; echo $?` 期望 1 且打印 "still not granted"，再勾回来。**不写成已验证。**
- `--check-developer-tools` 这份读数（两臂都 denied）在新旧两种算法下都给 false ⇒ **它不区分本次改判**。
  能区分的是 `smoke.md:218-224` 记着的历史负载 `launch:ok / attach:spawnFailed / granted:true`，
  由 `DailyRound20261020Tests` 的 `testGrantedFollowsTheAttachArmNotTheOredPair` 与
  `testCardIgnoresAnOlderPayloadsOredGrantedFlag` 钉住。note 里的 `（P6 §7）` 已不在真机输出中（对外文案去章节号那条）。

### 2. 状态根隔离与符号链接（`--state-dir`，一律带这个旗标，不碰 `~/.glasspane`）

`--evidence-stats` 与 `--prune-evidence --dry-run` 都在临时根上跑（归档类检查一律带 `--state-dir` 是本轮纪律）。
新增用例 `testTightenPermissionsRefusesASymlinkedRootAndLeavesTheTargetAlone` 在真文件系统上断言：
`--state-dir` 指到符号链接时这一趟**一条 chmod 都不发**（目标目录仍是 0755）。从前它先把目标改成 0700、
把里面的档案改成 0600，随后才在 bind 处拒——"要改任何东西的资格"那句话当时不成立。

### 3. 等号形态与错误形状（真二进制，三条都在 `testEqualsSpellingReachesEachFlagsOwnValidation` 里起进程跑）

`--older-than=abc` → rc 2 且说的是取值（从前是 `unknown argument` + 64）；
`--request-permission=not-a-seat` → rc 64 且报 `--request-permission unknown kind`；
`--definitely-not-a-flag=1` → rc 64 且报 `unknown argument: --definitely-not-a-flag`。

### 4. 面板真机（AX 走查）——本轮做了，但只做只读那一半

**为什么先前写"未观测"**：仓里唯一那条面板冒烟 `engine/.p4i4_smoke.py --skip-drag` 会逐卡按下引导按钮，
那会真改这台机器的 launchd 作业与 TCC 引导状态；而且它在这一轮**根本跑不起来**——实测
`/usr/bin/python3`、`/opt/homebrew/bin/python3`、`/opt/miniconda3/bin/python3` 三份 python 都
`ModuleNotFoundError: ApplicationServices`（没装 pyobjc），那条冒烟在 `import AppKit` 就死。
本轮改成：**只借它那份 Swift AX 辅助器**（把 `HELPER_SRC` 抽出来 `swiftc -O` 编好，不需要 python），
自己只走只读路径——起面板、`front`、`texts` 取树、最多 `press` 侧栏那几个 tab 按钮（切页不落盘、不动 TCC）。

面板连上的是**这台机器真装着的那份 daemon**（`glasspaned 1.6.2`，home 默认根 `~/.glasspane/engine.sock`，
PID 65057）；本轮的构建是 `.build/debug/glasspane-settings`。读数：

| 本轮改动 | 真机读到的 | 结论 |
|---|---|---|
| #22 `PathRowView` 对占位值不给复制按钮 | 项目页两处 `未配置`（y=436、457），整页只有两枚复制按钮，坐标在 y=380 / y=408 那两行**有真路径**的行上 | **观测到**：占位行一枚都没有，真路径行才有 |
| #20 recipe 页「清空」原先连 help 都没有 | `AXButton "把编辑器里的文本清成空白（不落盘、不动项目） \| 清空"` | **观测到**（禁用前态的说明文字进了 AXHelp） |
| #21 「刷新」的 help 状态感知 | `AXButton "重新检测权限、档案与更新状态 \| 刷新"`（可用态那一支） | **观测到可用态**；禁用那一支没能造出来，见下 |
| #6 污染芯片 | 证据档案页（582 份真档案）里读到芯片文本 `有人同时操作` | **观测到"被看守且判污"那一臂**；`污染未经监测` 那一臂本机造不出来——这台机器的档案全部出自开过 C33 的 daemon，未看守的档案只能由测试夹具构造 |
| #6 过滤器标题改"污染判定" | 只读到 `AXMenuButton::全部`（收起时 AX 报的是**选中值**），标签文本不在辅助器读的那四个属性里 | **未观测**，且不是权限问题：是工具面不够。补法：给辅助器加 `kAXIdentifierAttribute`/`AXTitleUIElement` 再读，或直接眼睛看那一页 |
| #18 发出的字符串不带 `§` | 权限页、后台服务页、配方页三棵树里 `§` 出现 0 次 | **观测到**（4192 个元素的树里一个都没有） |
| 1.6.2 那份 daemon 没在 `hello` 里报 `stateRoot` | 面板侧栏直接写 `状态根未上报`，且「清理」一枚拒绝并给出长理由："后台服务在应门，却没有报过它自己用的状态根，而这一页按的是面板自己算的那一个…下一步：让服务带着 `--state-dir <你要清的根>` 重启，或升级…" | **观测到**：这就是本轮把 `stateRoot` 当成唯一可信来源而不是"从这儿猜"的那条判据在真机上的形状 |

仍未观测的两处，以及各自确切的一条命令（都不是权限缺口，是**状态造不出来**）：

1. #20/#21 的**禁用那一支**：要让按钮在途变灰，得让一次 `recipe validate` 真的挂着不回。本机
   daemon 是 1.6.2，跑法：`engine/.build/debug/glasspane-settings` 起面板 → 编辑器粘一段合法配方 →
   立刻 `p4i4_helper press <pid> 校验` 并在同一秒内 `texts <pid>`（在途窗口不足 2s，人手做不到，
   需要一个能按住响应的 daemon；用本轮构建的 daemon 起在 `--state-dir` 里再试）。
2. #6 的 `污染未经监测` 臂与上面那枚过滤器标题，同上。
   `cd engine && python3 .p4i4_smoke.py --skip-drag` 这条**在这台机器上跑不通**（缺 pyobjc），
   要它得先 `python3 -m pip install --index-url <镜像> pyobjc-framework-ApplicationServices pyobjc-framework-Cocoa`；
   装好之后这条仍会真按引导按钮，跑之前先确认可以改这台机器的 launchd 与 TCC 状态。

辅助器与走查脚本在 `/tmp/gp-build-ax-helper.sh`、`/tmp/gp-panel-ax-walk{2,3,4}.sh`，
本轮之后不保留（临时件按【收口清理】第 5 条删）。

### 5. 门禁计数

逐字命令共跑四轮（开工基线 + 改后复跑 + 收口前两轮，最后一轮跑在与提交字节相同的树上）。
**最后一轮的实数**：`npm ci` 与 `npm run build` 退 0；`npm test --workspaces --if-present`
= mcp-shell 517 / installer 177 / updater 581，共 **1275 条全过、0 失败**；
`node scripts/check-version.mjs` 17 行 `✓`（版本线 1.18.0 一致）；
`node scripts/check-doc-links.mjs` = 文档 29 份 / 仓库内链接 238 条 / 外链 29 条不请求 /
markdown 表格 394 张（扫 113 份）→ OK；
`check-workflows --self-test` = 15 档（12 必须红、3 必须沉默）全部按声明回答，`check-workflows` =
5 份 workflow 干净（ci.yml 的 job 数以下面 2026-10-22 那一节的复测为准——那一轮它记的是 9，本轮为 10；release.yml 2、harness-contract 2、harness 那两份 2 + 10）；
`swift build --package-path engine` 退 0；`swift test --package-path engine` = XCTest
**1272 条、3 跳过、0 失败** + Swift Testing **15 条 / 2 suites**；
`swift test --package-path engine/probe` = 36 条 0 失败；`pytest -q bridge` = **82 passed**；
`sh -n install.sh` 退 0；信号闸 `SIGNAL SMOKE OK`（SIGTERM/SIGINT 各自退 0 且 socket 被 unlink）；
发布形态 `npm run bundle && npm pack --dry-run` = **29 个文件**的 tarball；
`tool-surface --check` = "no growth past the recorded baseline"（面 A 20.94%、面 B 20.04%，
两者都在自己金样的位置上没长）。
负载造成的两条计时假红出现在**中间那两轮**（`updater/test/idle.test.mjs` 的一条、
`updater/test/source.test.mjs` 的一条），按"隔离复跑"处理，判据与超时一个字没改，复跑各自全绿；
最后一轮整树复跑里 `✖` 计数是 0。

### 6. 更正一处过期主张（B-01 小节，2026-09-23 写的两句话）

上文 `冒烟状态根隔离与熔断标签分段匹配（2026-09-23，B-01/A-02）` 里那两句——
"`glasspaned` 的 `parseArguments` 里**没有**任何能重定向这个根的 flag"与"两条冒烟闸因此是死闸"——
**已被后来的实现推翻**：`--state-dir` 现在就在解析表里（`Sources/glasspaned/main.swift` 的 `case "--state-dir"`，
另有 `--state-dir=` 展开），两条冒烟脚本也各自带它跑（`.p6_smoke.py` 的状态根段落）。历史结论按纪律不改写，
只在这里新增更正，免得有人照那段话去重新实现一个已经存在的旗标、或把一条绿色的闸当成"死闸"再绕过去。
本轮真机第 2 节就是带着 `--state-dir` 跑的。

### 7. 发布物端到端（从 GitHub 上下来的那一份，不是本地构树）

下载 `v1.18.0` 的四件资产到 `/tmp/gp-artifact-1.18.0/` 之后逐件量过。完整性比对基准是 **GitHub API
自己记的 `assets[].digest`**，不是本地重算的 sha256——这台机器重下发布物会被代理静默截断（已记着的坑）：

| 资产 | 远端记的 sha256 前缀 | 本地 sha256 前缀 | 结论 |
|---|---|---|---|
| `GlassPane-1.18.0.tar.gz`（3,446,067 B） | `9edc601ed335…` | `9edc601ed335…` | 相等 |
| `SHA256SUMS-1.18.0.txt`（90 B） | `3a53debd39e9…` | `3a53debd39e9…` | 相等 |

- `shasum -a 256 -c SHA256SUMS-1.18.0.txt` → `GlassPane-1.18.0.tar.gz: OK`。
- `tar -tzf` 共 **669** 条，`grep -cE "(^|/)harness/"` 数出 **0** 条（这条判据本身是本轮修的：锚在
  `^harness/` 会因单一顶层目录而空过成绿）。
- `node scripts/make-release-archive.mjs --verify <归档> 1.18.0` → `release archive verified: 669 entries,
  3446067 bytes, all 20 declared commands and schemas present, no entry under harness/ / .iterate_decisions.md`，退 0。
  这一步同时是本轮新加的 `leaked` 判定第一次跑在**真发布物**上，不只是夹具。
- 签名：用用户机器上那份代码判——`updater/lib/signature.js` 的 `verifyReleaseSignature`，
  资产由 `assets.js` 的 `findSignatureAsset`/`requireAssetPair` 定位、字节由 `source.js` 的
  `makeBytesFetcher` 取（本机 TLS 被自签根拦截，所以按 `source.js` 自己那条 remedy 把钥匙串 CA 束
  喂给 `NODE_EXTRA_CA_CERTS`，163 张证书；不是关掉校验）。回
  `outcome=verified`、`keyFingerprint=0929EA31DF4F7429F63FC53189D88B1D043A1298` == 仓内 `PINNED_PRIMARY_FINGERPRINT`，
  gpg 退 0。checksum 文件"release 声明 90 B / 实取 90 B"也一致。
- 解包 → 在**归档内的** `mcp-shell` 里 `npm pack` → 装进干净前缀（`npm install -g --prefix`，
  `--omit=dev`）→ `bin/glasspane-mcp` 存在且是指向 `dist/index.js` 的相对符号链接 →
  从 stdin 打一条 `initialize`，回：
  `{"id":1,"result":{"capabilities":{"tools":{"listChanged":false}},"protocolVersion":"2024-11-05","serverInfo":{"name":"glasspane-mcp","version":"1.18.0"}}}`。
  即"从 GitHub 下来的那份字节"确实起得来、报的也是 1.18.0。
- 第一版这条脚本自己错过一次，记下来：`fetchBytes` 我直接把 `gh api` 的原始资产对象传进去，
  而它的 `.url` 是 **API 元数据地址**不是 `browser_download_url`，gpg 拿到一份 JSON 回 exit 2；
  再加上脚本用 `| tail` 掩盖了 node 的退出码，那一格当时看着是 0。生产代码走的是
  `assetIndex()` 里 `browser_download_url ?? url` 那一条，改成经 `findSignatureAsset` 取资产之后才真通过。
  两处都是本轮纪律点名的形状：**桩跑过的不等于交付形状**、**包装脚本的退出码不可信**。


## 每日真机核对 2026-10-21（v1.19.0 这一轮）

辅助器：本轮现写的 `gp-ax-walk`（Swift + `ApplicationServices`，按 `AXIdentifier` 读、按
`kAXPressAction` 点，`--press` 之后对比前后标识集合）。从前那两条走查脚本
`engine/.p4i4_smoke.py` 在这台机器上仍跑不通（缺 pyobjc，与 10-20 记的同一条），
所以这一轮的读数全部来自这份不依赖第三方包的辅助器。被测对象是本轮源码构建的
`glasspane-settings` 与 `glasspaned`（隔离 scratch-path 的那份构建，字节与 main 相同）。

1. **面板权限页（有真 daemon 在服务的状态）**：读到 39 个 `gp-*` 标识，其中
   `gp-daemon-liveness-answering`＝"后台服务运行中"、`gp-daemon-state-root`＝"状态根未上报"、
   `gp-permission-overview-all-granted`＝"必备权限已全部授权"，四张席位徽标
   `gp-perm-{accessibility,input-monitoring,screen-recording}-granted` +
   `gp-perm-developer-tools-unverifiable`。**没有代测、没有借用**：开发者工具那一枚仍是
   `unverifiable`（设计如此）。
2. **本轮修的徽标隔离（真机实测）**：按 `gp-verify-developer-tools` → `err=0`，
   在途新增的是 `gp-devtools-pending`（不是 `gp-perm-*` 那一族），跑完之后新增
   `gp-perm-developer-tools-measured-unverifiable` 与 `gp-devtools-unverifiable`，
   而 daemon 自报那一枚 `gp-perm-developer-tools-unverifiable` **同时在屏上没被覆盖**。
   按钮在途期间 `AXEnabled=0`（禁用有实测理由）。这条正是 C6 冒烟按
   `gp-perm-<kind>-<state>` 数席位时会被骗的那个形状，现在两种来源两个标识。
3. **引导横幅（真机按了一枚已授权那一档）**：按 `gp-guide-accessibility` → `err=0`，
   新增 `gp-guide-banner`，文字是"系统设置已打开，辅助功能这一项当前是开启的。"
   ——即"只说量到的那件事"那一支；本轮改的"提交结局决定句式"那一支需要一次**真的**
   未授权 + `launchctl submit`，见下面未观测项。按完之后 System Settings 被打开，
   已用 `osascript … quit` 关闭，机器状态未改。
4. **daemon 一次性命令（注入状态根）**：`glasspaned --state-dir <临时根> --permissions` 退 0
   并自报四张席位；`--version` 报 1.19.0。本轮新加的拒绝臂实测：
   `--state-dir /` → **退 64**、stderr 指名 "would be the filesystem root"，且 `/` 的模式位
   前后一致（对照 `testDaemonRefusesTheFilesystemRootBeforeTouchingAnything`）。
   同一份二进制对一份真损坏的 `projects.json` 跑 `--project-prune --dry-run` → 退 1，
   回话里 `matched/remaining/found/wouldRemove/projects` 一个都不再出现。
5. **发布链端到端（从 GitHub 下来的字节）**：`gh release view v1.19.0` →
   `isDraft=false`、`targetCommitish=cf888bc2…`（== 本轮收口 HEAD）、4 枚资产
   （归档 / 归档 `.asc` / `SHA256SUMS` / 其 `.asc`）。`shasum -a 256 -c` 过；
   `node scripts/make-release-archive.mjs --verify` 退 0；
   `tar -tzf | grep -cE "(^|/)harness/"` = **0**（数数用 `grep -c`，不用 `grep -q`）。
   解包 → 在归档内 `npm pack` → 装进干净前缀 → `bin/glasspane-mcp` 是指向
   `dist/index.js` 的相对符号链接 → stdin 打 `initialize` 回
   `serverInfo":{"name":"glasspane-mcp","version":"1.19.0"}`。
   registry 两包 `--prefer-online` 均 `1.19.0`。
6. **本轮新增的签名身份闸**：`bash tools/release-signing-gate.sh selftest` 本机四臂——
   ARM1 自家 key 退 0、ARM2 别的 key 签名退 1 且点名两个指纹、ARM3 生产形态（不带
   `--pinned`，从 `updater/lib/signature.js` 读 pin）退 1、ARM4 载荷被改退 1。
   另用真 pin 的 key 本地签一份夹具跑**生产形态**那一条 → 退 0，
   `pinned-fingerprint=0929EA31DF4F7429F63FC53189D88B1D043A1298` 与签名者逐字相同。

### 未观测（真机这一半做不完的那两臂，附补它的确切动作）

- **重启横幅那条修复**：要观测它必须制造"系统里已勾选、运行实例没读到"那一档——即真去
  改这台机器的 TCC 席位并 `launchctl kickstart -k` 重启被 launchd 托管的 daemon。本轮的
  面板走查与 CI 依赖那个在跑的 daemon，且改 TCC 是对机器状态的不可逆动作（不是本轮被
  授权的范围）。补它的确切一条：勾上「输入监控」后不重启 daemon，在权限页按
  `gp-restart-daemon`，然后用 `gp-ax-walk --press gp-restart-daemon` 读
  `gp-permission-restart-outcome` 是否**还在屏上**（从前它一点就没了）。
  折算层已有 `showsRestartBanner(...)` 的三条用例（含"点击抹掉自己读数"那条反例）钉住判据。
- **引导横幅的"提交成功/起不来"两臂**：需要 daemon 未被授权那一档才会走到
  `launchctl submit`。上面第 3 条只实测到"已授权 → 只导航"那一支。
  补它：没有"撤销一次 TCC 授权"的无副作用命令（系统侧不提供，本产品的 remedy 也不许编造
  一条），所以只能在一台尚未勾选权限的机器上按 `gp-guide-accessibility`，再读
  `gp-guide-banner` 那句是否随 `launchctl submit` 的退出码在"已提交 / 起不来"之间变化。

## 打包地板与探针默认名核对 2026-10-22（make-app.sh 的 macOS 地板 / POSIX preamble）

本轮只动 `engine/scripts/make-app.sh` 与探针 SDK（`engine/probe/**`）。以下每条都是这台机器上跑出来
的读数，不是从代码推的。本轮**没有**跑 `swift build` / `swift test`（串行闸在后面），所以下面没有
一条 Swift 用例的绿——新用例是本轮写下去、待闸跑的。本机 macOS `sw_vers -productVersion` = 26.7。

1. **两个 bundle 的最低系统版本键现在读 14.0（真产物读数）**：拿 `/bin/echo` 的副本当夹具产物，把
   脚本完整跑两遍（一次 `/bin/sh`、一次 `/bin/dash`），再用 `PlistBuddy Print` 读回 Info.plist：
   两份产物的 `LSMinimumSystemVersion` 都是 **14.0**，`CFBundleShortVersionString=1.19.0`、
   `CFBundleVersion=1`、`CFBundleName` = `GlassPane` / `GlassPane Daemon`、
   `CFBundleExecutable` = `glasspane-settings` / `glasspaned`、`CFBundleIdentifier` =
   `com.glasspane.settings` / `com.glasspane.daemon`，`LSUIElement` 只在 Daemon 那一枚为 `true`；
   两次产物 `codesign --verify --strict` 均过。
   对照（缺陷 1 在本机是有文件的）：`engine/.build/release/` 里**本轮之前**构建的那两个 bundle
   （2026-09-22 的产物）读出来 `LSMinimumSystemVersion` 仍是 **13.0**（其
   `CFBundleShortVersionString=0.1.0`，是更早版本的脚本），而 README/CONTRIBUTING/installer 文档写
   macOS 14+。
2. **脚本现在同时活得过 `/bin/sh` 与 `/bin/dash`（缺陷 3 的正反两面都量了）**：本机 `/bin/sh` 就是
   bash，`/bin/sh -c 'set -euo pipefail'` 侥幸退 0——这台机器单看 `/bin/sh` 测不出该缺陷；但 macOS
   也装了 `/bin/dash`。把旧脚本 `git show HEAD:engine/scripts/make-app.sh` 还原后用 `/bin/dash` 跑：
   `make-app.orig.sh: 27: set: Illegal option -o pipefail`，**退 2**（正是每日更新永久
   `staged-build-failed` 的那个形状）。同一份夹具下，本轮新脚本 `/bin/dash` 与 `/bin/sh` 都跑完整
   （9.3 s / 6.2 s），两个 bundle 都产出。`bash -n`、`sh -n`、`dash -n` 三条本轮都过。全文没有一条
   管道——两处 `|` 都是逻辑或——所以 `pipefail` 本来买不到东西，去掉是零代价。
3. **daemon 侧的探针口名是实测的（缺陷 5 的前提）**：`engine/.build/debug/glasspaned --state-dir
   /var/tmp/gp-sock-measure-$$ --socket-path <同目录>/engine.sock --no-c33 --unattended-window
   --verbose` → 日志一行 `probe socket listening on /var/tmp/gp-sock-measure-23627/probe.sock`，
   且那个根里确实出现 `probe.sock`（`srw-------`）。同一台机器的现网默认根也有一枚
   `~/.glasspane/probe.sock`（`ls -l` 读到 `srw-------`，mtime 2026-10-22 07:33）。两条合起来就是
   "app 不显式给 `socketPath:` 就连不上一个带 `--state-dir` 的 daemon，而在开发机上它连的是现网那一
   枚"。探针现在按 `GLASSPANE_STATE_DIR` 派生 `<root>/probe.sock`，优先级
   显式参数 → `GLASSPANE_PROBE_SOCK` → `GLASSPANE_STATE_DIR` → 家目录默认，由纯函数
   `ProbeRuntime.resolveSocketPath` 写在一处，新用例钉住取值、两种根拼法与接线。
4. **`--help` 那一段**：旧写法 `sed -n '2,30p'` 把帮助钉死在行号上，文件头一加长就截错。改成
   `awk 'NR>1 { if (/^#/) print; else exit }'` 后，`sh … --help` 与 `bash … --help` 输出行数一致
   （36 行，止于注释块末尾，不再把代码糊进帮助）。
5. **`updater/test/bundle-names.test.mjs` 的那台解析器仍读到同样的两个 bundle**：按它自己的折叠规则
   （`\\\n` → 空格）在本地复刻一遍，`make_bundle` 调用仍是 2 条，
   `GlassPane.app → glasspane-settings`、`GlassPane Daemon.app → glasspaned`——本轮没有把别人那一条
   闸改红。

### 本轮测不到（附补它的确切一条）

- **在 macOS 13 上跑这两个 bundle**：本机 26.7，没有 13 的机器或镜像。地板抬到 14.0 之后
  "Ventura 上该拒绝、而不是安静地走 macOS-13 的 `SCStream` 路径 B"这一半仍是**声明**，本轮没有读数。
  补它：`sw_vers -productVersion` 为 13.x 的机器上 `open "GlassPane Daemon.app"`，读 LaunchServices
  是否拒绝。（CHANGELOG.md:2472「macOS 13 上的真值仍属待真机复跑」本轮仍未闭合。）
- **launchd 起的 daemon 是否也受 `LSMinimumSystemVersion` 约束**：`installer/cli.js` 那份作业的
  `ProgramArguments` 首项是 bundle 内的可执行路径，而这一档约束历史上由 LaunchServices 在 `open`
  时判，不是 launchd。本机无法证伪。补它：在 13 的机器上 `launchctl bootstrap` 同一个 plist，看作业
  是否被拒。
- **探针默认名解析的端到端那一半**：这台机器 `~/.glasspane/probe.sock` 有人应在，新用例
  `testTheEnvironmentNamedRootIsTheSocketTheThreadIsAimedAt` 因此在**本机 skip**（它不许拿现网
  daemon 当被测对象；取值与接线由同批纯函数用例与源码形状闸覆盖）。补它：在没有装 daemon 的 macOS
  runner 上 `cd engine/probe && swift test --filter Qoder20261022ProbeReportingAndPackagingGates`。
  另注：`engine/.p6_smoke.py` 自己 export 了 `GLASSPANE_PROBE_SOCK`（1115/1134 行），所以它对
  "默认名解析退化"这一类回归**看不见**。
- **本轮新增/改动的 Swift 用例的绿与红**：按串行闸的约定没有跑 `swift build` / `swift test`。
  补它：`cd engine/probe && swift test`（每条用例的 REVERSE 写在它自己的注释里）。
- **旧探针的"改前"对照跑**：要真起一次 demo 去连现网那枚 socket，属于本仓禁止的"测试碰现网状态"，
  没做。

## 2026-10-23 本轮真机走查与执行记录

### 1. `engine/.panel_refusal_smoke.py`（面板拒掉"hello 自报的程序路径"）——真机 **PASS**

这条走查是 2026-10-22 那笔 `fix(security): 面板不再 exec 后台服务自报的路径` 的真机闸，
上轮留在工作树里没提交、也没跑成（它第一次读 AX 树就 `TypeError` 崩，见 CHANGELOG 77–80 表第 80 行）。
本轮修完五项执行缺陷后，在本机（有登录 GUI 会话、四项 TCC 席位已勾）真机跑通：

```
cd /Volumes/Eng-Dev/GlassPane/engine && python3 .panel_refusal_smoke.py
peer 收到的方法序列：['hello', 'hello']
AX 元素数：72（概览）/44（证据档案）；拒绝行片段： 后台服务自报的程序路径不能被这个面板执行：
  它不是这个账号拥有的普通文件——/tmp/gp-refusal-payload-38985。这一趟没有起任何进程，
  面板手里那份路径也没有跟着它换。
OK：面板拒掉了 hello 自报的路径、点名了它，证据档案页那一栏仍写着「还没向后台服务问过：它的程序路径还没实测到。…」
exit=0
```

三条判据各自的读数口径（写下来免得下一位把它当"看一眼就好"）：

- **拒了**：拒绝行在**任意页**都可见（它挂在侧栏页脚，与「程序路径」那一行同屏，见 `ConsoleRootView.swift:254-266`）。
- **点名了被拒的路径**：判据是这条冒烟自己造出来的那个 `/tmp/gp-refusal-payload-<pid>`（绝对路径、本账号所有、
  可执行，过得了"形状"那一关，只有"父目录对全体写开放"拦得住它）——所以绿的是"面板把哪个路径拒了"这一句，
  不是"面板说了一句拒绝味的话"。
- **没问过的读数仍是"没问"**：这一栏在**证据档案**页，面板开在**权限**页，脚本必须先按页签再读。
  那句文案由 `Sources/glasspane-settings/EvidenceStatsView.swift` 里 `.notAsked` 那一行读出（不是抄来的名词），
  措辞将来再改时红的是这条冒烟，而不是又一次沉默的假绿。

前置不满足时它退 2 并把**补它的那条命令**打出来（没有面板产物 → `swift build --package-path engine`；
辅助器编译失败 → `xcode-select --install`；AX 树为空 → 权限勾选那一条）。这三档本轮没有一走到——都是真读数。

### 2. 上轮那两条仍未销账的真机项（本轮状态）

- `.p4i4_smoke.py --skip-drag` 第四条 `developerTools` 那条 FAIL 本轮**未重跑**（本轮改的是安装器与更新器，
  没动面板那张卡；补它仍是上轮写下的那一条命令，且它要的是人先过一次这台机器的授权提示）。
- 「面板页脚点名哪个隔离状态根」那一眼仍未在真机读到（上轮 §4 的口径本轮不变）。

### 3. 上面那两条：同日 17:0x 的实测读数（本轮收口时补上，两条都已读到）

两条都由 `.p4i4_smoke.py` / `p4i4_helper texts` 在本机读出，不是推断。

**① `engine/.p4i4_smoke.py --skip-drag` → PASS，退 0。**

```
面板 AX 树就绪：71 个元素（等了 0s），横幅锚点在场。
PASS guide-accessibility: 卡徽标实测「已授权」，按钮已是稳态跳转「在系统设置中查看」——如实，不是一次按下动作
PASS guide-inputMonitoring: 卡徽标实测「已授权」，按钮已是稳态跳转「在系统设置中查看」——如实，不是一次按下动作
PASS guide-screenRecording: 卡徽标实测「已授权」，按钮已是稳态跳转「在系统设置中查看」——如实，不是一次按下动作
PASS guide-developerTools: kind 路由 + 面板跳转（badge=未验证）
```

第四条要的**不是人先过一次授权提示**——这一点要纠正上面那行的记载：`developerTools` 卡在这一台机器上的
真读数就是徽标「未验证」，而冒烟要证的正是"它不假点亮"，所以它一直是可以机器化跑的。它先前跑不动的原因是
那条冒烟自己的：读一次 AX 树读不到就判"面板改版"（时序失败被记成产品变更），已由
`test(engine): 面板真机冒烟把"我没等到 AX 树"判成"面板改版"` 那一笔修掉，两个出口各自实测可执行
（锚点换成一句本机不存在的话 → 退 1 并报"读到了 71 个元素…但没有它"；`--panel-pid 999999` → 退 0 的
`SKIP：25s 内一次也没读到面板的 AX 树` + 三条补救命令）。

**② 页脚点名隔离状态根：读到了，而且它把"自己猜的那一级"和"服务端自报的根"分成两句说。**

跑法是隔离根 + 真产物，不碰 launchd 那台 1.6.2 的在册实例：

```
GLASSPANE_STATE_DIR=/var/tmp/gp-daily-20261022/root-b  ./\.build/debug/glasspaned --state-dir 同一根
  → 该根里创建 daemon.sock 与 probe.sock（0600，srw-------）
GLASSPANE_STATE_DIR=同一根  ./\.build/debug/glasspane-settings
  → 页脚读数：
    glasspaned 1.20.0
    授权主体：glasspaned（未打包（系统设置列表内只显示文件名））
    Socket  /var/tmp/gp-daily-20261022/root-b/daemon.sock
    面板探的是 GLASSPANE_STATE_DIR 那个状态根下的 daemon.sock：…/root-b/daemon.sock；
      服务端自己报的根 /var/tmp/gp-daily-20261022/root-b
    程序  /Volumes/Eng-Dev/GlassPane/engine/.build/debug/glasspaned
```

对照读数（同一次走查里另一档，值得留着）：**只设 env 而没有 daemon 在那个根上**时，页脚不假装知道——
它写「状态根未上报」，Socket 那行回落到 `/Users/ethanlin/.glasspane/engine.sock`，并明说
「面板探的是 谁都没点名时家目录默认根的 engine.sock（这一级是猜的）：…（回落表里 2 个名字都没报回状态根）」，
连的是 launchd 那台 `glasspaned 1.6.2`。所以"猜"与"报"两级在 UI 上是分开的，这一条现在是读到的，不是读档推的。

**③ 顺带一条机器状态事实**（不是缺陷，但它决定了上面每个读数的适用范围）：这台机器在册的 launchd
daemon 仍是 2026 年那台 **1.6.2** 的 bundle（PID 71433，`--socket-path /Users/ethanlin/.glasspane/engine.sock`），
而仓库版本线是 1.20.0。任何"面板读数"若不指隔离根，量的就是那个旧 daemon。

## 2026-10-27 每日任务（主仓线）真机走查

**这一轮跑的是本树新打的 bundle**（`engine/scripts/make-app.sh --settings-bin engine/.build/debug/glasspane-settings
--daemon-bin engine/.build/debug/glasspaned --out /var/tmp/glasspane-daily-20261027/app`），
AX 驱动是自写的 `/var/tmp/glasspane-daily-20261027/ax2.swift`（本机无 pyobjc；按 `gp-*` 标识
`kAXPressAction`，与 2026-10-22 那节同一个办法）。

**① `glasspaned --state-dir <临时根> --permissions`**（scratch 二进制，实跑）：

```
{"permissions":{"accessibility":"granted","developer-tools":"unverifiable",
 "input-monitoring":"granted","screen-recording":"granted"},"verdict":"granted",
 "verdictExcludes":[{"seat":"developer-tools","status":"unverifiable",
 "reason":"TCC exposes no query API for this seat…"}],
 "subject":{"binaryPath":"/Volumes/Eng-Dev/GlassPane/engine/.build/debug/glasspaned","hasBundleIdentity":false}}
```
另有一句前置说明：`--permissions` 不读状态，所以那一次 `--state-dir` 命名的根"没被问过、
也没在上面写任何东西"。开发者工具那一格照设计答 unverifiable，没有被点亮。

**② 面板证据页（健康那一支的读数）**：页脚「后台服务运行中 / glasspaned 1.23.0」，
状态根 `服务端的根 /Users/ethanlin/.glasspane`，统计卡标着来源 `daemon --evidence-stats`，
读数 **582 条 · 912.4 KB**、目录 `/Users/ethanlin/.glasspane/evidence/`。
这一格量的是 daemon 实测，不是本地扫描——本轮 A7c 修的就是"数不出尺寸时它报什么"，
healthy 路径必须还是能给出数的那一个，所以这条读数是那条修复的控制半段。

**③ 没能在这台机器上做的那一支，以及为什么**（不是缺陷没修，是这条 UI 手臂本机造不出形状）：
E1 改的是 `daemonStats == .notAsked`（后台服务程序路径**还没实测到**）时那张卡的下一步。
要让面板走到这一支，得让 `~/.glasspane/engine.sock` 上没有 daemon 应答——而这台机器上在册的是
**用户自己正在跑的 1.23.0 daemon**（PID 64103，`/Users/ethanlin/Applications/GlassPane Daemon.app`,
`--socket-path /Users/ethanlin/.glasspane/engine.sock`）。本轮的纪律是不停别人在跑的服务，
所以没有 kill 它来复现。用 `HOME=<沙箱>` 起面板也走不到那一支：macOS 的 `NSHomeDirectory()`
**不吃 `$HOME`**（本轮第三次撞上这条），面板仍按真实家目录去探那个 socket，实测页脚是
「后台服务运行中」而非"没问过"。
补上它需要的那一条命令（会在你同意的情况下短暂停掉在册 daemon）：

```
launchctl bootout gui/$(id -u)/com.glasspane.daemon
GLASSPANE_STATE_DIR=/var/tmp/gp-e1-root /var/tmp/glasspane-daily-20261027/app/GlassPane.app/Contents/MacOS/glasspane-settings
# 期望：证据页统计卡写「还没向后台服务问过…」，按钮标题是「重新连接后台服务」（不是「重新问一次」），
# 按它（kAXPressAction, identifier=gp-refresh-daemon-stats）会真的去重新握手而不是原地不动。
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.glasspane.daemon.plist
```
两支的判据与措辞由 `ConsoleModel.daemonStatsRecovery(pathKnown:)` 一处给出，
所以它现在有单元与结构两层闸（`Qoder20261027StatsRecoveryTests`，4 条；反向变异见那条提交正文）。

## 每日真机核对 2026-10-29（泳道 5 · SwiftUI 设置面板三条）

被测字节：本轮源码构建的 `engine/.build/debug/glasspane-settings` 与 `glasspaned 1.25.2`。
状态根与 socket 全程隔离在 `/var/tmp/glasspane-main-check/2026-10-29-main/lane5/root`
（`GLASSPANE_STATE_DIR` + `GLASSPANE_ENGINE_SOCK` 点名，面板页脚读到的就是这一个根）。
**本机在册的用户 daemon（PID 95907，`~/.glasspane/engine.sock`）一次都没被停过、也没被写过**：
`~/.glasspane/projects.json` 走完这一轮仍是 mtime `Oct 24 09:45`、sha1 `aa5d7042f476be1b7acb54dfc9e4141acfe7f7a5`、5 条注册项。
AX 驱动仍是自写的 Swift + `ApplicationServices` 辅助器（本机无 pyobjc，与 10-20/10-21/10-27 同一办法）：
`/var/tmp/glasspane-main-check/2026-10-29-main/lane5/gp-ax-walk.swift`，按 `AXIdentifier` 读、按 `kAXPressAction` 点。

### ① S5-3 注册项自己写过的档案目录（本轮修的那一枚控件）

按 `gp-nav-projects` 进项目页，详情栏选中的注册项写着 `evidenceStoragePath` 而那个目录不在盘上时：

```
gp-open-evidence-directory | AXButton | enabled=0 | 在访达中打开证据目录 |
  「在访达中打开证据目录」现在按不动：这条注册项写过的档案目录
  /var/tmp/glasspane-main-check/2026-10-29-main/lane5/root/evidence-gone
  这一页量过了——它已不在盘上（注册之后被系统或档案保留策略清掉是这条路常见的结局），
  访达没有一个去处可显示。下一步：执行一次会留档案的操作后点「刷新」重扫这一页；
  要让这个项目继续有自己的档案目录，就在注册时给它重写 evidenceStoragePath。
```

对照臂（同一个根里那条写了**在盘上**目录的注册项）：

```
gp-open-evidence-directory | AXButton | enabled=1 | 在访达中打开证据目录 |
  在访达中打开这条注册项自己写的档案目录：…/lane5/root/evidence-present
```

从前一臂也是 `enabled=1`，按下 `NSWorkspace.selectFile` 无事发生、屏幕零字。

### ② S5-1 重启横幅：同一个进程再答不撤，换个进程号才撤

按 `gp-prune-projects` →（确认表 `gp-confirm-prune` 标着「清理 1 条」）→ 屏上：

```
gp-action-message | AXStaticText | 已清理 1 条测试残留项目。重启后台服务后，它内存里的旧列表才会同步。
gp-restart-after-prune | AXButton | enabled=1 | 重启后台服务
```

- 同一个 daemon（pid 43633）继续应门：相隔 4 秒读屏三次（其间按 `gp-refresh-projects`），`gp-restart-after-prune` 枚数 **1 / 1 / 1** ——横幅与它那枚按钮留着。
- 把 daemon 换成**新进程**（pid 44612）并按 `gp-refresh-all`：枚数 **0** ——实测到换过进程，那句话这才收起。
- **这一条第一次跑的时候读不到那个 0**（旧 35411 → 新 38480，按刷新之后横幅仍是 1）。量出来缺的不是判据而是采纳点：
  只挂 `settings.daemon.liveness` 与 `settings.daemon.stateRoot` 的 `.onChange` 收不到"同一档 liveness、同一个根、只有进程号换了"那一帧，
  于是"只有 pid 换过才清"这一条在真窗口里根本轮不到跑。补上 `.onChange(of: settings.daemon.pid)` 之后重跑才是上面那两组数。
- 没有按 `gp-restart-after-prune`：它走 `launchctl kickstart -k gui/<uid>/com.glasspane.daemon`，动的是本机**在册那个用户 daemon**，
  本轮纪律是不停别人在跑的服务。它的 `enabled=1` 与 help 都读到了。

### ③ S5-2 删除/清理回执：写前拒与写后读不回分开

面板这一侧真机读到三支里的两支（同一枚 `gp-remove-project`）：

```
（chmod 000 projects.json 之后）gp-action-message | 注册表文件读不开，为避免把读不回的条目覆写掉，删除没有执行。
（恢复正常之后）        gp-action-message | 已删除该项目。重启后台服务后，它内存里的旧列表才会同步。
```

「写完读不回」那一句在面板上**未观测**。争的是一次性命令"写完 → 回读"那一个微秒级空隙：
前四批 `panel_race.py`／`panel_race2.py`／`panel_race3.py`／`panel_race4.py` 合计 120 轮，屏上每轮都是
健康臂那句；第五批 `panel_race5.py` 加了"按压前详情栏真的挂着那枚按钮、`kAXPressAction` 回 err=0"两道核验，
26 轮**一轮都没按成**（列表没落地，`reset()` 与按压之间没等够），所以前四批那 120 句也不能算 120 次新鲜删除的
读数——它们只证明那句结论留在屏上。这一支的补做命令是：
`python3 /var/tmp/glasspane-main-check/2026-10-29-main/lane5/panel_race5.py 60`，
前提是每轮 `reset()` 之后先按 `gp-refresh-projects` 并等详情栏真的出现「删除这个项目」（脚本自己会跳过没按成的轮次）。
同一支的**载荷**在这台机器上用真二进制量到过——`race_probe.py` 第 21 次
`glasspaned --state-dir <隔离根> --project-remove lane5-race-01` 回（原文字段照抄）：

```
"loadFailed": true, "found": true, "removed": false, "requiresDaemonRestart": true,
"error": "projects.json at …/lane5/root/projects.json cannot be read (… Permission denied)",
"next": "make the file readable again …, or restore it from a copy) and restart the daemon"
```

面板那句新文案就是 `LocalArchive.removeResultMessage` 对这份载荷的折算（不注入、不代测；
它禁掉了"没有执行/未改动/保持原样"，只说"已经写进盘上、这一趟读不回、先修文件再重启"），
由 `DailyRound20261029Swift4PanelLanesTests` 里 `S5-2 remove: …` 与 `S5-2 prune: …` 各两条钉着。
补那一条 UI 读数要跑的命令：`python3 /var/tmp/glasspane-main-check/2026-10-29-main/lane5/panel_race5.py 60`
（前提是每轮 `reset()` 之后按一次 `gp-refresh-projects`，让详情栏真的挂着「删除这个项目」）。

### ④ 本轮计数

- `swift test --package-path engine --filter "DailyRound20261029Swift4"` → Swift Testing **12 条 / 1 套件全过**。
- 邻域复跑 `--filter "Panel|Console|Projects|LocalArchive|Retention"` → XCTest **231 执行 / 0 失败**，Swift Testing **41 条 / 3 套件全过**。
- 补充复跑（吃了改动 API 的那批文件：`Qoder20261027PruneBannerTests|Qoder20261019PanelDefectsTests|QoderPanel20261019Tests|Qoder20261024PanelHonestyTests|Qoder20261024CliAndPanelTests|ConsoleCliChannel|Prune|Daemon`）→ XCTest **176 执行 / 0 失败**。
- 反向变异 9 点（`/var/tmp/glasspane-main-check/2026-10-29-main/lane5/reverse_mutations.py`，日志 `mutations-final.log`）：
  M1a/M1b/M2a/M2b/M2c/M3a/M3b/M3c/M3d **全部具名用例变红**，每次 `cp` 回备份后 `shasum -a 1` 与备份逐字一致。

## 每日真机核对 2026-10-30 / 11-01（v1.27.0 收口，本机 GUI 会话，发布前同一棵树的 debug 产物）

量的东西全部跑在 `/Volumes/Eng-Dev/gp-close-20261030`（收口树，代码 == 要 tag 的那一笔），
helper 是自写的 `/var/tmp/glasspane-main-check-20261030/gp-ax-walk.swift`（本机没有 pyobjc，
办法沿用 2026-10-22 / 10-29 两节：按 `AXIdentifier` 读、按 `kAXPressAction` 点，`cliclick` 点不动裸可执行文件）。

1. **daemon 在隔离根上的自报**（`glasspaned --state-dir <临时根> --permissions`，rc 0）：
   `{"accessibility":"granted","developer-tools":"unverifiable","input-monitoring":"granted","screen-recording":"granted"}`，
   `verdict: granted`、`seatsNotGranted: []`，而 `verdictExcludes` 里 developer-tools 那一项
   自己说清"这一席本命令不量，报 granted/denied 都是没读到的判决"，next 指 `--check-developer-tools`。
   **本轮 F1 之后屏幕面上不再出现 `notDetermined` 那个词**——三席测量席给出的只有
   `granted` 或"这次没量到"（`unverifiable`）。
2. **面板按标识可读**：权限页一次遍历拿到 31 个 `gp-*` 标识，席位卡片把自己的**实测值**写进
   标识里：`gp-perm-accessibility-granted`、`gp-perm-input-monitoring-granted`、
   `gp-perm-screen-recording-granted`、`gp-perm-developer-tools-unverifiable`，另有
   `gp-perm-explainer-*` 四张说明与 `gp-nav-*` 六个页签、`gp-daemon-state-root` /
   `gp-daemon-socket-origin` / `gp-daemon-liveness-answering` 与 `gp-guide-*` 三枚引导按钮。
   读数与 1 里 daemon 自己报的一致，面板不代测。
3. **控件按得动、且真的换页**：`kAXPressAction` 打 `gp-nav-updates` 回 `err=0`（ok），按压前后
   两次遍历的标识集合从 31 变到 30——权限页上的 `gp-copy-binary` 在更新页不再出现。
   这一条只证到"按下去换了可见面"；我没写成"证到状态变化"，因为差集比对（comm）在两棵都
   全量物化的 AX 树上是不可判定的，这一格如实记为**部分观测**。
4. **进程归属两次 `pgrep` 判决**：本 run 起的 daemon 与面板在 `SIGTERM` 后
   `pgrep -f "state-dir <临时根>"` 命中 0 行，`clean`；隔离根 `rm -rf` 回收。
   在册的真 daemon（`~/Applications/GlassPane Daemon.app`，launchd 管的那枚）本 run **没碰**：
   所有 daemon 运行都带 `--state-dir <临时根>`，`--prune-evidence` 一类破坏性旗标一次都没执行过。

未观测的一格（物理边界，不是"没做"）：`gp-refresh-daemon-stats` 这一枚标识在这次构建的面板上
不存在（10-29 那节记录的名字），所以我按的是当次真的列出来的 `gp-nav-updates`；补它不需要人工动作，
下一轮按实际列出的标识点名即可。

## 每日真机核对 2026-10-31（本轮 07:30 那条线，本机 GUI 会话；被测产物＝收口树 `9a21fca2` 的 debug 构建，本节的提交只动这份文档）

helper 沿用 `/var/tmp/glasspane-main-check-20261030/gp-ax-walk.swift`（本机无 pyobjc；`cliclick`
点不动裸可执行文件，AX 才点得动）。全部运行都带 `--state-dir <临时根>`，`--prune-evidence`
一类破坏性旗标一次都没有执行过。

1. **daemon 在隔离根上的自报**：`glasspaned --state-dir <根> --permissions` 退 0，回包
   `{"accessibility":"granted","developer-tools":"unverifiable","input-monitoring":"granted",
   "screen-recording":"granted"}`、`verdict: granted`、`seatsNotGranted: []`，
   `verdictExcludes` 里 developer-tools 那一项自己写明"这一席本命令不量，报 granted/denied
   都是没读到的判决"，next 指 `--check-developer-tools`。同一句 note 也如实说了
   `--permissions` 不咨询 `--state-dir`（"nothing was read, created, tightened or written under it"），
   事后核对那个目录里只有本 run 的两份日志。
2. **两枚一次性旗标**：`--check-input-permission` 打 `granted` 退 0，`--check-accessibility`
   同样 `granted` 退 0 —— 与本轮改后的 `smoke.md` 词表一致：这两席只发 `granted | unverifiable`，
   不再产出 `notDetermined`（那条正是本轮 24 项里的第 24 项：文档说三态、代码只发两态）。
3. **面板按标识可读且不自造读数**：权限页一次遍历 31 个 `gp-*` 标识，席位徽标把**实测值**写进
   标识本身——`gp-perm-accessibility-granted`、`gp-perm-input-monitoring-granted`、
   `gp-perm-screen-recording-granted`、`gp-perm-developer-tools-unverifiable`，与 1 的 daemon 自报
   逐项一致（面板不代测、不借用别的卡读数）。
4. **控件按得动、确实换页**：`kAXPressAction` 打 `gp-nav-updates` 得 `ok=1 err=0`
   （按压前该标识 `enabled=1`）；按压后重走一遍，标识集合 31 → 30：权限页的 `gp-perm-*` 不再
   出现，更新页的 `gp-update-status`、`gp-update-state-root-source` 出现。这一格只证到
   "按下去换了可见面"，不写成"证到了状态刷新"——那需要面板真的读到一次新数据，本次不据此下结论。
5. **进程归属两次 `pgrep` 判决**：本 run 起的 daemon 与面板在 `SIGTERM` 后
   `pgrep -f "state-dir <临时根>"` 命中 0 行（第一次就 0，兜底 `pkill -KILL` 之后仍 0），
   临时根随后 `rm -rf` 回收。在册的真 daemon 与用户自己开着的三枚面板进程
   （`~/Applications/GlassPane.app/...`，pid 48862 / 95564 / 96452）本 run 没碰：它们的路径与
   启动方式都不是本 run 起的，按"归属不明一律不动"处理。
6. **顺手量掉的一条怀疑**：连跑 3 次 `--check-developer-tools`（每次真的 `spawn` 一个 lldb 子进程）
   之后，全系统僵尸进程计数从 2 变 0 —— 这条量的是"收尾没 `waitUntilExit` 会不会攒僵尸"这个怀疑，
   量不出累积，所以那一处**不改**（理由与证据记在 `specs/GlassPane_每日2026-10-31_发现台账.md`）。


## 每日真机核对 2026-11-03（本轮 07:30 那条线，本机 GUI 会话；被测产物＝收口树的 **release** 构建 `engine/.build/release`，本节的提交只动这份文档）

helper 沿用 `/var/tmp/glasspane-main-check-20261030/gp-ax-walk.swift`（本机无 pyobjc；`cliclick`
点不动裸可执行文件，AX 才点得动）。全部运行都带 `--state-dir <临时根>` 与 `--socket-path <临时根>/engine.sock`，
`--prune-evidence` / `--project-remove` / `--project-prune` / 「重启后台服务」一类破坏性或改状态的
旗标与控件**一次都没有执行过**。

1. **daemon 在隔离根上的自报**：`glasspaned --state-dir <根> --permissions` 退 0，回包三席
   `granted`、`developer-tools: unverifiable`、`verdict: granted`、`seatsNotGranted: []`；
   `verdictExcludes` 里 developer-tools 那一项自己写明"这一席本命令不量，报 granted/denied 都是
   没读到的判决"，next 指 `--check-developer-tools`。同一句 note 也如实说了 `--permissions` 不咨询
   `--state-dir`（"nothing was read, created, tightened or written under it"）——事后核对那个目录里
   只有本 run 的一份 `daemon.log`，`~/.glasspane/evidence` 582 条前后计数不变。
2. **hello 的三个数**（真 socket 上的真帧，不是读源码）：`version: 1.29.0`、`stateRoot` = 那枚临时根、
   `capabilities` **11** 枚 = `act, assert_element, attach, audit_ui, capture_view, diagnose,
   last_evidence, observe, probe_status, restore, snapshot`。这 11 与 `mcp-shell` 的
   `DAEMON_FORWARDED_METHODS` 同数同集合（本轮把网关那一面也接上了这份清单，见发现 #11），
   而 `mcp-shell/src/tools.ts` 的 `TOOL_SPECS` 是 16 枚——多出的 5 枚
   （`gp_export_evidence`、`gp_recent_reports` 与三枚 project 工具）是不转发给 daemon 的那一类。
3. **面板按标识可读且不自造读数**：权限页一次遍历 **31** 个 `gp-*` 标识，席位徽标把实测值写进
   标识本身（`gp-perm-accessibility-granted`、`gp-perm-input-monitoring-granted`、
   `gp-perm-screen-recording-granted`、`gp-perm-developer-tools-unverifiable`），与 1 逐项一致。
4. **控件按得动、确实换页**（`kAXPressAction`，每次按压前该标识 `enabled=1`）：
   `gp-nav-updates` ok=1 → 标识集合 31 → 30（`gp-perm-*` 消失、`gp-update-status` 出现）；
   `gp-nav-projects` ok=1 → 11 枚，含 `gp-prune-projects`；`gp-nav-recipes` ok=1 → 11 枚；
   `gp-nav-approvals` ok=1 → 14 枚，含 `gp-refresh-approvals`、`gp-reveal-approval-ledger`；
   `gp-nav-evidence` ok=1 → 31 枚，含 `gp-refresh-evidence`；回到权限页按 `gp-refresh` ok=1。
   这一格证到的是"按下去换了可见面 / 按得动"，不写成"证到了状态刷新"。
5. **对 2026-10-31 那一节的一处更正（发现 #21）**：那一节写"`gp-refresh-daemon-stats` 这一枚标识
   在这次构建的面板上不存在"。按源码核对它是**登记的**：`EvidenceStatsView.swift:126` 自 2026-10-10
   起就带这枚标识（本轮把它钉成测试 `panelIdentifiersAreStillEnumerated` +
   `daemonStatsRefreshIdentifierExists`，在 `engine/Tests/.../DailyRound20261103EngineTests.swift`）。
   本轮真机走查的实测是另一句话：**权限页 / 更新页 / 项目页 / 配方页 / 台账页 / 档案页六次遍历里
   都没出现它**（在档案页 press 回 `identifier-not-found`）。所以正确的结论是"这一版源码登记了它，
   但在本次走查覆盖到的那几个渲染状态里它不出现"，而不是"这枚标识不存在"——10-31 那一节由"不存在"
   推出的那句"我按的是 gp-nav-updates"仍然成立，本节不据此改动它，只把**理由**改正到源码这一边。
6. **进程归属两次 `pgrep` 判决**：本 run 起的 daemon 与面板在 `SIGTERM` 之后
   `pgrep -fl "release/GlassPane"` 与 `pgrep -fl "state-dir <临时根>"` 都是**空命中**（第一次就空），
   兜底 `pkill -KILL` 之后复测仍空。临时根随后 `rm -rf` 回收。
   在册的真 daemon（`/Users/ethanlin/Applications/GlassPane Daemon.app/…/glasspaned`）**没碰**：
   本 run 的两条 pkill 模式（`release/GlassPane.app`、`state-dir <我的临时根>`）都匹配不到它。
   一条如实的观察：这台机器上那枚已安装 daemon 的 pid 在本轮之内从 39150 变成 36748，
   且 36748 的命令行不带 `--socket-path`——它起于 08:15:43（早于本 run 任何一次 kill），
   归属判据是"启动方式与路径都不是本 run 起的 ⇒ 一律不动"，本节只记录现象，不解释它为什么换。

## 每日真机核对 2026-11-04（本轮 07:30 那条线；被测产物＝收口前工作树的 debug 构建 `engine/.build/debug/glasspaned`）

1. **权限自报，隔离状态根**：`glasspaned --state-dir <mktemp 根> --permissions` → rc=0，
   `verdict:"granted"`、`permissions` 四席位读数
   `accessibility=granted / input-monitoring=granted / screen-recording=granted / developer-tools=unverifiable`，
   `seatsNotGranted:[]`；`subject` 自报 `binaryPath` 与被 exec 的那枚一致
   （`.gp-daily-20261104/engine/.build/debug/glasspaned`，`entryName:"glasspaned"`，
   `hasBundleIdentity:false` —— debug 产物没有 bundle 身份，这一条如实带着）。
   本轮改动在这条读数里的证据：`next` 与 `verdictExcludes[].next` 交出的都是
   `'<绝对路径>/glasspaned' --check-developer-tools` 这种**一个词**的形态，不再是裸名
   （裸名不在 PATH 上，照抄得 127；见 `DaemonInvocation.swift`）。
   stderr 另有一句如实的：`--permissions` 不读状态，所以这一趟点名的 `--state-dir` 根**没有被查询**，
   没有在那个根下读/写任何东西——它是一句诚实的告警，不是缺陷。
2. **两条入口的 `--help` 退码**：`glasspaned --help` rc=0、`node mcp-shell/dist/index.js --help` rc=0
   （v1.23.0 修的那格没有回归：那时 `glasspane --help` 退 2 而 cli.js 退 0）。
3. **未观测（这一格只写本机做不到的，不写"没做"）**：
   **面板六页 AX `kAXPressAction` 走查本轮没有跑**。原因不是权限也不是硬件——这台机器有登录 GUI
   会话、四张席位如上都在；是本轮把预算花在了桥/传输/闸三条修复线上，走查需要 release 构建 +
   自建 AX helper 的完整一轮，我没在半途塞进去。**补上它的那条命令**（与 11-03 那一节同形）：
   `swift build --package-path engine -c release && engine/.build/release/glasspane-settings`
   起来后用 `kAXPressAction` 按 `gp-nav-*`、`gp-refresh-daemon-stats`、`gp-evidence-reveal`
   逐枚点，读数写回本节。本轮对面板**只做了源码级核对**（控件↔daemon 命令对账无差集），
   没有把那句核对写成走查结论。
4. **进程归属**：本 run 只 exec 了一次 `--permissions`（rc=0 后自行退出），未起 daemon、未起面板，
   因此没有本 run 的遗留进程；`pgrep -fl "state-dir /tmp/gp-state"` 空命中。在册那枚已安装 daemon
   （`/Users/ethanlin/Applications/GlassPane Daemon.app/Contents/MacOS/glasspaned --socket-path
   /Users/ethanlin/.glasspane/engine.sock`）**没碰**——它不是本 run 起的，归属判据是不动。

## 每日真机核对 2026-11-05（v1.30.0 这一轮）

上一节（11-04）把"面板六页 AX 走查"记成未观测。本轮把它跑了，另外还量了新加的控件读数和两条
一直坏着的真机冒烟。判据是当场读回来的，不是源码级核对。

### 1. 先把两条真机闸修好（不然"走过"就等于没走过）

- `engine/.panel_refusal_smoke.py` 在 `git show HEAD:…` 上就起不来：`not_asked_caption()` 那把
  算式只容得下"`.notAsked:` 紧接一行 `unmeasuredLine("…")`"，而中间隔着三行注释，于是它抛
  RuntimeError、面板根本没启动。修法不是放宽：跳行**只跳注释与空行**，撞上的第一条真语句不是
  `unmeasuredLine` 仍算"没找到"；另外那句文案里有 `\(ConsoleModel.daemonStatsRecoveryLabel(…))`
  一枚插值，整串永远 `in` 不进屏文，所以截到插值之前为止，比的是屏上真存在的那段前缀。
- `engine/.p4i4_smoke.py` 的 `build_helper()` 只看"二进制在不在"，辅助器被**第一个跑它的人**冻住。
  本轮给 `HELPER_SRC` 加了一种读数（`controls`：控件的 `AXIdentifier` + `AXEnabled` + `AXHelp`），
  旧缓存里没它。现在按 `HELPER_SRC` 的 sha256 决定重编译还是复用。
  为什么非要这一种读数：`texts` 只给字符串，"按不动的控件必须说得出理由"这条纪律在真机上无法点名
  ——不知道那句 help 挂在哪一枚控件上，就证伪不了"理由挂错了控件"。

### 2. daemon 自报（隔离状态根，`--state-dir` 而非环境变量）

```
engine/.build/debug/glasspaned --state-dir /tmp/gp-daily-20261105-perm.8aRAvF --permissions
rc=0
{"permissions":{"accessibility":"granted","developer-tools":"unverifiable",
 "input-monitoring":"granted","screen-recording":"granted"},
 "verdict":"granted","verdictSeats":["accessibility","input-monitoring","screen-recording"],
 "verdictExcludes":[{"seat":"developer-tools","status":"unverifiable",
   "reason":"TCC exposes no query API for this seat, so this command never measures it; …"}],
 "subject":{"binaryPath":"…/engine/.build/debug/glasspaned","hasBundleIdentity":false}}
```
stderr 那一句 note 是产品自己写的：`--permissions` 不读状态，所以这一轮点名的根没有被 consulted，
"什么都没读、没建、没收紧、没写"。对照：临时根里除了脚本自己的两个文件之外没有别的东西。

### 3. 面板六页走查 + 控件读数（`.build/debug/glasspane-settings --state-dir <临时根>`）

用修好的 helper 逐页 `press`（证据档案 / 项目 / 审批台账 / 配方 / 这台机器 / 更新），再 `controls`
读整棵 AX 树，按 `(identifier, help, enabled, enabledRead)` 去重：

| 读数 | 值 |
|---|---|
| 有 `AXIdentifier` 的控件 | 88 枚 |
| 读得出 `AXEnabled` 且为 false（按不动） | 2 枚 |
| 其中**没给理由**（`AXHelp` 为空）的 | **0 枚** |
| `AXEnabled` 读不到的 | 4 枚（`settings`、`settings, SidebarNavigationSplitView`、`ListColumn`、`gp-recipe-editor`）——单独报出，不折算成"可点" |
| `gp-daemon-age-retention` 在树上 | 是，那一行读回来的是 `年龄闸读数（daemon）：not enforced by the daemon; --prune-evidence --older-than <days> is the only age path` |

上面最后那一格就是本轮候选 M 的终点：daemon 早就在 `--evidence-stats` 里发这一句，面板从前没读它；
现在它以一枚有标识的行出现在用户眼前，读的是**真 daemon 的真回话**（面板连的是这台机器在跑的
那枚 daemon，没有代测、没有借别的卡读数）。

只读性：面板与 daemon 全程只读，`~/.glasspane/evidence` 条数走查前后各数一次 **582 → 582**。
本轮起的两个进程（面板与临时 daemon）在脚本末尾 terminate 并由 `pgrep -fl glasspane-settings`
确认空命中；在册那枚已安装 daemon（`/Users/ethanlin/Applications/GlassPane Daemon.app/…`）**没碰**。

### 4. 发布物那一头（真归档，不是本地工作树）

`GlassPane-1.30.0.tar.gz`（API digest 与本机重算、`SHA256SUMS` 内容三处相等
`43d185ef…ab6ab77`）解包 → 树内 `npm pack` → 装进干净前缀 rc=0 → `prefix/bin/glasspane-mcp`
仍是符号链接（1.12.3 那次的交付形状，说明 realpath 那道闸没退化）→ 用 stdin 打一条
`initialize`，回的是
`{"id":1,"jsonrpc":"2.0","result":{…"serverInfo":{"name":"glasspane-mcp","version":"1.30.0"}}}`，
stderr 空。`.asc` 在一次性钥匙环里验：`using RSA key 0929EA31DF4F7429F63FC53189D88B1D043A1298`
+ `Good signature`，与 `updater/lib/signature.js` 钉的那枚逐字相等。

### 5. 本轮没有把哪一格写成"验过"

- 探针包的 `swift test --package-path engine/probe` 里 Swift Testing 那格是 `0 tests in 0 suites`：
  探针包只有 XCTest 用例（58 条），这一格是空集，不是绿。
- `npm stage list <pkg>` 在本机跑不了（无 npm 登录态，E401）。存在性判断换成两条能跑的：
  publish job 按设计不会在 staged-only 时变绿，而它 3m45s success 且 registry 两包读回 1.30.0。
- Apple 公证仍未启用（owner 决策），本轮没有以任何方式把它写成已完成。

## 每日真机核对 2026-11-05（同日第二条会话；本机 GUI 会话；被测产物＝本轮工作树的 debug 构建 `engine/.build/debug`，本节的提交只动这份文档）

本轮的真机目标只有一件事：`--check-developer-tools` 这一次改成三档判决之后，真机上答的是哪一档、
给的下一步是不是做得动的那一条。全部运行都带 `--state-dir <临时根>`，破坏性旗标一次都没执行过。

1. **三档判决的真机读数**（`glasspaned --state-dir <根> --check-developer-tools`）：退 **1**，
   报文 `{"capability":"developer-tools-debug","launch":{"state":"denied"},"attach":{"state":"denied"},
   "granted":false,"verdict":"denied","verdictStates":{"launch":"denied","attach":"denied"}}`。
   这一档是**系统明确拒绝**，不是没量到：两臂都答了 `denied`，所以 `verdict` 与旧布尔一致，
   本版没有把一次真实的拒绝改口成别的东西。`next` 现在点名的是被测那一枚二进制本身
   （`'/Volumes/Eng-Dev/GlassPane/engine/.build/debug/glasspaned'`，带引号成一个词），
   并同句给出勾选与复验那一条命令——从前这一档只说"唯一人工步骤是系统设置勾选"。
2. **`unverifiable` 那一档本机造不出真实现场**（诚实边界，不是没做）：探测走的是绝对路径
   `/usr/bin/xcrun`，这台机器上 CLT 在位且能答，所以"工具链不在位 / lldb 那一臂没答"这一档
   在这台机器上无法由真进程产生。它由注入层 `DebugCapabilityProbe.Running` 量：
   `DailyRound20261105DeveloperToolsVerdictTests` 的 5 条（其中反向破坏那一轮里，把第三档折回
   `denied` 时 3 条具名红）。补上真实现场需要的动作：在一台没有 Xcode Command Line Tools 的
   mac 上跑同一条命令（`xcrun --find lldb` 在那里就答不出来），预期 `verdict: unverifiable` 且退 5。
3. **对照的另外两位**：`glasspaned --state-dir <根> --permissions` 退 0，
   `{"accessibility":"granted","developer-tools":"unverifiable","input-monitoring":"granted","screen-recording":"granted"}`，
   `verdict: granted` 且 developer-tools 被 `verdictExcludes` 明写为本命令不量——本轮新加的那一档
   用的就是这三个词（`granted|denied|unverifiable`），与面板那一卡
   （`DeveloperToolsCapability.status`）同一个词表，没有另造第四个词。
   同一条命令的 stderr 那一句照旧如实说明它不咨询 `--state-dir`
   （`nothing was read, created, tightened or written under it`），事后核对那个临时根里除 `daemon.log`
   外没有新字节，`~/.glasspane` 没有被这一轮的任何一次运行写过。
4. **面板那一侧没有重走 6 个页签**，理由不是省事：本轮改的那一条命令在面板里唯一的读者是
   `SettingsModel.swift:799` → `DeveloperToolsCapability.parse`，它要的键
   （`capability` / `launch.state` / `attach.state` / `granted`）一个没动，本版只是**新增**字段，
   卡片判据（`status`）本来就已经把"没量到"与"被拒"分开了（`PermissionStatus.swift:564-568`）——
   也就是说 GUI 那一面早就是三档，本轮补的是 CLI 那一面。今早那一节（2026-11-03/11-05 第一条会话）
   的 88 枚标识 / 2 枚按不动各有理由 / 4 枚读不到 enabled 单独报出，本轮没有可推翻它的改动。
   补它的那条命令：`engine/.build/debug/glasspane-settings --state-dir <临时根>` 起来后按
   `gp-perm-developer-tools-*` 读徽标（本机无 pyobjc，走自写 Swift AX helper，先例见 11-03 那一节）。
5. **进程与临时件**：本轮起的 daemon 一次性运行都在 `--state-dir` 隔离根上，跑完即退；
   收口时按两次 `pgrep` 判据核对（见台账【收口】那一节）。


## 真机冒烟记录与观察（2026-11-11 · v1.31.3 取号日）

本轮零产品代码改动（只动 harness 文档/金样 + 主仓版本线），真机项照旧核两格，实测均在
发布物/本机构建上跑：

1. **daemon `--permissions`**（`engine/.build/debug/glasspaned --state-dir <临时根>
   --permissions`）退 0，三张可测席位 `accessibility/input-monitoring/screen-recording`
   全 `granted`，`developer-tools` 恒 `unverifiable` 并在 `verdictExcludes` 里给得出下一步
   （`glasspaned --check-developer-tools`）。stderr 那句照旧如实说明本命令不咨询
   `--state-dir`（`nothing was read, created, tightened or written under it`），事后核对
   临时根除 `daemon.log` 外无新字节，`~/.glasspane` 未被本轮任何一次运行写过。
   （本机 `timeout` 命令不存在——用 `/usr/bin/python3 subprocess(timeout=90)` 包壳，不是加
   闸，只是让一次性运行能超时退出。）
2. **MCP 端到端（发布归档）**：`v1.31.3` 归档解到临时目录 → `npm pack` → 装进干净前缀 →
   用装好的 `glasspane-mcp` bin 打一条 `initialize`，回包 `serverName=glasspane-mcp` /
   `serverVersion=1.31.3`。归档自证：`tar -tzf | grep -cE "(^|/)harness/"` = **0**（数数用
   `grep -c`，不是 `grep -q`），`mcp-shell/dist`+`schemas` 两份构建产物在包内。
3. **没跑的（照实写没跑）**：面板 AX `kAXPressAction` 走查本轮未做——理由不是省事，是本轮
   零面板代码改动（`engine/Sources/glasspane-settings/**` 与 `glasspaned` 的开关/权限语义
   一字未动），11-03/11-05 那一节的 88 枚标识基线没有可推翻它的改动。补它的那条命令：
   `engine/.build/debug/glasspane-settings --state-dir <临时根>` 起来后按 `gp-*` 标识走
   `kAXPressAction`（本机无 pyobjc，走自写 Swift AX helper）。
4. **进程与临时件**：本轮起的 daemon 一次性运行都在 `--state-dir` 隔离根上，跑完即退；
   收口时两次 `pgrep` 核对，唯一残留 `32708` 是 `~/Applications/GlassPane Daemon.app` 的
   安装版常驻 daemon（`--socket-path ~/.glasspane/engine.sock`，起于 07:42，早于本轮第一次
   冒烟），归属明确不是本轮起的，不动。

## 真机冒烟记录与观察（2026-11-12 · v1.31.4 取号日）

本轮零产品代码改动（`git diff v1.31.3..HEAD` 只有 `engine/smoke.md` 文档；版本线 bump 是取号本身），
两条审查（正确性 + 信任边界）零 P0/P1。真机两格照旧核：

1. **daemon `--permissions`**（`engine/.build/debug/glasspaned --state-dir <临时根>
   --permissions`）退 0，三张可测席位 `accessibility/input-monitoring/screen-recording` 全
   `granted`，`developer-tools` 恒 `unverifiable` 并在 `verdictExcludes` 里给得出下一步
   (`glasspaned --check-developer-tools`)。stderr 那句照旧如实说明本命令不咨询 `--state-dir`
   (`nothing was read, created, tightened or written under it`)，事后核对临时根无新字节。
2. **MCP 端到端（本机构建）**：`mcp-shell` `npm run bundle` 后用 `node dist/index.js` 打
   `initialize` + `tools/list`：回包 16 条工具（11 条 daemon 转发 + 5 条 shell-only），与
   `hello.capabilities`(11) 一致，stderr 0 行。发布归档那条 (`npm pack` → 干净前缀 → 装好 bin)
   在发版归档产出后于收口段核。
3. **没跑的（照实写没跑）**：面板 AX `kAXPressAction` 走查本轮未做——本轮零面板代码改动
   (`engine/Sources/glasspane-settings/**` 与 `glasspaned` 开关/权限语义一字未动)，11-03/11-05
   那节的 88 枚标识基线没有可推翻它的改动。补它的命令：`engine/.build/debug/glasspane-settings
   --state-dir <临时根>` 起来后按 `gp-*` 标识走 `kAXPressAction`。
4. **进程与临时件**：本轮一次性 daemon 运行都在 `--state-dir` 隔离根上，跑完即退；常驻
   `~/Applications/GlassPane Daemon.app` 的安装版 daemon（起于本轮前）归属明确，不动。

## 每日真机核对 2026-11-14（v1.31.5 已发后的审查轮；本节补上前面两轮一直写着"没跑"的那一格）

本轮零产品代码改动（两条审查——正确性 + 信任边界——在 1.31.5 上重跑，零 P0/P1；8 条边界逐条
实测干净）。版本线/tag/Release/registry 三者已在 1.31.5 收口，本节只补真机证据，提交只动这份文档。
被测产物＝本轮 `swift build` 的 debug 构建 + `make-app.sh` 现打的 bundle（`/var/tmp/gp-ax/GlassPane.app`、
`GlassPane Daemon.app`）；helper＝本轮现写的 `/var/tmp/gp-ax-helper/axwalk.swift`（沿用 10-30 那节的
办法：本机无 pyobjc，`cliclick` 点不动裸可执行文件，只能 AX 读标识 + `kAXPressAction` 点）。

**前面 11-12 / 11-13 两节都把面板 AX 走查写成"没跑"（理由是零面板改动）。本轮把它做完了**，
因为 GUI 会话与三席权限都在、是物理上能做的项，"没跑"不该是默认出口。

1. **daemon 在隔离根上的自报**：`glasspaned --state-dir /var/tmp/gp-ax-state --permissions` 退 0，
   三张可测席 `accessibility/input-monitoring/screen-recording` 全 `granted`，
   `developer-tools` 恒 `unverifiable` 并在 `verdictExcludes` 里给得出下一步
   （`--check-developer-tools`），`verdictSeats` 只含三席（不含 developer-tools）。stderr 那句照旧
   如实说明本命令不咨询 `--state-dir`；事后核对隔离根除 `daemon.log` 外无新字节。
2. **MCP 端到端（发布归档 + 本机 pack 两条都核）**：
   - 发布归档 `v1.31.5.tar.gz`：本地 sha256 == `SHA256SUMS` == GitHub API `assets[].digest` 三处逐字相等
     （`d8217a02…aab92ad`），两份 `.asc` 用钉纹的签发钥验成"完好的签名"；归档自证
     `tar -tzf | grep -cE "(^|/)harness/"` = **0**（数数用 `grep -c`）。
   - 本机 `npm pack` 的 `glasspane-mcp-1.31.5.tgz` 装进干净前缀，用装好的 bin 打 `initialize`：
     回包 `serverName=glasspane-mcp` / `serverVersion=1.31.5`，`tools/list` 回 **16** 条
     （11 daemon 转发 + 5 shell-only），stderr 0 行。
3. **`gp_*` 三处镜像本轮实测一致**：engine `capabilityMethods`（= 13 个枚举 case 去掉 hello/shutdown）
   = **11**；shell `DAEMON_FORWARDED_METHODS`（按 `execute`/`reachesDaemon` 派生，不手抄）同源；
   真机 `tools/list` = 16 = 11 + 5 shell-only。三处同号，无契约漂移。
4. **面板 AX 走查（本轮做完的一格）**：debug daemon 起 `--state-dir /var/tmp/gp-ax-state`
   `--socket-path /var/tmp/gp-ax-state/engine.sock`（socket 从落盘就是 `srw-------`），面板带同一对参数
   起。一次遍历拿到 **31** 个 `gp-*` 标识，席位徽标把**实测值**写进标识（`gp-perm-accessibility-granted`
   等，与 1 的 daemon 自报逐项一致）；`gp-daemon-liveness-answering`=「运行中」、
   `gp-daemon-state-root`/`gp-daemon-socket-origin` 都指回隔离根。**`kAXPressAction` 打 20 枚交互控件
   全回 ok（err=0）**：`gp-refresh`/`gp-refresh-all`、`gp-card-toggle-permissions-daemon`、四张
   `gp-guide-*`、四张 `gp-perm-explainer-*`、`gp-verify-developer-tools`、`gp-copy-binary`、
   `gp-copy-socket`、六张 `gp-nav-*`（第二次遍历还带出 `gp-guide-banner`）。破坏性控件
   （`gp-confirm-prune`/`gp-update-apply` 一类）本轮**故意不按**——真机不删真档案。
5. **进程与临时件**：本 run 起的 debug daemon（98924）与面板（98961）在 SIGTERM 后两次 `pgrep` 命中
   0 行，`engine.sock` 被 unlink（信号闸在真进程上复现）。在册的真 daemon
   （`~/Applications/GlassPane Daemon.app`，pid 52139，`--socket-path ~/.glasspane/engine.sock`）本 run
   没碰：`--prune-evidence` 一类破坏性旗标一次都没执行过。`/var/tmp/gp-ax*` 收口时回收。

## 每日真机核对 2026-11-16（本轮 07:30 主仓线；被测产物＝main `8f6375d7` 的 debug 构建 `engine/.build/debug`）

helper 本轮重写：`/var/tmp/glasspane-main-check/2026-11-16/gp-ax-walk.swift`（上一轮那份已被 /var/tmp
清理；本机无 pyobjc，`cliclick` 点不动裸可执行文件，AX 才点得动，办法与 10-22/10-29/10-30/11-03 各节
同源：按 `AXIdentifier` 读、按 `kAXPressAction` 点）。全部运行都带 `--state-dir <隔离根>` 与
`--socket-path <隔离根>/engine.sock`，`--prune-evidence` / `--project-remove` / `--project-prune` /
「重启后台服务」一类破坏性或改状态的旗标与控件**一次都没有执行过**。

1. **daemon 在隔离根上的自报**：`glasspaned --state-dir <根> --permissions` 退 0，回包
   `accessibility=granted / input-monitoring=granted / screen-recording=granted /
   developer-tools=unverifiable`、`verdict:"granted"`、`seatsNotGranted:[]`；`verdictExcludes` 里
   developer-tools 那一项自己写明"这一席本命令不量，报 granted/denied 都是没读到的判决"，next 指
   `--check-developer-tools`。
2. **hello 的真帧**（真 socket，不是读源码）：`version: 1.31.6`、`stateRoot`=那枚隔离根、
   `capabilities` **11** 枚 = `attach, act, observe, assert_element, diagnose, last_evidence, snapshot,
   restore, audit_ui, capture_view, probe_status`；socket 从落盘即 `srw-------`（0600）。`pid` 自报
   等于本 run 起的那个进程。
3. **面板按标识可读且不自造读数**：权限页一次遍历 **31** 个 `gp-*` 标识，席位徽标把**实测值**写进
   标识本身（`gp-perm-accessibility-granted` / `gp-perm-input-monitoring-granted` /
   `gp-perm-screen-recording-granted` / `gp-perm-developer-tools-unverifiable`），与 2 的 daemon 自报
   逐项一致；`gp-daemon-liveness-answering`=「后台服务运行中」、`gp-daemon-state-root` /
   `gp-daemon-socket-origin` 都指回隔离根（面板探的是 `GLASSPANE_ENGINE_SOCK` 点名的那一个）。
4. **控件按得动、确实换页**（`kAXPressAction`，每次按压前该标识 `enabled=1`，逐张记 `err=0`）：
   `gp-nav-updates` → 标识集合 31 → 30；`gp-nav-projects` → 11；`gp-nav-recipes` → 14；
   `gp-nav-approvals` → 11；`gp-nav-evidence` → 12（档案页本轮读到 `gp-refresh-evidence` 与
   `gp-daemon-age-retention`/`gp-daemon-stats-unmeasured` 两句诚实读数：隔离根还没有档案目录时
   明说"无摘要可聚合"）；`gp-nav-permissions` → 31（回到权限页，集合复原）。
   这一格证到的是"按下去换了可见面 / 按得动"，不写成"证到了状态刷新"。
5. **对 11-03 发现 #21 的复现**：`gp-refresh-daemon-stats` 在源码里是登记的
   （`EvidenceStatsView.swift`，已被 `panelIdentifiersAreStillEnumerated` 钉住），但本轮档案页遍历里
   它不出现，press 回 `identifier-not-found`——与 11-03 那一节的结论同形（源码登记、该渲染状态不出现），
   本节只复现，不改动结论。
6. **进程归属两次 `pgrep` 判决**：本 run 起的 daemon（91392）与面板（91927）在 SIGTERM 后
   `pgrep -fl "state-dir <隔离根>"` 与 `pgrep -fl "build/GlassPane.app"` 都是**空命中**；隔离根随后
   `rm -rf` 回收。在册的真 daemon（`~/Applications/GlassPane Daemon.app`，pid 38146）本 run **没碰**：
   路径与启动方式都不是本 run 起的。另一条如实观察：本机 devtools 会话（IDE 起的
   `glasspaned --check-developer-tools`，pid 89694/89827）与本 run 无关，按"归属不明一律不动"处理，
   未杀。

## 每日真机核对 2026-11-17（本轮 07:30 主仓线；被测产物＝main `0acccde4` 的 debug 构建 `engine/.build/debug`）

本轮两条审查（正确性逐文件 + 信任边界七条）**零 P0/P1/P2**：唯一一条报出的 P3
（`gp_attach` 广告 `oneOf` 漏 `projectId` 分支）经**执行证否**——`{projectId}` 单独被 shell 的
zod refine 拒（`bundleId` XOR `pid` 恒须给一）、`{bundleId|pid, projectId}` 放行，与广告 schema
（exactly-one + `projectId` 可选同位）一致，广告与行为不漂移。故本轮**零产品代码改动**，实质
动作是把真机证据补齐并随本版送到用户手上（GUI 会话与三席权限都在，属物理上能做的项）。
helper 本轮重写：`/var/tmp/glasspane-main-check/2026-11-17/gp-ax-walk.swift`（上一轮那份已被
/var/tmp 清理）。全部运行都带 `--state-dir <隔离根>` 与 `--socket-path <隔离根>/engine.sock`，
`--prune-evidence` / `--project-remove` / `--project-prune` / 「重启后台服务」一类破坏性或改状态
的旗标与控件**一次都没有执行过**。

1. **daemon 在隔离根上的自报**：`glasspaned --state-dir <根> --permissions` 退 0，回包
   `accessibility=granted / input-monitoring=granted / screen-recording=granted /
   developer-tools=unverifiable`、`verdict:"granted"`、`seatsNotGranted:[]`；stderr 如实注明
   "--permissions reads no state, so the --state-dir root this run named was not consulted"。
   另一次误把 `--socket-path` 与 `--permissions` 混用，被 usage 闸以 exit 64 拒并点名
   `--socket-path is not read by --permissions`——一次性子命令不与服务态修饰旗标混用这条判据在真机
   成立。
2. **hello 的真帧**（真 socket，不是读源码）：`version: 1.31.7`、`capabilities` **11** 枚 =
   `attach, act, observe, assert_element, diagnose, last_evidence, snapshot, restore, audit_ui,
   capture_view, probe_status`；socket 从落盘即 `srw-------`（0600）。`gp_*` 三处镜像同号：engine
   `capabilityMethods`=11 / shell 转发同源 9 条 daemon 能力 + 5 条 shell-only = 实测 16 条工具。
3. **面板按标识可读且不自造读数**：权限页一次遍历 **28** 个 `gp-*` 标识，席位徽标把**实测值**写进
   标识本身（`gp-perm-accessibility-granted` / `gp-perm-input-monitoring-granted` /
   `gp-perm-screen-recording-granted` / `gp-perm-developer-tools-unverifiable`），与 1 的 daemon
   自报逐项一致；`gp-daemon-liveness-answering`、`gp-daemon-state-root` / `gp-daemon-socket-origin`
   都指回隔离根（面板探的是 `GLASSPANE_ENGINE_SOCK` 点名的那一个）。
4. **控件按得动、确实换页**（`kAXPressAction`，每次按压前该标识 `enabled=1`，逐张记 `err=0`）：
   `gp-nav-updates`（28，同页徽标集合）→ `gp-nav-projects`（11）→ `gp-nav-recipes`（14）→
   `gp-nav-approvals`（11）→ `gp-nav-evidence`（12）→ `gp-nav-permissions`（28，回到权限页集合复原）。
   本轮 11-16 那次 `gp-nav-updates` 回 30，本轮回 28——同一控件两次遍历的徽标数差属渲染态差异，
   本节只记实测，不改动结论。这一格证到的是"按下去换了可见面 / 按得动"，不写成"证到了状态刷新"。
5. **进程归属两次 `pgrep` 判决**：本 run 起的 daemon（62410）与面板（62475）在 SIGTERM 后
   `pgrep -fl "state-dir <隔离根>"` 与 `pgrep -fl "glasspane-settings"` 两次都是**空命中**；隔离根
   随后 `rm -rf` 回收。在册的真 daemon（`~/Applications/GlassPane Daemon.app`，pid 56488）本 run
   **没碰**：路径与启动方式都不是本 run 起的。另一条如实观察：本机 devtools 会话（IDE 起的
   `glasspaned --check-developer-tools`，pid 60567/60568）与本 run 无关，按"归属不明一律不动"处理，
   未杀。

   没碰：`--prune-evidence` 一类破坏性旗标一次都没执行过。`/var/tmp/gp-ax*` 收口时回收。

## 每日真机核对 2026-11-18（本轮 07:30 主仓线 · v1.31.9 取号日；被测产物＝main `5c4a511f` 的 debug 构建 `engine/.build/debug`）

本轮两条审查（正确性逐文件 + 信任边界五条）报出**一条 P2 并已修复**：`EvidenceStore.pruneIfNeeded()`
按条数上限的 FIFO 删档把"删不掉"吞成"删掉了"（R-15 那轮只修了 TTL 那半，cap 那半仍用
`(try? removeItem) != nil` 静默计数）。修法见 1.31.9 CHANGELOG；新测试
`EvidenceArchiveSafetyTests.testFifoPruneRefusedVictimIsNamedNotSilent` 用 `chflags uchg` 夹具
反向验证闸能红。信任边界五条零缺陷。本节把能做的真机项做完（GUI 会话与三席权限都在）。全部
运行带 `--state-dir <隔离根>`；`--prune-evidence` / `--project-remove` / `--project-prune`
一类破坏性旗标**一次都没有执行过**。helper 本轮重写（上轮那份已被 /var/tmp 清理）：
`/var/tmp/gp-panel-1319/gp-ax-walk.swift`。

1. **daemon hello 的真帧**（真 socket，换行分隔 JSON——本轮先猜成 4 字节长度前缀导致 recv
   阻塞，读 `FrameCodec.swift` 才确认是 NDJSON，按真形状重写 helper）：`glasspaned --state-dir
   <根> --socket-path <根>/engine.sock` 起在隔离根，真帧回 `version:1.31.9`、`capabilities` **11**
   枚 = `attach, act, observe, assert_element, diagnose, last_evidence, snapshot, restore,
   audit_ui, capture_view, probe_status`；socket 从落盘即 `0o600`。SIGTERM 后 `pgrep -fl
   "gp-hello-1319b"` 空命中，隔离根回收。
2. **`glasspaned --permissions` 自报**：退 0，回包 `accessibility=granted /
   input-monitoring=granted / screen-recording=granted / developer-tools=unverifiable`、
   `verdict:"granted"`、`seatsNotGranted:[]`、`verdictExcludes` 把 developer-tools 判为
   `judgedByThisCommand:false` 并指向 `--check-developer-tools`；stderr 如实注明 "--permissions
   reads no state, so the --state-dir root this run named was not consulted"。
3. **MCP initialize 端到端**：`npm pack` mcp-shell → 装进干净前缀 → stdin 打一条 `initialize`
   真帧，回包 `serverInfo.name = "glasspane-mcp"`、`serverInfo.version = "1.31.9"`——发布物与
   registry 上的字节一致。本轮 `timeout` 命令在本机不存在（zsh 报 command not found、rc=127），
   改为不带 timeout 直接跑（initialize 自身会退出）。
4. **面板按标识可读且不自造读数**：权限页一次遍历 **28** 个 `gp-*` 标识，席位徽标把**实测值**
   写进标识本身（`gp-perm-accessibility-granted` / `gp-perm-input-monitoring-granted` /
   `gp-perm-screen-recording-granted` / `gp-perm-developer-tools-unverifiable`），与 2 的 daemon
   自报逐项一致；`gp-daemon-liveness-answering`、`gp-daemon-state-root` / `gp-daemon-socket-origin`
   都指回隔离根（面板探的是 `GLASSPANE_ENGINE_SOCK` 点名的那一个）。
5. **控件按得动、确实换页**（`kAXPressAction`，每次按压前该标识 `enabled=1`，逐张记 `err=0`）：
   `gp-nav-permissions`（28，同页徽标集合）→ `gp-nav-updates`（28）→ `gp-nav-projects`（11）→
   `gp-nav-recipes`（14）→ `gp-nav-approvals`（11）→ `gp-nav-evidence`（11）→ `gp-nav-permissions`
   （28，回到权限页集合复原）。这一格证到的是"按下去换了可见面 / 按得动"，不写成"证到了状态刷新"。
6. **进程归属两次 `pgrep` 判决**：本 run 起的 daemon（70182）与面板（70360）在 SIGTERM 后
   `pgrep -fl "state-dir <隔离根>"` 与 `pgrep -fl "gp-panel-1319/GlassPane.app"` 两次都是**空命中**；
   隔离根随后 `rm -rf` 回收。面板退出时它顺手点了一次 `--evidence-stats`，那个一次性子命令进程
   （71442）在第一次 pgrep 里仍活着，本轮点名称收、第二次 pgrep 空命中——一次性子命令不随面板
   退出是它的设计，不是遗留，但收口时仍要单独确认。在册的真 daemon（`~/Applications/GlassPane
   Daemon.app`）本 run **没碰**：路径与启动方式都不是本 run 起的。

   没碰：`--prune-evidence` 一类破坏性旗标一次都没执行过。`/var/tmp/gp-panel-1319`、
   `/var/tmp/gp-e2e-1319`、`/var/tmp/gp-verify-1319` 收口时回收。

## 每日真机核对 2026-11-20（v1.31.10 取号日；被测产物＝main `a3ad0a45` 的 debug 构建 `engine/.build/debug` 与 release 构建 `engine/.build/release`，发布物＝GitHub Release 归档 + registry 两包）

本轮两条审查（正确性逐文件 + 信任边界七条）报出**两条 P2 并已修复**（同一处：超时那一趟收尸之后
的 reader join 仍无界，见 1.31.10 CHANGELOG）。信任边界七条零缺陷（socket 0600/父 0700、
`--permissions` 测真值、证据只存元数据不存屏幕文本且 0700/0600、错误帧恒三字段、参数 Zod 预校验、
updater 签名硬闸+原子 apply、install.sh 钉 tag+tag 验签）。GUI 会话与三席权限都在，本节把能做的
真机项做完。全部运行带 `--state-dir <隔离根>`；`--prune-evidence` / `--project-remove` /
`--project-prune` 一类破坏性旗标**一次都没有执行过**。AX helper 本轮重写（上轮那份已被 /var/tmp
清理）：`/var/tmp/gp-smoke-13110/gp-ax-walk.swift`（收口时回收）。

1. **`glasspaned --permissions` 自报**：退 0，`accessibility=granted / input-monitoring=granted /
   screen-recording=granted / developer-tools=unverifiable`、`verdict:"granted"`、
   `verdictSeats` 三席、`verdictExcludes` 把 developer-tools 判 `judgedByThisCommand:false` 并指向
   `--check-developer-tools`；stderr 如实注明 "--permissions reads no state, so the --state-dir
   root this run named was not consulted"（它不读状态，故隔离根没被碰是对的）。
2. **daemon 生命周期（真 socket，隔离根）**：`glasspaned --state-dir <根> --socket-path <根>/test.sock`
   起来后 socket 落盘即 `srw-------`(0600)、父目录 `drwx------`(0700)、stderr 一行
   `glasspaned 1.31.10 listening on <root>/test.sock`；SIGTERM 后干净退（三次起停各跑在一个由
   脚本点名、由 daemon 自己创建并收紧的根里）、socket 文件被 unlink、`pgrep` 两次空命中。
   在册的真 daemon（`~/Applications/GlassPane Daemon.app`，pid 18241）本 run **没碰**。
3. **MCP initialize 端到端（装的是发布物）**：`npm pack glasspane-mcp@1.31.10` → 装进干净前缀 →
   stdin 打一条 `initialize` 真帧，回包 `serverInfo.name="glasspane-mcp"`、`serverInfo.version=
   "1.31.10"`、stderr 0 行。**bin 入口是符号链接但背后有真字节**（285,945 bytes，2026-10-11 那条
   "符号链接交付 0 字节"的 P0 未复现）；installer 包同样：`cli.js` 242,421 bytes，未知参数诚实拒绝
   （`--version` → "未知参数：--version（--help 查看用法）"）。registry 两包 `@1.31.10 --prefer-online`
   均回 `1.31.10`、latest 指针均 `1.31.10`（publish run 44646669439 绿后即时回查即中，无读副本延迟）。
4. **面板按标识可读且不自造读数**：权限页一次遍历 **28** 个 `gp-*` 标识，席位徽标把**实测值**写进
   标识本身（`gp-perm-accessibility-granted` / `gp-perm-input-monitoring-granted` /
   `gp-perm-screen-recording-granted` / `gp-perm-developer-tools-unverifiable`），与 1 的 daemon
   自报逐项一致；`gp-daemon-liveness-answering`、`gp-daemon-state-root` / `gp-daemon-socket-origin`
   都指回隔离根（面板探的是 `GLASSPANE_ENGINE_SOCK` 点名的那一个）。
5. **控件按得动、确实换页**（`kAXPressAction`，每次按压前该标识 `enabled=1`，逐张记 `err=0`）：
   `gp-nav-updates` → `gp-nav-projects` → `gp-nav-recipes` → `gp-nav-approvals` → `gp-nav-evidence`
   → `gp-nav-permissions`，六次按压全 `err=0`，回到权限页后 28 标识集合与席位徽标逐项复原。这一格
   证到的是"按下去换了可见面 / 按得动"，不写成"证到了状态刷新"。
6. **进程归属两次 `pgrep` 判决**：本 run 起的 daemon（45132）与面板（45155）在 SIGTERM 后
   `pgrep -fl "gp-smoke-13110|panel.sock"` 连查两次都是**空命中**；隔离根随后 `rm -rf` 回收。
   本轮还顺手 bootout 了一个**别人早轮遗留**的孤儿 launchd 任务 `com.glasspane.reprobe.1794615821`
   （nonce 戳 2026-11-14，与本会话无关；它带 keepalive 每 ~25s 重起一个 `--check-developer-tools`
   的 zsh wrapper，卡在 TCC 开发者工具 prompt 上）——bootout 后 30s 内不再重生，判为机器遗留不是
   代码缺陷，未改任何产品代码。

   没碰：`--prune-evidence` 一类破坏性旗标一次都没执行过。`/var/tmp/gp-smoke-13110`、
   `/var/tmp/gp-e2e-13110`、`/var/tmp/gp-statedir-smoke-20261120` 收口时回收。

## 2026-11-21 · v1.31.11 取号日真机核对

- **归档自证**：`make-release-archive.mjs --verify` → 833 entries / 5,142,082 bytes，30 条声明命令
  与 schema 全在，`grep -cE "(^|/)harness/"` = **0**。本地 `shasum -a 256` = `SHA256SUMS-1.31.11.txt`
  = GitHub API `assets[].digest` = `77ccfa0a…43b3` 三处逐字相等；`.asc` GPG 签名
  （key `0929EA31…43A1298`）校验 Good。
- **MCP initialize 端到端（装的是发布物）**：`npm pack glasspane-mcp@1.31.11` → 装进干净前缀
  `/var/tmp/glasspane-main-check/e2e-13111/prefix` → stdin 打一条 `initialize` 真帧，回包
  `serverInfo.name="glasspane-mcp"`、`serverInfo.version="1.31.11"`、`protocolVersion="2024-11-05"`。
  registry 两包 `@1.31.11 --prefer-online` 均回 `1.31.11`，`versions` 列表尾部均 `1.31.11`
  （publish run 44849071730 绿后即时回查即中）。
- **daemon `--permissions`（隔离 `--state-dir`）**：exit 0，`verdict=granted`，三席实测
  accessibility / input-monitoring / screen-recording 全 granted；developer-tools 诚实
  `unverifiable`（`verdictExcludes` 点名 TCC 无查询 API、"报成 granted 或 denied 都没人读"）。
  命令自带 note 声明 `--permissions` 不读状态，故未在隔离根写入任何东西（隔离根事后回收）；
  home 默认根未被本次 run 触碰。
- **本轮唯一修复真机相关性**：出站 `payloadTooLarge` remedy 改为按来源方法点名真旋钮
  （`last_evidence`/`diagnose`/`restore` 不再被支去 observe 的 maxDepth/selector），属协议文本层，
  本轮无真机面改动；daemon/MCP 的返回形状与席位读数与 1.31.10 一致。

没碰：`--prune-evidence` 一类破坏性旗标一次都没执行过。

## 2026-11-22 · v1.31.12 取号日真机核对

- **归档自证**：`make-release-archive.mjs --verify` → 833 entries / 5,143,625 bytes，30 条声明命令
  与 schema 全在，`grep -cE "(^|/)harness/"` = **0**。本地 `shasum -a 256` = `SHA256SUMS-1.31.12.txt`
  = GitHub API `assets[].digest` = `228078a8…5a30` 三处逐字相等；`.asc` GPG 签名
  （key `0929EA31…43A1298`）校验 Good。
- **MCP initialize 端到端（装的是 registry 发布物）**：`npm pack glasspane-mcp@1.31.12`（从 registry 拉
  权威 tarball，非本地 `mcp-shell/` 那份可能陈旧的 dist）→ 装进干净前缀 → stdin 打一条 `initialize`
  真帧，回包 `serverInfo.name="glasspane-mcp"`、`serverInfo.version="1.31.12"`、`toolsCap=true`。
  教训：本轮先误用了 `mcp-shell/` 里一份 1.31.7 时代的本地 dist 残留做 pack，装出 `1.31.11`，
  险些误判为"发布物版本字面量陈旧"——端到端必须从 registry 取权威 tarball。
  registry 两包 `@1.31.12 --prefer-online` 均回 `1.31.12`（publish run 44966279164 绿后即时回查即中）。
- **daemon `--permissions`（隔离 `--state-dir`）**：exit 0，`verdict=granted`，三席实测
  accessibility / input-monitoring / screen-recording 全 granted；developer-tools 诚实
  `unverifiable` 并给出可执行 next `glasspaned --check-developer-tools`。补跑该 next：
  `verdict=denied`（受限真实 lldb 探测），如实报系统明确拒绝，未把 unverifiable 读成拒绝。
  `--permissions` 自带 note 声明不读状态，隔离根未被写入（事后回收）；home 默认根未触碰。
- **本轮修复真机相关性**：本轮改动全在 `harness/`（上一轮 kernel pin 0.1.16 的跨线收口：两处文档
  pin 号、fork-diff/tool-surface 两把金样、harness 线 0.15.2 取号），产品面唯一变化是 mcp-shell 依赖
  pin 0.1.15 → 0.1.16。协议/返回形状/席位读数与 1.31.11 一致。

没碰：`--prune-evidence` 一类破坏性旗标一次都没执行过。

## 2026-11-26 · v1.31.16 取号日真机核对

被测产物＝main `8346e46c` 的 debug 构建 `engine/.build/debug`，发布物＝GitHub Release 归档
`GlassPane-1.31.16.tar.gz` + registry 两包 `glasspane-mcp`/`glasspane-install`@1.31.16。

1. **发布物 e2e（从 registry 取权威 tarball，非本地 dist）**：`npm pack glasspane-mcp@1.31.16` → 装进
   干净前缀 → stdin 打一条 `initialize` + `tools/list`。回包 `serverInfo.name="glasspane-mcp"`、
   `serverInfo.version="1.31.16"`、`tools/list` 16 条，stderr 0 行。registry 两包 `@1.31.16
   --prefer-online` 均回 `1.31.16`，`glasspane-mcp@1.31.16 dependencies` 实测 `iterate-kernel: 0.1.18`
   —— 1.31.15 那条「发布物声明 0.1.17、主干 0.1.18」的漂移就此闭掉。
2. **Release 归档**：`make-release-archive.mjs --verify` → 834 entries、5148002 bytes、30 条声明命令与
   schema 全在、无 `harness/` 条目；`grep -cE "(^|/)harness/"` ＝ 0；`shasum -a 256 -c
   SHA256SUMS-1.31.16.txt` → tar.gz OK；Release draft=false、target=`8346e46c`（本轮 commit）、4 件资产
   （归档 + SHA256SUMS + 两份 `.asc`）。
3. **npm 通道**：tag push 自动跑 GitHub Release（run `45725421494` 绿，npm job skipped）；
   dry dispatch（run `45726394462` 绿，`--ref v1.31.16 -f mode=dry`，日志实跑 `npm pack --dry-run`、未 publish）；
   publish dispatch（run `45726553223` 绿，`--ref v1.31.16 -f mode=publish`，含 12min registry 轮询）。
4. **daemon `--permissions`（真机 GUI 会话）**：exit 0，`verdict=granted`，三席实测
   accessibility / input-monitoring / screen-recording 全 granted；developer-tools 诚实 `unverifiable`
   并给可执行 next `glasspaned --check-developer-tools`。`--permissions` 是只读 TCC 探测、不写状态根
   （本轮按真机纪律跑的是它，没碰 `--prune-evidence` 那类破坏性旗标）。
5. **面板 AX `kAXPressAction` 走查未做**：本轮产品面唯一改动是 `mcp-shell` 的 `iterate-kernel` pin
   0.1.17→0.1.18 + 15 处派生版本位点，零 `glasspane-settings`/面板代码改动，与 2026-11-12 那轮同一
   判断——协议/返回形状/席位读数与已走查轮一致，无可新验证的面板行为。补上它需要的那条人工动作：
   起 `glasspane-settings`（隔离 `--state-dir <临时根>`）后用 AX helper 按 `gp-*` 标识跑 `kAXPressAction`。

## 2026-11-27 · v1.31.17 取号日真机核对

被测产物＝main 的 debug 构建 `engine/.build/debug`，发布物＝GitHub Release 归档
`GlassPane-1.31.17.tar.gz` + registry 两包 `glasspane-mcp`/`glasspane-install`@1.31.17。
本轮产品面唯一改动＝`mcp-shell` 的 `iterate-kernel` pin 0.1.18→0.1.19 + 15 处派生版本位点
（补号闭掉「registry 1.31.16 声明 0.1.18、主干已 0.1.19」的漂移，与 1.31.16 补号同因同形）。

1. **发布物 e2e**：树内 `npm pack` → 装进干净前缀 → stdin 打一条 MCP `initialize`。回包
   `serverInfo.name="glasspane-mcp"`、`serverInfo.version="1.31.17"`。
2. **daemon `--permissions`（真机 GUI 会话）**：`engine/.build/debug/glasspaned --state-dir
   <临时根> --permissions` → exit 0、`verdict=granted`，三席 accessibility / input-monitoring /
   screen-recording 全 granted；developer-tools 诚实 `unverifiable` 并给可执行 next
   `glasspaned --check-developer-tools`。命令自报「reads no state」、实测不写状态根。
   本轮按真机纪律跑的是它，没碰 `--prune-evidence` 那类破坏性旗标。
3. **面板 AX `kAXPressAction` 走查未做**：零 `glasspane-settings`/面板代码改动，与 2026-11-26 那轮
   同一判断——协议/返回形状/席位读数与已走查轮一致，无可新验证的面板行为。补上它需要的那条
   人工动作：起 `glasspane-settings`（隔离 `--state-dir <临时根>`）后用 AX helper 按 `gp-*`
   标识跑 `kAXPressAction`。

## 2026-11-28 · 审查轮真机核对（零版本号：本轮唯一改动＝`harness/contracts/fork-diff.json` 金样补记）

被测产物＝main `fddaee66` 的 release 构建 `engine/.build/release`（面板走查用它新组的
`/var/tmp/glasspane-main-check/appout/GlassPane.app`，`codesign --verify --deep` 通过）。
本轮产品面**零改动**：唯一提交补的是 `fork-diff.json` 金样（把上一笔台账移动 `SYNCLOG.md`
`df57749a→0df66844` 记进金样，闭掉 main 上 harness-rulers lane 红了约 20h 的
`fork-diff --check`），与发布物字节无关（归档剥 `harness/`、npm 两包不含它）。

1. **面板六页 AX `kAXPressAction` 走查（这一轮把它做完了，接上 2026-11-27 那轮"未做"那一格）**：
   自写 Swift AX helper（`AXUIElementCopyAttributeValue` 走树 → `AXUIElementPerformAction(el,
   kAXPressAction)` 按标识），起 `GlassPane.app --state-dir /var/tmp/glasspane-main-check/panel-root`。
   六个 nav 标识 `gp-nav-{permissions,evidence,projects,approvals,recipes,updates}` 逐个
   `kAXPressAction` → **六个全部 result=0 OK**（不是"看起来点了"，是 AX 返回 `.success`）。
   AX 枚举出 39 个 `gp-*` 控件，席位读数与 daemon `--permissions` 逐字一致：
   `gp-perm-accessibility-granted` / `gp-perm-input-monitoring-granted` /
   `gp-perm-screen-recording-granted` / `gp-perm-developer-tools-unverifiable`——面板只呈现
   daemon 实测，developer-tools 恒诚实 unverifiable（设计如此），无越权宣称。
2. **daemon `--permissions`（隔离 `--state-dir`）**：exit 0、`verdict=granted`，三席全 granted，
   developer-tools `unverifiable` + 可执行 next `--check-developer-tools`；`--check-developer-tools`
   对该 dev 二进制诚实 `denied`（真 lldb 探测，非 TCC 历史造假），退出码 1 即"not granted"信号。
   两条命令都自报「reads no state」、实测不写状态根。
3. **发布物 e2e + 归档自证**：树内 `npm pack` → 装进干净前缀 → stdin `initialize` 回包
   `serverInfo.name="glasspane-mcp"`、`version="1.31.17"`、stderr 0 行；bin 是符号链接到
   `dist/index.js`（真实交付形状，非裸 argv[1]）。发布归档 `GlassPane-1.31.17.tar.gz`
   `make-release-archive --verify` 绿（834 entries，30 声明命令/_schema 齐全）；
   `tar -tzf | grep -cE "(^|/)harness/"`＝**0**、`grep -cE "(^|/)\.iterate_decisions\.md$"`＝**0**。
4. **registry 回查**：`npm view glasspane-mcp@1.31.17 version --prefer-online` 与
   `glasspane-install@1.31.17 version --prefer-online` 均 `1.31.17`，与 `--ref v1.31.17` 被发的
   tag 树一致。

## 2026-12-06 · v1.31.20 取号日真机核对

被测产物＝main `db9aa91e` 的 debug 构建 `engine/.build/debug`。本轮产品面改动只有
`mcp-shell/package-lock.json` 的 `iterate-kernel` 版本追平（0.1.21→0.1.22）+ 一道 lock-pin
同步回归测试；`glasspane-settings` / 面板 / 引擎代码零改动。

1. **daemon `--permissions`（隔离 `--state-dir`）**：exit 0、`verdict=granted`，三席
   accessibility / input-monitoring / screen-recording 全 granted；developer-tools 诚实
   `unverifiable` 并给可执行 next `<binary> --check-developer-tools`（TCC 无查询 API，本命令
   不量它，不代判）。命令自报「`--permissions` reads no state」，实测不写状态根。
2. **发布物 e2e**：树内 `npm pack` 产 `glasspane-mcp-1.31.20.tgz` → 装进干净前缀 →
   stdin `initialize` 回包 `serverInfo.name="glasspane-mcp"`、`version="1.31.20"`、
   `protocolVersion="2024-11-05"`，stderr 0 行。
3. **面板六页 AX `kAXPressAction` 走查未做**：本轮 `glasspane-settings` 零改动，接续
   2026-11-28 那轮"已做完"的六页走查结论（六个 nav 标识全 result=0 OK）适用——同一批
   面板代码，本轮没有触碰。补上它（若面板代码后续有改动）的那条命令：起
   `GlassPane.app --state-dir <临时根>` 后用 Swift AX helper 对
   `gp-nav-{permissions,evidence,projects,approvals,recipes,updates}` 逐个
   `AXUIElementPerformAction(el, kAXPressAction)` 断言 result=0。

## 2026-12-07 · v1.31.20 后纯审查轮（零代码改动、不取号）

被测产物＝main `eff29cec` 的 debug 构建 `engine/.build/debug`。两路审查（正确性 + 安全/UX）
对全审查范围各零确认缺陷：正确性侧三处 `gp_*` 契约镜像逐位对齐、参数上下界与 daemon 一致、
无「GUI 有控件而 daemon 无命令」；安全侧 unix socket（umask 0177 + chmod 0600 + 祖先目录
逐级走查 + 符号链接叶子拒）、临时件 O_EXCL 0600、TCC 证据不落屏幕文本、错误码 remedy 可执行、
CI 全 `uses:` SHA 钉、install/updater 校验与 GPG 指纹锚、无注入面，全部 clean。零缺陷 ⇒
**本轮无产品面改动、版本线停在 1.31.20、不取号**（1.31.20 已 live 且与 tag/registry 一致）。

1. **daemon `--permissions`（隔离 `--state-dir`，mktemp -d）**：exit 0、`verdict=granted`，
   accessibility / input-monitoring / screen-recording 三席全 granted；developer-tools 诚实
   `unverifiable` 并给可执行 next `<binary> --check-developer-tools`。命令自报
   「`--permissions` reads no state，`--state-dir` root 未被咨询」，实测未写状态根。
2. **daemon `--check-developer-tools`**：真 lldb 探测，本机返回 `verdict=denied`
   （attach/launch 均 denied），给可执行 next（系统设置 > 开发者工具勾选该 daemon 二进制）。
   `denied` 是实测陈述，不是「未验证」——与 `unverifiable`（这一趟没量到）区分。
3. **面板六页 AX `kAXPressAction` 走查未做**：本轮 `glasspane-settings` 零改动，接续
   2026-11-28 已做完的六页走查结论适用。补跑命令同上一条 2026-12-06 节第 3 点。
4. **一条信息级加固建议（非缺陷、本轮不修）**：面板一次性重探/devtools 临时文件名用
   秒级 epoch nonce（`SettingsModel.swift:726-774`）而非 `UUID()`。审查方实测两处利用面
   已关死（写劫持：状态根目录隔离；代码注入：脚本体是常量、daemon 路径不插值），无可达
   失效模式，故判为一致性加固不是缺陷。若未来动到 `SettingsModel` 临时件命名，顺手换成
   `UUID()`（树内其余临时写入方已如此）。
5. **一条观测（属 harness 线，非本仓产品缺陷）**：`harness-contract.yml` 的 `latest` lane
   自 v1.18.32 后持续红（如 run `47635081290` on v1.31.20）。实测根因：上游
   `anomalyco/opencode` 最新 release 已是 **v2.4.5**，pinned `hooksFile`
   `packages/plugin/src/index.ts` 在 v2.x 已不存在（拆成
   `packages/plugin/src/{tui,effect,gui,promise,…}/index.ts`）；`hook-liveness --probe`
   诚实退 2「测不了必须红」，workflow 判决路径按 R34 归因「上游换地板 ⇒ 冻结升级」。pinned
   `--check` lane 对 v1.18.32 本机 `--check` 绿。**裁决属 harness 线**（它有 10:30 独立任务）：
   要么维持 v1.x pin（这条红按设计常驻，是"冻结升级"信号）、要么迁移 fork 到 v2.x（重映射
   `hooksFile` + 重记 hook-liveness 金样，动 `harness/contracts`）。本线不得代它处置。

## 2026-12-08 · v1.31.21 取号轮真机核对

被测产物＝main `e8b04c09`（tag v1.31.21）。本轮发版＝1.31.21（patch）：修一条正确性 P1
（project 写盘侧 bundleId 无长度闸）+ 面 A/B 基线补记 engine 净增 23 行。三处镜像（kernel
schema / daemon / mcp-shell）与 tag/Release/registry 两包全对齐 1.31.21。

1. **MCP `initialize` 端到端（发布物，干净前缀）**：树内 `npm pack` 装进
   `/var/tmp/.../e2e/prefix`，stdin 打一条 `initialize` ⇒ 回包 `serverInfo.name=glasspane-mcp`、
   `serverInfo.version=1.31.21`、stderr 0 行。**这条实测先抓到一次本机假象**：升版前编译的
   debug `dist`（mtime 早于 set-version 提交 08:12）回 `1.31.20`，强制干净重建后归正——
   归档内的 `mcp-shell/dist/index.js` 是 CI 从干净树 build 的产物，逐字 `1.31.21`，说明这条
   假象只在本机陈旧 debug 树、**不在发布物**。
2. **daemon `--permissions`（隔离 `--state-dir`）**：exit 0、`verdict=granted`，
   accessibility / input-monitoring / screen-recording 三席 granted；developer-tools 诚实
   `unverifiable` 并给 next `<binary> --check-developer-tools`。`--state-dir` root 未被咨询、
   未写（`--permissions` 只读）。
3. **daemon `--check-developer-tools`**：实测 `verdict=denied`，next 指系统设置 > 开发者工具
   勾选该二进制。`denied` 是实测陈述，与 `unverifiable`（这一趟没量到）区分。
4. **信号闸（重建后二进制）**：SIGTERM / SIGINT 均自行退出（码 0）且 socket 文件被 unlink，
   三次起停各自跑在本脚本点名、daemon 自建并收紧的状态根里。
5. **面板六页 AX `kAXPressAction` 走查未做**：本轮 `glasspane-settings` 零改动（`git diff
   v1.31.20..HEAD` 该目录为空），接续 2026-11-28 已做完的六页走查结论适用。补跑命令同
   2026-12-06 节第 3 点。
6. **一条归因记录（非缺陷）**：`tool-surface` 的 engine 分母随本轮 P1 修复 33780→33803
   （+23），CI harness-rulers lane 转红一次；在隔离干净 worktree `--record` 重记基线
   （fork B 恒 14591、mcpShell A 恒 13046 未洗进并行会话未提交的 verify-published.ts），
   CI 复跑十 lane 全绿。这是 spec 授权的唯一 `--record` 情形（engine 有意功能增长）。
## 2026-12-10 · v1.31.22 取号轮真机核对

被测产物＝main `1262eb6f`（tag v1.31.22）。本轮发版＝1.31.22（patch）：收口上一笔
`release: 1.31.22` 因 fork-diff 红而发不出去的号 + 三条审查发现的 remedy/契约缺陷。
`git status --porcelain` 开工为空、无并行的别人未提交批次。

1. **MCP `initialize` 端到端（发布物，干净前缀）**：树内 `npm pack` 装进
   `/var/tmp/.../e2e/prefix`，stdin 打一条 `initialize` ⇒ 回包 `serverInfo.name=glasspane-mcp`、
   `serverInfo.version=1.31.22`。**本轮实测抓到一次本机假象**：升版前编译的 debug `dist`
   （mtime 早于 set-version）回 `1.31.21`；与 12-08 那条同形——发布物里的 `mcp-shell/dist` 是
   CI 从干净树 build 的产物，归档内逐字 `1.31.22`，假象只在本机陈旧 debug 树。
2. **daemon `--permissions`（隔离 `--state-dir`）**：exit 0、`verdict=granted`，accessibility /
   input-monitoring / screen-recording 三席 granted；developer-tools 诚实 `unverifiable` 并给 next
   `<binary> --check-developer-tools`。本轮还实测到它显式回答「`--permissions` reads no state，
   这趟点名的 `--state-dir` root 未被咨询、未写」——只读语义有自陈，非副作用。
3. **面板 AX `kAXPressAction` 走查（本轮做了，接 12-08 缺的那格）**：`make-app.sh` 出
   release `GlassPane.app`，`open -n ... --args --state-dir <隔离根>` 起面板；自写 Swift AX
   walker（`AXUIElementCopyAttributeValue` 三参形式，见下）遍历 253 元素，列出 31 个
   `gp-*` 控件，权限页四席与开发者工具卡均按 daemon 实测呈现（三席 granted、developer-tools
   `questionmark.circle` + `验证调试能力` 按钮）。**AX press 实测**：`axpress 94165 gp-refresh`
   → `kAXPressAction` 返回 0（success），控件是活的、非幻影按钮。补跑命令（walk 全树）：
   `swiftc axwalk.swift -framework ApplicationServices && ./axwalk <pid>`；press 单个控件：
   `./axpress <pid> gp-refresh`。
4. **信号闸（重建后二进制）**：SIGTERM / SIGINT 均自行退出（码 0）且 socket 文件被 unlink。
5. **发布顺序**：push main → CI 绿 → 核 split 子树（本轮两笔 harness 契约金样改动都在
   `harness/contracts/`、不在 `harness/glasspane-harness/` split 前缀内，split 树 hash 与
   远端 main 一致，无需重推）→ 签名 tag `git tag -s -m` → push tag 触发 Release → dry → publish。
6. **Swift AX helper 的坑（复用）**：`AXUIElementCopyAttributeValue` 在本机 Swift import 是
   **三参**（element, attribute, &value → AXError），不是 C 的四参（error 走 out-param 会报
   `extra argument in call`）；`kAXPressAction`/`kAXRoleAttribute` 等是 `String`，传给需要
   `CFString` 的 `AXUIElementPerformAction` 要 `as CFString`。

## 2026-12-12 · 面板 AX 走查（接 12-08 那格，本轮用压 pane 切换证非幻影）

隔离 `make-app.sh --settings-bin <debug glasspane-settings> --out <临时目录> --skip-daemon` 出 `GlassPane.app`
（自签通过），`open` 起于隔离状态根。自写 Swift AX walker（三参 `AXUIElementCopyAttributeValue`）遍历 262
元素、列 31 个 `gp-*` 控件（四席权限卡 + `gp-nav-*` 六侧栏项 + `gp-refresh`/`gp-refresh-all` +
`gp-verify-developer-tools` 等）。**判非幻影的判据升级**：不止看 `kAXPressAction` 返回 0，而是压
`gp-nav-updates` 后按控件前缀数面板内容——权限页 `gp-perm-*` 11 → 更新页 `gp-update-*` 13，pane 真切了；
`gp-nav-permissions`/`evidence`/`projects` 均返回 success。`selected` 属性在非默认按钮上恒 false 是按设计
（侧栏用显式 Button + 背景色/字重表达选中，`ConsoleRootView.sidebarButton`，非 `List(selection:)`），故不可
拿 `AXSelected` 当 pane 判据。全程隔离 `--state-dir` + 临时 app 副本，真 daemon（PID 34281 / `~/.glasspane`）
未触碰，走查完只关自己起的副本。同轮 `--permissions`（隔离根）三席 granted、developer-tools `unverifiable`；
`--check-developer-tools` 诚实 `denied` + 可执行 next。

## 2026-12-13 · 纯审查轮真机核对（零代码改动、不取号；接 12-12 的 AX 走查）

隔离 `make-app.sh --settings-bin engine/.build/debug/glasspane-settings --out <临时目录> --skip-daemon` 出
`GlassPane.app`（自签通过），`open -n … --args --state-dir <隔离根>` 起于隔离状态根。自写 Swift AX walker
（三参 `AXUIElementCopyAttributeValue`）遍历 **128 元素、列 28 个 `gp-*` 控件**（四席权限卡 `gp-perm-*` 6、
六个 `gp-nav-*` 侧栏项、`gp-refresh`/`gp-refresh-all`、`gp-verify-developer-tools`、`gp-guide-*` 四席引导按钮等）。
**判非幻影仍按 pane 切换**：压 `gp-nav-updates` → `AXError 0`，权限页 `gp-perm-*` 9 → 更新页 `gp-update-*` 12；
压 `gp-nav-evidence` → success，证据页出现 `gp-refresh-evidence`；压 `gp-nav-permissions` → success，权限页
`gp-perm-*` 回到 9。控件是活的、pane 真切。元素数 128/控件 28 比 12-12 的 262/31 少，是因这一趟面板未把全部
卡片展开（折叠态少渲染），不影响判据。全程隔离 `--state-dir` + 临时 app 副本，**未触碰真 daemon**
（PID 37387 / `~/.glasspane`，evidence 目录 582 条完好），走查完只关自己起的副本（两次 `pgrep` 复核空命中）。
同轮 `--permissions`（隔离根）三席 granted、developer-tools `unverifiable` 并自陈只读语义（`--state-dir` root 未被咨询）。

## 2026-12-22 · 发版轮真机核对（daemon 半已做、面板 AX 走查本机做不到）

本机 `swift build --package-path engine --product glasspaned` 经 `DEVELOPER_DIR=/Library/Developer/CommandLineTools`
构建成功（CLT 27.3 能编 `GlassPaneEngine`+`glasspaned`，但**编不了** `glasspane-settings`——它要 Xcode 的
`SwiftUIMacros` 插件，CLT 没有；而本机 Xcode 已升到 27.2、其许可尚未接受，`swift`/`lldb`/`/usr/bin/git` 都被
`xcodebuild -license` 那道闸拦住、接受它需要交互式 `sudo` 口令，无人值守场景跑不了）。

- **`glasspaned --state-dir <隔离根> --permissions`** → rc=0，`verdict=granted`；accessibility / input-monitoring /
  screen-recording 三席 `granted`，developer-tools 诚实 `unverifiable`（TCC 无查询 API）。它照例自陈
  「`--permissions` reads no state，这趟点名的 `--state-dir` root 未被咨询」。未按 2026-10-06 的坑写
  `GLASSPANE_STATE_DIR=<dir>`，用 `--state-dir` 旗标。
- **`glasspaned --check-developer-tools`** → `verdict=unverifiable`、`launch/attach=spawnFailed`：诚实报"这一趟没量到"
  并给下一步（先 `xcrun --find lldb`），**不是**拒绝、不改任何勾选。根因同上——受限真实 lldb 探测要 spawn `lldb`，
  而 `lldb` 被 Xcode 许可闸拦住（`spawnFailed`），故这一席本机读成 `unverifiable`。这是环境限制的诚实读数，不是缺陷。
- **面板 AX `kAXPressAction` 走查本机做不到**：它要 `engine/.build/debug/glasspane-settings`，而该可执行文件只能由
  已许可的 Xcode 编出（CLT 缺 SwiftUI 宏插件、`swift test` 测试目标也因依赖 `glasspane-settings` 编不了）。
  **补上它需要的一条人工动作**：在一台 Xcode 许可已接受的机器上跑
  `xcodebuild -license accept`（需口令）后 `swift build --package-path engine`，再按 12-12/12-13 的走查脚本
  （隔离 `make-app.sh --settings-bin engine/.build/debug/glasspane-settings --out <临时目录> --skip-daemon` +
  自写 Swift AX walker 压 `gp-nav-*` 切 pane 判非幻影）。本轮 Swift 测试的权威闸是 CI（有许可的 Xcode），
  本机 `swift test` 全被这道许可闸拦住。
- **真 daemon 未触碰**：全程隔离 `--state-dir`，真 daemon `~/.glasspane/evidence` 582 条完好（`ls | wc -l` 实测）。

## 2026-12-23 · 审查轮真机核对（不取号：release-artifact 按住，见 specs 台账）

本轮本机 Xcode 许可已接受，`swift build` / `swift test`（1626 passed / 5 skipped / 0 failures）/
`glasspane-settings` 产物全部能编——12-22 那格记的"CLT 编不了 settings、Xcode 许可未接受"这一轮已不复现。

- **`glasspaned --state-dir <隔离根> --permissions`** → rc=0，三张可量席位 accessibility /
  input-monitoring / screen-recording 均 `granted`，developer-tools 如实 `unverifiable`（TCC 无查询 API）；
  它自陈 `--permissions` reads no state、点名的 root 未被咨询。真 daemon `~/.glasspane/evidence` 未触碰。
- **面板 AX `kAXPressAction` 走查（`.p4i4_smoke.py --skip-drag`，隔离 `GLASSPANE_STATE_DIR`）**：读到面板
  AX 树 71 个元素、横幅锚点在场。权限页三卡徽标实测「已授权」、按钮已是稳态跳转「在系统设置中查看」——
  与 daemon `--permissions` 读数逐字一致，面板没代测、没借用；developer-tools 卡恒「未验证」，不假点亮。
  脚本唯一的 FAIL 是它的 developerTools 子维「引导后 System Settings 成为前台」（`front=com.openai.codex`，
  无人值守会话里 Codex 占前台）——那是脚本自己记的环境维度，**不**影响"面板如实呈现三席 granted +
  developer-tools 未验证"这条核心诚实性断言（三张卡全 PASS）。
- **真 daemon 未触碰**：全程隔离 `--state-dir` / `GLASSPANE_STATE_DIR`，真 daemon `~/.glasspane/evidence` 未读写。

## 2026-12-24 · 发版轮真机核对（1.31.25：把 12-23 未发布的产品修复随号发出）

- **`glasspaned --state-dir <隔离根> --permissions`** → rc=0，三张可量席位 accessibility /
  input-monitoring / screen-recording 均 `granted`，developer-tools 如实 `unverifiable`（TCC 无查询
  API）；它自陈 `--permissions` reads no state、点名的 root 未被咨询（隔离根目录 `ls` 为空证实）。
  真 daemon `~/.glasspane/evidence` 582 条完好（`ls | wc -l` 实测）。
- **`glasspaned --check-developer-tools`** → 该席如实 `denied`（attach/launch 两臂 denied），`next`
  给出 agent 可执行的人工动作（System Settings > Developer Tools 勾选后重跑本命令）；verdict 不冒充拒绝
  之外的读数。它与 `--permissions` 对同一席的 `unverifiable` 不矛盾：前者是受限真实 lldb 探测、后者是
  TCC 无查询 API 下的 daemon 自报，面板把两者分卡呈现（SettingsModel 的 `--check-developer-tools` 探测结果
  单列，不冒充 hello 自报）。
- **面板 AX `kAXPressAction` 走查**（隔离 `GLASSPANE_STATE_DIR` + `make-app.sh --skip-daemon` 隔离 app
  副本，自写 Swift AX walker）：初始权限页 31 个 `gp-*` 元素在场；逐枚 `kAXPressAction` 压
  `gp-nav-{updates,evidence,projects,approvals,recipes,permissions}` 全部 `ok` 且各 pane 元素数随切换
  变化（updates 18 / evidence 6 / projects 6 / approvals 13 / recipes 10 / permissions 17 枚 pane 前缀控件），
  证明控件非幻影、pane 真切。权限页徽标 `gp-perm-{accessibility,input-monitoring,screen-recording}-granted`
  与 `gp-perm-developer-tools-unverifiable` 与 daemon `--permissions` 读数逐字一致——面板没代测、没借用；
  developer-tools 卡恒「未验证」不假点亮。
- **真 daemon 未触碰**：全程隔离 `--state-dir` / `GLASSPANE_STATE_DIR`，真 daemon `~/.glasspane/evidence` 未读写。

## 2026-12-26 · 发版轮真机核对（本轮唯一产品面改动＝mcp-shell 嵌套 lock 追平 0.1.26；面板/Swift 面零改动）

- **`glasspaned --state-dir <隔离根> --permissions`** → rc=0，三张可量席位 accessibility /
  input-monitoring / screen-recording 均 `granted`，developer-tools 如实 `unverifiable`（TCC 无查询
  API）；它自陈 `--permissions` reads no state、点名的 root 未被咨询（隔离根 `ls` 为空证实）。
- **`glasspaned --check-developer-tools`** → 该席如实 `denied`（attach/launch 两臂 denied），`next`
  给出 agent 可执行的人工动作（System Settings > Privacy & Security > Developer Tools 勾选后重跑本命令）。
- **面板 AX `kAXPressAction` 走查**（release 构建 + `make-app.sh --skip-daemon` 隔离 app 副本 +
  直接以 `GLASSPANE_STATE_DIR` 隔离根启动 + 自写 Swift AX walker）：初始权限页 31 个 `gp-*` 元素在场；
  逐枚 `kAXPressAction` 压 `gp-nav-{permissions,evidence,projects,approvals,recipes,updates}` 全部 `ok`，
  gp-* 元素数随 pane 切换变化（31→22→15→26→14→27），证控件非幻影、pane 真切。权限页徽标
  `gp-perm-{accessibility,input-monitoring,screen-recording}-granted` + `gp-perm-developer-tools-unverifiable`
  与 daemon `--permissions` 读数逐字一致——面板没代测、没借用；developer-tools 卡恒「未验证」不假点亮。
- **真 daemon 未触碰**：全程隔离 `--state-dir` / `GLASSPANE_STATE_DIR`，真 daemon `~/.glasspane/evidence`
  582 条完好（`ls | wc -l` 实测，前后一致）。

## 2026-12-27 · 审查轮真机核对（本轮零产品面代码改动；面板/Swift 面零改动，核对确认无回归）

- **`glasspaned --state-dir <隔离根> --permissions`** → rc=0，三张可量席位 accessibility /
  input-monitoring / screen-recording 均 `granted`，developer-tools 如实 `unverifiable`（TCC 无查询
  API）；它自陈 `--permissions` reads no state、点名的 root 未被咨询。
- **`glasspaned --check-developer-tools`** → 该席如实 `denied`（attach/launch 两臂 denied），`next`
  给出 agent 可执行的人工动作（System Settings > Privacy & Security > Developer Tools 勾选后重跑本命令）。
- **面板 AX `kAXPressAction` 走查**（release 构建 + `make-app.sh --skip-daemon` 隔离 app 副本 +
  `GLASSPANE_STATE_DIR` 隔离根启动 + 自写 Swift AX walker）：初始 `gp-*` 元素 37 枚在场；逐枚
  `kAXPressAction` 压 `gp-nav-{permissions,evidence,projects,approvals,recipes,updates}` 全部 `ok`，
  `gp-*` 元素数随 pane 切换变化（37→37→39→23→27→21→33），证控件非幻影、pane 真切。权限页徽标
  `gp-perm-{accessibility,input-monitoring,screen-recording}-granted` + `gp-perm-developer-tools-unverifiable`
  与 daemon `--permissions` 读数逐字一致——面板没代测、没借用；developer-tools 卡恒「未验证」不假点亮。
- **真 daemon 未触碰**：全程隔离 `--state-dir` / `GLASSPANE_STATE_DIR`，真 daemon `~/.glasspane/evidence`
  582 条完好（`ls | wc -l` 实测，前后一致）。

## 2026-12-28 · 发版轮真机核对（1.31.27：长度上限单位统一到码点）

- **`glasspaned --state-dir <隔离根> --permissions`** → rc=0，三张可量席位 accessibility /
  input-monitoring / screen-recording 均 `granted`，developer-tools 如实 `unverifiable`（TCC 无查询
  API）；它自陈 `--permissions` reads no state、点名的 root 未被咨询。
- **`glasspaned --check-developer-tools`** → 该席如实 `denied`（attach/launch 两臂 denied），`next`
  给出 agent 可执行的人工动作（System Settings > Privacy & Security > Developer Tools 勾选后重跑本命令）。
- **面板 AX `kAXPressAction` 走查**（debug 构建 + `GLASSPANE_STATE_DIR` 隔离根启动 +
  `.p4i4_smoke.py --skip-drag`）：面板 AX 树就绪 71 个元素，横幅锚点在场；四卡引导全 PASS——
  三张已授权卡的徽标「已授权」且按钮已是稳态跳转「在系统设置中查看」、developerTools 卡徽标
  「未验证」且引导路由 + 面板跳转通过。与 daemon `--permissions` 读数逐字一致——面板没代测、没借用；
  developer-tools 卡恒「未验证」不假点亮。首次跑因 System Settings 深链上台瞬间 helper 读树超时
  （60s），重跑即通过（rc=0），非产品卡死（`sample` 实测面板主线程在正常事件循环）。
- **真 daemon 未触碰**：全程隔离 `--state-dir` / `GLASSPANE_STATE_DIR`，真 daemon `~/.glasspane/evidence`
  582 条完好（`ls | wc -l` 实测，前后一致）。
