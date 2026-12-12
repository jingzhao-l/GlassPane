# 每日审查 2026-12-13 · 记录（发现 0 / 修复 0 / 否证 1 / 未修 0 · 零版本号）

> 真源提示词：`tools/prompts/daily-glasspane-main.md`。范围＝主仓产品面；`harness/` 不审查不改版本。
> 本轮**不取号**：两路只读审查零需修缺陷、零代码/契约/文案改动 ⇒ 无可发布内容，取号只会烧号。
> 1.31.23 已是完整发布态，本轮不动它。

## 0. 开工时读到的状态（判据＝文件字节）

- 开工 HEAD `08a7b6e4`（`docs(harness): 0.15.27 台账`），`git status --porcelain` 空（0 条）——上一轮（12-12 纯审查轮）已完整收口。
- `git fetch origin --prune` 后：无 `origin/daily/main-*`、无 `daily/*`/`fix/*`/`backup/*` 本地分支、worktree 只有主树一条、
  远端只有 `origin/*` 与 `harness/*`。本线无未落地遗留，无需并回。`origin/main...HEAD` = 0/0（与远端齐）。
- 版本线三方实测一致（开工即 1.31.23）：`check-version` 全位点 1.31.23、`git tag` 最高 `v1.31.23`、
  `npm view glasspane-mcp/glasspane-install version` 均 1.31.23 ⇒ 1.31.23 已完整发布。
- Release 态：`gh release view v1.31.23` → `isDraft=false`、`targetCommitish=9349d3cd`、四资产（tar.gz/asc/SHA256SUMS/asc）。
- 开放 PR：`gh pr list --state open` 空。悬挂 draft Release：无。
- 环境：`df -k /Volumes/Eng-Dev` 可用 **~237 GiB**，远高于 4 GiB 门槛，无需清理。

## 1. 两路只读审查（正确性 + 安全信任边界）→ 零需修缺陷

- **正确性路**：三处 `gp_*` 工具面镜像一致——`FrameCodec` 的 `EngineMethod` 13 case 由 `allCases` 派生
  （`capabilityMethods` 去掉 hello/shutdown、`capabilityWireNames` 不再手抄），`mcp-shell/src/tools.ts` 16 项；
  3 个壳专属 pseudo-method 经 `execute===undefined || reachesDaemon` 正确排除。`PngEncoder.suggestedScale`
  按面积开方 ×0.9 折扣后**向下**取一位小数、钳 `[minScale=0.1, 1]`，与 `EngineCore.payloadTooLargeRemedy`
  的下界自指修复一致（建议钳在下界时改指"分窗口/分区域再看"，不再自指死循环）。错误路径恒三字段
  `{code,message,remedy}`（`ToolErrorText` 三字段 + `formatToolErrorShape`）。
- **安全路**：socket 信任分层干净——`SocketDirectoryRule.enforce` 先排 chmod 动作（拒家目录/`/`/相对分量）、
  拒符号链接叶子、拒非目录叶子、`bindWithPrivateMode` 在 `umask(0177)` 下 bind 再 chmod(0600)、验 owner uid、
  走祖先（world/group 可写须带 sticky）；`SocketNameOwnership` bind 后按 (st_dev,st_ino) 记账、unlink 前三态判归属。
  更新器 gate 8 把签名锚定在**钉死的 primary fingerprint**（`PINNED_PRIMARY_FINGERPRINT`）+ 一次性 GNUPGHOME +
  `LC_ALL=C`，两半都核（导入键含该指纹 ∧ VALIDSIG 读回该指纹），坏签名不可 consent 覆盖。tar 读取器拒
  symlink/hardlink/device/fifo、解压上限 1 GiB、`stagedMode` 剥 setuid/组写位。`resolveWithin`+`assertPrivateRoot`
  拒符号链接根、验 0700。`http-gateway` 硬绑 loopback、拒 `0.0.0.0`/`::`、bearer token 最小长度 + 定时安全比较。
  信号生命周期仍是 sigwait + 早期 `pthread_sigmask(SIG_BLOCK)`、SIGPIPE 忽略、SIGINT/SIGTERM 复位 SIG_DFL（未回退）。
