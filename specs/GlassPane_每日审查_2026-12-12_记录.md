# 每日审查 2026-12-12 · 记录（发现 1 / 修复 1 / 否证 2 / 未修 0 · 零版本号）

> 真源提示词：`tools/prompts/daily-glasspane-main.md`。范围＝主仓产品面；`harness/` 不审查不改版本。
> 本轮**不取号**：两路审查零需修缺陷，唯一改动是父仓 `harness/contracts/fork-diff.json` 金样追平
> （不消耗任何版本号），与产品发布物字节无关。1.31.23 已是完整发布态，本轮不动它。

## 0.5 本轮发现 → 处置（1 条，已修）

| # | 发现 | 复核 → 处置 | 证据 |
|---|---|---|---|
| 1 | 本仓 `ci.yml` 的 `harness rulers` lane 红（CI run `48916156507`，我本轮 docs 提交触发的）：`fork-diff --check` 报 `'SYNCLOG.md': our own file moved (d2164ce6 → c76b560f)`，而 `harness/contracts/fork-diff.json` 仍记旧哈希 | **成立，已修**（跨线修到 harness 契约层） | 上一笔 `cdf8b3c0`（12-11 harness 台账）移动了 `harness/glasspane-harness/SYNCLOG.md`（+57 行）但**没在同笔里 `--record` 金样**。本地复现：`node harness/tools/fork-diff.mjs --check` 逐字命中同一行，rc=1。重记后金样只动两处（`observedAt` 2026-12-10→12-12、`SYNCLOG.md` forkHash），`counts` 4625/299/143/1708 逐字不变 ⇒ 分叉面没长，唯一移动就是那笔台账本身（与 11-28 那条同因同形）。这是父仓 `harness/contracts/` 的金样、不在 split 前缀内，不消耗 harness 版本号，无需推 split 仓。修复提交 `c6c6e578` |

## 0. 开工时读到的状态（判据＝文件字节）

- 开工 HEAD `cdf8b3c0`，`git status --porcelain` 空（0 条）——上一轮（12-11 纯审查轮台账）已完整收口。
- `git fetch origin --prune` 后：无 `origin/daily/main-*`、无 `daily/*` 本地分支、worktree 只有主树一条、
  远端只有 `origin/*` 与 `harness/*`。本线无未落地遗留，无需并回。
- 版本线三方实测一致（开工即 1.31.23）：`check-version` 全 19 位点 1.31.23、`git tag` 最高 `v1.31.23`、
  `npm view glasspane-mcp/glasspane-install version` 均 1.31.23 ⇒ 1.31.23 已完整发布。
- Release 态：`gh release view v1.31.23` → `isDraft=false`、`targetCommitish=9349d3cd`（= release 那笔）。
- 开放 PR：`gh pr list --state open` 空。悬挂 draft Release：无。
- 环境：`df -k /Volumes/Eng-Dev` 可用 **~37 GiB**，远高于 4 GiB 门槛，无需清理。
- 三条 stash 均为往轮历史条目（`wip-console-and-other-20260923`、`bridge 中间稿`、`P6+TCC 合并前副本`），
  注记自述已被取代，非本轮工作，不动（保留别人的保险）。

## 1. 两路只读审查（正确性 + 安全信任边界）→ 零需修缺陷

- **正确性路**：三处 `gp_*` 工具面镜像一致且由 `allCases` 派生（`FrameCodec` 13 case / `tools.ts` 16 项，
  3 个壳专属 pseudo-method 经 `execute===undefined || reachesDaemon` 正确排除，`gp_capture_view` 以
  `reachesDaemon:true` 计入转发——唯一会被漏数的边界，无漂移可能）；GUI 无孤儿按钮（每个按钮都追到真实
  动作：`restartDaemon` 走 launchctl + 重启后 hello、更新页走 updater CLI 无第二实现、证据卡按钮带
  `PanelControl` enable reason、侧栏用显式 Button 使自动化可达）；错误路径恒三字段（`structuredErrorLine`/
  `lastResortErrorFrame` 在序列化失败时仍保 `{code,message,remedy}`，越界 remedy 已改方法特定）；边界值
  三处一致（pid 1…Int32.max、maxDepth 1…10、scale 0.1…1.0、restore.mode 4 值闭集、MAX_PROJECTS 128）。
