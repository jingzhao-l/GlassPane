# GlassPane 每日审查 · 2026-12-27 记录

本档只新增，不改历史结论。

## 开工盘

- 开工 HEAD：`89f042ca`（[gp] chore(kernel): 追平 iterate-kernel 0.1.27，12-26 14:28 提交、已推 origin/main）。
- 整树 `git status --porcelain`：8 个脏文件，全在 `harness/` 下（`fork-diff.json` / `tool-surface.json` /
  两份 README / `docs/install.md` / `packages/opencode/package.json` / `product.json` / `scripts/install.sh`，
  mtime 12-26 21:16–21:17）。**这是 10:30 harness 那条线的未提交批次**：机械地把 harness 版本
  0.15.30→0.15.31、`product.json` 的 curl 钉点同步到 `v0.15.31`，并按 kernel 0.1.27 重记 fork-diff
  四文件 hash 与 tool-surface 的 `kernel.version`（0.1.26→0.1.27）与 `observedAt`（12-25→12-26）。
  无活跃进程持有它（`ps`/`lsof` 实测零命中；崩溃在 12-26 晚间、10.5 小时前）。**本轮未混提、未
  checkout/reset/stash，保持原状**；它缺一步 `bun install`（`bun.lock` 仍嵌 0.15.30，`product-surface`
  判红点名）——这是那条线自己的半成品。
- worktree 仅主树；本地分支 `main` + 两条 `backup/*`（stash 快照，条件性保留）；远端 main + 两条 backup。
- 版本线 `1.31.26`；tag `v1.31.26`/Release/npm 三格齐（12-26 已收口）；registry 两包实测 `1.31.26`。
- 可用空间 821 GiB，远过 4 GiB 门槛。

## 本轮性质：审查轮（零产品缺陷、零取号）——以及为什么本轮**不**发版

### 产品面审查结论：零缺陷

本轮对主仓产品面（engine / mcp-shell / installer / updater / bridge / scripts / workflows / install.sh）
做了正确性与信任边界审查（两路子代理因环境 TPM 配额耗尽未返回，改由主代理逐点直查，下列每条都核到字节）：

- **gp_* 工具三处一致性**：mcp-shell 16 枚 gp_* 工具；daemon `EngineMethod` 13 个线名
  （`FrameCodec.swift:74-81`，`capabilityWireNames` 从表派生、不手抄）；`gp_project_*`/`gp_recent_reports`/
  `gp_export_evidence` 是 shell-only 工具（操作文件/会话，非 daemon 方法，按设计，不是 GUI-无-daemon 能力）。
  `mcp-shell/test/method-table.test.mjs` 3 条具名断言正是量这张表的一致性，build 后 3/3 绿。
- **socket 0600 + 无 peer 鉴权**：`trustSocket`（`mcp-shell/src/engine-client.ts:252`）在**第一字节写出前**
  跑（`:2171`），对符号链接取 `lstat`、对目录取 `stat`，拒绝分支给可执行 remedy；probe socket 的 0600 在
  `bind` 那一刻成立（`ProbeSocketServer.swift:165`，不靠后置 chmod 补）。
- **结构化错误三字段**：`{code,message,remedy}` 恒三字段，多个专测（`daily-20261020` 的
  `describeFetchFailure never emits a two-field error`、`daily-20261028-gateway-error-shape`、
  `daily-20261022-shell-remedies` 等）逐支断言。
- **更新器 needs-consent 三道门**：每道都给得出动作（面板「Install update」按钮 + `--consent major` CLI），
  且正确拒绝 `--auto --consent major`（调度不能替人确认，`updater/lib/apply.js:1793-1803`）。
- 产品面自 v1.31.25 起的唯一真逻辑改动是 `EvidenceModels.swift` 的 summary 长度按码点计（`a8fa8c4f`，
  追平内核 zod `.max`），有 1100-emoji 与 1500-combining-é 两条具名对照测试（`DailyRound20261022VerdictTests.swift:346-361`）。
  其余全是版本号字面替换。

