# GlassPane 每日审查 · 2026-12-28 记录

本档只新增，不改历史结论。

## 开工盘

- 开工 HEAD：`5987b83b`（[gp] docs(harness): 2026-12-27 SYNCLOG —— 0.15.31 三格实测），已推 origin/main。
- 整树 `git status --porcelain`：空（干净）。
- worktree 仅主树；本地分支 `main` + 两条 `backup/*`（stash 快照，条件性保留）；远端 main + 两条 backup。
- 版本线 `1.31.26`；tag `v1.31.26`/Release/npm 三格齐；registry 两包实测 `1.31.26`。
- 可用空间 782 GiB，远过 4 GiB 门槛。
- 开工 CI：main HEAD 的 `CI` run 52052594571 在 03:47Z 红在 `harness rulers`（`release-artifact` 读旧
  split，split main 尚未推 0.15.31）；10:30 harness 线已于之后推完 split main（`e83d2a10`）与 tag
  `v0.15.31`（`a60f7ed8`），本轮 `gh run rerun --failed` 转绿（10/10 job success）。

## 本轮缺陷：2 条（均已修、有测试、进 main、随 1.31.27 发出）

### D1（P1，engine）长度上限单位分歧：Swift 按 UTF-16 码元 / 内核与 zod 按码点

- 根因：内核 0.1.26（iterate-skill 提交 `50145da7`）把三处字符数上限（summary 截断、payload 上限、
  transcribe payload）从 UTF-16 码元统一到 `codePointLength`（码点）；zod 4.6.7 的 `.max()` 实测也数码点
  （`$ZodCheckMaxLength` 走 `util.codePointLength`，实测 256 个 emoji 收、512 个组合序列拒）；
  JSON Schema 的 `maxLength` 规范即码点数。Swift 侧 `ParamValidation.length` 仍用 `utf16.count`、
  `EvidenceModels` 的 payload 上限与 `ArchiveFieldBounds` 截断也按码元。
- 失效模式：5000 个 emoji 的 payload（5000 码点 / 10000 码元）内核收下，Swift 按 utf16 会**错拒**；
  600 个 emoji 的 state 值（600 码点）被 `bounded` 错截成 "… (1200 UTF-16 units total)"；
  256 个 emoji 的 displayName（256 码点）会被 daemon 错拒，而壳与发布面都收下。
  12-23 的台账写过"payload 侧不改，实测内核用 canonical.length"，那条实测基于 0.1.25；0.1.26 起不成立。
- 修：`ParamValidation.length` 改 `unicodeScalars.count`（码点），另立 `utf16Length` 只给 `NSRange`
  与精确 id 长度用；`DecisionLogEntry.validateInvariants` 的 payload 上限改 `canonical.unicodeScalars.count`；
  `ArchiveFieldBounds.bounded` 改按码点截（`*MaxCodePoints` 常量 + "code points total" 文案）。
  同批更正四处过时主张：`ParamValidation.length` 注释、`RecipeLoader.nameMaxLength` 注释、
  `ProjectRegistry.displayName/bundleId` 拒绝文案、`ProjectRegistryTests` 的 astral 断言。
- 测试：`Qoder20261019ProducerBoundsTests` 三处、`Qoder20261024EngineStorageTests` 一处改写为码点契约；
  新增 `testPayloadBoundIsCountedInCodePointsAsTheKernelCountsIt`（5008 码点收 / 8193 拒并报文码点数）。
- 反向验证（具名变红，备份核回 sha 相等）：
  - `length` 改回 `utf16.count` → `testSelectorLengthIsJudgedInCodePointsNotGraphemesOrUnits`、
    `testOptStringRejectsOverCapCodePointsAndKeepsExactCapValues`、
    `testDisplayNameCapCountsCodePointsLikeThePublishedReader` 三条红；
  - payload 改回 `utf16.count` → 新用例红（`payloadTooLong(10008)`）；
  - `bounded` 改回 UTF-16 截断 → `testTruncationNeverSplitsAnAstralCharacter` 红（600 emoji 被错截）。