- 两路均**零 P0/P1/P2**。上一轮（12-10 `4534d371`）修的 3 条 remedy/契约缺陷逐条回代码复核**均仍落地**
  （`payloadTooLargeRemedy`/`PngEncoding.minScale` 在、`escapeTerminalControl` 含 `\u0080-\u009f`、`gp_observe` 披露）。

## 2. 否证 1 条（不是缺陷，但本轮真撞见了，记下判据与归属）

| # | 现象 | 复核 → 结论 |
|---|---|---|
| 1 | `ci.yml` 的 `Harness contract (upstream opencode)` 通道（run `48947285636`，`hook-liveness vs upstream (latest)` job）自 12-12 起红：探针以 exit 2「测不了」拒绝，报的因是「`$HARNESS_UPSTREAM_CHECKOUT` 指向的检出缺失或不可读」 | **成立＝上游换地板（真漂移），但归属 harness 线，且不挡本仓发版**。实测：pin `anomalyco/opencode@v1.18.32`、上游最新 `v2.5.1`；job 第 6 步 Fetch 成功（`fetched anomalyco/opencode@v2.5.1`、`version from packages/cli/package.json: 2.5.1`），第 8 步探针报 `missing …/packages/plugin/src/index.ts`——检出在、也可读，真相是上游 v2 删掉了整层插件地板（钉住的 `hooksFile` 不在）。这正是这条 lane 要答的"上游换地板→冻结升级"，却被探针**误诊**成管道故障（文案说"检出缺失/不可读"）。判据与归属：探针语义在 `harness/tools/hook-liveness.mjs`（exit-2 的措辞把"检出缺失"与"钉住文件已不存在"混为一谈），归 10:30 那条 harness 线（改它会与那条线的金样/tag 撞车），本轮不碰 `harness/`。**不挡发版**：`assert-tag-ready.mjs` 只问 `ci.yml`（默认 `WORKFLOW_DEFAULT='ci.yml'`），HEAD 上 `ci.yml` 最新一条 success（run `48947285647`）。同因同形已在 1.31.23 的 CHANGELOG 记过。 |

## 3. 门禁实测计数（逐字命令，全绿）

- `npm ci` → rc=0（`found 0 vulnerabilities`）
- `npm run build` → rc=0（tsc 无输出）
- `npm test --workspaces --if-present` → rc=0，三个 workspace：`glasspane-mcp` **768/768**、`glasspane-install` **353/353**、`glasspane-update` **818/818**，全 0 fail
- `node scripts/check-version.mjs` → OK，全位点 1.31.23
- `node scripts/check-doc-links.mjs` → 32 文档 / 275 内链 / 46 外链 / 530 表格，OK
- `node scripts/check-workflows.mjs --self-test` → rc=0；`node scripts/check-workflows.mjs` → 5 workflow 文件 clean
- `swift build --package-path engine` → rc=0
- `swift test --package-path engine` → **Executed 1626 tests, with 5 skipped, 0 failures**（`All tests passed`）
- `swift test --package-path engine/probe` → **Executed 58 tests, with 1 skipped, 0 failures**
- `python3 -m pytest -q bridge` → **223 passed, 1 skipped**
- `sh -n install.sh` → rc=0
- 信号闸 `cd engine && python3 .signal_smoke.py .build/debug/glasspaned` → `SIGNAL SMOKE OK`（SIGTERM/SIGINT 自退码 0 且 socket unlink）
- 发布形态闸 `cd mcp-shell && npm run bundle && npm pack --dry-run` → rc=0（385.1 kB，31 文件）
- `node harness/tools/tool-surface.mjs --check` → rc=0（"crossing check ALREADY SPENT" 是常驻噪声，LOC 棘轮为现行守卫，本轮零增长）
- `node harness/tools/surface-semantics.mjs --check` → rc=0（0 hit）；`product-surface.mjs --check` → 6644 agreement / 0 problem；`brand-surface.mjs --check` → 0 drift

## 4. 真机走查（本机有 GUI 会话与权限，能做就做完）