### 为什么本轮不发版（结构性钳制，不是"决定不修"）

`origin/main` 的 HEAD `89f042ca` 那笔 CI（run 51909275926）**红两条**，且都源于**上一轮**（12-26）的
kernel 0.1.27 追平把 fork 子树字节推进过已发布不可变 tag `v0.15.30`：

1. **`public docs` 红**：`check-doc-links` 判 `harness/README.md:76` 与
   `harness/glasspane-harness/docs/kernel-integration.md:201` 的内核版本戳记仍写 0.1.26（真源
   `kernel-pin.json` 是 0.1.27）。
2. **`harness rulers` 红**：`fork-diff --check` 报 4 文件 hash 移动（bun.lock / packages/opencode/package.json /
   kernel-conformance.json / kernel-pin.json，kernel 0.1.27 追平所致，未同批 `--record`）；`release-artifact`
   报 fork 子树（`276df106`）≠ 已发布 `v0.15.30` 的树（`e9f40dc6`）——那 4 文件正是差异面。

`scripts/assert-tag-ready.mjs` 要求被 tag 那笔 sha 的 `ci.yml` success，而 `harness-rulers` lane 里住着
`release-artifact`，所以**只要 fork 子树 ≠ 已发布 tag，主仓任何 tag 都发不出去**。清掉这条红的唯一路径是
让 harness 侧切一个把 fork 子树装进去的 tag（0.15.31）。

**这条红的归属与处置，已有明确先例与显式委托**：`89f042ca` 自己的提交正文写着——
> harness 侧的 split/tag 吸收由 10:30 那条每日线完成（本条只把 fork 子树的依赖与 pin 改到同号，未跑该侧 release-artifact）

即上一轮主仓线**显式把** harness 的 split+tag 交给 10:30 线。而 10:30 线的 0.15.31 批次正在
工作树里（未提交、半成品，缺 `bun install`）。12-26 那轮主仓线"补完 harness 0.15.30"的前提是：0.15.30
的内容已被 harness 线**自己 commit**（`68cda4c8`）、版本号**已经是** 0.15.30（"不升 harness 版本号"）——
那是一种"崩在 push 前的发布形态补完"，不是"替另一条线取新号"。本轮不同：工作树里那批是**升号到 0.15.31**，
而这恰好违反本任务硬约束「不改 `harness/` 内容或版本」以及「不替别人提交未提交批次」，且会与 10:30 那条线
（约 3 小时后、带着它自己的上下文跑）**抢同一个 `v0.15.31` tag 与 npm 包**——两路并发取同一号。

因此本轮**不动 `harness/`**，把这条红的归属与判据写在这里，交给已存在的收件人（10:30 每日线；其批次已在
工作树里、有活跃调度）。这不是"无收件人的降级"：收件人存在、会跑、且工作已经在它自己手里。

### 本轮实际产出

- 真机核对（本机有 GUI 会话，必做）：`glasspaned --state-dir <隔离根> --permissions`（三席 granted、
  developer-tools unverifiable）+ `--check-developer-tools`（该席如实 denied）+ 面板 AX `kAXPressAction`
  六枚 nav 全 ok、徽标与 daemon 读数逐字一致。详见 `engine/smoke.md` 2026-12-27 条。
- 版本线维持 1.31.26（无产品代码改动、无对外行为面变化，不发号）。

## 收口后仍待发生的一件事（属 10:30 线，判据在此）

`origin/main` HEAD 的 CI 两条红（doc-links 两处 0.1.26 戳记、harness rulers 的 fork-diff 四文件 hash +
release-artifact 子树≠tag）只能由 **harness 线切 `v0.15.31`** 清掉：那一版把 fork 子树（kernel 0.1.27）装进去，
split 推 split 仓 main、tag 推上去，之后主仓 `release-artifact` 转绿，下一次主仓 tag（届时 HEAD 需再有一笔
把两处 0.1.26 戳记改 0.1.27 的提交）即可发 1.31.27。本轮的 smoke.md 记录与本节判据即为那一步的输入。