### D2（P2，mcp-shell 测试）`tools.test.mjs` 的 abandoned-trail-turn 用例在负载下假红

- 现象：本轮整树跑 `npm test --workspaces` 时，`an abandoned trail turn does not let a report
  overtake an outstanding act` 报 `GP_E_ENGINE_TIMEOUT`（report 收到的是 500ms 超时，不是报告正文）。
  单独跑 5 次中 1 次复现，当时本机 load average ≈193（`uptime` 实测）。
- 根因（测试调度，不是产品并发缺陷）：`flushSettled()` 无条件空转 **50 个 `setImmediate` tick**，
  不看帧是否已落线。report 的首帧是在这次排空*期间*被写上的，`engine.call` 的 500ms deadline
  也在那一刻起跑；机器负载高时 50 个 tick 能超过 500ms，于是 `io.respond()` 到达之前
  `onDeadline` 已把调用 settle 成 `GP_E_ENGINE_TIMEOUT`。这与 11-13 `1a7a4053` 修过的是同一条
  「对照测的是调度器」的病，只是这次红在 deadline 而非 `framesSent(io)[2]` undefined。
- 修：`flushSettled()` 换成 `drainUntilFrameCount(io, count)`——**事件驱动**：帧数够了立刻停，
  上限 50 tick 只防回归（帧永不落地时给具名断言红而不是挂起）；该用例 `makeEngine({ timeoutMs: 5_000 })`
  放宽 deadline（这个用例每个回复都由测试自己喂，测的是次序不是期限；500ms 默认值在
  `consumer-consistency.test.mjs` 有真实断言，未动）；并补一条具名断言
  `framesSent(io).length === 3`，帧缺席时报的是「report 的帧没落线」而不是 `undefined.method`。
- 反向验证（具名变红，备份核回 sha 相等）：
  - `drainUntilFrameCount` 上限改 0 → `AssertionError: the report's frame landed within the drain:
    the turn was released and the read went out`（actual 2 / expected 3）红；
  - 修后连跑 10 次全绿（负载 148–193 下），修前 5 次中 1 次红。
- 注：该用例不是产品缺陷——`tools.ts` 的 turn 排序语义未动；只动测试文件 `mcp-shell/test/tools.test.mjs`。

## 版本判断

patch 1.31.26 → 1.31.27：四条判据一条没碰（状态文件字段没动、退出码集合没动、CLI 参数没动、
npm 包 `bin` 声明没动）。`node scripts/set-version.mjs 1.31.27` 改 15 处位点，`check-version` 绿。

## 本轮决定（留痕）

- **取号 patch 1.31.27**：D1 是跨语言契约单位分歧的缺陷修复，无契约/schema 形状变化、无新增对外行为面，
  按 patch 取号。回滚：`node scripts/set-version.mjs 1.31.26`（若未推）。
- **重记 tool-surface 基线**：本轮在 `engine/Sources` 有意改 4 个文件，engine LOC 从 33833 涨到 33837
  （+4 行）。按提示词正文第 3 步的允许动作，单独一笔 `chore(harness): 面 A 基线补记 …` 重记
  `harness/contracts/tool-surface.json`（金样，不是 fork 本体）。回滚：`git revert <该笔>`。
- **不改 harness/ 内容与版本**：`fork-diff` / `brand-surface` / `product-surface` / `surface-semantics`
  四把尺子实测全绿，不动。
- **真机项**：`glasspaned --state-dir <隔离根> --permissions`（三席 granted、developer-tools
  unverifiable）、`--check-developer-tools`（该席如实 denied）、面板 AX `kAXPressAction` 走查
  （`.p4i4_smoke.py --skip-drag`，四卡全 PASS，developerTools 徽标恒未验证）本轮已跑，详见
  `engine/smoke.md` 2026-12-28 条。