- **安全路**：socket 信任分层干净（`SocketServer` chmod 0600 + 父目录 0700 先于 bind + 拒符号链接叶子 +
  验 owner uid + 走祖先；client 侧 `trustSocket` 独立二次量 symlink/isSocket/uid/0o022）；TCC 四席诚实
  （preflight-false 只映射 `granted`/`unverifiable`，绝不凭历史造 `denied`）；证据只落
  `treeDigest/changedPixelRatio/Bounds/nodeCount` 等度量，无像素/原文写出路径；错误恒 `{code,message,remedy}`
  且 remedy 经 `quoteShellArg` 单引号化、指向真实开关；bridge `shell=True` 计数 0、全程 argv 数组、capture
  spec 走 base64；installer/updater 下载分层验证、`safeEntryTarget` 拒绝对路径/`..`/反斜杠、链接按字节落地
  不做符号链接、重复条目拒绝、gzip 炸弹上限、stagedMode 剥 setuid；workflow 全 SHA-pin、`permissions` 最小化、
  `GH_TOKEN` 按步注入、GPG passphrase 走 `--passphrase-fd 0`。
- 两路均**零 P0/P1/P2**。Info 级两条经复核判按设计：`providers.ts` 硬编码 manifest 名 + `dispatch.ts`
  硬编码 `SERVER_INFO.version`（刻意不从 manifest 读，`check-version` 钉根，非漂移）；`http-gateway` 以
  `execute===undefined` 推 `FORWARDABLE_TOOLS`，`gp_capture_view`（PNG 载荷）刻意 stdio-only、`mcpOnly`
  报告不隐藏。均非缺陷。

## 2. 否证 2 条（不是缺陷，但本轮真撞见了，记下判据）

| # | 现象 | 复核 → 结论 |
|---|---|---|
| 1 | updater 套件在全量并行跑时两次报 2 条红，且**红名在两次运行间轮换**：`a real child that ignores the kill…` / `C7 真 unix socket…` / `a daemon that does not report the new version…` | **否证＝负载致假红，非产品缺陷**。单独跑该两文件 30/30 绿；全量套件在无竞争机器上复跑 818/818 绿（rc=0）。判据：红名轮换 + 隔离复跑转绿 ⇒ 是 300ms spawn budget / 750ms socket probe 这类时限断言在并行负载下的假红，不是判据错。不改判据、不加超时。 |
| 2 | `assert-tag-ready.mjs` 无参跑报 rc=2「没给 --repository 无法问 CI 绿没绿」 | **否证＝用法误用，非缺陷**。该脚本是"打新 tag 前"的闸，无参/缺 `--repository` 拒绝是设计（不给放行）。本轮不取号，故不触这条闸；它本轮红不红与 1.31.23 的既有发布态无关。 |

## 3. 门禁实测计数（逐字命令，全绿）

- `npm ci` → rc=0（`found 0 vulnerabilities`）
- `npm run build` → rc=0（tsc 无输出）
- workspace tests（三个真 workspace 各自单独跑，见 §2 否证1 的并行假红）：
  - `glasspane-mcp` → **768/768 pass, 0 fail**
  - `glasspane-install`（installer，`--test-concurrency=1`）→ **353/353 pass, 0 fail**
  - `glasspane-update`（updater）→ **818/818 pass, 0 fail**（干净机器上 rc=0）
- `node scripts/check-version.mjs` → OK，19 位点全 1.31.23
- `node scripts/check-doc-links.mjs` → 32 文档 / 275 内链 / 46 外链，OK
- `node scripts/check-workflows.mjs --self-test` → 48 case 全验证（28 变异须被抓、20 合法形状须沉默）
- `node scripts/check-workflows.mjs` → 5 workflow 文件 clean
- `swift build --package-path engine` → rc=0
- `swift test --package-path engine` → **1621 passed / 0 failed**（`All tests passed`）
- `swift test --package-path engine/probe` → **57 passed / 0 failed**
- `python3 -m pytest -q bridge` → **223 passed, 1 skipped**
- `sh -n install.sh` → rc=0
- 信号闸 `python3 .signal_smoke.py .build/debug/glasspaned` → OK（SIGTERM/SIGINT 自退码 0 且 socket unlink）
- 发布形态闸 `cd mcp-shell && npm run bundle && npm pack --dry-run` → rc=0（384.7 kB，31 文件）
- `node harness/tools/tool-surface.mjs --check` → rc=0（"crossing check ALREADY SPENT" 是常驻噪声，LOC 棘轮为现行守卫，本轮零增长）

