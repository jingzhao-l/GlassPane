# GlassPane 每日审查 · 2026-12-26 记录

本档只新增，不改历史结论。

## 开工盘

- 开工 HEAD：`68cda4c8`（[gp] release(harness): 0.15.30 —— 上一轮 harness 线的发布提交，本地已做未推）。
- 整树 `git status --porcelain`：2 个脏文件（`harness/glasspane-harness/README.md` / `README.zh-CN.md`，
  mtime 12-26 07:39，另一 lane 的未提交批次；本轮未混提、保持原状、最终按原样提交为诚实追平，见下）。
- worktree 仅主树；本地分支 `main` + 两条 `backup/*`（stash 快照，条件性保留）；远端 main + 两条 backup。
- 版本线 `1.31.25`；tag `v1.31.25`/Release/npm 三格齐（12-24 已收口）。
- 可用空间 831 GiB，远过 4 GiB 门槛。

## 上一轮遗留（本轮必须收）

开工即发现 `origin/main`（`3bd4783a`，12-24 那笔 kernel 0.1.26 追平）**CI 红**，两条：
1. mcp-shell job 红——`mcp-shell/package-lock.json`（嵌套 lock）的 `iterate-kernel` 仍是 0.1.25，
   而 `mcp-shell/package.json` 已抬到 0.1.26，`npm ci`（在 mcp-shell/ 里读嵌套 lock）EUSAGE 判红。
2. harness rulers 的 `release-artifact` 红——kernel 0.1.26 把 fork 子树推进过已发布不可变 tag
   `v0.15.29`，且本地 HEAD `68cda4c8`（harness 0.15.30 发布提交）**未推、未 split、未 tag**，
   是上一轮（12-25）会话在 push 前中断留下的半收口。

**跨线依赖的判定**：`assert-tag-ready` 要求本线要发的那笔 commit 的 `ci.yml` success，而
`harness-rulers` lane 住着 `release-artifact.mjs`（要求「已发布 harness tag 的树 == 主干子树」）。
kernel 0.1.26 的字节已进主干，不完成 harness 0.15.30 的 split+tag，主仓 `release-artifact` 永远
绿不了、本线永远发不出版。**这不是"替 harness 线发版"**：0.15.30 的内容（`68cda4c8`）是 harness 线
自己已 commit、已跑闸、已写 SYNCLOG 的一轮，只是崩在 push 前；本轮做的是把它 push/split/tag 的
发布形态补完（不新增 harness 功能、不升 harness 版本号），从而解掉对本线的钳制。

## 本轮审查发现与修复（发现 N 条＝修 N 条）

- **D1（P1，mcp-shell，已修 `aa5882c3`）嵌套 lock iterate-kernel 追平 0.1.26**。失效模式与修法见
  CHANGELOG 1.31.26；反向验证：spec 改回 0.1.25 → 守卫第 198 条具名变红并打 drift 行，备份核回后
  sha 相等（`581cb66d…`）。CI run 642 的 mcp-shell job 实测 `success`。
- **D2（P1，harness 金样，已修 `4ea2e539`）README 分叉计数陈旧 + brand-surface 血缘未随诚实测试重记**。
  上一轮 `68cda4c8` 重记了 fork-diff.json（4 文件 hash 从 4625/299 移动），但 README 正文仍写旧数；
  且 brand-surface 血缘因一处**诚实的** managed-config 固定点测试（`config.test.ts` 的
  `not.toMatch(/(^|[\\/])opencode$/)` 归因断言，被 `forkTextFiles` 计入血缘求和）从 9716 长到 9717，
  上一轮未同批重记。本轮：README 数字对齐 + fork-diff README-hash 重记 + brand-surface `--lineage-note`
  重记，三处同批。反向验证：README 改回旧数 → fork-diff 报 README hash 移动红；brand-surface 血缘
  记 9716 而实测 9717 → `✗ lineage occurrences grew` 红。

审查另由两路子代理（正确性 / 供应链安全）复核本轮 4 笔 authored 改动，结论见汇报。

## 发版

- **版本判断：patch 1.31.26**。四条判据（状态文件字段/退出码集合/CLI 参数/npm bin 声明）一条没碰。
- `set-version 1.31.26`：15 处位点 + 2 lockfile（根 + mcp-shell 嵌套）统一；`check-version` 绿。
- 三格：tag `v1.31.26`（签名）→ Release（非草稿、target `f3713a0e`、4 资产含 `.asc`）→ npm
  （`glasspane-mcp` + `glasspane-install`，dispatch `--ref v1.31.26`）。归档 `--verify` 841 条目、
  0 harness、SHA256 与 GPG 逐字核过。

## 真机

见 `engine/smoke.md` 2026-12-26 条：`--permissions` 三席 granted / developer-tools unverifiable；
`--check-developer-tools` 如实 denied；面板 AX `kAXPressAction` 六枚 nav 全 ok、徽标与 daemon 读数一致。

## 审查子代理复核（正确性 + 供应链安全）

- **安全（供应链）**：无发现。逐条核过：嵌套 lock 的 iterate-kernel integrity 与 registry 一致
  （带 SLSA provenance）、只动了 iterate-kernel 那一块（无其他依赖 integrity 变化）、版本位点全是
  `1.31.25→1.31.26` 字面替换、无密钥泄漏。
- **正确性**：回 1 Low + 2 Nit，逐条核到字节后处置如下（**均不改，附依据**）：
  - **Low/Nit：`harness/contracts/{fork-diff,brand-surface}.json` 的 `observedAt=2026-12-26` 与 README
    正文「recorded 2026-12-25」/`lineageNote`「2026-12-25」日期不一致。** 核实：这两个金样是
    **父仓侧**测量基线（`harness/contracts/`，是 `glasspane-harness/` 的**兄弟目录**，不在发布子树
    内），`observedAt` 如实记的是本轮重记的那天（12-26），README 正文引的 12-25 是这些计数最初
    建立的日期（`68cda4c8`）——两个日期各自为真，指的**不是同一个事件**。且 `product-surface.mjs:773`
    只断言 README 含**无日期**的计数行（`expectedLine` 里没有日期），从不拿 README 的日期比
    `observedAt`。故不改：为一条**不计门禁、不影响发布物字节**的散文日期去改子树 README 会触发
    `subtree split` 重切 + 烧一个 harness 版本号，代价与收益不成比例；harness 线的日期口径留给
    10:30 那条线按它自己的节奏对齐（本轮硬约束「不改 harness/ 内容或版本」）。
  - **Nit：CHANGELOG 1.31.26「声称 12-26 真机核对」——假阳。** 核实 1.31.26 条目正文（第 6-26 行）
    **不含** smoke/真机/feed30e2 任何字样；smoke 核对是 `feed30e2` 这一笔**自己提交信息**里的，与
    CHANGELOG 条目无关。子代理把 commit message 与 CHANGELOG 混读了。无需改。