- `glasspaned --state-dir <隔离根> --permissions` → rc=0，`verdict=granted`；accessibility / input-monitoring /
  screen-recording 三席 `granted`，developer-tools 诚实 `unverifiable` 并给 next `<binary> --check-developer-tools`。
  另实测到它自陈「`--permissions` reads no state，这趟点名的 `--state-dir` root 未被咨询、未写」——只读语义有自陈。
  （未按 2026-10-06 的坑写 `GLASSPANE_STATE_DIR=<dir> glasspaned`，用 `--state-dir` 旗标。）
- **面板 AX `kAXPressAction` 走查（本轮做了）**：`make-app.sh --settings-bin engine/.build/debug/glasspane-settings --out <隔离目录> --skip-daemon`
  出 `GlassPane.app`（自签通过），`open -n … --args --state-dir <隔离根>` 起面板；自写 Swift AX walker
  （三参 `AXUIElementCopyAttributeValue`，见 smoke.md 2026-12-12 那条的坑）遍历 **128 元素、列出 28 个 `gp-*` 控件**
  （四席权限卡 `gp-perm-*`、六个 `gp-nav-*` 侧栏项、`gp-refresh`/`gp-refresh-all`、`gp-verify-developer-tools` 等）。
  **AX press 实测证明非幻影按钮**：压 `gp-nav-updates` 返回 `AXError 0` 后面板内容从权限页（`gp-perm-*` 9）真切到
  更新页（`gp-update-*` 12）；压 `gp-nav-evidence` 切到证据页（`gp-refresh-evidence` 在）；压 `gp-nav-permissions`
  切回权限页（`gp-perm-*` 9）。控件是活的。走查全程用隔离 `--state-dir` 与临时 app 副本，**未触碰真 daemon**
  （真 daemon PID 37387 / `~/.glasspane` 全程未动，evidence 目录 582 条完好；走查完只关掉自己起的那个面板副本，两次 `pgrep` 复核空命中）。

## 5. 收口清理

- 本轮自建工作件（`/var/tmp/glasspane-main-check/` 下 ax helper 源码+二进制、各闸日志、隔离 state/app 根）全为临时产物，
  收尾删除；`engine/.build` 为可再生物，保留。
- 分支/worktree：开工即只有主树一条、无 `daily/*`/`fix/*`/`backup/*`/`split/*` 残留（上一轮已收口），
  本轮不建临时分支/worktree（纯审查无代码改动），故无可删分支。tag 一个不删。
- 后台进程：本轮起的 swift/npm 测试均已退出（两次 `pgrep` 复核）；AX walker 与面板副本已退出。
  归属不明的长命进程不动：本机常驻的多枚 Chrome/playwright `--user-data-dir=/Volumes/Eng-Dev/.dev-runtime/…`
  与 `~/.wp5-config-cli…` 进程（etime 18h–1d+，非本会话起的，属别的会话/运行时），真 daemon `GlassPane Daemon.app`
  PID 37387（本产品的后台服务，按设计常驻），均不动。

## 6. 本轮决定 → 依据 → 回滚

- **不取号（1.31.23 保持）**：两路审查零需修缺陷、零代码/契约/文案改动 ⇒ 无可发布内容，取号只会烧号。
  回滚无意义（未动版本线）；若后续需发版，仍走 `node scripts/set-version.mjs <X.Y.Z>` 唯一入口。
- **harness-contract 红交 10:30 线、本轮不碰 `harness/`**：依据 §2（探针误诊属 harness 探针语义；改它会撞那条线的金样/tag）；
  且它不挡发版（`assert-tag-ready` 只问 `ci.yml`）。回滚无（未动 `harness/`）。
- **AX 走查用临时 app 副本 + 隔离 `--state-dir`**：依据不触碰真 daemon / 真档案。回滚无（已删临时件）。

## 7. 未修项

**空。** 本轮发现 0 条需修缺陷；唯一撞见的现象（harness-contract lane 红）已复核为上游真漂移且归属 harness 线（§2），
本仓产品面无对应缺陷可修。