## 4. 真机走查（本机有 GUI 会话与权限，能做就做完）

- `glasspaned --state-dir <隔离根> --permissions` → rc=0，`verdict=granted`；accessibility / input-monitoring /
  screen-recording 三席 `granted`，developer-tools 诚实 `unverifiable` 并给 next `<binary> --check-developer-tools`。
  另实测到它自陈「`--permissions` reads no state，这趟点名的 `--state-dir` root 未被咨询、未写」——只读语义有自陈。
  （未按 2026-10-06 的坑写 `GLASSPANE_STATE_DIR=<dir> glasspaned`，用 `--state-dir` 旗标。）
- `glasspaned --check-developer-tools` → rc=1，`verdict=denied`（attach/launch 均 denied），附可执行 next
  （开 系统设置 > 隐私与安全性 > 开发者工具，为本 daemon 二进制勾选后复跑）——受限真实 lldb 探测的诚实陈述。
- **面板 AX `kAXPressAction` 走查（本轮做了）**：`make-app.sh --settings-bin ... --out <隔离目录> --skip-daemon`
  出 `GlassPane.app`（自签通过），`open` 起面板于隔离状态根；自写 Swift AX walker 遍历 262 元素、列出 31 个
  `gp-*` 控件（四席权限卡、`gp-nav-*` 六个侧栏项、`gp-refresh`/`gp-refresh-all`、`gp-verify-developer-tools` 等）。
  **AX press 实测证明非幻影按钮**：压 `gp-nav-updates` 后面板内容从权限页（`gp-perm-*` 11）真切到更新页
  （`gp-update-*` 13），控件是活的。压 `gp-nav-permissions`/`gp-nav-evidence`/`gp-nav-projects` 均返回
  `kAXPressAction result=0`（success）。走查全程用隔离 `--state-dir` 与临时 app 副本，**未触碰真 daemon**
  （真 daemon `GlassPane Daemon.app` PID 34281 / `~/.glasspane` 全程未动，走查完只关掉自己起的那个面板副本）。

## 5. 收口清理

- 本轮自建工作件（`/var/tmp/glasspane-main-check/` 下 ax helper、各闸日志、隔离 state/app 根）全为临时产物，
  收尾删除；`engine/.build` 为可再生物，保留。
- 往轮遗留清理：`mcp-shell/glasspane-mcp-1.31.21.tgz`（gitignored、非追踪的旧 `npm pack` 残留）删除。
- 分支/worktree：开工即只有主树一条、无 `daily/*`/`fix/*`/`backup/*`/`split/*` 残留（上一轮已收口），
  本轮不建临时分支/worktree（纯审查无代码改动），故无可删分支。tag 一个不删。
- 后台进程：本轮起的 swift/installer/updater 测试、AX walker、面板副本均已退出（清理后 `pgrep` 复核空命中；
  另清掉两枚**我自己早前被超时打断的 engine xctest 孤儿** 29423/64639，判据＝cwd 均 `engine/`）。
  归属不明的 Zynthara `mobile/preview` 进程不动（非本会话）。

## 6. 本轮决定 → 依据 → 回滚

- **不取号（1.31.23 保持）**：两路审查零需修缺陷、零代码/契约/文案改动 ⇒ 无可发布内容，取号只会烧号。
  回滚无意义（未动版本线）；若后续需发版，仍走 `node scripts/set-version.mjs <X.Y.Z>` 唯一入口。
- **updater 两条红判负载假红、不改判据**：依据 §2 否证1（红名轮换 + 隔离复跑转绿）。回滚无（未改判据/未加超时）。
- **AX 走查用临时 app 副本 + 隔离 `--state-dir`**：依据不触碰真 daemon / 真档案。回滚无（已删临时件）。

## 7. 未修项

**空。** 本轮发现 0 条需修缺陷；两条撞见的现象均已否证为非缺陷（§2）并留判据。
