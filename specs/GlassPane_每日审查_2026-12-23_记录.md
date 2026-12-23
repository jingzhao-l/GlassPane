# GlassPane 每日审查 · 2026-12-23 记录

本档只新增，不改历史结论。

## 开工盘

- 开工 HEAD：`ca0d4db9`（[gp] chore(kernel): 追平 iterate-kernel 0.1.24 -> 0.1.25）。
- 整树 `git status --porcelain` 空；worktree 仅主树；本地分支仅 `main` + 两条 `backup/*`（stash 快照，条件性保留）；远端非 split 分支仅 main + 两条 backup。
- 版本线 `1.31.24`；tag/Release/npm 三格在 1.31.24 上齐（上一轮 12-22 已收口）。

## 上一轮遗留（本轮必须收）

`ca0d4db9`（内核 0.1.24→0.1.25 追平）落在 main 后，**没重记两道金样、没追两处文档戳记**，
于是 HEAD 的 `ci.yml` 三条 lane 红：`harness rulers`（fork-diff/tool-surface 金样）、
`public docs`（check-doc-links 两处 0.1.24 戳记）、`root workspace gate`（一条断言"主仓
文档闸不该红"因此连带红）。本轮全部收掉：

1. `fix(docs)` `22615c88`：`harness/README.md:76` 与
   `harness/glasspane-harness/docs/kernel-integration.md:201` 的内核戳记 0.1.24→0.1.25
   （与 42fb0380 同形；真源 `kernel-pin.json.version`=0.1.25）。反向：翻回 0.1.24 即
   `check-doc-links` 具名红，按 sha 复原转绿。
2. `chore(harness)` `8de441f1`：`fork-diff.json` 与 `tool-surface.json` 金样补记 0.1.25
   （fork-diff 四桶计数逐字未变 4625/299/143/1708＝纯 hash 移动；tool-surface 只 kernel
   attribution 号移动，占比闸不动）。只补记不取号（金样那一半不花钱）。

`8de441f1` 后 HEAD 的 `ci.yml` 仅剩 `harness rulers` 里的 **`release-artifact`** 一格红：
split-main（`83f968bc`）≠ 主干子树（`589213e9`），因内核 0.1.25 把 fork 子树推进过了已发布的
不可变 tag `v0.15.27`。这把尺子住在 `ci.yml` 的 harness-rulers lane，`release.yml` 的第一步
`assert-ci-green` 读整条 `ci.yml`，故它红＝按住主仓发版。

**这格不是本轮能自己清掉的**：清它只有一条路——切一个新的 harness 号把 0.1.25 子树一起带走，
而那是 harness 每日 10:30 线的活（其 prompt 第 21 条 ④：主仓在 tag 之后改了子树非台账文件，
harness 线取号时一起带走）。本任务硬口径明令「不改 harness/ 内容或版本」。历史同形两次都是
harness 先切号、主仓后发：`0.15.27`(12-12) 先于 `release:1.31.24`(12-22)；`0.15.10` 先于
`1.31.17`。故本线把产品面改完、把金样与文档收干净、把产品缺陷修完，**发版交给 harness 线
吸收 0.1.25 之后的那一轮**（届时 main 已含本轮全部修复，直接取号即可）。

## 本轮审查发现与修复（发现 N 条＝修 N 条）

两路审查（正确性 bugbot / 安全 trust-boundary）均无 P0/P1。安全侧确认 trustSocket 与
updater 签名/校验 fail-closed、error 三字段、install.sh 下游钉 tag+GPG——均按设计。

**唯一真缺陷（P2，潜在）——summary 长度单位错，一个契约两个判决：**

- 位置：`engine/Sources/GlassPaneEngine/EvidenceModels.swift` 的 `DecisionLogEntry`
  summary 上限判定。旧代码用 `summary.utf16.count <= 2048`，注释断言"zod 的 max 量 UTF-16
  码元"。**实测证伪**：装好的 `iterate-kernel@0.1.25`（zod 4.6.7）的 `z.string().max(2048)`
  数的是**码点**（`Array.from(value).length`）——内核收下 1100 个 emoji 的 summary
  （1100 码点 / 2200 UTF-16 码元），Swift 按 utf16 会错拒；内核拒 1500 个组合 `é`
  （3000 码点 / 1500 字素簇），Swift 按 utf16(=3000) 也拒但字素簇单位会错收。
  内核 0.1.25 的 fixture 注释与 dist 注释都写明"码点计"。
- 影响：目前无生产调用方校验账本行（`DecisionLogEntry` 仅 `EvidenceModels.swift` 与测试用），
  故是潜在 P2；一旦 daemon 开始校验账本行即变 P0（链哈希覆盖被放行的字节）。
- 修：改 `summary.unicodeScalars.count`（码点），更正三处注释。**payload 侧不改**——
  实测内核 payload 用的是 `canonical.length`（UTF-16 码元），Swift 的 `canonical.utf16.count`
  与之同单位，正确。
- 测试：`DailyRound20261022VerdictTests` 的 emoji 夹具重写为码点边界（2048 emoji 收 /
  2049 拒 / 1500 组合é 拒），并去掉了为旧 UTF-16 夹具而设的 `bound % 2 == 0` 前提；
  `mcp-shell/test/kernel-validator-bound.test.mjs` 把空转的 `validator % 2 == 0` 换成直接拿
  装好的内核验证器实测码点单位。
- 反向：把 `unicodeScalars.count` 换回 `utf16.count` → 码点夹具具名红
  （`summaryTooLong(4096)` vs 收下、`summaryTooLong(4098)` vs `summaryTooLong(2049)`），
  按备份 + sha 复原转绿；mcp-shell 那条把 `validator+1` 改 `validator` → 具名红，复原。
- 全量复跑：engine `swift test` 1626 passed / 5 skipped / 0 failures；mcp-shell 768/768。

## 本机真机项（能做的做完）

- `glasspaned --state-dir <临时根> --permissions`：三张可量席位（accessibility /
  input-monitoring / screen-recording）均 granted，developer-tools 如实 unverifiable
  （TCC 无查询 API）；状态根未被读写（隔离成立）。

## 决定与依据

- **取号**：本轮产品面只有一处内部契约一致性修复（无状态字段/退出码/CLI 参数/bin 声明变化），
  属 patch。但因 `release-artifact` 按住发版（见上），本轮**不切主仓 tag**——发版与 harness
  线吸收 0.1.25 同步进行；届时取 1.31.25。
- **金样重记**：`--record` 仅用于本轮自己的有意变化（内核 0.1.25 追平的 hash 移动），计数未动。
- **不动 harness 版本**：本任务硬口径 + harness 10:30 独立线。
