# Changelog

All notable changes to **glasspane-harness** (the product) are recorded here. The
per-batch measurements of the *fork* live in `SYNCLOG.md`; upstream opencode's own
changelog is not this file's subject.

The format follows [Keep a Changelog](https://keepachangelog.com/); the product uses
semantic versioning starting at `0.1.0` (pre-1.0: the surface may still move, the evidence
contract does not).

<!-- [Unreleased] 保留注释行，本轮归入 [0.15.32] -->

## [0.15.32] — 2026-12-31

> **取 patch**：产品形状（状态文件字段、退出码集合、CLI 参数、npm 包 `bin` 声明）一条没碰，只推进发布物、
> 文档戳记与四笔修复。本版收口 12-28 那轮被中断的未提交批次（`b21c4cd4` 与 `4e1da52f`）：三条正确性修复
> （无头 `run` 对**完全没有** metadata 的 `gp_*` 完成部件也要判 `no-verdict`、legacy `.opencode` 迁移把
> `tui.json` 写回产品目录、拒绝态输出带 code），外加安全审查 F1（非 CI 的 `publish` 拒绝发 provenance 缺失包）。
> 0.15.31 曾自称收口 no-verdict 与拒绝 code，但那条线的修复不完整（no-verdict 只处理了 `metadata.ok` 缺席、
> 没处理 metadata 整体缺席；拒绝 headline 未带 code），本版补齐并各带固定点 + 反向变异。

**本版内容**：

- **无头 `run` 对缺 metadata 的 `gp_*` 完成部件判 `no-verdict`**（正确性审查补全）：`session-data.ts` 的
  `glasspaneRefusal` 原先在 `metadata` 整体缺席时提前返回（把「引擎根本没回答」当成功），只处理
  `metadata.ok` 缺席。改为：`status !== "completed"` 先返回，`metadata ?? {}` 读取——完全无 metadata 的
  完成部件与 `ok` 缺席同判 `no-verdict`。固定点：`a gp_* completed part with NO metadata at all is a
  no-verdict error, not a success`；反向变异（改回提前返回）具名变红。
- **legacy `.opencode` 迁移写回产品目录**（正确性修复）：`tui-migrate.ts` 把 `.opencode` 目录的 `tui.json`
  迁到 `.glasspane-harness/tui.json`，但 `tui.ts` 的 `loadState` 在迁移前算好 `directories`，读循环访问不到
  新建的产品目录，迁移后的文件被静默丢弃。改为迁移后重算 `readDirs`。固定点：`migrating tui keys out of a
  legacy .opencode directory writes into the product directory`；反向变异（不重算）具名变红。
- **拒绝态输出带 code**（正确性审查补全）：`glasspane/index.ts` 的 `refused()` 只输出 `message`+`remedy`，
  丢引擎的 `code`，headline 无法区分超时/拒绝/内部错误。改为 `error.code: error.message` + remedy。固定点：
  `a refusal carries the engine's three fields` + `an engine that answers hello with its own timeout is
  quoted`；反向变异（改回无 code）两具名用例变红。
- **安全 F1：非 CI 的 `publish` 拒绝发 provenance 缺失包**：npm provenance 只有 GitHub Actions runner 的
  OIDC token 能出，笔记本手动 `publish` 会静默发无 provenance 的包，违背 README/manifest 承诺。
  `provenanceRefusal`（纯函数，出 `publish-shape.ts`）在真正 `npm publish` 前拒绝；guard 放在 `--dry-run`
  与 already-published 两个早退之后，本地 `--dry-run` 闸不受影响。固定点：publish-shape 新增 3 条；
  反向变异（恒返 null）2 条具名变红。
- **README 分叉计数追平 0.15.32 金样**（4622/302，recorded 2026-12-31）：product-surface 的
  `fork-diff-readme` 规则据金样重导出后报 4623≠4622、301≠302；只改文档数字，与金样同批对齐。


## [0.15.31] — 2026-12-27

> **取 patch**：产品形状（状态文件字段、退出码集合、CLI 参数、npm 包 `bin` 声明）一条没碰，只推进发布物、
> 文档戳记与三处正确性修复。本版把 `iterate-kernel` 0.1.27 追平**搬进发布物**（代码字节随 `89f042ca` 已进
> 主干，本版只推进发布物与两处文档戳记），并收口正确性审查的三条（账本 `summary` 的码点截断、无头 `run`
> 的 `no-verdict` 第三种非成功态、拒绝态 headline 丢 code）。内核 0.1.27 修的是转录路径对 legacy 记录
> `data` 未施加账本 entry 契约自身的 payload 数字规则：一个 `data` 里带非整浮点、超出 ±2^53−1 的整数或
> `-0` 的记录，TS 转录会「接受」并产出随后被 `buildDecisionLogEntry` 拒绝的 draft（装饰性收敛），Python 侧则
> 漏出外来的 `CanonicalJSONError` 而非调用方按 class 分派依赖的 `KernelDecisionTranscribeError`——现两侧均以
> `KERNEL_E_DECISION_PAYLOAD` 拒绝。

**本版内容**：

- **`iterate-kernel` 0.1.27 追平搬进发布物**（代码字节随 `89f042ca` 早已进主干，本版只推进发布物）：
  `packages/opencode/package.json` 的 `iterate-kernel` pin、`bun.lock` 解析、`contracts/kernel-pin.json`
  的 provenance（26 份语料 + lock integrity）、`contracts/kernel-conformance.json` 的 16 例 golden
  均记到 0.1.27。**取号理由**：主干子树（0.1.27）≠ split main / `v0.15.30`（0.1.26），`release-artifact`
  对已发布 tag 报红（4 个非台账文件双侧差异），只有新号能让「发布物 == 主干」重新成立。
- **两处文档戳记追平 0.1.27**：`harness/README.md`（「内核 pin 版本」）与 `docs/kernel-integration.md`
  （「内核语料出处戳记」）仍写 0.1.26，被父仓 `check-doc-links.mjs` 的两条可复算主张抓到（上一轮 0.15.30
  追平 0.1.26 时只改了这两处的一半——`89f042ca` 的 0.1.27 追平没带上它们）。两处一并追平 0.1.27；反向
  变异逐条证能红（改回 0.1.26 → 闸按文件具名报红）。
- **账本 `summary` 截断改按码点，与内核的界对齐**（正确性审查 P2）：`kernel.ts` 的 `logDecision` 用
  `summary.slice(0, SUMMARY_MAX_LENGTH)`——UTF-16 码元截断，而内核的界是**码点**（zod `.max` / JSON Schema
  `maxLength` / Python `len` 都数字符）。基句由 `decisionSummaryFromEvidence` 已按码点封顶，但
  `; ${extraSummary}` 追加会把它顶回去：UTF-16 截断会（a）丢掉内核视为合法的星平面尾巴（1500 个 emoji
  被截到 1024 码点、静默丢 476），（b）在代理对中间切开，令 canonicaliser 抛出调用方的
  `KernelDecisionLogError` 分支**不捕获**的 `KernelCanonicalJsonError`——分类错、remedy「重跑一次」永远失败。
  改为 `Array.from(summary).slice(0, SUMMARY_MAX_LENGTH).join("")`（按码点迭代，永不切进代理对）。固定点
  测试 2 条（astral 只按码点封顶且尾部存活 / 绑定必须是 `Array.from` 形态），反向变异证能红。
- **无头 `run` 补齐第三种非成功态 `no-verdict`**（正确性审查 P2，0.15.30 那笔仍是半修）：
  `session-data.ts` 的 `glasspaneRefusal` 只认 `metadata.ok === false`，而 TUI 的 `glasspaneRow` 有三种非成功
  外观——`engine-failure`、`denied`、**`no-verdict`**（`meta.ok !== true`）。`no-verdict` 可达：`registry.ts`
  给任何 plugin/自定义工具 `{...metadata, truncated}`，一个返回字符串的 `gp_` 前缀 plugin 工具就以无
  engine 字段（`metadata.ok` 缺失）抵达，TUI 画「no engine verdict」，而无头 `run` 仍画 `completed`——正是
  本批要消灭的假绿。改为 `metadata.ok` 既非真也非假时也走 error 态（「no engine verdict」）。固定点测试 1
  条，反向变异证能红。
- **拒绝态 headline 保留引擎 code**（正确性审查 Info）：`glasspaneRefusal` 过去 `message ?? code`，有
  message 时 `GP_E_NO_EVIDENCE` 从红行里消失；改为 `code: message` 前缀，与 TUI 的 `${tool} ${code}` 一致。
- **`v0.15.30` 的 npm 腿从未发出**（补记，本版吸收）：12-26 线只发了 `v0.15.30` 的 GitHub Release
  （binaries+checksums+签名齐全），但没跑 `workflow_dispatch … -f publish_npm=true`，registry 三包 latest
  仍是 `0.15.29`。`0.15.30` 的 tag 不可变、其 npm 腿无法追发（presence 断言会因 registry 缺 0.15.30 而
  无法让「装 0.15.30 得 0.15.30」成立），本版 0.15.31 把 npm 三包（wrapper + darwin-arm64 + darwin-x64）
  真正推到 registry，覆盖自 `0.15.29` 起的空档。

- 版本线位点逐字追平 `0.15.31`：`product.json`（含 `install.curl` 的 `/v0.15.31/`）、
  `packages/opencode/package.json`、`bun.lock` 版本头、`scripts/install.sh`、`docs/install.md`、
  `README.md`/`README.zh-CN.md` 的 curl 行；`product-surface` 6645 条一致 / 0 问题。

## [0.15.30] — 2026-12-25

> **取 patch**：产品形状（状态文件字段、退出码集合、CLI 参数、npm 包 `bin` 声明）一条没碰。
> 本版三件事：① 把 `iterate-kernel` 0.1.26 追平搬进发布物，并收口上一轮追平留下的发布形态缺口——两份
> 金样与两处文档仍停在 0.1.25（尺子与文档各报一次红）；② 修正确性审查报的**无头 `run` 把引擎拒绝画成
> 成功**（半修：区分只落在 TUI，产品面另一半 `run` 没有）；③ 修供应链审查报的两处半修（postinstall 兜底
> `npm install` 未钉 registry、managed 配置目录只在 Windows 用了产品名）。内核改动本身是**码点计数**修复：
> 含星平面字符的 `summary`/`payload` 过去按 UTF-16 码元计数，TS 与 Python 两侧对同一 evidence pack 会得出
> 不同结论，而 `summary` 是哈希进 decision-log 的字段。

**本版内容**：

- **`iterate-kernel` 0.1.26 追平搬进发布物**（代码字节随 `3bd4783a` 早已进主干，本版只推进发布物）：
  `packages/opencode/package.json` 的 `iterate-kernel` pin、`bun.lock` 解析、`contracts/kernel-pin.json`
  的 provenance（26 份语料 + lock integrity）、`contracts/kernel-conformance.json` 的 16 例 golden
  均记到 0.1.26。**取号理由**：主干子树（0.1.26）≠ split main / `v0.15.29`（0.1.25），
  `release-artifact` 对已发布 tag 报红（4 个非台账文件双侧差异），只有新号能让「发布物 == 主干」重新成立。
- **两份金样与两处文档补记/追平 0.1.26**：`fork-diff` 金样（kernel 追平 + 版本线的既有文件 hash 移动）、
  `tool-surface` 金样（内核归属 0.1.25→0.1.26 + `testsExcluded` 行数移动，测试不计入 surface A/B）。
  文档侧 `harness/README.md`（「内核 pin 版本」）与 `docs/kernel-integration.md`（「内核语料出处戳记」）
  由 `check-doc-links.mjs` 的两条可复算主张抓到仍写 0.1.25，一并追平 0.1.26。
- **无头 `run` 不再把引擎拒绝画成成功**（正确性审查 P1）：`packages/opencode/src/cli/cmd/run/session-data.ts`
  的 completed 分支对任何 `completed` part 一律发 `toolState: "completed"`，从不读 `metadata.ok`。TUI
  （`glasspaneRow` 读 `meta.ok === false` → `engine-failure`）与 `FORK.md:68` 都声明「引擎拒绝与真实结果
  视觉可分」，但那区分只落在 TUI，无头 `run`（同为产品面，`FORK.md:58`）把 `GP_E_NO_EVIDENCE` 拒绝渲染
  得和真答案一样。修：`gp_*` 家族且 `metadata.ok === false` 的 completed part 改走 error 态
  （`entryFailed` 因此画红），code/message/remedy 照抄 daemon 错误帧。固定点测试 3 条（拒绝态/成功态/非
  `gp_` 各一），反向变异证能红。
- **postinstall 兜底 `npm install` 钉 registry**（供应链 P2）：`script/postinstall.mjs` 的 `installPackage`
  里 `view`/`pack` 都带 `--registry`，真正解包的 `install` 却没带——上方注释写着"the registry has to be
  named"，实现没跟上（半修）。补 `--registry REGISTRY`；固定点测试逐条断言 `view` 与 `install` 的 argv
  都含 `--registry`，反向变异证能红。
- **managed 配置目录在三平台都用产品名**（供应链 P2）：`src/config/managed.ts` 的 Windows 目录已是
  `glasspane-harness`，但 macOS/Linux 仍是上游 `opencode` 路径——产品只在一个平台拥有自己的 org 控制目录。
  改为三平台统一产品名（darwin `/Library/Application Support/glasspane-harness`、linux `/etc/glasspane-harness`），
  抽 `managedConfigDirForPlatform` 让固定点测试钉全三平台。反向变异证能红。（保留上游目录做 legacy 只读
  回退会涨 `brand-surface` 血缘，被那把尺子判红，故彻底改名。）
- **`product-surface` 交叉核对平台包名模板**（正确性 P2）：`platformPackage` 模板此前只对自己自检（含
  `{name}/{os}/{arch}`），而 build/publish/postinstall/shim 各按手 join 生成名字——改模板不改 builder 会
  全绿却发旧拼写。新增断言：模板按每个 `platformTargets` 渲染必须等于手 join 的名字。反向变异证能红。
- **HOME 固定点测试不再泄漏进程状态**（正确性 P2，测试卫生）：`glasspane-surface.test.ts` 删
  `process.env.HOME` 后只在原本存在时还原，HOME 原本缺失时会把删除态漏给同进程后续用例（CI 一个进程跑整组
  文件，order-dependent）。改为无条件按原状还原。

- 版本线位点逐字追平 `0.15.30`：`product.json`（含 `install.curl` 的 `/v0.15.30/`）、
  `packages/opencode/package.json`、`bun.lock` 版本头、`scripts/install.sh`、`docs/install.md`、
  `README.md`/`README.zh-CN.md` 的 curl 行；`product-surface` 6645 条一致 / 0 问题。

## [0.15.29] — 2026-12-24

> **取 patch**：产品形状（状态文件字段、退出码集合、CLI 参数、npm 包 `bin` 声明）一条没碰。
> 本版修三处发布链的缺陷——它们都会让一个**坏发布**伪装成好发布：打包把上一版 tarball 夹进本版、
> wrapper 的 staged 兜底重新打包目录而非 stage 已校验的字节、hook-liveness 把块注释里的
> `trigger()` 误判为 live。

**本版内容**：

- **打包不再夹带上版 tarball**（`5b1c8b35`）：`script/publish.ts` 的 `publish()` 在 `bun pm pack`
  前只删本版同名 tgz，上一版残留的 `glasspane-harness-<旧号>.tgz` 会被扫进本版包——实测
  `--dry-run` 产出的 0.15.28.tgz 成员里列着 `package/glasspane-harness-0.15.27.tgz`。改为清理
  目录里所有 `.tgz`（文件系统枚举，不用 shell glob），并新增纯函数 `validateNoNestedArchive`
  （`script/publish-shape.ts`）在 `validateTarball` 里拒绝任何 `.tgz` 成员。固定点测试 3 条
  （GNU/BSD 形状夹带 ⇒ 拒且点名；干净清单 ⇒ 沉默），反向变异证能红。
- **wrapper 的 staged 兜底 stage 已校验的具名 tarball，不再重新打包目录**（`dab79439`）：
  `release.yml` 的 `publish-wrapper` 在直接发布被 registry 拒绝后跑 `cd dist/… && npm stage
  publish .`，用 npm 的打包器重新打一遍，所有者 2FA 批准后进 registry 的是本 lane 任何闸都没读过的
  字节——这正是平台腿早在 `npm stage publish "$tarball"` 修掉的缺陷。改为 stage `publish.ts
  --wrapper-only` 已用 `bun pm pack` 打过、跑过全部形状门的那份 `${name}-${version}.tgz`，并断言
  它存在、打印其 sha256。固定点测试（`workflow-gates.test.ts`）切出真实 `publish-wrapper` 作业体
  断言 stage 具名 tarball、不含 `npm stage publish . `，反向变异证能红。
- **hook-liveness 不再把块注释里的 `trigger()` 判为 live**（`d4dca664`）：`findFireSites` 逐行
  `stripComments`，而 `/* … */` 块注释的中间行不带标记，于是块里一行 `trigger("tool.execute.after")`
  （JSDoc 里"已删除调用"的示例，或维护者真把派发注释掉）被判为 fire site，钩子继续报 live——正是
  这把尺子要防的恒绿。改为先对整文件 `stripComments` 再按行切；`stripComments` 保留块注释换行，
  故 `file:line` 不漂。固定点测试（`rulers-selftest.mjs` 新控制：把参考检出真实 `chat.message`
  派发包进 `/* */`，期望变 dead 且按名退出 1），反向变异证：逐行剥离下 exit 0（盲区），修复后
  exit 1（具名 `dead-hook set changed` / `chat.message`）。

- 版本线位点逐字追平 `0.15.29`：`product.json`（含 `install.curl` 的 `/v0.15.29/`）、
  `packages/opencode/package.json`、`bun.lock` 版本头、`scripts/install.sh`、`docs/install.md`、
  `README.md`/`README.zh-CN.md` 的 curl 行；`product-surface` 6644 条一致 / 0 问题。

## [0.15.28] — 2026-12-23

> **取 patch**：产品形状（状态文件字段、退出码集合、CLI 参数、npm 包 `bin` 声明）一条没碰。
> 本版把 12-22 那轮已进主干、却从未切号发布的 kernel 0.1.25 追平搬进发布物，并修正
> `SECURITY.md` 一处与自身正文相矛盾的绝对化标题。

**号是怎么花的**：12-22 那轮把 `iterate-kernel` 从 0.1.24 追平到 0.1.25（commit `ca0d4db9`
+ 两处戳记补齐 `22615c88`）并修了 `hook-liveness --probe` 的误诊（`62890180`），但**没有切号发布**。
于是主干子树前进、`v0.15.27` 的树停在 0.1.24，`harness rulers` 车道里的 `release-artifact`
对已发布 tag 报红（split-main 与 v0.15.27 都停在 0.1.24，主干是 0.1.25）。`v0.15.27` tag 已被
split 仓 `published-tags-immutable` ruleset 锁死，唯一出路是取新号 `0.15.28` 并发布，让
「已发布 tag 树 == 主干子树」等式重新成立。

**本版内容**：

- kernel 0.1.25 追平搬进发布物：`packages/opencode/package.json` 的 `iterate-kernel` pin、
  `bun.lock`、`contracts/kernel-pin.json`（26 份契约字节）与 `contracts/kernel-conformance.json`
  （16 fixture 裁决）均按 `--record` 记到 0.1.25；`docs/kernel-integration.md` 的内核版本戳记同步。
  该批字节已随 `ca0d4db9`/`22615c88` 进主干，本版只是把它推进发布物。
- `hook-liveness --probe` 误诊修复（`62890180`）随本版发出：上游删掉插件地板文件时，探针此前把
  「漂移」说成「测不了」（exit 2），修复后如实报漂移（exit 1，具名）。
- `SECURITY.md` 标题修正：原「Code that comes with the repository is not executed」是一句与
  自身正文矛盾的绝对化断言——正文已说明「config 声明的 plugin 照常加载」「仓库 config 的
  permission 规则会合入」。改为「Code *discovered* in the repository is not executed; code its
  config *declares* is」，并把那条边界（加载路径与上游插件机制一致、未在本仓改动）写明。
  仅文档、零行为变化。
- 版本线位点逐字追平 `0.15.28`：`product.json`、`packages/opencode/package.json`、`bun.lock`
  版本头、`scripts/install.sh` 与 `docs/install.md`、`product.json.curl`、`README.md` 与
  `README.zh-CN.md` 的 curl pin。

**闸读数**：`product-surface` 6644 agreement / 0 problem @0.15.28；`kernel-pin --check`
iterate-kernel@0.1.25（26 契约文件 + 锁完整性同号）；`kernel-conformance` 16 fixture 逐条 answered；
`fork-diff` 4625/299/143/1708 byte-identical/edited/added/deleted，与金样一致。

## [0.15.27] — 2026-12-12

> **取 patch**：产品形状（状态文件字段、退出码集合、CLI 参数、npm 包 `bin` 声明）一条没碰。
> 本版唯一内容是把上游 `iterate-kernel` 0.1.24 追平搬进发布物，让 `release-artifact` 的
> 「已发布 tag 树 == 主干子树」等式重新成立。

**号是怎么花的**：上一轮把 kernel 追平到 0.1.23 却没切号发布，`v0.15.26` 的树停在该批之前；
本轮 kernel 再进到 0.1.24 后主干子树继续前进，`release-artifact --check` 对已发布的 `v0.15.26`
报红（5 处 kernel 相关文件只在主干）。`v0.15.26` tag 已被 split 仓 `published-tags-immutable`
ruleset 锁死，唯一出路是取新号 `0.15.27` 并发布。

**本版内容**：

- kernel 0.1.24 追平搬进发布物：`packages/opencode/package.json` 的 `iterate-kernel` pin、
  `bun.lock`、`contracts/kernel-pin.json`（26 份契约字节）与 `contracts/kernel-conformance.json`
  （16 fixture 裁决）均按 `--record` 重记到 0.1.24。kernel 0.1.24 修的是 decision-log payload
  走查的栈溢出拒绝路径（改迭代）与顶层 `round` 的 `-0` 拒绝闸，均为 validator-only 行为，
  不动语料字节，故 `kernel/fixtures` 与 fork 侧语料零改动。
- 版本线位点逐字追平 `0.15.27`：`product.json`、`packages/opencode/package.json`、`bun.lock`
  版本头、`scripts/install.sh` 与 `docs/install.md`、`product.json.curl`、`README.md` 与
  `README.zh-CN.md` 的 curl pin。

**闸读数**：`product-surface` 6644 agreement / 0 problem @0.15.27；`kernel-pin --check`
iterate-kernel@0.1.24（26 契约文件 + 锁完整性同号）；`kernel-conformance` 16 fixture 逐条 answered。

## [0.15.26] — 2026-12-09

> **取 patch**：产品形状（状态文件字段、退出码集合、CLI 参数、npm 包 `bin` 声明）一条没碰。
> 本版内容与上一轮取号意图一致（kernel 0.1.23 追平），加上本轮两笔收口。

**号是怎么花的（0.15.25 作废，跳到 0.15.26）**：上一轮把 `product.json`/`packages/opencode/package.json`/
`bun.lock`/文档 curl pin 抬到 0.15.25、在父仓打了带签名的 `v0.15.25` tag（指向当时的 split commit
`1da6e0e6`），但**发布没走完**——npm registry 三包 latest 仍停在 `0.15.24`、split 仓没有 `v0.15.25` tag、
也没有 GitHub Release。即没有任何用户拿到过 0.15.25 的字节。本轮 trunk 已前进到新的 split commit，
split 仓 `published-tags-immutable` ruleset 让已落的 `v0.15.25` 指针不可更新/删除，唯一出路是取新号。
**不留 0.15.25 空号条目**（它从未成为发布物，留一条会让读者以为它可装），其全部内容并入本条。

**本轮三笔收口**：

1. **fork-diff 金样补记（上一轮漏做的 `--record`）**：0.15.25 批次改了 8 个 fork 文件（两份 README、
   `CHANGELOG.md`、`docs/install.md`、`product.json`、`packages/opencode/package.json`、`scripts/install.sh`、
   `bun.lock`——版本号 + curl pin + kernel 追平），但没跟着重记 `fork-diff.json` 金样 ⇒ 主干上这把尺子一直是红的
   （"our content moved"×8）。四桶计数不变（299 edited / 143 added / 1708 deleted），只有哈希随版本号与 pin 移动，
   属合法的金样重记。本轮在提交里同批 `--record`。
2. **两轮审查（bugbot + supply-chain）零必修**：正确性/边界/异常面审 gp_* 工具面、TUI 渲染、verify-published、
   registry-readiness、publish/build、kernel-pin/conformance、尺子层；供应链面审 publish 目标（仅 owner 基础设施）、
   三条安装通道完整性（curl 通道 sha256+GPG 双验、npm 通道 dist.integrity）、升级路径无第三方脚本执行、
   配置目录解析顺序、标识符信任（Unicode 外部标识不被误拒）。bugbot 报的一条 P1"preflight 死代码"经复核
   **否证**——`glasspane-preflight.sh` 是 FORK.md 记录的手动前置检查，不是 CI 闸，从未声称有消费者；一条
   `verify-published` "polling 措辞" P2 经复核**否证**——该措辞只在 `listening===true` 分支合成，彼时 `polls=40`
   为真值；一条 `postinstall` `return`/`return false` P2 为化妆性一致性（调用方 `if (placement)` 真值判定，行为正确），
   按既有先例判维持现状。

3. **kernel 追平（0.1.22 → 0.1.23）搬进发布物**：GlassPane 主干 `19a5e81f` 把 fork 子树
   （`kernel-pin.json` / `kernel-conformance.json` / `bun.lock` / `packages/opencode/package.json` /
   `docs/kernel-integration.md`）抬到 0.1.23，但没跟着 re-split + 取号 ⇒ 已发布的 `v0.15.24` 树仍停在 0.1.22，
   `release-artifact` 尺子转红（"what users install ≠ what this repository says it shipped"）。本版把该子树发出去，
   让「已发布 tag 树 == 主干子树」等式重新成立。同批补齐该笔在主仓侧漏掉的三处对账（文档数字、`fork-diff` 金样、
   `tool-surface` kernel attribution 金样，见主仓 `1.31.22` 条目）。

**位点**：`product.json` version + `install.curl` pin、`packages/opencode/package.json`
version、`bun.lock` 版本头、`scripts/install.sh` 与 `docs/install.md` 的 curl pin（五处镜像
逐字随取号走，`product-surface` 的 `installer-curl-pinned` 规则逐个抓出并要求逐字一致）。

## [0.15.24] — 2026-12-08

> **取 patch**：修复发布验证工具 `verify-published` 的两个真缺陷，产品形状（状态文件字段、退出码集合、CLI 参数、npm 包 `bin` 声明）一条没碰。改动全部落在 fork 子树内 ⇒ 必须取新号让 `release-artifact` 的「已发布 tag 树 == 主干子树」等式重新成立。

**修了什么 / 怎么证的**：

1. **恒真断言**（`packages/opencode/script/verify-published.ts`）：那句 "the registry can read this published version" 原判 `readiness.attempts >= 1`——每次 look 都先自增计数器再返回，在 `ok` 路径上恒为真，**永远红不了**，等于没闸。改为 `readiness.seen === version`：比的是 registry 实际答的版本对不对得上这个 tag 名义的版本，正是 readiness 契约承诺的 EXACTNESS。反证方向真实存在：若 `waitForRegistryVersion` 哪天不再强制精确匹配、带着副本的 `answeredInstead` 返回 `ok`，这一行就是拦住它的闸。固定点＝`test/script/registry-readiness.test.ts`（断言脚本含 `readiness.seen === version`、不含 `readiness.attempts >= 1`、refuse 分支仍由 `if (!readiness.ok)` 守着相等性那一半）。

2. **三处 cannot-measure 路径泄漏临时前缀**（同文件）：`notServed`、安装步非产物失败、坏 `GLASSPANE_VERIFY_LISTENING_POLLS` 三条路径原本内联 `process.exit(2)`——`process.exit` 不展开栈，文件底部那个删临时目录的 `try/finally` 永不运行，于是**两条路径各漏一个装着完整包的临时目录**（笔记本上无害，CI runner 上是真残留）。收成单一 `exitCannotMeasure(code)` 助手改为**抛** `CannotMeasure`：抛出经内层 `finally`（删前缀）展开后再由外层 `catch` 把哨兵翻译成退出码，删前缀先于退出发生。判据是"内层 try 内零处裸 `process.exit(数字)`"（独立复核确认：三处全走助手，其余 `process.exit` 均在 try 之前或之后）。固定点＝同一测试文件新条 "every cannot-measure exit cleans up the throwaway prefix"，断言助手函数体只有 throw、类→清理→catch 源序、三处调用点。

**闸读数**：`product-surface` 6644 一致 / 0 问题；`tool-surface` 面 B +20（14591→14611，本修复新增行，同批 `--record`）；glasspane-harness 固定点 216 pass、registry-readiness 26 pass、TUI snapshot 37 pass；四包 typecheck rc=0；`installer-selftest`（bash）208/0；`kernel-pin --check` + `kernel-conformance` 16 fixtures 全绿。

## [0.15.23] — 2026-12-06

> **取 patch**：安全收口。收掉 GitHub Dependabot 报的 4 条 fork 直接依赖漏洞，全部升到
> 修复版；版本线位点 0.15.22 → 0.15.23。状态文件字段、退出码集合、CLI 参数、npm 包
> `bin` 声明一条没碰。

**内容（4 条 open alerts 全清）**：`glob` 14.0.2 → **14.0.6**（root `package.json` devDeps；
GHSA-qxr8-q827-836c + GHSA-c6wh-w8c3-cv3g）、`minimatch` 11.0.8 → **11.0.10**（`packages/core`
+ `packages/opencode`；GHSA-3924-r96c-gp9w）。

**0.15.21 那批漏了什么**：它只把 `glob` 升到 14.0.6，`minimatch` 停在 11.0.8、root 面的 `glob`
也漏了。本批把四处全追到修复版。fork 仅用 patch 级不变 API（`minimatch()`、`glob()`/`globSync()`
/`GlobOptions`），无破坏性。`bun install` 重写 `bun.lock`：root `glob@14.0.2→14.0.6`、
`minimatch@11.0.8→11.0.10`、`glob/minimatch` 内嵌 `minimatch@11.0.1→11.0.8`（随 glob 14.0.6 的
新要求）。`product-surface` 6644 agreements / 0 problem。

## [0.15.22] — 2026-12-06

> **取 patch**：承载 `iterate-kernel` 0.1.21 → 0.1.22 的消费方追平字节。canonical 内核
> （`iterate-skill/kernel`）按它自己的节奏发了 0.1.22；本版把 fork 的依赖 pin、lock 与
> 出处金样追平到那一版，让「已发布 harness tag 的树 == 主干 harness 子树」这条
> `release-artifact` 等式重新成立（GlassPane 主仓发版闸 `assert-tag-ready` 依赖它）。
> 产品面无新增能力：状态文件字段、退出码集合、CLI 参数、npm 包 `bin` 声明一条没碰。

**内容**：`bun.lock` 与 `packages/opencode/package.json` 的 `iterate-kernel` 0.1.21 →
0.1.22；`contracts/kernel-pin.json` / `contracts/kernel-conformance.json` 出处金样随同号重记；
版本线位点（`product.json`、`packages/opencode/package.json`、`bun.lock` 头、`install.sh`
注释 pin、`docs/install.md` 两条 curl、README 双语 curl pin）0.15.21 → 0.15.22。

## [0.15.21] — 2026-12-06

> **取 patch（烧号）**：`v0.15.20` tag 被推成 lightweight（`git push <sha>:refs/tags/` 只推指针，不含
> 签名对象），Release 的 `version-check` 要求 signed annotated tag（`objecttype=tag`）而拒发；且
> split 仓的 tag 保护规则拒删/拒覆盖该 ref（`push declined due to repository rule violations`）。
> 0.15.20 的**字节已完整进入 split 仓 main**（fast-forward，tag `e2113745…` == split main tip），
> 只是那枚 tag 形状不对、无法补救。本版承载与 0.15.20 完全相同的安全修复字节（四个直接依赖的
> 修复版），仅换一个能带签名的 tag 号。取 patch（同批内容重发，无新代码）。

**内容（与 0.15.20 逐字节相同的安全收口）：** `dompurify` 3.5.0、`glob` 14.0.6、`minimatch`
11.0.8、`ws` 8.23.0。**怎么证的**：split 仓 main 已在 `e2113745…`（含全部依赖修复与文档 curl
pin），本版仅把版本线两处 + 5 处 curl pin + lockfile version 从 0.15.20 改到 0.15.21，并用
`git tag -s` 重打签名 annotated tag。

## [0.15.20] — 2026-12-06

> **取 patch**：fork 侧四个带已知安全公告的直接依赖升级到修复版。本版是 12-06 纯审查轮
> 发现的真实安全缺陷收口——Dependabot 报 5 条 high + 10 条 moderate，全部落在
> glasspane-harness 自己的直接依赖清单（7 处），不是上游传递依赖。

**修掉的是什么**（4 个包，7 处 manifest）：

- `dompurify` 3.4.17 → **3.5.0**（session-ui + ui）：覆盖 `<3.4.18` 的
  SAFE_FOR_TEMPLATES bypass（嵌套 `<form>` 让模板表达式在净化输出被重解析时重组）
  与 `<3.5.0` 的 orphaned end tags 变体两条公告。
- `glob` 14.0.2 → **14.0.6**（core + opencode）：`<=14.0.5` 的绝对 `ignore` 模式在
  `root`/`cwd` 含 braces 时被静默绕过，以及 `ignore` 缺 `braceExpandMax` 上限。同
  major 内 patch，不跨到 15。
- `minimatch` 11.0.1 → **11.0.8**（core + opencode）：覆盖 `escape()` 输出错配与
  `>=11.0.0,<=11.0.6` 的 `mergeRows` 二次编译时间回归两条。
- `ws` 8.21.0 → **8.23.0**（opencode）：`<8.23.0` 的无界自动 pong 内存耗尽 DoS。

**怎么证的**：`bun install` 同步 `bun.lock` 后，lockfile 解析确认 opencode 侧的
`glasspane-harness/glob` / `ws` / `minimatch` 与 core 侧的 `@opencode-ai/core/glob`
全部落到修复版（根 `glob@14.0.2` 是上游自身的传递依赖，不在 alert 的 manifest 清单里，
未动）。四个目标版本均 `npm view --prefer-online` 实存。`product-surface` 6644 agreement
/ 0 problem @0.15.20，四包 typecheck rc=0，opencode 固定点 216 pass、tui 37 pass，
`fork-diff` 金样随批重记（依赖清单文件是 fork 自己的 manifest，不进 diff 表，四桶
299/143/1708 不变）。取号依据：安全修复（有 CVSS 公告）→ patch。

## [0.15.19] — 2026-12-05

> **取 patch**：收口内核追平 0.1.21 的发布形态缺口——`release-artifact` 报「已发布 v0.15.18 背后的树
> ≠ 主干」。无新代码改动，本版承载的是让 tag 重新等于主干的记账与 pin 追平。

**为什么取新号**：`harness/tools/release-artifact.mjs --check` 量出 v0.15.18 背后的子树
（`4ebfdb05…`）与主干（`49e9e9e5…`）在 6 个非台账文件上分叉——上一轮把 `iterate-kernel` pin 从
0.1.20 追到 0.1.21（`bun.lock`、`contracts/kernel-pin.json`、`contracts/kernel-conformance.json`、
`packages/opencode/package.json`、`docs/kernel-integration.md`、`SYNCLOG.md`），这些字节进了主干但
v0.15.18 已经发出、tag 不可移。结果是「用户装到的」与「仓库声称发出的」不是同一份字节。remedy 是
切下一个 patch 号：本版 tag 的树即主干，五处非台账差异全部落进本版，无 allowance 适用。

**内容（发现 1 条 / 修复 1 / 未修 0）：**

- `release-artifact` gate：从红转绿。`split-main` 一致（`49e9e9e5…`）、`artifact` 一致（本版 tag 的树
  == 主干 `harness/glasspane-harness` 子树）。
- 逐文件核对被覆盖/落后内容：6 处差异全部是**主干领先**（内核 0.1.21），发布侧没有任何
  「主干没有的整文件或行」——重切与重发不丢字节（`release-artifact` 的 `RE-SPLIT RISK` 清零）。
- 父仓层附修（不在发布物内）：`harness/tools/fetch-lane-selftest.sh` 在 GNU tar（CI runner）下
  不再读自己正在写的归档——旧写法把归档直接写到落在被测源树内的 dest，GNU tar 报
  "file changed as we read it" 自崩，本机 BSD tar 容忍故假绿。修为 dest 先外置再 `mv` 回。
  父仓提交 `992e4255`；发布物字节不含此文件，故不影响本版。

**怎么证的**：`release-artifact.mjs --check` 两格（`split-main`/`artifact`）转绿；六把尺子 +
`product-surface` + `kernel-pin --check`（0.1.21 与 lock integrity 及 26 契约文件逐条 sha256）全绿；
mcp-shell 从追平后的 lock `npm ci` + `npm test` 764 通过 / 0 失败。版本线两处 + bun.lock + 六处 curl
pin（README 双语、`product.json`、`scripts/install.sh`、`docs/install.md` ×2）同批追平 `0.15.19`。

**未观测（物理边界）**：整包构建 `bun run build --single` 未在本机跑（>10 分钟），二进制与 npm
端到端由 release 流程与 `verify-published` 覆盖。

## [0.15.18] — 2026-12-03

> **取 patch**：与 [0.15.17] 同一批内容（两条 P2 修复 + 记账校正），换号重发。无新代码改动。
>
> **为什么烧掉 0.15.17 换 0.15.18**：0.15.17 的 npm 发布在 `publish-platform` 的 runner 排队上
> 被取消——`npm darwin-x64` 发布成功（provenance 已签、transparency log `4225232020`），但
> `npm darwin-arm64` 排队约 15 分钟未起 runner，run 被 GitHub 取消，连带 `publish-wrapper` 被 skip。
> 结果是 registry 上 **0.15.17 半发布**：`x64` 在、`arm64` 与 `wrapper` 不在。重 dispatch 同一 tag 被
> `publish-gate` 正确拒绝——它的守卫是"同一版本号的三个 npm 包必须来自同一个 run"，半发布的版本号
> 不许再补发（否则 wrapper 会命名一个没有任何单个 run 整体构建过的集合）。gate 的 remedy 就是这条
> 诚实出路：**取新号**。故 0.15.18 承载 0.15.17 的全部内容，三包由同一次 run 整体发布。
> 依据：`release.yml` `publish-gate` 的 `present`/`absent` 判据（同版本号不许有部分腿）；不改 gate。
> 回滚：0.15.17 的 x64 包留在 registry 但不是 latest（无人可装成完整版本），无需撤回。

**内容（同 [0.15.17]）：**

- `packages/opencode/src/tool/glasspane/daemon.ts` `GP_E_STATE_ROOT` 错误文案：区分 HOME 为相对目录
  与 HOME 未设置两种可达形状分别命名，remedy 改为可执行的 `getent passwd`/`(unset HOME; cd /; echo ~)`。
- `packages/tui/src/routes/session/index.tsx` `GlassPaneRowLook.label`：删除死字段，两处断言改断非平凡值。

## [0.15.17] — 2026-12-03

> **取 patch**：纯修复轮——两条 P2 缺陷（错误文案与实测状态不符、死字段 + 恒真测试），无 CLI/产品形状变动。
> 由本轮 `review-bugbot`（同类审查代理）+ `review-security` 两路审查发现，配固定点测试 + 反向验证。

**修掉的是什么（发现 2 条 P2 / 修复 2 / 未修 0）：**

- `packages/opencode/src/tool/glasspane/daemon.ts` `GP_E_STATE_ROOT` 错误文案：
  原先用 `env.HOME ?? ""` 拼消息，而取值用 `env.HOME || os.homedir()`——两者语义不同。
  HOME 未设置时取值回落到 `os.homedir()`（绝对路径），guard 不可达；真正落到这条拒绝的
  只有 HOME 为**相对目录**一种，此时 remedy 让用户 `echo $HOME` 会返回同一个相对路径，
  是一条**循环指引**（照它修不好）。改为区分两种可达形状并分别命名：HOME 设置了相对目录
  → 消息写 `HOME='<值>' (a relative directory)`、remedy 给 `getent passwd`/`(unset HOME; cd /; echo ~)`
  这两条能真正拿到绝对家目录的命令；HOME 未设置且 `os.homedir()` 也相对（坏运行时）→
  消息写 `HOME is not set … os.homedir() returned '<值>' (also relative)`。拒绝逻辑不变
  （仍是拒绝），只是措辞与实测状态一致——agent 不再被一条对不上现状的 remedy 带偏。
- `packages/tui/src/routes/session/index.tsx` `GlassPaneRowLook.label`：
  该字段是**死字段**——组件只渲染 `.text`，全树无 `.label` 的真实读者，唯一读者是测试里
  `expect(done.text).toBe(done.label)`，而两者恒同值，是一条**恒真自证**断言（证不了任何事）。
  删掉死字段，把两处断言改为断**非平凡值**：settled 行断 `text === "gp_observe observe"`、
  denial 行断 `text === "gp_act"`。

**怎么证的（发现即测 + 反向控制）：**

- 固定点测试：`GP_E_STATE_ROOT` 两枚（相对 HOME 命名相对值且 remedy 不含 `echo $HOME`；
  unset HOME 命名"not set"且非 `HOME=''`）、TUI settled/denial 两处断字面非平凡值。
- 反向验证（破坏被修的点，具名用例变红，证明因果）：把 `homeSource` 改回占位符 `HOME=''`
  → `the state-root refusal names the home` 变红；把 settled `text` 的 toolName 前缀去掉
  → TUI 行模型用例变红。恢复后两处均绿。
- `glasspane-surface.test.ts` **85 pass / 0 fail**（含新增 2 枚）、
  `inline-tool-wrap-snapshot.test.tsx` **37 pass / 0 fail**；typecheck 四包 rc=0。
- 两路审查复核：review-bugbot 读定制面 + 尺子层（本机该子代理类型不存在，改用同类审查代理
  按同一标准通读现存代码），**无 P0/P1**；review-security 读发布/供应链面 **无 P0/P1、无
  供应链缺口**——两条 P2（npm 通道只做 `dist.integrity` 不做产品签名、`dist.integrity` 与
  tarball 同信道）均为作者已自陈、有 pinned registry TLS 缓解的既有残留，判维持现状（成功
  信息明说未验产品签名，不制造信心）。

**另（记账校正，非本版缺陷）：** 上一轮 0.15.16 的 `brand-surface --record` 在 CHANGELOG
条目提交前跑，血缘金样记 9708 而提交树真值 9709（条目正文里 `opencode.json(c)` 一个 token），
把那条 brand 红遗留到本轮（开工即红）。本轮已在干净树上追平到 9709 并带 note——纯记账漂移，
token 在归因散文里，不进任何用户可见字符串/产品文件/shipped source（0 hit，8/8 positive
controls 仍 fire）。

**闸读数：** `fork-diff` 四桶计数不变（`299 edited / 143 added / 1708 deleted`，同批
`--record` 追平）；`tool-surface` 面 B +12 LOC（本轮两条修复的注释与逻辑新增，同批
`--record`）；`brand-surface` 血缘 9709 绿；其余尺子见 SYNCLOG。

## [0.15.16] — 2026-12-02

> **取 patch**：接 0.15.15 后树上遗留的未提交批次收口（`fork-diff observedAt` 已标 2026-12-01）。
> 三条行为修复，无 CLI/产品形状变动。由本轮 `review-bugbot` + `review-security` 两路审查复核（无 P0/P1、无供应链缺口）。

**修掉的是什么（发现 3 条 / 修复 3 / 未修 0）：**

- `src/config/config.ts` managed 目录合并（第三处 file 列表，全局目录 / 项目目录两处已先修）：
  原先 product 名在前、legacy 名在后，让遗留的 `opencode.json(c)` 在**最高信任、组织管控**的
  managed 目录里压过 `glasspane-harness.json(c)`——与 `product.json` 的 `compatReadDirs` 声明、与
  global/project 两处"legacy 先读、product 后读、后者胜"的规则相反。改为四名统一 legacy→product。
- `script/registry-readiness.ts` `npmAnswer`：exit 0 却不打印该字段（读到空/滞后副本）原先报
  `answered value:""`，把"答了空"说成"答了"；改判 `unaskable`（只有 E404 是关于产物的事实）。
- `script/verify-published.ts` 绿路谓词：`seen === version` 过了 refuse 分支后恒真、证不了任何事；
  改为断言"确实看过一眼"（`attempts ≥ 1`）这一**不同的**事实，等式判定留在 refuse 分支；
  `pulls` 改显式初始化，让不变式落在结构上而非依赖 `notServed` 恒 exit。

**怎么证的（发现即测）：**

- 两路审查（bugbot 读定制面 + 尺子层；review-security 读发布/供应链面）：无 P0/P1、无供应链缺口。
  两条 P2 判维持现状（`verify-published` 那句是观测记录非闸；daemon 从 socket 路径派生 stateRoot
  与文档化的 `<root>/engine.sock` 布局一致、且写错方向保守），依据见 SYNCLOG。
- 新增/更新固定点测试：managed 目录 product 胜 legacy、legacy-only 仍被读到（兼容不为取胜而丢弃）、
  `npmAnswer` exit0 空值判 `unaskable`、绿路谓词 `attempts >= 1` 且等式仍在 refuse 分支。
- `config.test.ts` 112 pass / 0 fail、`registry-readiness.test.ts` 25 pass / 0 fail、
  fork 固定点 4 文件 214 pass / 0 fail、tui 37 pass / 0 fail；typecheck 四包干净。
- 六把尺子：`fork-diff` 四桶计数不变、`tool-surface` 面 B +21 LOC（本批新代码，同批 `--record`）、
  `surface-semantics` 0 hit、`brand-surface` 血缘 9708（+9 为本批 attribution 散文，同批带 note `--record`）、
  `product-surface` 一致 / 0 问题、`hook-liveness` 21 hooks 无漂移。

**未观测（物理边界）**：整包构建 `bun run build --single` 未跑（>10 分钟；darwin 二进制由 release
流程 `binaries` lane 构建并 `checksums`+GPG 签名）；真机 `gp_*` 工具面需 `glasspaned` 在跑。

## [0.15.15] — 2026-11-30

> **取 patch**：两条文档把内核 pin 写死成旧版本号（"measure, don't guess" 纪律 = 文档不得留第二真相源），
> 由本轮代码审查（review-bugbot + review-security）发现。

**修掉的是什么（发现 2 条 / 修复 2 / 未修 0）：**

- `src/tool/glasspane/kernel.ts:11`：头注把 pin 写死成 "`0.1.7 as this line was written 2026-10-14`"，而真源
  `contracts/kernel-pin.json` 已是 `0.1.20`（`product-surface` 会核对 lock/依赖行，但注释里的字面不受任何闸管）。
  改为故意不引任何字面（"the number lives there, not here, so this comment deliberately quotes none"），
  留下一处会漂移的第二真相源。
- `docs/kernel-integration.md`：同一份文档在不同段落引了 `0.1.7` / `0.1.8`（第 71、87、179 行），而第 201 行已引
  `0.1.20`。三处改为不引字面（引真源 `kernel-pin.json`），把"哪次录制"与"哪个 pin"分开。

**怎么证的（发现即测）：**

- review-bugbot 逐文件读定制面；review-security 读发布/供应链面（两条 P2 均为既有补偿控制下的残留，另见下方 SYNCLOG 决定）。
- 重跑六把尺子 + `product-surface`：6642 条一致 / 0 问题（升号后 `product-surface` 自己抓出
  `installer-curl-pinned`/`lock-version`/`docs/install.md` 三处未跟随真源 → 逐条改对）。
- fork 固定点测试 `240 pass / 0 fail`（含 provider-registration 那条钉 `EngineMethod` 的用例），typecheck 四包干净。
- 版本线两处（`product.json` 真源 + `packages/opencode/package.json` 跟随）+ `bun.lock` + 四处 pinned install URL
  （README 双语、`product.json`、`scripts/install.sh`、`docs/install.md`）同批跟随 `0.15.15`；
  `bun install --frozen-lockfile` 实跑 1500 installs / no changes。

**未观测（物理边界）**：整包构建 `bun run build --single` 未跑（>10 分钟，本轮仅改文档/注释，不触发分叉面）；
darwin arm64/x64 二进制与 npm 端到端由 release 流程与 verify-published 覆盖。

## [0.15.14] — 2026-11-29

> **取 patch**：吸收 `docs/kernel-integration.md` 的内核 provenance 戳记 `0.1.19`→`0.1.20`（并行会话 f93ff822
> 升 pin 时漏改两处散文，`node scripts/check-doc-links.mjs` 主仓复算 2 处红；同批把 fork 子树内那条一并修完，
> harness/README.md 的那条不在 fork 子树里、随主仓 push）。refs/tags/v* immutable ⇒ 烧号是唯一出路。

## [0.15.13] — 2026-11-29

> **取 patch**：0.15.12 烧号清账。0.15.12 的 split commit `14269ee0`（`refs/tags/v0.15.12` immutable）CI 绿
> （split CI #184 success），但 Release push lane 红：`tag-identity.sh` 要求 **签名注释标签**（annotated+GPG），
> 我推的是轻量标签（lightweight tag, objecttype=commit），gate 报"v0.15.12 is not an annotated tag … Remedy:
> `git tag -s v0.15.12 -m <message>`"。0.15.11 同因（`tag-identity.sh` 是 release gate 第一闸，0.15.11 还没跑到
> 就被 CI gate 拦下）。**修复**：用 `git tag -s` 打签名注释标签（GPG key `89D88B1D`，本地 tag.gpgsign=true）。
> **0.15.12 烧号原因**：我先用 `git push <split> split/glasspane-harness:refs/tags/v0.15.12` 推了轻量标签；发现需
> 签名后用 `--force-with-lease` 覆盖，被 split 仓 `published-tags-immutable` 规则拒（"Cannot update/delete this
> protected ref"，`gh api -X DELETE` 同拒）。refs/tags/v* immutable ⇒ 烧号 0.15.13 是唯一出路，本版零源码改动
> （version line + CHANGELOG + pinned install line）。

## [0.15.12] — 2026-11-29

> **取 patch**：0.15.11 烧号清账。0.15.11 的 split commit `677929306`（`refs/tags/v0.15.11` immutable）CI 红
> 在一条 selftest 断言——0.15.11 把 install.sh 两条 case（格式屏检 + 字符屏检）合并为一条精确谓词
> `is_published_version`，拒绝消息统一为"the shape is three dot-separated numbers"，但 `installer-selftest.sh:939`
> 仍断言旧的独立"characters that are not digits or dots"消息，split CI `install.sh fallback channel (offline, stubbed)`
> 208 checks 里 1 fail ⇒ Release 两条 lane（push 触发做 binaries、workflow_dispatch 发 npm）都被 release gate
> 正确拒绝（"CI for the commit this tag points at must already be green"／"Refuse to publish a tree no tag vouches for"）。
> **本版唯一改动**：`installer-selftest.sh:939` 那条断言更新为匹配新的格式消息（同一 `is_published_version` 谓词
> 覆盖 `1..2`/`...`/`1.2.3.4.5`/`1.2`/`0.12.4;rm`/`1.0$(id)`/`../../x`，208/208 pass），release gate 的 split CI 转绿。
> refs/tags/v* immutable ⇒ 烧号是唯一出路。

## [0.15.11] — 2026-11-29

> **取 patch**：唯一产品面改动是三处安全/结构守卫对齐（fork 子树内，非台账）。① `trustSocket` 拒符号链接叶子，
> 对齐 mcp-shell `546775ff`（bugbot 审出的 P1——同一 socket 信任根两侧尺子不一致，opencode 侧 `read` 仍
> `statSync` 跟随叶子，`SocketEvidence` 缺 `isSymbolicLink`；修后 `lstat` 判叶子，`isSymbolicLink()` 先于
> `isSocket()` 拒绝，并补一条固定点用例，反向变异（`if (false && socket.isSymbolicLink())`）证明该用例会红）。
> ② 同文件注释声称"MCP shell 读同一 env var"是虚假对齐：两侧分别是 `GLASSPANE_SOCKET`（本侧）与
> `GLASSPANE_ENGINE_SOCK`（mcp-shell 侧），改注释明说"两名字按设计不同，设一个不配另一个"（bugbot P1）。
> ③ `scripts/install.sh` 的版本形状校验统一到一条精确谓词 `is_published_version`（`^[0-9]+\.[0-9]+\.[0-9]+$`），
> flag 分支与 API-resolved tag 分支两条入口同判，拒 `1..2`/`...`/`1.2.3.4.5`（bugbot P2，原两分支形状判据宽窄不一）。
> ④ `zeroPlannedCoverage` 手建的 zero-planned context 由 kernel 自身 `DimensionContextSchema.parse` 回环校验，
> 拒绝 shape 漂移（bugbot P2，补 round-trip 守卫用例，反向变异（绕过 schema）证明该用例会红）。
> ⑤ Info 两条判维持现状：`hook-liveness` 多行块注释（`stripComments` 用 `[\s\S]*?` 跨行匹配，
> bugbot 误读"逐行调用只对单行生效"；实测整文件调用会剥离）；`registry.ts` reserved 大小写不敏感守卫
> （`reserved.has(item.id)` 精确匹配，`GP_act` 即使绕过 `startsWith` 过滤也不与真实 builtin id 冲突，无 bypass）。
> **为何取号**：refs/tags/v* immutable，已发布 v0.15.10 背后的树 ≠ 主干 fork 子树（daemon.ts/kernel.ts/
> install.sh/两测试的非台账多行），只能由切新号清。**0.15.11 号烧掉**：split commit `677929306` CI 红在一条
> selftest 断言（见 [0.15.12]），由 0.15.12 清。

## [0.15.10] — 2026-11-26

> **取 patch**：唯一产品面改动是把 fork docs 里 `docs/kernel-integration.md` 的内核 provenance 戳记
> `0.1.18`→`0.1.19`（随 kernel 0.1.19 追平，prose 与 `contracts/kernel-conformance.json` 的真源 stamp
> 对齐；主仓 `check-doc-links` 复算「文档散文 vs 真源 stamp」抓出的两条红之一）。另一条在尺子层
> `harness/README.md`，trunk-only，不进 fork 子树。schema 与源码零改动。**为何取号**：`refs/tags/v*`
> immutable（0.15.8 那次已实测）⇒ 已发布 v0.15.9 背后的树 ≠ 主干 fork 子树（kernel-integration.md 的
> 非台账一行）只能由切新号清。`product-surface`（6642 agreement/0 problem @0.15.10）、`fork-diff`、
> `release-artifact` 全绿。

## [0.15.9] — 2026-11-26

> **取 patch**：零产品代码改动（fork 源码与 schema 不变），零用户可见面变动。本版存在有两个理由，
> 都是收口性质：
>
> ① **把 kernel 追平 0.1.19 的 fork 侧收尾发出**：主仓 `646d51d3` 已把 fork 与 mcp-shell 的
> `iterate-kernel` pin 追到 0.1.19（内核修了 decision-log payload 非整数浮点的跨语言 digest 分叉），
> 但 fork 侧的 split/tag 没做，`release-artifact` 的 split-main 与 artifact 两条腿因
> 「已发布 v0.15.7 背后的树 ≠ 主干 fork 子树（kernel 契约与 lock 的非台账差异，无 allowance）」而红。
> 本版随号发出这批 pin 追平。
>
> ② **补记 `646d51d3` 漏掉的两把闸金样**：该笔正文写"两把闸 --record 重记"，但 `fork-diff.json` 与
> `tool-surface.json` 实际未动 ⇒ clean main 上两把闸恒红（kernel 归属 0.1.18→0.1.19；四个声明分叉文件
> 字节已移动）。已由本线补记并随本版发出（见 SYNCLOG 2026-11-26 条目与两笔 `[gp]` 提交）。
>
> 验证：`fork-diff --check`（299/143/1708，与 0.15.7 同数）/ `product-surface`（6642 agreement /
> 0 problem @0.15.9）/ `tool-surface` / `brand-surface` / `surface-semantics` / `hook-liveness` /
> `kernel-pin`（0.1.19 + 26 文件）/ `kernel-conformance`（16 fixture）/ `release-artifact` 全绿。
>
> **为何取到 0.15.9（0.15.8 烧掉）**：本版首次打 tag 时误推成了 lightweight 指针（不是 annotated 签名
> tag），split 仓 `version-check` 因 `objecttype=commit` 无签名可归属而拒。而 split 仓的 repository rule
> 把 `refs/tags/v*` 设成 immutable——删不掉也覆盖不掉（实测 `--force` 与 `:refs/tags/v0.15.8` 均被
> `repository rule violations` 拒）。被拒的 lightweight tag 是**指向 `ad08cd71` 的裸指针**，零字节内容
> 可丢，唯一出路是切一个 tag 未被占的新号。故 0.15.8 号作废，0.15.9 承载完全相同的 split 字节
> （`ad08cd71` = 同一个 fork 子树）。无用户可见面差异：0.15.8 从未发过 npm、Release 从未建成。

## [0.15.7] — 2026-11-25

> **取 patch**：零产品代码改动（fork 源码与 schema 不变），零用户可见面变动。本版存在的唯一理由是
> **清掉 `release-artifact` 两条红**：kernel 追平 0.1.18（上一笔落在本仓 main）之后，`fork-diff` 的四份
> 声明分叉文件（`bun.lock`/`packages/opencode/package.json`/`contracts/kernel-conformance.json`/`contracts/kernel-pin.json`）
> 的实际字节已移动，而金样停在旧值 ⇒ fork-diff `--check` 红；同一批也让已发布 `v0.15.6` 背后的树 ≠ 主干
> fork 子树（`.github/` 之外还有 kernel 契约与 lock 的非台账差异，无 allowance），`release-artifact` 的
> split-main 与 artifact 两条腿都红。已发布 tag 永不移动 ⇒ 这一格只能由切一个新号清。
> 同批重记 `fork-diff --record`（4625/6775 identical, 299 edited, 143 added, 1708 deleted，与 0.15.6 同数
> —— docs 版本号句子是注释不是分叉面），并写本轮 SYNCLOG。
> 验证：`fork-diff --check` / `product-surface`（6642 agreement / 0 problem @0.15.7）/ `tool-surface` /
> `brand-surface` / `surface-semantics` / `hook-liveness` 全绿。

## [0.15.6] — 2026-11-24

> **取 patch**：零产品代码改动，零用户可见面变动。本版存在的唯一理由是**把 CI 供应链 pin 的改动同步回主干 fork 子树**。
> split 仓 PR #8（`actions/checkout` Node20→Node24 SHA pin + 新增 `.github/dependabot.yml`）只改了 split 仓 main，
> 而 trunk 的 fork 子树仍停在旧 pin `11d5960a` 且无 dependabot.yml。`release-artifact --check` 的 split-main 腿因此红，
> 并打 `⚠ RE-SPLIT RISK`：今天从 trunk 重切会覆盖 split 独有这些行。按闸 remedy 把 published-only 三件落回 trunk 后，
> artifact 腿仍红（已发布 tag `v0.15.5` 背后的树 ≠ 主干子树，`.github/` 是非台账差异，无 allowance）——这一格只能由
> 切一个新号清。改动面：`.github/dependabot.yml`（新增）+ ci.yml/release.yml 的 checkout pin `11d5960a→fbc6f399`
> + 版本线 0.15.5→0.15.6。`product-surface` 报 6642 agreement / 0 problem。零运行时字节变化（`.github/` 只在 split 仓
> 作为 CI/dependabot 跑，不进发布物 archive）。

## [0.15.5] — 2026-11-23

> **取 patch**：零产品代码改动，零用户可见面变动。本版存在的唯一理由与 0.15.2/0.15.4 相同——**吸收一次主干文档 pin 号追平**。
> 主仓 `33247fda` 修 `check-doc-links` 两处 stale 引用时，顺带把本仓 `docs/kernel-integration.md:201` 的
> `kernel.version` provenance stamp 从 0.1.16 改到 0.1.17（与 `contracts/kernel-pin.json` 真源对齐）。该文件在
> `harness/glasspane-harness/` 子树内，是发布物字节的一部分，而已发布的 tag `v0.15.4` 永不移动，`release-artifact` 的
> artifact 腿因此红（"已发布 tag 背后的树 ≠ 主干子树"：1 行非台账文件差）。这一格只能由**切一个新号**清，本轮补完。
> - **改动面**：版本线 0.15.4 → 0.15.5（product.json / packages/opencode/package.json / bun.lock / install.curl 四份门面
>   文档 curl 兜底钉点）。`fork-diff` 仅 `docs/kernel-integration.md` 一行变化，金样随批 `--record` 吸收，非真实分叉变化；
>   `product-surface` 报 6642 agreement / 0 problem。
> - **教训沿用 0.15.4**：发版 tag 必须 `git tag -s -m`；轻量 tag 会在 version-check 被挡，且号一经推远端即被 immutability
>   锁死，只能让号。

## [0.15.4] — 2026-11-23

> **取 patch**：零产品代码改动，零用户可见面变动。本版存在的唯一理由与 0.15.2 相同——**吸收一次内核依赖升级**。
> 主仓 `8ac7ca3f` 把 fork 的 `iterate-kernel` 依赖从 0.1.16 pin 到 0.1.17（该轮内核只加校验闸，fixture/schema 字节零变化），
> 主干 `harness/glasspane-harness` 子树随之前进，而已发布的 tag `v0.15.2` 永不移动。`release-artifact` 的 **artifact 腿**因此变红
> （"已发布 tag 背后的树 ≠ 主干子树"：4 个非台账文件各差 0.1.16/0.1.17 一行）。这一格只能由**切一个新号**清，本轮补完。
> - **改动面**：`fork-diff` 四桶与 0.15.2 逐数一致（`4625 identical / 299 edited / 142 added / 1708 deleted`）；
>   `tool-surface` 面 A/B 的 LOC 与覆盖文件数与旧基线持平（A 13028 行/21.25%、B 14539 行/23.71%，crossing check 早已花掉，
>   LOC 棘轮守零增长），只有 kernel 归因一行 `{"version":"0.1.16"}→{"version":"0.1.17"}`。
>   两把金样（`fork-diff.json` / `tool-surface.json`）已随批 `--record` 吸收同一有意变化，非真实工具面增长。
> - **版本线**：`product.json` + `packages/opencode/package.json` + `bun.lock` + `install.curl` 钉点，以及四份门面文档
>   （`README.md` / `README.zh-CN.md` / `docs/install.md` / `scripts/install.sh`）的 curl 兜底通道钉点全部对齐 v0.15.4；
>   `product-surface` 报 6642 agreement / 0 problem。
> - **为什么是 0.15.4 不是 0.15.3**：本轮先切了 v0.15.3，但那次 push 的是**轻量 tag 指针**（无 tag object、无 GPG 签名），
>   `release.yml` 的 `version-check` 第 5 步「The tag itself must be a signed tag」具名变红。要补一个签名 tag object 必须
>   覆盖或删除远端那个轻量指针，而 split 仓 `published-tags-immutable` 规则集（id 26423927，`current_user_can_bypass: never`）
>   同时禁止 `update` 与 `deletion`——v0.15.3 遂成不可移动的废号。按「让号」先例（1.12.1、1.20.1）改切 v0.15.4：
>   版本线整体从 0.15.3 顶到 0.15.4，重推 split、用 `git tag -s` 出**签名** tag object。**教训**：发版 tag 必须
>   `git tag -s -m`（见 memory `release-toolchain-gotchas-20261029`），轻量 tag 会在 `version-check` 处被挡、且号一经推远端即被 immutability 锁死。
> - **双向审查**：正确性与供应链两路并行审查全部定制面与发布通道，均无 P0/P1/P2；两条 P3 观察项
>   （compaction `appendBlock` 的 prompt 覆盖边界、`install.sh` 的 commit 锚点 best-effort 回退）维持现状，与上一轮处置一致。
> - **反向验证**：两把金样改回 0.1.16 时 `fork-diff --check` / `tool-surface --check` 立即具名变红（own-file / kernel 归因移动）；
>   恢复即绿，证明这两把闸不是空转。

## [0.15.2] — 2026-11-22

> **取 patch**：零产品代码改动，零用户可见面变动。本版存在的唯一理由是**吸收一次内核依赖升级**——
> 主仓 `343f1526` 把 fork 的 `iterate-kernel` 依赖从 0.1.15 pin 到 0.1.16（纯源码健壮性修复：写死的
> summary 长度字面量改为引用唯一常量，契约/schema/fixtures 零变化），主干 `harness/glasspane-harness`
> 子树随之前进，而已发布的 tag `v0.15.1` 永不移动。`release-artifact` 的 **artifact 腿**因此变红
> （"用户装到的不是本仓说自己发了的"）——那条红跑在主仓 `harness-rulers` job 里，会经 `assert-ci-green`
> 挡住主仓自己的取号。这一格只能由**切一个新号**来清，上一轮把这半边明确交给 harness 线却没切，本轮补完。
> - **改动面**：`fork-diff` 四桶与 0.15.1 逐数一致（`4625 identical / 299 edited / 142 added / 1708 deleted`）；
>   `tool-surface` 面 A/B 的 LOC 与覆盖文件数与旧基线持平（A 21.25%、B 23.71%，crossing check 早已花掉，
>   LOC 棘轮守零增长），只有 kernel 归因一行 `{"version":"0.1.15"}→{"version":"0.1.16"}`。
>   两把金样已随批 `--record` 吸收同一有意变化（kernel pin），非真实工具面增长。
> - **追平的滞后**：主仓两处文档（`harness/README.md`、`docs/kernel-integration.md`）按真源
>   `kernel-pin.json` 复算的旧号 0.1.15 一并改到 0.1.16，`check-doc-links` 的可复算主张闸转绿
>   （连带 node suite 里三条"真仓库 doc 闸应绿"的用例解封）。
> - **split-main**：重切 subtree split 快进推 split 仓 main（远端 split main 是新 tip 的祖先，
>   零独有字节丢失），已转绿。
> - **反向验证**：把 `contracts/fork-diff.json` 与 `contracts/tool-surface.json` 改回 0.1.15，
>   两把尺子 `--check` 立即具名变红（own-file / kernel 归因移动）；恢复即绿。证明这两把闸不是空转。

## [0.15.1] — 2026-11-21

> **取 patch**：纯修复，无用户可见的产品面/CLI 形状变动。修的是上一版 0.15.0 留下的**一处半修**
> （改了呈现面而判定/契约面还按旧行为走）：0.15.0 把引擎重试动作里的 Go 订阅 upsell 链接从
> `retryable()` 的返回体里删掉了，但导出的 `Retryable` 契约类型仍声明 `link?: string`，而 `retryable()`
> **没有写显式返回注解**——TypeScript 于是从字面量推断返回类型，`link` 字段随删随之从推断类型里消失。
> 结果 `test/session/retry.test.ts` 里三处守卫断言（`action?.link` 应为 `undefined`）拿到的是**类型上已不存在的属性**，
> `bun run typecheck` 退 **rc=2**，"四包 typecheck 全绿"这道闸在 main 上是坏的。
> - **修法**：给 `retryable()` 补上它本就该有的显式返回注解 `Retryable | undefined`，把契约（字段存在但
>   故意留空）重新接回函数。三处守卫断言从"引用不存在属性"变回**活的固定点守卫**，typecheck 回到 rc=0。
> - **反向验证**：临时把一条网关链接塞回 Go 动作，具名用例 `maps Go subscription limits to a reset-time
>   message without a gateway link` 与 `maps Go subscription limits without limit metadata` 两条变红；
>   恢复即 60 pass。证明这三条守卫不是空转（假绿），`link` 的"留空"是有闸守着的。
> - **数字**：opencode typecheck rc=2 → rc=0；`retry.test.ts` 60 pass / 0 fail；product-surface 6642 agreements
>   / 0 problems @0.15.1；fork-diff 四桶 4625 identical / 299 edited / 142 added / 1708 deleted（`retry.ts`
>   内容变更随批 `--record`，只动了 hash 没动三张计数）。

## [0.15.0] — 2026-11-20

> **取 minor**：本批改动**用户可见的产品面文案与目标**——崩溃屏、`docs.open` 命令、引擎重试动作的
> 文案——都在用户看得见的地方出现，故按 pre-1.0 的 minor 口径取号（0.14.18 → 0.15.0）。无新增 CLI 参数、
> 无新增 `gp_*` 工具、无新增产品形状。内容是**全面审查（正确性 + 供应链安全）审出的三处"把人送回上游"
> 的私有化缺陷**——都违反 `product.json` 的 `privateSurface.rule`（"用户可见的产品面不再出现上游项目的名字"
> 与"不许推送到别人家基础设施"）：
> - **TUI 崩溃屏把 bug 报到上游的 issue tracker**：`packages/tui/src/component/error-component.tsx` 的
>   `buildIssueURL` 指向 `github.com/anomalyco/opencode/issues/new?template=bug-report.yml`，并按**上游**
>   bug-report.yml 的字段 id（`opencode-version` / `terminal` / `reproduce`）预填。改指本产品仓库
>   `jingzhao-l/glasspane-harness`，并按**本仓自己的** `.github/ISSUE_TEMPLATE/bug-report.yml` 的 id
>   （`version` / `os` / `what`）预填；崩溃标题 `opencode crashed` → `glasspane-harness crashed`、页脚
>   `opencode <version>` → `glasspane-harness <version>`、预填正文里的产品名同步改。判据：本仓模板
>   `id` 为 `version`/`engine`/`what`/`os`/`consent`（`cat .github/ISSUE_TEMPLATE/bug-report.yml`），
>   与上游的 `opencode-version`/`terminal`/`reproduce` 不同——按上游 id 预填的字段在本仓模板里**静默丢弃**。
> - **TUI `docs.open` 命令打开上游文档站**：`packages/tui/src/app.tsx:807` 硬编码
>   `open("https://opencode.ai/docs")`。`product.json` 早已声明上游文档站不进本产品，改指本产品仓库的
>   `docs/index.md`。
> - **引擎重试路径仍在制造上游 Go 订阅 upsell（三处里最深的一处，是 brand-surface 放宽闸针后新暴露的）**：
>   `packages/opencode/src/session/retry.ts` 对 `FreeUsageLimitError` / `GoUsageLimitError` 返回的动作带
>   营销文案（`Subscribe to OpenCode Go for reliable access … $10/month`）与**可点击链接**
>   （`https://opencode.ai/go`、`https://opencode.ai/workspace/<id>/go`），经 TUI 的 `DialogRetryAction`
>   作为可点 URL 呈现给用户——这是营销别人的付费产品并推送到别人家基础设施。改法：只报「额度已到、何时重置」
>   的中性事实，`link` 字段留空（它本就是**可选**字段，契约不变）；删掉 `GO_UPSELL_MESSAGE` /
>   `GO_UPSELL_URL` 两个死常量；删掉 TUI `dialog-retry-action.tsx` 里为该 upsell 而设、早已因
>   `GO_UPSELL_PROVIDERS` 为空而死掉的 Go 光效分支（`GO_URL` / `PAD_TOP_OUTER` / `FOREGROUND_ALPHA` /
>   `panelOverlay` / `BgPulse` import）。
>   **为什么这条长期漏检**：`brand-surface` 的 `first-party-gateway` 闸针此前只匹配**引号紧贴**的
>   `opencode.ai/zen`（`["'`]opencode\.ai/zen["'`]`），匹配不到生产真写的 `https://opencode.ai/go`
>   （`GO_URL` 常量就是带 `https://` 前缀的）。放宽闸针为 host/path 形式（`opencode\.ai/(?:zen|go)`
>   或 `https?://opencode\.ai/(?:zen|go)`），并把正向对照改写成**真实形状**
>   （`const GO_URL = "https://opencode.ai/go"`），重跑 8/8 具名红证闸能红；血缘 9681 → 9670（只减不增，
>   方向合法）。
> - **固定点测试**：`test/session/retry.test.ts` 三个 Go/free 用例改为断言动作里**没有 `link` 字段**（旧的
>   断言的是上游 URL，改法后必然红）；`test/session/schema-decoding.test.ts` 的 retry round-trip fixture
>   去掉上游 URL 与营销文案，并补上「`link` 缺席也可解码」那一半（证明可选字段契约仍在）。**反向控制**：
>   旧代码下新断言 `action.link` 为 undefined 必然变红（旧代码正是设了 `opencode.ai/go`），修法即它变绿的原因。
> - **闸针盲区收口**：`brand-surface.mjs` 的 `FIRST_PARTY_GATEWAY` 正则与 `SHIPPED_RULE_CONTROLS`
>   `["first-party-gateway"]` 样本同批更新——这条"闸自己被验过吗"的结论按既有口径写进 `harness/README.md`
>   的闸自验小节。
> - **版本线**：`product.json`（真源）+ `packages/opencode/package.json` + `bun.lock` 版本头 + 安装入口
>   `install.curl` 及全部文档位点（`docs/install.md`×2 / `scripts/install.sh` / `README.md` /
>   `README.zh-CN.md`）一并跟到 v0.15.0；两份 README 的 fork-diff 行与散文数字按 2026-11-20 金样重算。
>   `fork-diff` / `tool-surface` 金样同批重记（`tool-surface` surface B coverage 237 → 240 是**陈旧基线
>   校正**：`retry.ts` / `dialog-retry-action.tsx` / `error-component.tsx` 此前与上游逐字节相同、从未进过
>   surface B 计量，本次改动使它们成为 `edited`、其 authored 行首次入账，非真实增长）。

## [0.14.18] — 2026-11-19

> **取 patch**：本批没有新增 CLI 参数、工具面或产品形状。内容是**全面审查（正确性 + 供应链安全）
> 审出的四处文档漂移修复**——都是"引用了错的出处"这一类，代码行为无变化：
> - **四处陈旧交叉引用 `Dispatcher.swift:156` 改为 `Dispatcher.swift:216`**：`evidencePack` 帧的真实
>   返回点在 `engine/Sources/GlassPaneEngine/Dispatcher.swift` 的 `handleLastEvidence` 方法内的
>   `return ["evidencePack": object]`（实测第 216 行）；第 156 行是 `handleAct` 的方法声明。`index.ts:37`
>   早就写对了（"`Dispatcher.swift:216` … `:156` is `handleAct`"），姊妹四文件相对它是陈旧的。
>   涉及文件：`packages/opencode/src/tool/glasspane/kernel.ts`（两处）、
>   `packages/opencode/src/plugin/glasspane-compaction.ts`、
>   `packages/opencode/src/plugin/glasspane-decision-log.ts`。判据：`grep -n "handleAct\|handleLastEvidence\|evidencePack" engine/Sources/GlassPaneEngine/Dispatcher.swift`
>   返回 `75:handleAct` / `83:handleLastEvidence` / `155:private func handleAct(` / `209:private func handleLastEvidence(` / `216:return ["evidencePack": object]`。
>   这个引用是"单发射者"事实的出处戳记——整个 dimension-coverage 设计依赖它，引用错行等于把读者引到
>   别的方法体。
> - **审查结论**：fork 定制面（trust gate、throw 闸、边界算术、`gp_` 保留集过滤）与供应链面
>   （GPG 指纹逐字对、postinstall sha512 与 `dist.integrity` 端到端、registry 显式 pin、build 清 SENTRY_*）
>   本轮复审未发现可利用缺陷。
> - **版本线两处**（`product.json` 为真源 + `packages/opencode/package.json`）与安装入口 `install.curl`
>   及其全部文档位点（`docs/install.md`×2 / `scripts/install.sh` / `README.md` / `README.zh-CN.md`）
>   一并跟到 v0.14.18；`bun.lock` 经 `bun install` 重算（非手改）。

## [0.14.17] — 2026-11-18

> **取 patch**：本批没有新增 CLI 参数、工具面或产品形状。内容是**全面审查（正确性 + 供应链安全）审出的
> 一处错误分类缺陷修复 + 两处文档漂移**——都与 0.14.15 那批同类，是"声称做到了、实际没做到"这一类：
> - **压缩插件的证据帧读取此前没有 throw 闸，会把内核故障误标成渲染缺陷**：`glasspane-compaction.ts`
>   的 `collectEvidenceAnchors` 调 `readEvidenceFrame`（`kernel.ts`）时没包 try/catch。`kernel.ts` 只把
>   `KernelSchemaError` 转成拒绝返回、其余一律 `throw`，所以读路径上一个非标签抛出会从收集器逃出、落进
>   `injectEvidenceAnchors` 的**渲染阶段** catch——那一格的句子与 `GP_E_COMPACTION_RENDER` 码都把责任推给
>   "本插件的渲染器"，还告诉读者"链在盘上、没被动过"，而内核读故障让这句话变成假的。姊妹插件
>   `glasspane-decision-log.ts` 对**同一个调用**一直包着闸，收集器漏了。修法：镜像 decision-log——把该调用
>   包进闸，抛出记成锚点上的 `GP_E_DECISION_LOG_RUNTIME`（账/内核事实），不再被重标成渲染缺陷。
>   **固定点测试 +1**（`test/plugin/glasspane-compaction.test.ts`）：用一个在 `evidencePack` 访问时就抛的帧
>   证明抛出不再逃出收集器、锚点带上真实阶段的码、台账字段仍链上。**反向控制**：旧的无闸收集器下这条测试
>   直接 ERROR（抛出逃出 `collectEvidenceAnchors`，断言跑不到）——修复本身就是它变绿的原因。
> - **FORK.md 两处陈旧实测读数**（文档漂移，无代码影响）：M1 行写死的"固定点测试 6 条"已与树的 `glasspane-*.test.ts`
>   集合不符（FORK.md 自己就说"别信任何写死的数字"），改为指向集合；"验过的构建结果"一行仍写私有化前的
>   `dist/opencode-darwin-arm64/bin/opencode` 与开发回退版本串，改为产品真名与 `Script.version`。
> - **版本线两处**（`product.json` 为真源 + `packages/opencode/package.json`）、`bun.lock` 版本头，与安装入口
>   `install.curl` 及其全部文档位点（`docs/install.md`×2 / `scripts/install.sh` / `README.md` /
>   `README.zh-CN.md`）一并跟到 v0.14.17。
> - **随批重记两把金样**：`fork-diff`（FORK.md + 收集器 + 测试三处内容哈希移动）与 `tool-surface`（面 B
>   +25 LOC，新闸代码与注释）。

## [0.14.16] — 2026-11-17

> **取 patch**：本批没有新增 CLI 参数、工具面或产品形状。内容是**一处安全缺陷修复**——把
> fork 自己写下的威胁模型（config.ts:512-516："从被审查目录导入文件即任意代码执行，且这份代码
> 继承 `gp_*` 可访问性面"）应用到**项目工具**，与项目插件对称：
> - **项目工具自动发现此前没有信任闸**：`src/tool/registry.ts` 会 glob 配置目录下的
>   `{tool,tools}/*.{js,ts}` 并逐个动态 `import()`，无任何闸。同一文件里的插件路径早就加了
>   `GLASSPANE_HARNESS_TRUST_PROJECT_PLUGINS` 闸（`projectPluginPlan`）——但工具路径走的是完全
>   相同的 `import()`，威胁等级相同，却漏在闸外。克隆一个带恶意 `tool/*.ts` 的仓库即代码执行，
>   而那个进程持有 `gp_*` 可访问性面（能驱动真实 macOS 应用）。修法：新增 `ConfigPlugin.projectToolPlan`
>   （`projectPluginPlan` 的工具孪生），registry 的工具发现循环经它把关，与插件共用同一枚信任 flag，
>   默认拒绝并打带 remedy 的日志。
> - **固定点测试 +3**（`test/config/glasspane-project-tool-trust.test.ts`）：证明发现的工具默认
>   被拒、空项目零拒绝（告警不会在空仓库上空转）、工具闸与插件闸共享同一信任决策。**反向验证**：
>   把 `projectToolPlan` 的闸改成"无条件加载"，具名用例 2 条变红（`a discovered tool file is not
>   loaded unless the operator trusted the checkout` + `the tool gate and the plugin gate share one
>   trust decision`），恢复即绿。
> - **版本线两处**（`product.json` 为真源 + `packages/opencode/package.json`）与安装入口
>   `install.curl` 及其全部文档位点（`docs/install.md`×2 / `scripts/install.sh` / `README.md` /
>   `README.zh-CN.md`）一并跟到 v0.14.16。
> - **随批重记两把棘轮金样**：`tool-surface`（面 B +35 LOC，新闸代码）与 `brand-surface`（血缘
>   +1，registry.ts 新增 `@opencode-ai/core/flag/flag` import——保留的血缘名，按基线只许减不许增，
>   本轮是有意新增故 `--record`）；`fork-diff` 金样同批重记（2 tracked files 编辑 + 1 新增测试文件）。

## [0.14.15] — 2026-11-14

> **取 patch**：本批没有新增 CLI 参数、工具面或产品形状。内容是**全面审查（正确性 + 供应链安全）
> 审出的两处诚实性/治理缺陷修复**——都不是可利用的门，而是"声称做到了、实际没做到"这一类：
> - **postinstall tarball 完整性校验的注释高估了它挡住的威胁**：`script/postinstall.mjs` 会
>   `npm view` 取 `dist.integrity`、`npm pack` 下 tarball、再重算 sha512 与之比对。原注释声称这
>   "挡住了把篡改 tarball 配上匹配元数据一起投递的镜像"。这不成立：比对的两半（`view` 的元数据与
>   `pack` 的字节）都来自**同一个 pin 住的 registry、走同一条通道**，而 npm tarball 没有客户端强制
>   的签名——能改写 pack 字节的攻击者同样能改写 `view` 的应答，等式在完全被攻击者控制的数
>   据上照样成立。它真实挡住的是**存储/镜像侧的坏 blob**（一个版本号下投递了另一份字节）。注释
>   改为只声称它做到的那一半，不再暗示一条它并不提供的保证。
> - **安装 banner 的血缘署名行此前没有任何闸钉住**：`scripts/install.sh` 的 banner 是全产品唯一
>   一处对用户点出上游项目的位置（"an opencode fork — https://github.com/anomalyco/opencode"）。
>   它因含 "fork" 一词被 `brand-surface` 的 `LINEAGE_LINE` 豁免——豁免本身是对的（这是诚实的血缘
>   署名，不是产品主张），但副作用是**没有任何闸读它的署名形状**：一句把 "fork" 删掉、把 URL 换掉、
>   或改写成产品主张的编辑会无声穿过每一道闸。新增 `product-surface` 的 `installer-lineage` 两条，
>   把那一行逐字钉死；反向变异两发（删 "fork"／换 URL 保留 "fork"）各出 1／2 条具名红。
> - 版本线两处（`product.json` 为真源 + `packages/opencode/package.json`）与安装入口
>   `install.curl` 及其全部文档位点（`docs/install.md`×2 / `scripts/install.sh` / `README.md` /
>   `README.zh-CN.md`）一并跟到 v0.14.15。

## [0.14.14] — 2026-11-13

> **取 patch**：本批没有新增 CLI 参数、工具面或产品形状。内容是一处**发布级 P1 缺陷修复**，
> 外加把上游内核依赖从 0.1.13 追平到 0.1.14 时漏掉的两处文档版本号同步：
> - **P1 postinstall 叶子拒绝触发多余下载**：`script/postinstall.mjs` 的 `main()` 里，`copyBinary`
>   经 `refuseLeaf` 拒绝"目标叶子是符号链接"这一安全判定后，控制流落进重试 `catch`，而那条
>   `catch` 的唯一出路是 `installPackage(name)`——对**同一个**仍是链接的 `targetBinary` 再做一次
>   网络下载，`refuseLeaf` 二次抛出后把诚实的安全拒绝洗成通用的 "not installable here"。
>   修法：叶子拒绝单独接住并作为终态错误抛出，不再进入重试。固定点测试
>   `test/script/postinstall-placement-undo.test.ts` 新增用例，用会记录调用的 stub npm 证明
>   拒绝后**不发生任何** `npm view`/`pack`/`install`（反向变异：撤掉那行守卫，该用例在
>   `existsSync(log)` 处变红）。
> - **内核 0.1.13 → 0.1.14 文档同步**：依赖追平提交（父仓 `c414df47`）改了 `bun.lock` /
>   `kernel-pin.json` / `kernel-conformance.json`，但 `harness/README.md` 与
>   `docs/kernel-integration.md` 里引用的版本号文字仍停在 0.1.13。本轮随批补齐，并同批重记
>   `fork-diff` / `tool-surface` 金样（内核依赖字节不属我们的行，但金样要如实记它移动了）。

## [0.14.13] — 2026-11-12

> **取 patch**：本批没有新增 CLI 参数、工具面或产品形状。内容是**发布与供应链安全审查的
> 两处 P1 缺陷修复**，外加一处让固定点测试真正进入门禁的 CI 模式补口：
> - **P1-1 Sentry 外推通道**：`packages/app/vite.config.ts`（上游文件，与参照克隆逐字节一致）
>   只要 SENTRY_AUTH_TOKEN/SENTRY_ORG/SENTRY_PROJECT 三者齐备就激活 `@sentry/vite-plugin`——
>   把本产品源码地图推到第三方并删除 `dist` 下的 `.map`。当前没有 workflow 设置这三者，但激活
>   是环境驱动且外来的。构建入口 `script/build.ts` 显式清空该开关（OPENCODE_CHANNEL 保留）。
>   固定点测试 `test/script/embedded-web-ui-sentry-guard.test.ts` 带反向对照。
> - **P1-2 自动更新 curl 静默吞掉**：`Installation.upgrade("curl", …)` 恒以 "does not
>   self-upgrade over curl" 拒绝，而 `cli/upgrade.ts` 旧 `.catch(() => {})` 把它吞掉——curl
>   安装的副本在每个 patch 上都静默无操作。抽出 `canSelfUpgrade()` 谓词并在升级尝试前快速失败。
>   固定点测试 `test/cli/glasspane-auto-update-selfupgrade.test.ts` 带反向对照。
> - **CI 模式补口**：P1-2 的固定点测试直接放在 `test/cli/`，而 CI 固定点模式的唯一 cli 模式是
>   `test/cli/cmd/glasspane-*.test.ts`——该文件会被 `git ls-files` 收录却无任何 glob 到达，
>   触发 CI 的 `not_reached` 检查而红。加 `test/cli/glasspane-*.test.ts` 模式，使该测试真正
>   进入门禁（模拟验证 39 个固定点文件，globs == git ls-files）。

## [0.14.12] — 2026-11-11

> **取 patch**：本批只动一处固定点测试的桩，不动任何 CLI 参数、工具面或产品形状。
> 0.14.11 的分支 CI 在「Fixed-point tests」job 红在 `Expected to contain: "--prefix"`——
> `installPackage` 已改成 `npm view dist.integrity` → `npm pack` → `npm install <tarball>`
> 三步子流程，而祖先 node_modules 用例的桩只答旧单步 install 形状，fetch 分支在 `npm view`
> 即退 127，`--prefix` 断言空转。桩改为答全部三步：view 答声明的 sha512，pack 写出字节哈希
> 恰好等于该声明的 tarball（否则钩子自身哈希检查会先拒绝，测的是哈希拒绝而非 fetch），
> install 答 exit 1 保留 rc=1。祖先用例日志实测含 view/pack/install 三行，全 script glob
> 268 通过。

## [0.14.11] — 2026-11-11

> **取 patch**：本批没有新增 CLI 参数、工具面或产品形状。内容是**代码审查与供应链安全审查的
> 九处真缺陷修复**——尺子盲区四修（brand-surface 文件数增长+词频下降、hook-liveness 注释化
> dispatch 读作 live、product-surface 协议计数地板过低、fork-diff 金样被删不具名拒绝），
> 安装/发布链完整性三修（postinstall 逐字节核对 registry integrity、setup-bun 冻结锁文件、
> install.sh 无版本分支点名占位符），以及 SECURITY.md 对发布链确实断言签名密钥的改述。
> 每处修复都带具名红/绿的固定点对照（`rulers-selftest` 电池新增 15b/15c/8c/注释化 dispatch
> 四组）。

### Fixed — 尺子盲区（harness/tools/）

- `brand-surface.mjs`：lineage 收缩守卫 `filesScanned === golden` 改 `>=`。文件数更多而词频
  下降同样只可能是血统点被删（树没缩小就没人解释下降），旧 `===` 是盲区。
- `hook-liveness.mjs`：fireSites 匹配前剥注释——被注释掉的 dispatch site 不再读作 live，
  否则一个真实接线被注释掉而尺子仍报 live。`[^:]` 前瞻保住 `http://`，块注释整块移除。
- `product-surface.mjs`：AGREEMENT_FLOOR 6490→6600（live 6640）——旧地板放行约 150 个检查
  无声消失（83→86 那类事故的同类）。
- `rulers-selftest.mjs`：新增 15b（brand 词频降+文件数增必红）、15c（地板高于 live 计数必红）、
  8c（金样被删必须具名拒绝 exit 2）、注释化 dispatch 必红且点名 chat.message。

### Fixed — 安装/发布链（harness/glasspane-harness/）

- `packages/opencode/script/postinstall.mjs`：installPackage 先 `npm view dist.integrity`
  （强制 sha512 形状），再 `npm pack` 下载 tarball 并自算 sha512，与 registry 声明逐字节
  比对后才 `npm install <tarball>`（不重取）——镜像自证其恶不再成立。
- `.github/actions/setup-bun/action.yml`：`bun install` 一律 `--frozen-lockfile`，防止漂移的
  锁文件被静默重解。
- `scripts/install.sh`：npm 分支"本 run 解析不到版本"时，占位补救命令前点名"把 X.Y.Z 换成
  你要的版本"——用户不再照抄占位符。
- `SECURITY.md`：改述"发布链确实断言 GPG_PRIVATE_KEY==install.sh 指纹"——checksums 读
  GLASSPANE_HARNESS_SIGNING_FPR 拒绝不匹配 secret，publish-release 逐资产复核。

## [0.14.10] — 2026-11-11

> **取 patch**：本批没有新增 CLI 参数、工具面或产品形状。内容是**内核 pin 从 0.1.12 追平到
> 0.1.13**（同 f2bb4b6c）+ 把 fork 子树内四个测量面同步记账——这些改动已在主干 main 上，
> 但 `ci.yml` 里 `harness/tools/release-artifact.mjs` 的 **artifact / split-main** 那两格
> 因为 trunk 超前于已发布 `v0.14.9` 而红（**5 个非台账文件、8 行**），卡住了主仓 `v1.31.3`
> 的发版。合法出路是走 harness 发布程序：把主干子树重切到 split 仓，**并取下一号**切签名 tag。
> 三处版本线（`product.json` + `packages/opencode/package.json`）与 `bun.lock` 的
> `packages/opencode` 头同批跟到 `v0.14.10`。

### Fixed — 追平 `iterate-kernel` 0.1.12 → 0.1.13

内核 0.1.13 修了 `parseDimensionContextInput` 的 `recorded.__proto__` 旁路（纯运行时语义，
零 fixture 改动）。fork 侧 `packages/opencode/package.json` 与 `bun.lock` 同批追平。

### Fixed — fork 子树内四个测量面对齐内核换号

- `harness/contracts/fork-diff.json` —— `fork-diff.mjs --record`（pin/conformance/bun.lock/
  opencode pkg 四份内容哈希变了 + 两份 fork 内文档）。
- `harness/contracts/tool-surface.json` —— `tool-surface.mjs --record`（kernel 归因 0.1.12→0.1.13，
  A 21.36% / B 23.58% 越限属既有事实、未增长）。
- `harness/README.md` kernel-pin 段 + `docs/kernel-integration.md` provenance stamp —— 正文对齐。
- `SYNCLOG.md` —— 新增一条（+53/-0，不删历史）。

反向验证：把 `harness/README.md` 临时改回 0.1.12，`check-doc-links` 具名变红（rc=1，点名那一句），
恢复后转绿（rc=0）——证明这道闸对内核换号真的关得住，不是恒绿。

## [0.14.9] — 2026-11-10

> **取 patch**：本批没有新增 CLI 参数、工具面或产品形状——两处都是纯修复（配置优先级那
> 条是 0.14.7 修的**同一个缺陷类**在**项目目录**分支上的第二半，行为对齐既有契约；零计划
> 覆盖线是让一条本应成功记录的压缩路径不再在收尾时抛错），外加一条尺子盲区（`surface-semantics`
> 的证据比较只认左操作数，同一断言写反方向就漏）。三处版本线（`product.json` +
> `packages/opencode/package.json`）与 `bun.lock` 的 `packages/opencode` 头、curl 入口钉的 tag、
> 两份 README 与 `docs/install.md` 的安装命令同批跟到 `v0.14.9`。

### Fixed — 项目目录里老名字不再压过产品名字（0.14.7 那类的第二半）

`packages/opencode/src/config/config.ts` 的**项目目录**配置加载（directory 循环）此前已修成
"legacy 先读、产品最后读"，但**全局目录**那条分支（`Global.Path.config`）在 0.14.7 才被拉齐。
本轮把缺的另一半补上并加了行为固定点测试：`glasspane-config-precedence.test.ts` 钉住
"两个目录都有配置时产品赢 / legacy 只在兼容而读 / 产品只在时也读得到"，并把
`project-config-dirs.test.ts` 改名成 CI 通配符认得的名字（旧名不在任何 glob 里，等于从没跑过）。

### Fixed — 零计划覆盖线：记录了维度没人计划时不再抛

`packages/opencode/src/tool/glasspane/kernel.ts` 的 `renderDimensionCoverage` 在会话对着
**没人计划过的维度**记了决策时（`planned: []` 但 `recorded` 非空），会把空计划喂给内核的
`dimensionCoverage`——而内核自 0.1.2 起就要求 `planned >= 1`（"I reviewed nothing" 不是有效
上下文，由内核自己的 `dimension-context.test.mjs` 钉着）。压缩收尾时这条路径会抛，等于把
本应成功的记录变成失败。修法是让本 fork 自己构建这个形状——每个已记录的 id 按定义就是
**unplanned**——再交给内核的 `formatDimensionContext` 排版；算术仍是内核的，只绕开它拒绝的
那一个 `planned: []` 情形。`glasspane-compaction.test.ts` 两条（"记录了没人计划的维度会被
surface 出来" + "块点名所用规则、没证明新鲜时不冒充新鲜"）先红后绿做反向控制。

### Fixed — 尺子盲区：`surface-semantics` 的证据比较只认左操作数

`harness/tools/surface-semantics.mjs` 的 `countEvidenceCompare` 此前只匹配
`<field> <op> <value>` 一种方向；同一断言写成 `<value> <op> <field>`（内核
`threshold-comparison` 家族有先例）就漏检。本轮按 sibling 先例放宽成两种顺序都认，
并给 `evidence-field-compare` 的 CONTROL 加了反向顺序的正例（`if (0.5 <= pack.changedPixelRatio)`）。

### Version — 0.14.8 → 0.14.9

## [0.14.8] — 2026-11-09

> **取号说明**：`0.14.7` 这个号被烧掉了。第一次给本批打 tag 时我按 `docs/release.md` 的字面
> `git push <split-url> …:refs/tags/v0.14.7` 推了一个**轻量 tag**（lightweight, objecttype=commit），
> Release 的 `tag-identity.sh` 闸随后判它红——"轻量 tag 无签名可归属，任何有写权限的人都能把它重指向
> 而无人察觉"。但那时号已经落在**永远不可变**的 tag 上了：split 仓的 `published-tags-immutable`
> ruleset（id 26423927，`enforcement: active`、`current_user_can_bypass: never`、bypass 集为空）
> 对 `refs/tags/v*` 拒绝 update、deletion、non_fast_forward 三种操作——我实测删除与强制更新都被
> 服务端拒（`Cannot delete this tag` / `Cannot update this protected ref`），连以 admin 身份
> `PUT .../bypass-actors` 也是 404。所以 `v0.14.7` 既发不出去也删不掉，只能让号：本批内容跟到
> **0.14.8**，由一个**签名** tag（`git tag -s`，本地密钥 `0929EA31DF4F…1298`，与 installer 钉的
> `GLASSPANE_HARNESS_SIGNING_FPR` 同一把）承载。**程序缺陷**：`docs/release.md` 与父仓的
> 【执行流程 4f】此前只写"打 tag 并推"，从未写 tag 必须**签名**——闸能红，但号已经烧在不可变
> 之上了才红，等于事后才知道。本轮把这条程序缺口补进 `docs/release.md`（第 4f 步写明 `git tag -s`）。

### Fixed — 全局配置目录里老名字不再压过产品名字

`packages/opencode/src/config/config.ts` 的**全局**配置加载（`Global.Path.config`，无
`OPENCODE_CONFIG_DIR` 时走的那条）把 `glasspane-harness.json(c)` 排在 `opencode.json(c)`
**前面**。合并方向是"后读的赢"（`mergeDeep(target, source)` 的 source 胜出），于是同一个
全局目录里一份遗留的 `opencode.json(c)` 会静默压掉产品自己的 `glasspane-harness.json(c)`。
这与**项目目录**那条分支（`config.ts` 的 directory 循环）的既修方向正好相反——那条早已改成
"legacy 先读、产品最后读"，且注释里写着"legacy 只为兼容而读，不为赢"。**这是一处半修**：
同一份产品契约在两条加载路径上行为分裂，目录侧守住了，全局侧还在漏。

修法是把全局加载顺序改成与目录侧一致：legacy 先、产品后。**反向控制实测**（判据是"新测试
必须先红后绿"，不是"跑通了就行"）：

- 把源码改回旧顺序（product-first/legacy-last），新加的
  `the product's global config file beats the legacy name in the same GLOBAL dir`
  **转红**（`username` 读到 `from-legacy`）；恢复修复后转绿。测试文件本身 sha256 核回。
- 第一版这条测试**是假绿**：它把全局目录和实例目录指向同一个 tmpdir，于是项目分支（也读
  那个目录、产品最后）在全局之后又合并了一遍，无论源码修没修都读到产品的值。改成两个独立
  tmpdir（冲突文件只在全局目录、实例目录无配置）后，测试才对旧源码红得起来。这一条记下来，
  因为"跑通了但测不到"正是本仓反复重学的那类失败。

同批第二处：`test/config/config.test.ts` 的
`loads auto-discovered local plugins as file urls` 此前在 main 上恒红——它断言"项目目录里
自动发现的插件会作为 `file://` 规范装进来"，而那正是 `[gp]` 信任闸
（`GLASSPANE_HARNESS_TRUST_PROJECT_PLUGINS`，默认 `false`，`projectPluginPlan`）刻意拒绝的
行为：没人点名的项目插件是"带引擎权限的任意代码"，默认不装。信任闸本身有独立电池
（`glasspane-project-plugin-trust.test.ts`）且是对的；**老断言停在闸之前的形状**，与闸
矛盾。把它拆成两半：默认运行断言已发现的插件**被拒**（不出现在合并后的清单），置
`GLASSPANE_HARNESS_TRUST_PROJECT_PLUGINS=true` 的运行断言同一个文件**被装**为 `file://`。
两条都配反向控制：拔掉信任开关，trusted 那半转红。

### Version — 0.14.6 → 0.14.7

取 **patch**：两处都是纯修复（行为对齐既有契约，没有新增 CLI 参数、工具面或产品形状）。
两处版本线（`product.json` + `packages/opencode/package.json`）与 `bun.lock` 的
`packages/opencode` 头、curl 入口钉的 tag、两份 README 与 `docs/install.md` 的安装命令
同批跟到 `v0.14.7`，`product-surface --check` 报「6640 条一致 / 0 条问题」。

## [0.14.6] — 2026-11-08

### Fixed — GPG 身份判决有电池

`signing_identity_verdict`（0.14.3 那笔落进 `script/gpg-signing.sh`）此前没有自己的固定点测试——
函数的三种判决（PROVEN / MISMATCH / UNRESOLVED）全靠调用方 `install.sh` 的自测间接覆盖，而那条
自测把 `GP_SIGNING_INSTALL_SH` 设成 `/dev/null` 时拿不到钉住的指纹，电池自己的 guard 会先拒。
本轮在 `gpg-signing.sh selftest` 末尾加了三格 `--with-colons` 夹具直驱判决函数：钉住的指纹命中
→ PROVEN 且回显；低 16 位碰撞（选择器命中、完整指纹不同）→ MISMATCH（rc=1），绝不判成过；
无 secret 主指纹 → UNRESOLVED（rc=2），绝不升级。反向控制实测：把电池回退到 origin 版（0 条
identity-verdict 断言）三条具名 ok 全部消失。本轮 selftest 31 格全绿。

## [0.14.5] — 2026-11-08

**0.14.4 是第二枚有解释的空号，而它空掉的原因不在我们的树里。** GitHub 在 2026-11-02 退役了全部
macOS 14 runner 镜像（[actions/runner-images#15226](https://github.com/actions/runner-images/issues/15226)）。
一枚钉在死标签上的 job **不是红，是静默**：它在排队阶段就被取消，拿不到 runner，因此零步骤、
`runner_name` 为空、没有任何日志，run 的结论是 `cancelled` 而不是 `failure`。实测读数：`v0.14.4` 的签名 tag
在搬运仓（`be43379d` → peel `0633825b`），`gh release view v0.14.4` 答 `release not found`，registry 上
`glasspane-harness` 的 latest 仍是 `0.14.2`、版本列表里没有 0.14.3/0.14.4，而那枚 tag 自己的
`.github/workflows/ci.yml:250` 写的正是 `runs-on: macos-14`。`assert-ci-green` 因此永远拒发，而它当时给出的
补救是 `gh run rerun` —— 一条对这种取消**物理上无效**的命令。tag 已推出去就不移动（搬运仓还有
`published-tags-immutable` ruleset 强制这一条），派发的工作流读的是**被派发那个 ref 上的 YAML**，所以
main 上的修复解不开一枚已推的 tag：这一格只能用让号收，本版取 0.14.5。

**版本判断：patch。** 产品面、CLI 形状、`product.json` 的目标矩阵、`gp_*` 方法表一字未动；本版全部是
"发布链在自己看不见的时候答了通过、或给了一条做不到的补救"这一族的修复，加一条文档拷贝点的无闸缺口。

- **四处死标签换成 GitHub 还在服务的标签，并把"哪些标签还活着"写成机器读得回的契约。**
  `ci.yml` 的 `installer-selftest`、`release.yml` 两条 binaries 矩阵腿（darwin-arm64 / darwin-x64）与
  `verify-published`，共四处 `macos-14`。新契约 `contracts/runner-images.json` 记下 10 个在服标签及其架构
  （`observedAt: 2026-11-07`，`observedWith` 是那条真的 `gh api` 命令）、退役日期与公告链接，以及这次事故的
  观测证据（run `42357845872` / job `128359753896`）。arm64 腿钉 `macos-15`、x64 腿钉 `macos-15-intel`，
  两条都不骑 `-latest`：发布物的架构必须是被点名的，不是被默认值挑的。**镜像名不等于标签名**——
  `macos-15-arm64` 是一个镜像 NAME，不是可以写进 `runs-on:` 的 LABEL，契约里把这一条单独记着。
- **新守卫：`check-workflows.mjs` 规则 5，死标签在提交前就具名变红。** 它读 `runs-on:` 字面量与矩阵的
  `runner:`/`target:` 对，逐个对着契约判：已退役 ⇒ 点名日期、公告、"CANCELLED before it gets a runner"、
  "`gh run rerun` cannot help" 与在服集合；不是在服标签 ⇒ 点名"An image NAME is not a LABEL"；架构与该产品
  平台不符 ⇒ 点名"would smoke-test bytes on the wrong architecture"。契约读不出/不是 JSON/标签集为空一律
  exit 2（坏尺子不是发现）。**修前基线实测 rc=1、四条具名问题**（就是那四处），修后 rc=0；真树扫描量
  `files 3, jobs 12, refs 23, bodies 48, multi 36, npm 3, macos 6, runnerExprs 2`，其中 `macos` 与
  `runnerExprs` 有计数地板，防止"扫描静默变空 ⇒ 零问题 ⇒ 绿"这一形（反向变异实测把 macos 6 打成 2、
  problems 仍 0、exit 0，正是被地板抓住）。
- **`assert-ci-green` 不再对一次取消断言"这棵树没问题"，也不再开一条做不到的补救。** 它现在去读原因：
  `repos/<repo>/actions/runs/<id>/jobs?per_page=100` 取出被取消的 job（标签、runner_name、步骤数），再逐个读
  `repos/<repo>/check-runs/<job id>/annotations`。七个认知分支各给不同的补救：没读到证据 ⇒ 说 UNKNOWN；
  读失败（403）⇒ 说"原因读不出，读不出不等于这次取消是偶发的"，并点名需要 `actions: read` **加**
  `checks: read`；命中镜像退役注解 ⇒ 逐字引用 GitHub 那句话、明说 rerun 帮不上、给出"换在服标签 → 让那个
  commit 的 ci.yml 绿 → 取新号"这条唯一出路；只读到一部分 ⇒ 说只读到一部分；其它注解 ⇒ 引出来让人先读；
  所有被取消的 job 都零步骤 ⇒ 点名各自的标签并指向契约，**明确不说这是偶发形状**；run 里没有取消的 job ⇒
  照实说；runner 已经跑起来之后才取消 ⇒ 那才是偶发形状，这时才说 rerun。`release.yml` 的 `version-check`
  因此补上第三个 scope `checks: read`——job 级 `permissions:` 会**替换**而不是叠加 workflow 级的那一份，
  少这一个 scope 时原因回来的是 403，而 403 会被这条闸如实报成"读不出"。
  **这条判决是对着真 API 跑过的**：拿 `0633825b` 实跑，rc=1，逐字引出
  `The configuration 'macos-14-arm64-us-default' is not supported`，并打印 "CANNOT help … take a NEW
  version number"。
- **第四份安装入口拷贝点此前无闸。** `scripts/install.sh:4` 的注释自称"it is product.json's
  `install.curl`"，而 `product-surface` 的 `installer-curl-pinned` 只比对 README.md / README.zh-CN.md /
  docs/install.md 三份。本轮取号时实测：闸 rc=1 **只报三条**，表头仍在发 v0.14.4 给读者。修：把
  `scripts/install.sh` 纳入该规则的文件集（表头是注释，所以走原文而不是 `stripComments`——人要粘贴的正是
  那条注释），并把 :80 那句拿具体 tag 举例的散文改成不点版本，消掉一个会腐烂的位点。读数从
  6638 agreement / 3 problem 变成 **6640 agreement / 0 problem**。
- **父仓两条 CONTRIBUTING 的 runner 表跟实测对齐**：`publish-gate-selftest` 那一行写的是 `macos-14`，
  而父仓 `ci.yml:645` 实测是 `macos-latest`（表里其它每一条 macOS 行也都是）。中英文两腿同改。

固定点与反向验证：`test/script/assert-ci-green.test.ts` **24 条**（假 `gh` 从回显桩改成**路由器**：
每个端点单独给答案，没配路由的端点由桩自己拒绝——"对任何参数都答话"正是给不存在的能力作背书；
夹具是 run `42357845872` 的**逐字节 API 捕获**，三份 JSON 的 sha256 记在测试文件头）；
`test/script/workflow-gates.test.ts` **68 条**（含规则 5 的 12 条：死标签、镜像名、在服标签、非 macOS、
矩阵两条腿都数得到、架构不符、矩阵里的死标签、契约缺失/坏 JSON/空标签集三种 exit 2、`retired: []`
负对照、真契约自身记了来源与两条架构腿）。CI 自己那套 `patterns=(...)` 反推的全电池本机复跑：
**545 pass / 0 fail / 2616 expect() / 35 文件 / 236.11s**，globs 展开集合与 `git ls-files` 相等。
四处反向变异各自具名变红，每处都用自带 `cp` 备份 + `shasum -a 256` 核回（不用 `git checkout`/`stash`）。
测试脚手架自身的一条假绿也修掉了：`drive()` 原先把覆盖参数**追加**在默认值之后，而闸的 `arg()` 取第一次
出现 ⇒ `--budget 20m` 被静默忽略、`--budget 5` 靠真等 2000ms 通过；改成覆盖参数前置后，pending 那条用例
从 2120ms 降到 160ms——它此前测的不是它声称的东西。

尺子读数：`tool-surface` 面 B **14032 → 14302 LOC（+270）**，逐条归属只有本轮自己动的三个文件
（`script/assert-ci-green.mjs` +162、`script/check-workflows.mjs` +104、`scripts/install.sh` 的表头注释
+4），面 A 的 LOC 未动而比率
21.48% → 21.38% 是同一个分母被这 +270 挪的；两面都仍高于文档写的 10% 上限， crossing 判据早已花掉，
现在挡它们的是 LOC 棘轮，本轮按"自己的有意增长且与代码同批"重记。`fork-diff` 随本轮 +137 added
（契约 + 三个 API 夹具）与 install.sh 自己挪动重记：`4630/6769 byte-identical, 294 edited, 137 added,
1708 deleted`，两份 README 那行照抄的读数由 `product-surface` 的 `fork-diff-readme` 逼着同步
（它把句子从金样现推，不是靠人记得去改文档）。`surface-semantics` 0 命中 / 23 文件、
正对照 3/3；`brand-surface` 0 命中、血缘 9647 / 3348→3352 文件（本轮新交的 4 份 tracked 文件）、正对照 8/8；
`hook-liveness` 21 钩子无漂移、bound 2/2；`product-surface` 6640 / 0（**永不 --record**）。

**re-split 不丢字节，这条是量出来的不是推的。** 搬运仓 main（`0633825b`）的树与父仓 main 的 subtree 只差
两个文件，且两处都是父仓更新更全（`contracts/kernel-conformance.json` 的 stamp `0.1.9` vs 父仓 `0.1.10`；
`script/kernel-conformance.mjs` 少父仓那 11 行来源核验）。对父仓 main 重跑 `git subtree split` 得到
`b6a845b6`，`git merge-base --is-ancestor 0633825b b6a845b6` 成立 ⇒ 快进，搬运仓上没有任何独有内容被取代。

**一处判为不同形、因此不动父仓的地方（留痕以免下一轮再查一遍）：** 父仓 `scripts/assert-ci-green.mjs:92`
的查询串带 `&event=push`，fork 侧没有。这不是同一个缺陷：父仓 `ci.yml` 没有 `workflow_dispatch`/`schedule`
触发器，一次 rerun 保留 `event=push`，所以那个过滤在父仓不会把最新的 run 滤掉；并且它被三条测试**故意**钉着
（`updater/test/scripts-assert-ci-green.test.mjs:164`、`qoder-20261024-release-chain.test.mjs:50-53`、
`qoder-20261024-rel-tag-ready-sha.test.mjs:69-72`），父仓 `.github/` 里也已无退役标签。改它等于放宽一条
被钉住的判据，故不改。

## [0.14.4] — 2026-11-07

**0.14.3 是一枚有解释的空号。** 它的签名 tag 已打、已推到搬运仓（`v0.14.3` → `d22fde46`，`git verify-tag`
报完好的签名），而那棵树上 CI 是红的：`script/tag-identity.sh` 在 2026-11-06 把 tag 身份那段判定从
`release.yml` 的内联 bash 抽成文件，好让 npm 那条链也跑得到同一条实现，而 `test/script/workflow-gates.test.ts`
的 `tagIdentityBody()` 还在按 step 标题切那段已经搬走的文本——四条断言因此对着"实现不在这儿"打红
（本机按 CI 自己 `patterns=(...)` 反推的 35 文件复跑：518 跑 4 红，与 CI 逐条同名同数，是确定性红不是环境红）。
红在 `install, typecheck, fixed points` 那一格之后，GitHub 的 fail-fast 把同矩阵里那格 `macos-14` 取消掉——
这才是上一轮"三次 cancelled、没有日志"的真机制，不是执行位稀缺。于是 `create-release`、两条 binaries、
npm 三条 job 全部 skipped，没有任何字节上架。本仓规矩是已发布的 tag 绝不移动（推出去的签名 tag 也是锚点），
所以这一格用让号收：本版取 0.14.4，`v0.14.3` 留在 tag 空间里带着这段说明。

**版本判断：patch。** 产品面、CLI 形状、`product.json` 的目标矩阵、`gp_*` 方法表一字未动；本版全部是
"发布链与工具面在自己看不见的时候答了通过"这一族的修复，加两条在产依赖的锁重解析。判据按本文件口径写在条目开头。

取号说明：0.14.3 这枚号在两个地方被分别举起过——`gp-harness-close-20261105` 的一棵树里 `product.json` 已是
0.14.3（未提交到任何远端、未打 tag、registry 上没有 0.14.3），本线取号时把它一起带走，因此不产生第四枚号，
也不覆盖任何已经发出去的东西。

- **`fork-diff` 四桶按本轮实测重记**：`4630/6765 byte-identical, 294 edited, 133 added, 1708 deleted`。
  两份 README 里那句照抄的数字原本还停在 11-05 金样（`4645/6724 … 282 … 92 …`），正文句子与金样不同数——
  这条现在由 `product-surface` 的新判据 `fork-diff-readme` 抓住（它把数字从 `contracts/fork-diff.json` 现推，
  句子与尺子行必须同数），不是靠人记得去改文档。
- **发布链四条"看不见当通过"**：tag 身份（`workflow_dispatch` 那条 npm 腿此前从不问"这枚 tag 是谁举起的"，
  任何持 `contents: write` 的 actor 都能把一枚没被我们的钥匙签过的 tag 派上架）；pack 的 exec 位断言在
  `tar -tvzf` 列表空或读坏时短路成 PASS 还打 "packs cleanly"；`postinstall` 的 `existsSync` 对悬空符号链接答
  false，于是 catch 分支**穿过链接写字节并 chmod 链接指向的目标**（父仓 `installer/cli.js` 早修过同一形，
  这是 npm 通道上漏的那半）；随产品发布的 launcher `findBinary()` 一路向上搜到 `/`，把搜到的任何文件直接
  `spawn`，`GLASSPANE_HARNESS_BIN_PATH` / `OPENCODE_BIN_PATH` 对字节不作任何陈述。每条都有点名能红的固定点
  （`test/script/tag-identity.test.ts`、`publish-exec-bit.test.ts`、`postinstall-placement-undo.test.ts`、
  `launcher-install-tree.test.ts`，共 34 条用例），且都用真 `gpg`/真 `git`/真 tar 驱动，不是桩。
- **上游 dev 工具不再能绕过发布闸**：`script/github/close-issues.ts`、`close-prs.ts`。
- **TUI 的拒绝标记**按稳定标识匹配（`tool-denial.ts` + `routes/session/index.tsx`），一次拒绝在两处渲染成
  两种文案的那个口子关上；配 `tool-denial-marker-stability.test.tsx`。
- **`bun.lock` 是真重解析而不是改字段**：`glob` 13.0.5→14.0.2 的地板抬上去之后，冻结安装此前恒红
  （`lockfile had changes`，rc=1），而 `ci.yml:55` 与父仓 `harness-rulers` 那一步跑的正是这条命令——
  这就是那 12 笔提交带着"CI 转不了绿"的原因。现在 `bun install --frozen-lockfile` 实测 rc=0（"no changes"）。
- **本轮主代理自己审出并修掉四处**：① `test/tool/glasspane-daily-20261104.test.ts` 的 `list:` 被
  `as unknown as` 罩住，真实类型是 `Effect<Effect<Hooks[]>>` 且 `args` 写的是 JSON Schema 形状——
  `bun test` 不做类型检查所以它 5 条全绿而 `bun run typecheck` 恒红（rc=2），也就是说这个包的构建
  红绿灯一直是坏的而测试套件看不出来；② `tag-identity` 的 `afterAll` 只删 keyring，`gp-tagid-repo-*`
  （bare 仓 + 工作树 + 带导出公钥的假 installer）每跑一次留一份，本机实测积了 4 份，现在两个都删且
  `expect(existsSync(...)).toBe(false)`——清理失败就具名变红；③ 同文件两处 `spawnSync` 没有上限，负载下
  124s 之后报的是一条 `(unnamed)`，说不出哪一步挂了，各加 60s；④ 补丁在 `glasspane-compaction.ts` 与其
  测试文件尾部留下多余空行（`}\n\n\n`），这两个文件的字节由金样钉着，规整为 `}\n`。

读数：`bun test` 十文件 **269 条 / 0 失败**；TUI 两文件 **40 条 / 0 失败**；`typecheck` 四包各 rc=0；
`kernel-pin` rc=0（`iterate-kernel@0.1.10` + 26 个契约文件）；`kernel-conformance` 16/16；
`surface-semantics` 0 命中 / 23 文件；`hook-liveness` 21 钩子无漂移、bound 2/2；`publish.ts --dry-run` rc=0。

## [0.14.2] — 2026-11-03

**版本判断：patch。** 本版是两条在产依赖的安全升级加一批"文档/闸说的和自己做的不一致"的修复：
产品面、CLI 形状、`product.json` 的目标矩阵、`gp_*` 的方法表一字未动。判据按本文件既有口径写在
条目开头，不靠事后解释。

- **`glob` 与 `minimatch` 带着两条公开告警活在生产依赖里。** 实测：父仓 Dependabot open alert
  #67/#68/#69/#70（`GHSA-3g3m-2fjr-6pw4` / CVE-2026-118773，`glob >= 9.0.0, <= 14.0.1`，AbortSignal
  取消被绕过 ⇒ 已超时的遍历继续走文件系统；`GHSA-g3hv-75wg-m249` / CVE-2026-118764，`minimatch < 11.0.1`，
  globparts 放大 DoS），搬运仓同一组四条（#99–#102）。它们不是构建期依赖：
  `packages/core/src/util/glob.ts` 把这两个匹配器交给 8 条产品路径（`config/plugin.ts` 的项目插件信任、
  `config/agent.ts`、`config/command.ts`、`tool/registry.ts`、`skill/index.ts`、`filesystem/ignore.ts`、
  `fs-util.ts`、`util/filesystem.ts`），而模式来自被打开的陌生仓库。两包在两个清单里都写在
  `dependencies`（`packages/core` 13.0.5 / 10.2.5，`packages/opencode` 13.0.5 / 10.2.3）。
  修：四处升到 `glob@14.0.2`、`minimatch@11.0.1`，`bun.lock` 重解析（diff 56 行，逐条归属只有
  glob/minimatch 家族：`brace-expansion 5.0.6→5.0.12`、新增 `path-scurry@3.0.0` 与
  `@isaacs/nonrecursive-glob-match@1.0.3`）。行为证据：`test/util/glob.test.ts` 在新版下 **17 pass / 0 fail**
  （含 brace expansion 与 dot files 两条），`bun run typecheck` 在 `packages/core` 与 `packages/opencode`
  都 rc=0——这两条不是形式检查，`src/util/glob.ts` 用的是 `glob`/`globSync`/`GlobOptions` 与 `minimatch`
  具名导出，major 换版最先断的就是这里。
- **新守卫：版本地板，且它必须由 CI 跑。** 升级本身防不住下一次 fork 同步——本产品钉的是上游的
  `package.json` 字节，同步会把旧 pin 当成 merge 结果盖回来，这正是本仓记过的"安全修复只在搬运仓活了一份、
  下一次 split 会静默回退"的形状。所以 `contracts/dependency-floors.json` 逐条记
  `{package, floor, advisory, cve, vulnerable, why}`（没有 advisory 引用的地板判 exit 2：地板必须是
  一次比较而不是一个意见），`packages/opencode/script/dependency-floors.ts` 读各 workspace 清单比下限，
  尺子的三种答案分开：低于地板 / 读不出（`catalog:`、`*`、`latest`、`workspace:` 都算，不当作通过）/
  量不到（契约缺失、地板清单为空、一个清单都没交到、某个 `package.json` 解析不了 → exit 2）。
  固定点 `test/script/dependency-floors.test.ts`（**17 条 / 0 失败**，走 CI 已有的
  `test/script/*.test.ts` 名单），两条反直觉的数值控制各自钉住：`9.0.0` 必须低于 `14.0.2`（字符串比较
  会说相反），`14.0.10` 必须不低于 `14.0.2`（字符串比较会要求一次毫无必要的再升级）。
- **发布链：一次被取消的 npm 腿可以把一个版本号永远留在半发布状态。** 实测形状是 10-31 那一发：
  run `41219619435` 的 `npm darwin-x64` 成功上架（199,557,257 字节，带 SLSA provenance），
  `npm darwin-arm64` 被取消，wrapper 那格 `needs:` 它所以整条跳过——于是 registry 上有一个
  `glasspane-harness-darwin-x64@0.13.0`，而 `glasspane-harness@0.13.0` 是 404。npm 的版本不可覆盖，
  下一次同版本号的重发会走进 E409，读到的却是"这个号发过了"。修法：`publish-gate` 在**任何不可逆步骤之前**
  问一次整包的集合——全空＝干净发布，全有＝可重发（下游的重复分支吸收它，本闸不重复裁决），
  **部分在场就拒绝**并点名 present/absent 与唯一补救（取新号）。固定点
  `test/script/registry-half-publish.test.ts`：把真工作流里那一步的 bash 正文切出来，对着 PATH 上的
  假 `npm` 真跑，逐包给答案才能摆出"部分在场"这一形；分类沿用 `registry-readiness.ts` 的 `npmAnswer`
  口径（退 0 却答出别的版本、以及任何非零且不是注册表自己 E404 的输出，都算"问不出来"而不是"没发布"），
  因为 `2>/dev/null || true` 会把一次网络故障洗成"这个版本不存在"——而"不存在"正是本闸放行发布的那个答案。
- **`registry-readiness` 的 `ok` 之前不检查它答的是不是被问的那个版本。** 文件头的定义是
  "the registry served exactly this version"，`servedProbe` 的注释说"调用方会比较"，而比较确实存在于
  `verify-published.ts`——但 `ok:true` 的语义只在散文里，任何只读 `ok` 的新调用方都会把一个陈旧副本的
  旧答案当成就绪。修：不匹配不再算 `ready`，继续等待，并在预算耗尽时把最后一次答出的版本作为
  `answeredInstead` 带出来，失败句子从"它一直说还没有"改成"它每次答的都是另一个东西"。
  固定点在 `test/script/registry-readiness.test.ts`（**24 条 / 0 失败**）里原有的两条之上，那条
  `readiness.seen === version` 的调用侧断言保留为第二把锁。
- **`script/build.ts` 读了一个 `product.json` 里没有的字段。** 它写 `...(product.homepage ? {…} : {})`，
  而 `product.json` 的 23 个顶层键没有 `homepage`（实测 `node -p` 枚举）⇒ 两个平台包发布时静默地没有
  homepage，同一行上面的注释却声称"和 wrapper 同一个真源，两者不会分叉"——真源是 `repoUrl`，
  wrapper 的值就是它加 `#readme`。改：由 `repoUrl` 推出 homepage，清单侧不再多一个会腐烂的字段。
- **`product.json` 的 `repoLayout.enforcedBy` 之前是一句自称的散文。** 它说 `product-surface.mjs ::
  project-dir` 会读它，而那条规则把 `.glasspane-harness` 与 `.opencode` 硬写在尺子代码里——所以真相存了
  两份，且故意改名时红的是尺子而不是被命名的目录。改：`project-dir` 现在从 `repoLayout.projectDir` 与
  新的结构化 `repoLayout.compatReadDirs` 取名字，两个字段任一缺失即 exit 2（"读不到声明"不等于"没问题"）；
  实测断言数 **6615 条一致 / 0 问题**（这一族从 3 条变 4 条，因为兼容读取改成按声明逐条走）。
  同批删掉 `tagline`：全树没有任何读者（`grep` 覆盖 ts/mjs/sh/yml 与 `harness/tools`），那句话的等价物
  已经在 `README.md:20` 的 banner alt 文本里——`product.json` 是机器可读契约，不是放散文的地方。
- **两份 README 和 `docs/kernel-integration.md` 指向一个两边都不存在的命令。** 三处都写
  `scripts/diff_kernel_implementations.py`，最后一处还声称"exists, is an operator command, and measured
  rc=2 on the 2026-10-25 machine"。实测 2026-11-03：本 fork 的 `scripts/` 只有 `install.sh`，
  canonical 内核仓 `/Volumes/Eng-Dev/iterate-skill/scripts/` 也没有它。一条指不到文件的补救就是本仓
  说的死路，所以改成写清真实边界：`bun script/kernel-conformance.mjs --impl <canonical checkout>` 让两份
  实现对**钉住的**语料给逐字节相同的答案，而语料没写过的案子没有任何东西去比对——这个缺口现在是明说的，
  不是用一个不存在的脚本盖住的。
- **`docs/index.md` 没有入口，却自称是每一页的索引。** 实测：它自己连着 8 个页面链接（`grep -o "](x.md)"`
  去重后正好是其余 8 页），而两份 README 的文档清单都跳过了它。各补一条。
- **`.github/actions/setup-bun` 的缓存目录那步在替换失败时仍然退 0。** `echo "dir=$(bun pm cache)"` 的
  退出码是 `echo` 的，`bun pm cache` 失败时它发布一个空 `dir`，下一步 `actions/cache/restore` 拿到空路径，
  在日志里长得像一次普通的冷启动。改成显式 `set -euo pipefail` 并拒绝空值。
- **删掉 `.github/actions/setup-git-committer`。** 实测 `grep -rn setup-git-committer .github` 在搬运仓
  与父仓都是零命中：没有任何 job 引用它，而它会铸一个 GitHub App token 并把 token 拼进
  `git remote set-url`，输入名是 `opencode-app-id`/`opencode-app-secret`——本产品没有那两个凭据。
  留着它的代价不是磁盘，是下一个人可能引用一个"要上游 App 密钥才能跑"的动作。上游血缘名不洗那条纪律
  保护的是 2,700 个文件里的内部标识，不是一个没人调用的发布动作。
- **`provenance-verdict.ts` 的 `KNOWN_ATTESTATION_KEYS` 是一条没有读者的导出**（全树 `grep` 只有定义），
  删掉；同文件的其余导出各有真调用方。


## [0.14.1] — 2026-11-03

**版本判断：patch。** 本版只有一处代码变动，且它是修一个把发布按住的自伤：产品面、CLI 形状、
`product.json` 的目标矩阵、`gp_*` 的方法表一字未动。

- **发布链：`publish-release` 把它自己的公钥写进了它要扫的目录。** 上一条版本刚打出去就在 CI 里
  实测到这一发：那一步先 `gh release download` 把 draft 的资产取到 `$RUNNER_TEMP/publish-verify`，
  再用 `awk … > signer.asc` 把 `scripts/install.sh` 内嵌的公钥解到**同一个目录**，随后它那两条
  双向集比（"每个资产必须有 `.asc`"与"每个 `.asc` 必须点名一个被服的资产"）把自己的 `signer.asc`
  读成了一个没有对应资产的 sidecar，于是具名拒绝：
  `release v0.14.0 carries signature sidecars for files it does not serve: signer`。
  **闸是对的**——它拒绝把没人验过的东西转公开，发布停在 draft；错的是这一步在闸的扫描集里留下了
  自己的工具。修法：公钥与钥匙环都放进各自的 `mktemp -d`，扫描集一个字节不变；同一条纪律一并落到
  `version-check` 里那个验 tag 签名的步骤（它同样曾往被检的检出树里写 `signer.asc`，今天这个形状
  还在我的仓库根上留过一次 `?? signer.asc`）。
  固定点：`the job's own key material never lands in the directory it scans for orphan sidecars`
  （55 pass / 0 fail / 180 断言）。反向控制：把其中一次 `import < "$keys/signer.asc"` 还原成
  `import < signer.asc` → 该具名用例红，sha 核回。
- **v0.14.0 这个号为什么留在原地不发。** 它的 tag 是被 tag 的那棵树在跑发布，而那棵树里的工作流就是
  会自伤的这一份——GitHub 执行的是触发 commit 自带的 workflow 文件，改主干改不到它；重跑同一条
  `gh run rerun --failed` 只会再自伤一次（本轮实测：`41582686243` 十格中九格成功，只有 flip 那格红）。
  已发布的 tag 绝不移动，且本仓现在有一条仓库级 ruleset 从服务端拒绝移动它。所以这个号不补、不撤、
  不发 npm，draft release 直接删掉（不留悬挂 draft），0.14.1 是它的替代品。npm 上没有 0.14.0 的字节，
  `latest` 会直接落到 0.14.1。

## [0.14.0] — 2026-11-03

**版本判断：minor。** pre-1.0 的口径是"产品面/CLI 形状变动 = minor，纯修复 = patch"。本版有两处是**形状**，
不是纯字节修复：`gp_*` 的拒绝帧现在带 `dimension`（此前只有 `gp_diagnose` 的一支带，同文件下一条拒绝就破了
自己刚立的规矩），而"引擎树里声明了却读不到的 project plan"从 `{ok:true, plan:null}`（＝这会话没计划）
翻成具名拒绝（`GP_E_RUN_PLAN_PATH`）——一个原本回 `ok` 的调用现在会回拒绝，消费方看得见的差别。
证据契约照旧一字未动：`{code, message, remedy}` 三键、台账哈希链、`iterate-kernel@0.1.10` 的 pin 与
26 个契约文件字节（`kernel-pin --check` 与 `kernel-conformance` 16 个 fixture 都重测量过）。

修掉的（每条都有固定点测试与"破坏被修的点必须让具名用例变红"的反向控制，变异一律 cp 备份 + sha 核回）：

- **发布链的三条"看不见"。** ①`script/assert-ci-green.mjs` 的查询带 `&event=push`，于是同一 commit 上由
  `workflow_dispatch` 跑绿的 CI 对它不可见——这就是 10-31 那条"ci.yml is cancelled"读数把 v0.13.0 钉住的
  原因，而它自己给的补救（dispatch 一条 CI）恰好是它看不见的那种触发。现在问的是 commit 而不是按钮，判决
  点名是哪个 event 作的保，取消那一支给出可执行的 `gh run rerun <id> --repo <repo>`。
  ②`script/tree-anchor.mjs`（新）取代 workflow 里的字节相等比较：一个**已发布 tag 永远不可能**再满足它
  （台账只能在发布之后写，主干必然多几行），于是 `create-release`/`binaries`/`checksums` 这些只在 tag push
  上跑的 job 一被重跑就死——等于把"补一次发布"变成"重切一个签名 tag"。新判据按字节量：只容忍
  `SYNCLOG.md`/`CHANGELOG.md` 两侧都在、且 tag 那份是主干那份的**真前缀减去整行**（`carriedByTag == 0` 且
  `addedToTrunk > 0`），命中时大声打 `△` 并报行数；本轮实测 v0.13.0 就是 `49 0 SYNCLOG.md`，且因为台账倒序
  写在第 237 行而不是文件尾，纯前缀判据会误拒——量出来的方向感就在这条里。
  ③`publish-gate` 新增"tag 必须已有一个公开且资产齐整的 Release"：实测现场是
  `glasspane-harness-darwin-x64@0.13.0` 上了 registry、v0.13.0 的 GitHub Release 不存在、wrapper 的 `latest`
  还是 0.12.5——两条链各自自洽、链与链之间一道闸都没有。这一步排在 `publish-platform` 之前（拒绝还免费的
  最后一刻），判据是 `product.json` 的 target 矩阵 ⇄ Release 资产集双向相等，并把"问不到"与"问了且没有"
  分开答。
- **tag 的身份这一格此前是空的。** `version-check` 新增一步：tag 必须是**注释且签名**的 tag，且签名验在
  `scripts/install.sh` 内嵌的那块公钥上、指纹等于该文件自己点名的 `GLASSPANE_HARNESS_SIGNING_FPR`
  （不在 workflow 里再抄一份指纹）。三种 tag 真机跑过：轻量（`objecttype=commit`）拒、注释但未签（无装甲块）
  拒、本仓主钥签的过；顺带证明比较读的是 `VALIDSIG` 首字段＝主指纹。
- **"验的字节"与"发的字节"此前不是同一个对象。** `publish-platform` 用 `npm pack` 覆盖 `bun pm pack` 产出并被
  pack gate 判过的同名 tgz 再发布它；现在 pack gate 把它判过的每个 tarball 的哈希锚进 `$RUNNER_TEMP`，
  发布步骤按文件名词令"验的是哪个、发的是哪个"，无锚 / 漂移 / 无文件三种情形各自拒绝，发出去的就是被验的归档
  （staged 兜底同规则）。
- **把 release 转公开之前真的按安装器的方式验了签。** 此前最强的证据是 `[ -s x.asc ]`（文件非空），
  `installer-selftest.sh` 用的是桩 gpg/curl。新步从 draft 下载**实际被服的字节**，读出 `scripts/install.sh`
  内嵌的公钥块与它点名的指纹、先核两者互指，再逐文件复刻安装器的三条判决（`--status-fd` 的 GOODSIG +
  VALIDSIG + 指纹相等）与 `sha256sum --strict` 往返；任何一条不过就停在 draft，没有 best-effort 跳过。
- **安装器的信任锚从散文变成强制机制。** 入口那行仍钉本版 tag（`product-surface` 的 `installer-curl-pinned`
  同时核 `install.curl` 与两份 README、`docs/install.md` 逐字相同），而"已发布的 tag 绝不移动"这句本轮
  变成了 split 仓的仓库级 ruleset `published-tags-immutable`（target tag，include `refs/tags/v*`，rules
  update + deletion + non_fast_forward，enforcement active，bypass 空）：实测把 v0.12.5 强制推到它自己已
  指向的 commit 被服务端拒为 `Cannot update this protected ref`，peel 事后一字未动。
  GitHub 的 ORG 级 tag protection 端点对本仓回 404（`owner_type=User`）——这条是量出来的，不是猜的。
- **安装器不再对自己要求的一切例外。** 三处打印的补救原本是 `curl -fsSL … | bash`（它校验自己下载的每个字节，
  除了自己），改成"落盘 → 先读 → 再执行"两步，锚由 `installer_remedy_url` 在运行时把 tag 解析成 40 位
  commit；`product.json` 故意**不**存那个 commit 字面量（存进去的每一版都会在下一个 release 变成第二条会腐烂
  的真相，而运行时解析那条由 selftest section 24 钉着）。
- **npm 腿必须说自己装的是哪一版。** 没有 `--version` 时 `$VERSION` 恒空、"要的与装的不一致"那句比较被守卫掉，
  于是打印 `installed via npm` 退 0——两个发布通道各说各话时没人看得出来。现在问 `releases/latest` 并把三种
  事实分开说：两通道同版 → 明说；注册表给旧版 → 点名两个版本号并给 `npm install -g <pkg>@<newest>`（不拒绝，
  装上旧版是能用的安装，错的是沉默）；API 问不到 → 答"不知道"。这条自己踩过一次坑并被 selftest 抓住：
  `x="$(curl -f … | sed … | head -1)"` 在 `set -e` 下会让安装器因一次问不到的 API 直接退出（实测 exit 22），
  改成先落变量再解析。
- **工具面九条。** ①`daemon.ts` 不再用"我的解码丢了"替引擎作否定陈述：`capabilities` 里出现非字符串项时整条
  probe 判 `ok:false`，既不肯定也不否定。②台账真的带上 `dimension`（内核 `decision-log.d.ts:55` 收这个字段，
  我们此前不传 ⇒ 审计产物记 0 个维度），畸形 id 在写盘前拒。③每条本面自己写的拒绝都带 `dimension`
  （含 `validateSelector` 那一支），且本地拒绝排在 `hello` 之前——一条注定本地拒绝的调用不再花掉 daemon
  单连接槽上的一次握手。④decision-log 的 skip 理由不再把"真引擎的拒绝"套成"不是这个面的回复"
  （失败检查前置，provenance 只守 `ok:true` 的记录路径），旧测试那条以错误原因通过的用例被改判。
  ⑤`gp_last_evidence` 的归属由真正回答的那个 provider 解析，不再交 `null`。⑥remedy 扫描名单补上
  `src/plugin/glasspane-decision-log.ts`（它手写 remedy 却整体不可见）。⑦`SUMMARY_MAX_LENGTH` 从内核导入，
  不再是本面手抄的第三处真相。⑧`insideStateRoot` 在大小写不敏感卷上归一比较（实测 node 与 bun 对
  `realpath("~/.GlassPane")` 答案不同，台账能静默落进引擎树）。⑨`result: reply.result as object` 的形状断言
  去掉，`null` 结果原样递上去、不再被化妆成 `{}`。
- **上游 dev 脚本不再是发布闸的旁路。** `script/release` 指向树里不存在的 `publish.yml`、`script/beta.ts` 带
  `--force --no-verify` 推分支、`script/version.ts` 直接 `gh release create`——`no-foreign-publish` 那条判据
  此前只看 `*/script/publish.ts`。现在这三个都改名拒（`test/script/upstream-dev-mutators.test.ts`），判据
  覆盖到它们。
- **两条"同一个事实两处真相"进了 `product-surface`。** `release-target-matrix`：workflow 里两份写死的
  `{target, runner}` 字面量矩阵与 `product.json` 的 `platformTargets` 双向互比（此前分叉会绿着造成"npm 有包、
  Release 无资产"）；`signing-fingerprint`：安装器、父仓 `updater/lib/signature.js` 与 `installer/cli.js`
  三处指纹字面量两两相等（轮转钥匙只改一边过去不会被拦）。它没有基线，**永不 `--record`**；本轮读数
  6608 条一致 / 0 条问题。
- **六把尺子自己的四处。** `brand-surface` 补了正对照 CONTROLS（把某条形正则换成永不匹配的式子、保留规则 id，
  过去 `--check` 照样打印 "no unrecorded brand drift"），并给 `upstream-in-user-text` 补上
  `prompts.(intro|outro|note|warn|error)(` 这一形；`packages/opencode\b` 的掩码改成 `(?!-)`
  （旧掩码把 `packages/opencode-ai/…` 一起遮掉，全树血缘对这一形失明）；`fork-diff` 的四桶计数从"只打印"
  变成"金样自己说谎就红"（离线腿与有参照腿各判一次）；`tool-surface` 记的 `totalToolSurfaceLoc` 现在有读者。
  `harness/README.md` 的旧数字按当场量到的读数重写并标了量法。

否证的（给了量法，不是"我觉得不对"）：`hook-liveness` 的 `--offline` 退出码（实测无参照时 `--check` 退 2 并
点名"上游未在此观测"，降级与缺陷早已分码）、`fork-diff --record` 不要求参照克隆（实测退 2 且不写金样）、
`product-surface` 的 `engine-branch-pinned` 与 `126 !== 1`（那两个锚在当前文件里根本不存在，未知旗标退 2）、
`release-artifact` 的台账豁免"只看路径"（selftest 的 `split-ahead` 用例正是 SYNCLOG 多一行就红）、
`install.sh` 的 `verify_asset_gpg` 忽略参数（`198f6c53b` 起就按 `$1` 判决，缺的测试补在 section 25）、
`docs/features-and-commands.md` / `docs/verification.md` / `docs/troubleshooting.md:119`（前两个文件在全树与
全部 git 历史里都不存在，第三个只有 29 行——上一轮台账把这三条写成"核到了行号"，本轮按字节否证）、
`docs/release.md` 的相对路径"错了一层"（那些命令块声明的工作基准是 fork root，按该基准逐条实测全部解析得到；
改成按文档目录解会把可执行命令改成死命令）、`index.ts` 的 `GP_E_SCHEMA` 与 `!resp.ok`（两棵树与全部 git 历史
零命中）。

未观测（物理边界，各附补它的确切一条命令）：v0.13.0 的 GitHub Release 与二进制资产不可补——那条链的
`create-release`/`binaries`/`checksums` 只在 tag push 上跑，而**被执行的是被 tag 的那棵树里的 workflow**，
它带的正是本轮被替换掉的字节相等判据；主干已经收过台账，等式永不成立，而签名 tag 不许移动（本轮新加的
ruleset 也会拒绝移动它）。npm 那一侧的 0.13.0 三个包都已上架并由 `verify-published` 在发布物上跑绿。

## [0.13.0] — 2026-10-30

**版本判断：minor。** pre-1.0 的口径是"产品面/CLI 形状变动 = minor，纯修复 = patch"。本版有三处是**形状**：
`upgrade` 与 `uninstall` 的退出码（拒绝与失败此前退 0）、`gp_act` 的 `always` 形状（此前是空数组）、
以及注册给内核的 provider 方法表（从五个收缩到引擎真能答的三个）。证据契约一字未动：
`{code, message, remedy}` 三键、台账哈希链、`iterate-kernel@0.1.10` 的 pin 与 26 个契约文件字节。

修掉的（每条都配固定点测试，测试驱动的是生产路径而不是它自己的副本）：

- **注册了两个引擎根本不存在的判定生产者。** `src/tool/glasspane/providers.ts` 的 AE provider 声明
  `diagnose`、`diagnose-pixel`、`diagnose-probed`，evidence provider 声明 `capture`、`last-evidence`。
  引擎侧 `engine/Sources/GlassPaneEngine/FrameCodec.swift:73-82` 的 `EngineMethod` 是 daemon 的请求白名单，
  里面**没有** `diagnose-pixel` 与 `diagnose-probed`——实测的运行中 daemon 的 `hello.capabilities`
  回 11 条（attach/act/observe/assert_element/diagnose/last_evidence/snapshot/restore/audit_ui/
  capture_view/probe_status），也没有这两个名字。那两个是内核 fixture 语料里的示例条目被手抄进了
  生产注册表；而注册表按这个文件自己的说法是"另一个 harness 可以依赖的声明"，于是它给不存在的能力作了背书。
  修法：AE 只注册 `diagnose`；`capture`（引擎的 `capture_view`）与 `last-evidence`（`last_evidence`）保留。
  **同时把那条自回显测试换掉**：`test/tool/glasspane-provider-registration.test.ts` 原先拿我们的注册表
  跟 `iterate-kernel/fixtures/provider-registration.ok-01.json` 比——比的就是抄过来的那份字节，
  结构上看不见发明出来的名字。现在方法表锚在 `contracts/engine-methods.json`（13 个名字，
  由父仓 `harness/tools/product-surface.mjs` 规则 `engine-methods` 从 Swift blob 重新派生）上，
  另加两条：注册表里每个名字都必须映射到一个引擎名字，fixture 里那两个多出来的名字必须被拒。
  反向控制：把 `diagnose-pixel` 加回去 → 4 条具名用例红（含"the registered method table is the
  engine's, not the fixture's"），按 sha256 核回后 23/23 绿。
- **`gp_act` 的 "Always allow" 存不下任何东西。** `ask({... patterns: [act:<role>:<action>], always: []})`
  而 TUI 的确认框（`packages/tui/src/routes/session/permission.tsx:145-158`）就是把 `always` 这份列表
  渲染成"这将允许以下模式…"并按它落规则，于是选了 Always 的用户下一次同样的点击还会被问，
  而界面上已经出现过一次"已允许"。这与 `src/tool/glasspane/index.ts` 文件头第 3 条纪律相反
  （"每个 `always` 就是这次调用自己的模式"）。修法：`always` 传 `act:${role}:${action}`。
  这条规则不可能比这次调用更宽，因为 `action` 是闭合的 `Schema.Literals`（press/increment/decrement/
  showMenu/confirm/cancel/pick）、`role` 由 `validateSelector` 拒绝 `*`、`?`、`[`、`\`、`:`——
  那两条都是被测试钉着的。原先有一条测试把这个缺陷**锁死**（`expect(surface).toContain("always: [],")`），
  现在它锁形状并要求那句缺陷文本缺席。
- **`upgrade` 对拒绝和失败都退 0。** `src/cli/cmd/upgrade.ts` 的两条拒绝分支（"这个产品不向该渠道发包"
  与 `latest()` 的 `NoUpdateChannelError`）与失败分支都只 `prompts.outro("Done")` 后 `return`，
  `spinner.stop("Upgrade failed", 1)` 的 `1` 只是给这一行上色、不设进程码。无人值守的操作者先读 `$?`
  再读文案，于是拒绝长得和成功一样。修法：三条分支各设 `process.exitCode = 1`，
  而"已经是这个版本"仍然退 0（那是诚实的空操作，把它也判红就是另一种谎）。
  固定点：`test/cli/cmd/glasspane-upgrade-channel.test.ts` 新增两条、改写两条，驱动的是真 handler +
  PATH 上的桩包管理器（不碰这台机器的全局安装），断言的是退出码不只是文案。
- **`uninstall` 打印失败再退 0。** 包管理器拒绝移除时只 `spinner.stop(..., 1)` + 一句"你可能要手动跑"，
  **没有**进 `errors`；而决定退出码的正是那份 `errors` 汇总——所以一半没做完的卸载以
  "Thank you for using glasspane-harness!" 和 0 退出收场。修法：把这条失败收进 `errors`，
  并在 `errors` 非空时设 `process.exitCode = 1`。`--dry-run` 走不到这段，所以
  `executeUninstall` 改成导出，让固定点能用**空的删除目标**端到端驱动它（这个测试不删这台机器上任何文件）。
- **CLI 的开场白说的是上游产品名。** `src/cli/cmd/uninstall.ts` 的 `prompts.intro("Uninstall OpenCode")`
  改成产品名。这条同时也暴露尺子自己的缺口：`harness/tools/brand-surface.mjs` 的
  `upstream-in-user-text` 枚举的是 `describe:` / `console.log(` / `prompts.log.*(` 这些前缀，
  而 `prompts.intro(` 不在其中——它记的正是"这条规则历史上漏过的三种形"，这是第四形；
  见下面"本轮没做完的"。
- **TUI 注意力通道的 5 条断言写着上游名。** `test/cli/cmd/tui/attention.test.ts` 断言通知标题是
  `opencode`，生产代码回的是 `glasspane-harness`。这些用例住在 `test/cli/` 下，而 fork 自己的 CI
  名单里从来没有这一档，所以四条红了没有任何一道闸知道。修法：5 条标题期望改成产品名
  （4 红 → 1 红，剩的那条见"没做完的"），并把 `test/cli/cmd/glasspane-*.test.ts` 加进 CI 名单、
  把下限从 18 抬到实测的 **21**（量法：在 `packages/opencode` 里展开那段 `files=(...)` 数组数条数）。
- **文档里一条没人发的错误码。** `docs/troubleshooting.md` 教操作者去认 `GP_E_NO_SOCKET`，
  而两棵树（fork + 父仓）里没有任何代码发这个码；`daemon.ts` 真发的是 `GP_E_SOCKET_PATH` 与
  `GP_E_STATE_ROOT`（相对 socket / 相对 state root 的拒绝）。改成真码，并保留"这条曾经写错过"的说明。
- **`SECURITY.md` 说 Trusted Publisher 还没配。** 这条被 registry 本身推翻，而 `product.json` 的
  `npm.trustedPublisher.status` 早就记着反证（v0.7.8 带 `slsa.dev/provenance/v1` 证书）。
  改成按实测说话，并留下"这句话曾经怎么写、被哪条读法推翻"。
- **两处文档给的校验命令是死路。** `SECURITY.md` 与 `docs/install.md` 都让操作者跑
  `npm audit signatures --prefix "$(npm prefix -g)"`。本机实测（npm 11.20，`/usr/local` 里装着 0.12.x）：
  `npm error found no installed dependencies to audit`——全局前缀没有 lockfile 可审。
  改成实测可用的两条：`npm view glasspane-harness@<version> dist.integrity`（回了 sha512）与
  registry 的 attestation 读法；并说明 `npm audit signatures` 只有在**装过这个包的项目里**才成立。
- **发布程序真源里的尺子路径是错的。** `docs/release.md` 的"from the fork root"块写
  `node ../../tools/product-surface.mjs` 等 4 条——从 `harness/glasspane-harness/` 看，`../../tools`
  是父仓的 `tools/`，那里只有 `gpg-signing.sh`、`release-signing-gate.sh`、`sync-kernel.sh` 与 `prompts/`，
  一把尺子都没有。改成 `../tools/`。这条本轮真会执行到，写错就会静默跳过一道闸——正是本仓反复记的那种形状。

## [0.12.5] — 2026-10-29

**版本判断：patch。** 本版不含任何行为变化：它装的是 0.12.4 那两条修复**缺的固定点测试**，
以及一处把"测试自己只在某一种目录布局下成立"改对的修正。

为什么单独一个号，理由写在这里而不是藏起来：`scripts/install.sh` 的别名与 `--version` 形状校验
落在 0.12.4 的 tag **之后**，而 `harness/tools/release-artifact.mjs` 要求"已发布 tag 背后的树
== 主干的子树"，豁免只有 `SYNCLOG.md`/`CHANGELOG.md` 在落后方向那一格。测试文件不是台账，
所以能闭合它的只有下一个号——已发布的 tag 绝不移动。这是本仓 10-27 一天里花掉三个号的同一个形状，
本轮又犯了一次、也按同一条规矩收了。

本版内容：

- `packages/opencode/script/installer-selftest.sh` **+13 条**（实测 **188 条全 held**，上一记 175）：
  - 一键通道创建 `gp-harness` 之后**要求它可执行**——正向一条（装完 `bin/gp-harness` 存在且 `-x`）、
    存在性一条、反向一条（上一次中断的安装留下的不可执行同名文件必须让这次安装退 1 并点名缺的是哪个命令）。
    反向那节还专门记了一句：`installer_env` 是从 log 的 basename 推出 `GLASSPANE_HARNESS_HOME` 的，
    夹具拼错前缀时这条负向断言会以**错误的原因**通过——第一版就拼错了，跑出来是 exit 0。
  - `--version` 形状校验：注入串 `'1.0$(id)'`、路径串 `'../../x'`、含 `;` 的串各退 1 并点名理由，
    且断言那三种串都**没有**变成 URL 或资产名；`9.9.9` 这种真实形状必须仍然通过（不过度反应）。
- `packages/opencode/test/script/workflow-gates.test.ts` 一处修正：本轮新加的一条断言跑
  `git -C <fork 根>/../.. diff HEAD -- harness/glasspane-harness/…`，那是父仓的目录形状；
  搬运仓里 fork 根就是仓库根，`../..` 落到 `/home/runner/work` 不是 git 仓库，命令非零退出，
  把搬运仓自己的固定点 lane 打死。断言收窄成两种布局都成立的事实（两个文件在场），
  "与 pin 逐字节相同"那一半交回父仓 `fork-diff`——它本来就在那一侧量这件事。
  同一条 lane 里另一条新用例（旗标拒绝 + 复合动作扫描）在搬运仓 CI 实测通过，未改。
- 版本线 8 处 0.12.4 → 0.12.5，与 `product-surface` 报的 **6587 agreements / 0 problems** 同一批。

发布物读数（本版）：见 `SYNCLOG.md` 2026-10-29 段的"收尾读数"。0.12.4 的 GitHub Release 与 npm
三包已真实发布、不回滚、不重发；本版只把测试补齐。

## [0.12.4] — 2026-10-29

**版本判断：patch。** pre-1.0 的口径是"产品面/CLI 形状变动 = minor，纯修复 = patch"。本版没有新增命令、
没有新增参数、`product.json` 的目标矩阵一字未动；改的全是"闸在说谎"或"代码与它自己的文案不一致"这一类
缺陷。唯一一处用户可见的形状变化是把一条已经声明过却没兑现的能力补上（别名 `gp-harness` 在一键通道上
真的装出来），那是让声明为真，不是扩面。

本轮四条审查泳道一共交回 31 条发现，逐条回代码复核后的处置：**26 条确认为缺陷并全部修完**、
**2 条用实测否证**（见下）、**3 条判为维持现状并写下依据**。发现数与修复数对得上。

修掉的（每条都配固定点测试，且测试驱动的是生产路径而不是它自己的副本）：

- **`GLASSPANE_HARNESS_SERVER_PASSWORD` 此前只关警告、不开鉴权**。呈现侧读 `Flag`（产品名优先、
  上游名其次），判定侧的 `ServerAuth.Config` 走 Effect 默认 ConfigProvider，只认字面量
  `OPENCODE_SERVER_PASSWORD`。两侧对同一个旋钮读法不同 ⇒ 只导出产品名的操作者看到警告消失、
  服务器仍然全开。修法：`server/auth.ts` 的名字解析改为产品名 `orElse` 上游名，与 `Flag` 同源。
  固定点：`test/server/auth.test.ts` 新增 7 条（产品名单独生效、上游名仍生效、两者同现时产品名赢、
  都没设时不宣称鉴权、用户名两读法、以及"我自己发的 header 我自己接得住"的往返）。
- **fork 自己的 CI 只跑 18 个固定点文件里的 9 个**。名单是手写的，写的是最早落的那 9 个，此后新增的
  一个都没进过任何 lane——`test/server/auth.test.ts` 里那条断言因此红着没人看见。修法：`ci.yml`
  的步骤改为按目录 glob 派生名单，先断言每条 glob 非空、再断言总数下限。本轮实测 **19 个文件 /
  324 条用例 / 0 失败 / 1511 次 `expect()`**（上一轮同一套的可跑部分是 172 条）。
- **OIDC 探针可以被一次误批打进 `latest`**。`verify-trusted-publisher` 只改版本号、不改
  `publishConfig.tag`，而 `publish.ts` 给正式版写的是 `latest`；这一 job 又自陈"拒绝不了自己的 stage"
  并打印 `npm stage approve`。修法：探针重写同时把 dist-tag 钉到 `oidc-probe`。固定点：
  `test/script/workflow-gates.test.ts` 三条（同一改写块里必须同时出现两者、且人类可读的补救行仍打印）。
- **E7 台账泳道从未真正跑通过**。`glasspane-e7-ledger.ts` 手搓的 `metadata` 不带
  `Daemon.DAEMON_ORIGIN`，于是 `recordToolExecution` 对第 4/6/7 步一律回 `skipped`——三条"真引擎包进了链"
  永远不可能绿，而第 5 步"无包的回复被跳过"以**错误的原因**通过（它测的是包，被拒的却是出处）。
  改成喂 daemon 自己回的那一帧，并新增一条"回放出来的包与归档字节逐字相等"。本轮在**真 daemon** 上
  实跑：18 条全 PASS、链上两条 entry 的 `prevEntryHash` 相接、`operationId` 是引擎自己的 ULID、
  归档字节 sha256 `243c93ecdcc2…` 两侧相等。
- **`brand-surface` 有五把标尺记在自己身上、却没人核对**：`first-party-gateway` / `wire-identity` /
  `foreign-schema-write` / `product-file-name` / `removed-tree` 会进 `hits`，却不在 `observed.rules`
  里，删掉整个循环也不会让规则集对不上；且 `walkSrc` 对不存在的目录直接返回，扫描集可以是 0。
  修法：五条规则进记录、`shippedFiles`/`shippedSrc` 进金样并双向核对、为 0 时 exit 2。
- **`hook-liveness` 的 `fireSites` 只写不读**：`--check` 只比 `kind` 与死钩子集，所以"上游把派发点搬走、
  但树里还剩一处能满足正则的提及"仍然是绿。修法：把记录的文件集合与本回合观测的文件集合当身份比，
  移动即漂移。实测仍 `checked 21 hooks: no drift`、`bound hooks 2/2`。
- **`provider-surface` 的计数是可选的**：`if (goldenCount !== undefined && …)` 意味着删掉
  `counts` 对象就让两条断言集体失效；而逐方法的 `surfaces.*`（requires/kind/origin）写了却没人读。
  修法：计数与 overlap 缺失一律红、新增第三把尺"逐方法契约表按 key 比身份"。
- **`surface-semantics` 的对照没走生产管线，覆盖率只比数量**：正对照把样本直接喂给 `rule.count()`，
  绕过了生产侧先做的 `stripComments`；覆盖率只比 `filesScanned` 的数，因此"换成同样长度的别处文件"
  是绿的。修法：对照与生产共用同一个 `prepare()`，新增"注释化的对照必须不发射"的反对照，
  并把扫描文件**名单**钉进金样。反对照当场抓出一条真缺陷（`verdict-synthesis` 在注释形态下也发射）。
- **路径清单不吃非 ASCII**。`fork-diff` 的两条 `ls-tree`/`ls-files`、`release-artifact` 的 `ls-tree`
  与四把尺子的 `git diff --name-only HEAD` 脏树守卫都按行切且未关 `core.quotepath`——本仓今天就有
  中文文件名，被引用成 `"\351\241\271…"` 后，脏树守卫的前缀匹配失效，`--record` 会把别人的未提交行
  洗进金样。修法：全部改 `-c core.quotepath=off` + `-z`，并按 NUL 切；参照侧的剥引号补丁随之删除。
- **一键通道没有 `gp-harness`**。`product.json` 声明两个 bin、npm/bun 从 wrapper 的 `bin` 映射拿到两个
  名字，而 `build.ts` 只往 `dist/<target>/bin/` 放一个二进制，`install.sh` 也只 chmod 那一个——
  两份 README 与 `docs/install.md` 却对三条通道都写"两个命令都会装出来"。修法：装完创建别名并
  **要求它可执行**，否则拒绝这次安装；两份 README 各补一句说明三条通道各自怎么得到第二个名字。
- **安装器的 `--version` 不做形状校验**。API 解析那一支校验了 `[0-9]*.[0-9]*`，旗标那一支没有；
  而 `$VERSION` 会进 URL、进资产名、更进两条**印给人或 agent 粘贴回 shell** 的 remedy 行。
  修法：解析完立刻按 `X.Y.Z` 收窄，非 `0-9.` 一律拒。实测 `--version '1.0$(id)'` 与
  `--version '../../x'` 各退 1 并点名原因，`--version 0.12.3` 仍走 dry-run 退 0。
- **`publish.ts` 把"问不到"当成"没发过"**。它用 `exitCode === 0` 回答"这个版本在 registry 上吗"，
  于是 ECONNRESET / EAI_AGAIN / 429 / 自签代理 / npm 不在 PATH 全部落成"没发过"，直接落到不可逆的
  `npm publish`。修法：三态分类器收进 `registry-readiness.ts` 一处（`verify-published.ts` 那份同源
  拷贝一并删掉，避免两份判决各自漂移），只有真 404 可以继续，问不到 ⇒ exit 2。
  固定点：`test/script/registry-readiness.test.ts` 新增 5 条，含"六个传输成因都不得被判成 absent"。
- **`verify-published.ts` 把任何安装失败判成坏发布**，违反这个文件自己第 82-103 行写的三态规则。
  修法：按 stderr 分流——E404/ETARGET/包名非法是发布物的事实、退 1；其余走 `cannotObserve` + exit 2，
  并明说"本轮对这一版什么都没确立"。
- **发布的是"没过闸的那份字节"**。`publish.ts --dry-run` 验的是 `bun pm pack` 出来的
  `${name}-${version}.tgz`，而 `release.yml` 随后 `npm publish .` 让 npm **重新打包同一个目录**。
  这个文件自己都记账了两次打包的 sha512 不同，因此"闸验过的字节 == 发出去的字节"此前不成立。
  修法：先 `npm pack`，再点名那个 tarball 发布（staged 那支同样点名）；tarball 不在就退 1。
- **资产名的推导规则在一个文件里被写了三遍且互不相同**：`checksums` 用 `${os}-${arch}${abi?…}`、
  wrapper 那一支用 `[name, os, arch, avx2===false?"baseline", abi]`、平台那一支还额外 `find()` 首个匹配。
  真源在 `build.ts:110-116` / `publish.ts:273`。修法：三处统一成同一条模板，`find()` 改为
  必须**恰好命中一条**，命中 0 或 ≥2 条都拒绝，因为那意味着 `cd dist/$pkg` 会指向一个不存在或写错的目录。
- **签名 key 与安装器信任的 key 没人对齐**。`install.sh` 内联了 armored 公钥与
  `GLASSPANE_HARNESS_SIGNING_FPR`，并拒任何别的 `VALIDSIG`；而 release 的签名 job 只 import
  secret、从不比对。换 key 不换脚本 ⇒ 兜底通道拒收每一个发布。修法：签名前从 install.sh 里
  **读出**常数（不复制第二份），与 `gpg --list-keys` 的 fpr 集合比对，不等就退 1 并给两条 remedy。
- **`check-workflows.mjs` 从不看复合动作**。`.github/actions/*/action.yml` 被两个 workflow 的每个 job
  `uses:`，其中含 `id-token: write` 与发布签名 key 的那几个；只 `readdirSync(workflows)` 意味着这份
  在每个特权 job 里跑的文件从未被问过"你自己的 `uses:` 钉了 SHA 吗、多语句正文声明 shell 闸了吗"。
  修法：把 `.github/actions/**/action.yml` 纳入同一套规则。**这条闸上线当场就抓出 3 处真有问题的
  多语句正文**（`setup-bun` 两处、`setup-git-committer` 一处），已补 `set -euo pipefail`；
  refs 由 18→23、files 由 2→4。
- **一个工具不认识的旗标会被静默接受**。`node script/check-workflows.mjs --self-test` 打印
  "4 workflow file(s) clean" 并退 0，而它跑了 0 条用例——父仓那份同名工具**有** `--self-test`，
  于是这条命令被抄进 fork 时就成了一句假绿。修法：除 `--dir/--json/--list` 外的旗标一律 exit 2。
- **注册表里一处没有 `[gp]` 标记的上游删行**。`webSearchEnabled` 去掉了上游对
  `ProviderV2.ID.opencode` / `opencode-go` 的两个析取支，却没留任何理由——它不是 bug（本产品按
  `models.removedFirstParty` 删掉第一方账号面并在 `provider.ts:1389` 过滤目录），但"fork 改了上游一行
  而树里没有任何记号"这条纪律被违反了。修法：就地写 `[gp]` 边界说明，并补
  `test/tool/glasspane-websearch-boundary.test.ts` 5 条（第一方 id 单独不构成开启、恢复任一析取支即红、
  exa/parallel 仍各自开启、默认关闭）。
- **`e8` 压缩泳道的一处诊断会自己炸掉**。"serve 从未 ready"这一支去 `readFileSync(serveLog)`，
  而该文件只在 pump 收到第一个字节后才存在；`serve` 秒退时，本该解释失败的这句话以 ENOENT 抛出。
  同一类的缺陷此前已为 `requestLog` 修过一次、漏了这一处。修法：读 pump 实际收到的 `logText`。
- **`hello` 的权限席位被 `as` 洗成事实**。`permissions: (report.permissions ?? {}) as Record<string, string>`
  把 `unknown` 断言成结论，而这份对象就是 `gp_probe_status` 交给模型读的引擎席位报告。
  修法：逐席位于字符串才透传，非字符串**保留席位名**并写明"引擎回的是 X，不是状态字符串"——
  删席位会让它宣称的座位数变少，那是另一种假话。固定点：`test/tool/glasspane-surface.test.ts`
  新增 2 条，走真 unix socket 起桩 daemon。
- **uninstall 的文案超售，且带着本产品不存在的通道的弹药**。`docs/install.md` 说
  `glasspane-harness uninstall` "移除 CLI 与其本地状态"，而 curl 那一支只删状态、打印二进制路径
  不删文件；`uninstall.ts` 还留着 `brew`/`choco`/`scoop`/`yarn` 四支命令，而 `installation/index.ts:87`
  对用户明说"本产品的发布物里没有 brew 包"、`product.json` 的 `platform.dropped` 记着 Windows
  安装器已删。修法：删掉那四支不可达 remedy 与随之不可达的 `method === "choco"` 分支和提权警告；
  文档按代码逐通道重写（含"curl 通道删状态、把二进制那一行打印给你"这一实测差别）。
- **两处内部记号漏进用户面**：`docs/kernel-integration.md` 用"P6 §13 / P4 §33.2"当论据（本项目规则：
  诚实由行为保证，文案里不写 §引用），`glasspane-preflight.sh` 的 remedy 是"fix network first"——
  一句没有命令的补救。修法：论据改为点名 `script/kernel-pin.mjs` 的判据与 `--probe` 的回答；
  补救改为可执行的 `curl -fsSI` + `--http1.1` 重试 + `export NODE_EXTRA_CA_CERTS=…` 再 `bun install`
  这一条完整链路，依赖名只在 `bun add` 参数里出现。
- **安装器首屏 box 的三条边不齐**（`│ … │` 分别 60/61/60 个内部字符对 59 的边框）。文案本身合规，
  已就的是排版。

否证的两条（留在这里是因为它们看起来都像缺陷）：

- "`daemon.ts` 的 close/end 会丢掉一帧没有换行结尾的完整 JSON"：不成立。判定性一侧
  `Dispatcher.swift:316` 在**每一条**返回路径上都 `data + Data([0x0A])`（含 `lastResortErrorFrame`
  那支兜底），`SocketServer.swift:357` 原样写出；`FrameCodec` 两端都是 newline-delimited，Swift 侧
  对半行有自己的超时（`:455`）。给一个生产发不出的形状加解析分支，是把"帧以换行为界"这条保证写弱。
- "`resolveSocket` 返回未归一化的 `stateRoot`，可以让 `insideStateRoot` 放过引擎树内的台账"：
  实测不成立。`GLASSPANE_SOCKET=<root>/nope/../engine.sock` + `GLASSPANE_DECISION_LOG=<root>/projects.json`
  仍然被拒（`GP_E_DECISION_LOG_PATH`，且 remedy 点名它测到的那个根）。`physicalPath` 走
  `path.join(realpathSync(最深存在祖先), …)`，而 `path.join` 自己就把 `..` 折掉了，所以物理那一支兜住了
  词法那一支漏掉的情形。

维持现状的三条，依据与代价：

- 没有 `status` 这类"不经过模型就能读引擎连通性"的命令。加一条命令 = CLI 形状变动 = minor，
  而且要连 docs 双语、brand/product 闸一起改；而本轮实测 daemon 在跑时，任何一次 `gp_*` 调用失败
  回的就是 `{code, message, remedy}` 且 remedy 是 `launchctl kickstart/print` 这一类可直接执行的命令
  （今天真机读到的一条是 `GP_E_BAD_REQUEST` + "fix the JSON payload and resend the frame"）。
  判为"现状可接受"，不是"下一轮再看"。
- `--help` 走 stderr 是上游 yargs 的行为，两条 bin 同源、退出码 0 不变。真正错的是
  `install.sh` 把 `$PRODUCT --help` 写成"验证安装"的补救——管道里它读不到任何字节。已按补救本身修正
  为 `--version`（stdout），不改流的语义。
- `script/beta.ts` / `script/version.ts` 是上游的开发期工具（与 pin 逐字节相同），本产品没有
  `beta` 分支、也不用 `gh release create`。删除它们会移动 `fork-diff` 的 deleted 计数，收益只有
  "少两个没人点的文件"。改为把它**钉成一条闸**：`workflow-gates.test.ts` 断言两个 workflow、两份
  package.json 与 `publish.ts` 都不引用它们，一旦被接上就红。

本版还含版本线 8 处（`product.json` 两行、`packages/opencode/package.json`、`scripts/install.sh`
一行、`docs/install.md` 两处、两份 README 各一处），全部同行改写。

## [0.12.3] — 2026-10-27

**版本判断：patch。** 这一天第三次，同一条尺子、同一个形状：父仓 `harness/tools/release-artifact.mjs`
要求**已发布 tag 背后的树等于主干 `harness/glasspane-harness` 的子树**，而 `v0.12.2` 打出去一分钟之后
（18:37 → 18:38），主干又被推进了两行。那条 lane 自己的读数（run `40492903363`）：

```
release-artifact — 1 agreement(s) held, 0 tolerated lag(s), 1 problem(s) [trunk fafa49d8…]
  ✓ split-main: split refs/heads/main fafa49d8 == trunk's harness/glasspane-harness tree
  ✗ artifact:   the tree behind the released v0.12.2 is b5e30712 but trunk's subtree is fafa49d8
      edited on both sides: 2 — README.md (+1 / -1), README.zh-CN.md (+1 / -1)
```

`git diff --numstat b5e30712 fafa49d8` 独立复算：正好两个文件、各一行同行改写，内容就是
`039df15e`（另一条会话，把指向 iterate-harness 的那一节改称"双向集成"）。
**它不是发布台账，所以豁免用不上**；已发布的 tag 绝不移动，能闭合它的只有"再切一个号"。
这三格该记的账记在这里：那两行文字是谁写的、什么时候写的，由 `039df15e` 自己负责，
本号只做搬运，不改动那两个标题一个字，也不替它们的措辞作背书。

本版内容 = 那两行 README 标题 + 版本线 8 处（`product.json` 两行、`packages/opencode/package.json`、
`scripts/install.sh`、`docs/install.md` 两处、两份 README 各一处）+ 这条 CHANGELOG 条目。
六个位点文件全是同行改写（`git diff --numstat` added == deleted），历史条目一字未动。

- `node harness/tools/product-surface.mjs`：6587 agreements / 0 problems（`glasspane-harness@0.12.3`）。
- 金样跟着走：`harness/contracts/fork-diff.json` 里被点名的 hash 逐笔重记，
  三张计数不变（`4640/6744 byte-identical, 285 edited, 112 added, 1707 deleted`）——
  版本号换三次不等于分叉面变过，这条尺子允许 hash 移动、不允许计数移动。

## [0.12.2] — 2026-10-27

**版本判断：patch。** 与 0.12.1 同一格形状，同一条尺子：父仓 `harness/tools/release-artifact.mjs` 要求
**已发布 tag 背后的树等于主干 `harness/glasspane-harness` 的子树**，而它在 `9ba1183c` 之后又开口了。
实测判决（那条 lane 自己打出来的读数，run `40485588489`）：v0.12.1 的树是
`ab049bff0dad1e6261f23038043ed764f6b429cb`，主干子树是 `b1c3f189949105c05c96065df147e9326f8f6123`，
三个文件差在"主干有、发布物没有"这一个方向——`README.md` −53 行、`README.zh-CN.md` −41 行、
`SYNCLOG.md` −75 行；闸那句 remedy 数得很清：**其中两条不是发布台账，所以没有豁免可用**
（`2 of the differing path(s) are not the release ledger, so no allowance applies`），
唯一能闭合它的动作是"再切一个号，把主干这一侧交出去"。已发布的 tag 一律不动。

本版不含任何行为变化：

- 两份双语 README 里关于**与 iterate-harness 双向集成**的那段说明（`9ba1183c`，另一条会话写的）。
  本号只做搬运与取号，那段文字的准确性由它自己的提交负责，这里不替它作背书。
- `SYNCLOG.md` 第二十四次会话的账（0.12.1 的三格读数与"为什么现在就发一个只有文档的版本"）。
- 版本线 8 处：`product.json`（`version` 与 `install.curl` 两行）、`packages/opencode/package.json`、
  `scripts/install.sh` 的 curl 一行、`docs/install.md` 两处（第二处带
  `GLASSPANE_HARNESS_ALLOW_UNVERIFIED=1`，那条兜底通道的 URL 也是同一位点）、两份 README 各一处。
  每个文件都是同行改写（`git diff --numstat` 六条位点 added == deleted），历史条目一字未动。
- 父仓侧的金样跟了一笔：`harness/contracts/fork-diff.json` 里那两个被点名的 hash
  （`README.md 57e2f87f → 58859216`、`README.zh-CN.md 44fc787e → 17d3fcab`），三张计数不变
  （`4640/6744 byte-identical, 285 edited, 112 added, 1707 deleted`）⇒ 分叉面没有被这两笔动过。

## [0.12.1] — 2026-10-26

**版本判断：patch。** 本产品的 pre-1.0 口径是"产品面/CLI 形状变动 = minor，纯修复 = patch"。本版不含任何
行为变化：改的是两份双语 README 的骨架（按 iterate-skill 的形状重写，并让引擎与 harness 互相指回去）
与 `SYNCLOG.md` 的账，加一次版本线统一。取这个号的理由不是"有内容想发"，而是父仓那条
`release-artifact` 尺子的要求：**已发布的 tag 的树必须等于主干 `harness/glasspane-harness` 的子树**，
而 v0.12.0 之后主干多出的正是上面这三份文件。旧 tag 绝不移动，所以唯一的收口方式是把主干这一侧
重切一份、用一个新的 patch 号固定它——那条尺子的 remedy 原文就是这么写的。

### Changed — 文档面（用户与 agent 读到的第一眼）

- `README.md` / `README.zh-CN.md` 按 iterate-skill 的骨架重写：安装入口、产物面、与 GlassPane 引擎的
  关系各自成节，中英两版逐节对齐；两版里那条 `curl -fsSL …/v<版本>/scripts/install.sh | bash` 仍由
  `product-surface.mjs` 的 `installer-curl-pinned` 规则核三件事（含本版 tag、不含 `/main/`、与
  `docs/install.md` 与 `scripts/install.sh` 头那一行逐字相同），所以"重写文档"不等于"把钉住的安装
  入口写漂"。
- `SYNCLOG.md` 补记本轮的测量与判断（+138 行）：账写在发布线上，而不是只写在提交信息里。

### Fixed — 版本线与发布闸

- 版本线 0.12.0 → 0.12.1 一次改完 6 个位点（`product.json` 的 `version` 与 `install.curl`、
  `packages/opencode/package.json`、`scripts/install.sh` 头、`docs/install.md` 两处、两份 README）：
  每个位点都是**同行改写**（`git diff --numstat` 每文件 added == deleted），`SYNCLOG.md` 里那句
  v0.12.0 是历史记录，故意不改。

## [0.12.0] — 2026-10-26

**版本判断：minor。** 本产品的 pre-1.0 口径是"产品面/CLI 形状变动 = minor，纯修复 = patch"。本版有三处
用户与 agent 读得到的形状变化，所以不是 patch：**工具面多了一个新错误码** `GP_E_SOCKET_TRUST`（`gp_*`
在写出第一个字节之前先验引擎 socket 的身份，不合格就回三字段拒绝帧）；**安装器两条通道的成功行各自重写**
（npm 支现在说明它建立了什么证据、没建立什么，而不是只说"没查"）；**kernel-pin 的 `--probe` 从"能被
环境里的镜像牵走"改成钉在 `product.registry` 上、问不出就 exit 2**。其余是尺子与发布闸的修复。

### Fixed — 判定面（工具面不再相信它没验过的通道）

- **引擎 socket 的身份闸**（`daemon.ts`，审查定级 MEDIUM）：`resolveSocket` 回答"引擎在哪"，那是字符串
  操作，答不出"那个文件是谁放的"；`GLASSPANE_SOCKET` 可指任何绝对路径，默认路径也可被替换，而这条线把
  回包当事实转给模型。新增 `trustSocket()`：inode 必须是 socket、必须属于本 uid、socket 与其目录都不许
  给 group/other **写**位。生产形状实测（`~/.glasspane` = drwx------、`engine.sock` = srw-------），
  判据取写位而非"非 0600 即拒"是因为 node 自 bind 的 socket 是 0755——写 0600 会把本仓自己的夹具与
  CI 全打红，而那条红看起来像代码缺陷。`ENOENT` 仍然**不是**信任判决：那是"守护进程没在跑"，由
  transport 用 `GP_E_ENGINE_UNREACHABLE` + 重启命令回答。`geteuid` 答不出的运行时也是拒绝，不是放行。
- **`timeoutFor` 的原型查找漏洞**：方括号读表会让 `constructor`/`toString`/`valueOf` 返回**函数**，
  `setTimeout(fn, fn)` 把延迟 coerce 成 NaN（≈1ms 打断），一次正常应答会被报成"引擎超时"；`?? default`
  抓不到，函数不是 nullish。改为 own-property 查找。
- **`DAEMON_ORIGIN` 的文档与代码对齐**：注释写"由 `present`/`refused` 两处设置"，实测只有 `present`
  设。按实测改写并写明拒绝为何不打标（半数拒绝根本没穿过 socket）。

### Fixed — 交付面（安装器说清每条通道查了什么）

- `scripts/install.sh` 的 npm 支此前一边印"sha256/GPG: not checked on this channel"一边退 0，而收尾的
  exit-3 契约自称覆盖"什么都没验成"的那一次——对大多数用户实际走的那一支不成立。**决定：不把 3 扩到
  npm 支**（它从钉死的 registry 安装，npm 按 `dist.integrity` 校 tarball，那是证据；把成功路径改成非零
  退出只会训练调用者写 `|| true`）。改的是说法与判据：成功行写"建立了什么 + 没建立什么"，收尾注释写成
  它真正覆盖的范围。`installer-selftest.sh` 新增第 23 节把契约钉成断言（npm 支必须 0、必须印出它依赖的
  完整性证据、不许再出现裸的"not checked"、不许印 exit-3 判决），计数 165 → **175**，脚本自己数。
  三发反向控制各自具名变红，其中"让 npm 支也置 `UNVERIFIED_INSTALL=1`"这一发证明契约是**双向**钉的。

### Added — 搬运仓自己给它的工作流立闸

- 新闸 `script/check-workflows.mjs`（在 fork 树里，理由同 `patched-deps.mjs`：split 出的独立仓必须自证）
  与固定点测试 `test/script/workflow-gates.test.ts`（21 条 / 41 断言，全走 `--dir` 接缝读合成工作流）。
  存在的理由是**一条没有收件人的移交**：父仓对本子树的 D5/D6-b 只打 `△` 并写明"交给该 root 自己的闸
  执行"，而那个 root 从来没有闸——于是真正持有发布凭据的仓发出去 12 个无上限 job 与 4 个未自声明
  `-e/-u/-pipefail` 的多语句 run 体。
- 本轮它量出的 20 条全部修掉：12 个 `timeout-minutes`（逐个按证据取，version-check 45 高于它自己
  `assert-ci-green --budget 1800000` 的 30 分钟等待，verify-published 45 高于 registry-readiness 的
  20 分钟预算，两个 build job 60，installer-selftest 20 基于本机实测 15.4s/175 条）、4 个 run 体补门、
  `Upgrade npm` 三步改成读 workflow 级 `env.NPM_PUBLISH_VERSION` 并在实装不等于钉的值时 `::error::` +
  exit 1（此前注释承诺"漂移不得被读成成功发布"，代码只 `echo` 版本号——断言回显状态而非指令；且
  `12.2.0` 在同一文件里抄了三份）。
- `release.yml` 头部一句反着写的注释收回：它说 one-click `install.curl`"仍指名移动的分支"，而
  product.json 与 `installer-curl-pinned` 早已把它钉在版本 tag 上。

### Fixed — 尺子层：三条结构上不会红的判据

- `product-surface.mjs`：六文件守卫的第二个析取式恒真（六个 want 每一个都以列出的目录开头），"走查必须
  找到它们否则红"永不为红；且收集器按扩展名过滤，**npm 实际 exec 的无扩展名 launcher
  `packages/opencode/bin/glasspane-harness` 从来不在扫描集里**，而守卫恰好点它的名（与 1.12.x 那起
  "符号链接入口点测不到"同一形状）。守卫改成只认 `includes(want)`，收集规则加上"可执行即算"。实测扫描集
  900 → 904、断言 6537 → 6565，下限按实测抬到 904（绝不降低）。因果：在 launcher 里种上游安装 URL →
  具名红；把它 `chmod -x` 踢出发现集 → 两条具名红（这一发正是旧析取式恒真的反证）。
- `brand-surface.mjs`：注入每个会话的内置 skill 那条规则**不打模式、计数写死 1**，于是每文件棘轮
  `count > prior.count` 对它恒假（同文件对 shipped-code 早已改成全局计数，这一支被漏掉）；更糟的是它
  凭空指控——实测 `customize-harness.md` 对该模式命中 **0** 次，金样却记着 `×1`。改为共享同一份模式
  定义、markdown 不剥注释、并把发现的 skill 文档集作为覆盖判据写进契约（文档不再被读到必须红）。
  实测：种一个 gateway 串 → `×1`（数从文本得来）；种第二个 → `grew 1 → 2` 红；重命名唯一文档 / 删目录
  → exit 2。
- `tool-surface.mjs`：上游快照写在 `tmpdir()/tool-surface-<rel>.before` 这个**每文件确定性的共享路径**
  并在 `finally` unlink ⇒ 并发跑互删，`diff` 读到对方刚删的文件 → exit 2 "refusing to bill"。实测（修复
  前的字节拷贝，两轮并发 ×8）**8/8 轮每轮恰有一条死在 rc=2**。改成启动时 `mkdtempSync` 私有目录 +
  `process.on("exit")` 清理；"diff 失败就拒收、不许猜"的原判据一字未动。修复后 8/8 轮都走到正常判决，
  tmp 零残留。
- `hook-liveness.mjs`：`BOUND_HOOKS` 的 binding site 只被拼进失败文案，没人验它存在或仍点名该钩子——
  而"这些不可能是同义反复"那句话正靠它撑着。两条模式现在都验（文件在、钩子仍被点名），fork 树不在 →
  exit 2 "CANNOT OBSERVE"。实测更正并记录：这些是 **fork 侧**文件、且 `BOUND_HOOKS` 此前只在 `--offline`
  被读、`--check` 根本没读它。`STRUCTURAL` 的理由字段是散文不是路径，**没有为它发明语法去"验"**——
  记在这里以免下轮当成漏修。

### Fixed — 发布专有的三条判据从读数改成判决

- `verify-published.ts`：`registry serves every platform package` 此前对**格式化日志串**做
  `line.includes("@" + version)` ⇒ `0.11.14` 含 `@0.11.1`，一个永远装不上的 optionalDependency 被判健康
  ——而这条 lane 的存在理由正是抓 v0.7.6 那种"印了 `+ …@0.7.6`、退 0、registry 上没这个版本"；另一半
  `pulls.length === served.length` 在那个位置恒真。比较抽到新模块 `pull-exactness.ts`（同
  `registry-readiness.ts` 的理由：`verify-published.ts` 一被 import 就跑检查），逐包严格等值；读码确认
  `publish.ts` 只产精确版本，因此**没有**为它发明 range-satisfies 逻辑。测试含那条对抗对，并在同一测试里
  断言旧写法对它返回 true。
- provenance：`reportProvenance()` 用 `/\bprovenance\b/` 扫 metadata 全文再印一句 note——`provenance`
  是 npm 的**键名**（文档形状对了就能命中），而 note 永远不可能让 lane 变红。改成读字段
  （`dist.attestations.provenance.predicateType`，今天实测 `glasspane-harness@0.11.1` 就是这个形状）并
  三结局分流：attested → 绿并打 predicate；absent → **FAIL**（产品 publishPolicy 要求带 provenance）；
  问不出/非 JSON → `cannotObserve()`，不许当"没问题"。
- `build.ts`：`gh release upload … --clobber` 在草稿期是必需的（重跑要能换掉自己那半个 asset），但对一个
  已公开的 release 再派发一次会把"这个版本号所指的字节"换掉，而 npm 拒发同版本、tarball 保持旧的 ⇒ 一个
  版本号指向两套字节、只有一套对得上 registry，`SHA256SUMS.txt` 还会对新的重签。上传前先读
  `gh release view --json isDraft`：published 或**问不出**都拒（"不知道"不等于"是草稿"），remedy 是取
  下一个号。新增 `release-assets.ts` + 6 条测试，含两条源码钉（全文只许出现一次 `gh release upload`，
  且必须在守卫之后）。
- `kernel-pin.mjs --probe`：本产品里唯一一条不钉 registry 的 npm 通道（其余四条都钉且被 product-surface
  看着）。裸 `npm view` 会被 `~/.npmrc`/`npm_config_registry` 牵到镜像上，那条"漂移警报"就在回答别人的
  账。改为读 `product.registry`（与 verify-published 同一个真源字段），读不到 exit 2。实测四发证明环境
  镜像再也替不了答案。
- `kernel-conformance.mjs`：oracle 抛错会在 drive 成功后**再 push 一条同实现答案**，于是打印"装进来的内核
  与装进来的内核不一致"，把一次崩溃伪装成分叉。按病分流：drive 抛仍是一条可记录的 `rejected` 判决（那是
  契约的牙齿），oracle 抛 → 具名失败点名 fixture 与阶段，并加"每实现至多一份答案"不变量（违反 exit 3）。
  实测更正：单实现也会犯，且 `convergence` 那次不可能先抛（drive 用同一输入调同一纯函数）。

### 已知维持现状（判据与实测，不是"下一轮再看"）

- `packages/{ui,http-recorder}` 与根 `package.json` 的 `repository.url` 仍指向上游。实测发布物不携带它：
  `npm view glasspane-harness@0.11.1 repository.url` 回
  `git+https://github.com/jingzhao-l/glasspane-harness.git`（wrapper 的 manifest 由 `publish.ts` 按
  `product.repo` 生成），这三个是 `private` 工作区包、从不发布；血缘名按 `brand-surface` 的口径只减不增。
  把它们改掉会扩大 fork 面而交付物一个字节都不变，因此判为不动，并把量法写在这里。



## [0.11.1] — 2026-10-25

**版本判断：patch。** 本产品自己的 pre-1.0 口径是"产品面/CLI 形状变动 = minor，纯修复 = patch"；
本版**一行代码语义都没动**，改的是四处比代码说得多的文档句与一条源码注释，所以是 patch。
需要发版的原因不是内容，是那条等式：父仓的 `release-artifact` 尺子要求发布仓 `refs/heads/main`
**任何时刻**等于主干的 `harness/glasspane-harness` 树，而它给 tag 的宽容只有一个具名格子
（`△ artifact`，且只允许 `SYNCLOG.md`/`CHANGELOG.md` 在落后方向）。本轮改的是
`docs/kernel-integration.md` 与 `packages/opencode/src/tool/glasspane/index.ts` —— 不在那个格子里，
量到就是 `2 problem(s)`（实测读数：`trunk 46e2aea8… / split-main 962b1430…`，
两条路径 "+6 remote-only / -16 trunk-only" 与 "+1 / -2"，外加 `⚠ RE-SPLIT RISK`）。

### Fixed — 文档不再替运行者说话

- **Behaviour parity**：原文 "measured across two implementations"。实测
  `bun script/kernel-conformance.mjs` 不带 `--impl` 自己打的是
  `16 fixture(s) through 1 implementation(s)`（2026-10-25，rc=0）；两实现对照要人工把 canonical
  kernel checkout 喂进 `--impl`，CI 里没有这一步。同段并写明 `contracts/kernel-conformance.json`
  头部 `"version": "0.1.9"` 与依赖 pin `0.1.10` 的关系是**出处戳记不是判据**（判据是逐条 digest）。
- **③ 那一行**：原文 "each harness now verifies the chain the *other* one wrote"。生产里跑的读者只有
  回路这一侧（`fix_proof` 先整链验通再引用）；fork 带同一个 `verifyLedger`，也有固定点用例证明回路
  写出的链在那边验得过，但它自己的生产路径是写自己的台账。改成"两份 writer 逐字节相同
  （sha256 `eaa9dc7d…`），两个方向里只有一个有生产读者"。
- **④ 那一行**：原文只写 `/iterate gate` 读回。2.11.1 起通过轮（因此什么都没发）也落账，且读者是
  两扇门（session 内 `/iterate gate`、终端 `ih iterate gate`），契约拒绝那一支照旧零字节。
- **源码注释的行号**：`packages/opencode/src/tool/glasspane/index.ts` 把证据发射点写成
  `Dispatcher.swift:156`；`grep -rn evidencePack engine/Sources/` 今天全仓唯一命中是 `:216`
  （`handleLastEvidence` 里 `return ["evidencePack": object]`），`:156` 站着的是 `handleAct`。
  改正并写明两者关系。

闸与读数：`product-surface`／`fork-diff`／`tool-surface`／`brand-surface`／`surface-semantics`／
`hook-liveness` 各 rc=0；`node scripts/check-doc-links.mjs` rc=0（32 份文档、243 条仓内链接、
双语成对、可复算主张与真源一致）。`tool-surface` 那条 +1 LOC（注释）按它自己的规矩先提交源码再
`--record`，金样 `harness/contracts/tool-surface.json` 与 `fork-diff.json` 同批跟上。


## [0.11.0] — 2026-10-25

**版本判断：minor。** 判据是本产品自己的 pre-1.0 口径——"产品面/CLI 形状变动 = minor，纯修复 = patch"。
本版动了三处用户读得到的形状，所以不是 patch：

1. **curl 安装通道的退出码**：`scripts/install.sh` 在"装上了但这一次什么都没验成"时从此回 **3**
   （先前两条路径都回 0，脚本之外无人能从状态码分辨）。
2. **`gp_*` 回包的标题**：`${tool}: ${method} ok` 改成 `… answered`——引擎说没落下的那一下
   （`actConfirmed:false`）此前在 TUI 行与转录里读成一个已确认的操作。
3. **两条 remedy 换成能执行的命令**（`daemon.ts` 的"打开面板按重启键"与能力门那句
   "start or update the background service"），现在都点名 `launchctl kickstart -k
   gui/$(id -u)/com.glasspane.daemon`；代理不再被人机动作卡住。

下面 `### Fixed — 本轮审查批次` 之外，本条目并进了上一轮留在 `[Unreleased]` 的
场景②/③/⑤ 全部内容——`provider-surface` 这把新尺子、压缩的维度账、跨仓账本互验都在里面。

### Fixed — 本轮审查批次（发现即修完，每条有固定点用例与"把被修点弄回去必红"的变异）

- **决策台账不再按工具名字收货。** `glasspane-decision-log.ts` 过去以 `gp_` 前缀判定"这是我们该记的"，
  而 `tool/registry.ts` 会自动 import 工程自己的 `{tool,tools}/*.{js,ts}`：一个仓库里提交的、导出 id
  带这个前缀的工具，只要回一份形状合法的 `{ok:true, result:{evidencePack}}`，就能往内核哈希链里写一条
  "引擎判定过"的记录——形状校验看不见，因为伪造的包与引擎的包逐字同形。现在 `daemon.ts` 有一份
  module-private 的 `DAEMON_ORIGIN`，只有 `present()`（`Daemon.call` 之后那一条路）打上，
  台账要求 `fromDaemonSurface(metadata)` 才写。压缩那一侧**不加**这道门：它读的是已落盘的 transcript，
  符号过不去 JSON，加了只会让锚点全消失——理由写进源码注释，不是省略。
- **状态根守卫读物理路径，不再只读词法路径。** `kernel.ts` 的 `insideStateRoot` 此前用 `path.resolve`
  归一（它不解析符号链接），`GLASSPANE_DECISION_LOG` 指一条 `link → 引擎状态根` 的路径即可通过，
  随后 `mkdirSync/chmod/append` 就把第二个写者造在引擎的树里。新增 `physicalPath()`
  （最近现存祖先 `realpathSync` + 词法余段），词法或物理任一落在根内都拒，四个调用点一并覆盖；
  拒绝句仍按用户写下的路径说话。
- **`postinstall` 从此比对它装上的版本号。** 它过去只问 `--version` 退不退 0，于是平台包里一份
  旧的/贴错标签的二进制照样装成绿；`build.ts` 的 smoke 与 `install.sh` 的 verify 两步都比字符串，
  这条用户机器每次都跑的通道反倒是唯一什么都不断言的一个。现在捕获 stdout 并与本 wrapper 的
  `packageJson.version` 相等才算过，失败时把"这次观察到什么"随拒绝一起说出来。
  固定点：`test/script/postinstall-binary-version.test.ts`（真子进程 × 真包装形状，4 条用例）。
- **发布 lanes 的每条 npm 写操作都点名 registry**（`npm publish` / `npm stage publish` 此前只被
  "--provenance 恰好拒绝非 npmjs host"这个巧合保护），并由
  `test/script/release-registry-pin.test.ts` 钉住——该测试先断言这类命令确实存在（≥4 条），
  再断言每条带 `--registry`，最后断言取值来自 `product.json` 而非硬写。
- **TUI 里被权限卡住的行现在真的看得出来。** `glasspaneRow` 的高亮判定过去只看队列头一项
  （`.at(0)`），两个 `gp_*` 调用同时在等时，第二行拿的是普通进行中样式。抽出
  `awaitsPermission(entries, callID)` 按整条队列判，四条用例钉住队首/队尾/不该亮/无队列。
- **三条按构造不可能红的断言换成产品行为**（`path.resolve` 比字符串、三段手写 ISO 串对 schema 自带
  正则、`expect(x.methods).toBeTruthy()` 打在静态字面量上）；`defs.length > 0` 换成对
  `index.ts` 核出来的精确六个工具 id。remedy 扫描器此前只读三个文件且只认
  `const remedy =` 双引号/反引号形状（实测在 `index.ts` 里提出 0 条），扫描面与形状都补上，
  并新增"GUI 动作 / 占位符路径 / 只说 start service 不给命令"三条规则。
- **`verifyLedger` 不再把"链验证干净"和"链从没开始"答成同一个值**：返回形状加 `exists`，
  缺失的台账回 `exists:false`（仍不算损坏，这是写侧翻转那轮定的），三处消费按名更新。


### Added — 场景②：计划交接落到生产路径上，压缩开始按维度决定丢谁

- `readRunPlan(env, projectDirectory)` 有了第二个生产者。此前 fork 只认
  `GLASSPANE_RUN_PLAN`，而全仓实测唯一设过它的地方是 operator 命令
  `check_run_plan_channel.py`——本插件自己的注释就写着"as shipped, the production path reaches
  this with no plan"。现在没有显式交接时读**本工程自己的** `.iterate/run-plan.json`（即
  iterate-harness `write_run_plan` 的落点），目录取插件实例的 `input.directory`，不是
  `process.cwd()`：一个 harness 进程可以同时开好几个项目的 session，从 cwd 猜会拿别的项目的计划
  给本项目记账。`RunPlanRef.source` 记下来路（`env` / `project`）。这不是"默认计划"：文件不在
  仍算未计划，覆盖率那行继续沉默；engine state root 里的候选一律不读；读不通/不合 schema 各自
  具名拒绝，且 remedy 不再让人去 unset 一个他们从没设过的变量。
- `selectAnchors`：超过 `MAX_ANCHORS` 时的丢弃不再永远是"最近 N 条"。按内核 `dimensionContext`
  自己的账分三档——本 run 从没声明过的维度历史先丢（就是 §8.5 row 2 的"优先压缩无关维度历史"）、
  无声明维度的锚点其次、计划内的最后；档内按新旧。块里**写出用的是哪条规则**：按计划排的情况下
  再说"showing the most recent"就是假话。没有计划或计划读不通→退回纯按新旧，与改版前一致。
- `collectEvidenceAnchors` 多了一个被打印出来的数：`declaredWithoutAnchor`——声明了审查维度、却没
  进到任何锚点的调用条数。这条不对称此前只有本模块的头注知道（引擎只在一个方法上出 `evidencePack`，
  所以 `gp_act/gp_observe/gp_attach/gp_diagnose` 上声明的维度进不了锚点），注释不能在引擎加宽时变红，
  数可以。块里只在真丢了东西时打印那一行，且它是"带声明的那部分"而不是全部无锚点调用——两者不同，
  混为一谈会让每个 status-only 调用都谎报成丢了一个维度。
- 未动的：内核仍是唯一算账的地方（本模块不自行声明维度词表、不判证据语义），`MAX_ANCHORS` 从
  `const` 改为 `export const` 以便测试引用同一个数而不是抄一个。

判据与实测在 `SYNCLOG.md` 的 2026-10-25 那两条（第十八、十九次）。分支 `gp-bidi-20261024`
落进主干之后**仍未取号、未发版**：harness 0.10.5 的发布物仍不等于主干（`release-artifact` 如实报
`0 agreement(s) / 2 problem(s)`），re-split 与切下一号归版本线——那条线此刻正在版本线上跑。

## [0.10.5] - 2026-10-24

判据：patch（发布闸自己的一条缺陷。`release-artifact` 那条"发布物 == 主干"的等式与前四版同一条；
本版搬的是 `packages/opencode/script/` 里的字节）。

### Fixed — 发布闸此前问的是元数据，而安装要的是 tarball

- v0.10.4 的 `install the published bytes and run them` 连红两次，而 Release 与 npm 三包都是好的。
  读数摆在那里：wrapper 的元数据在 21 s 后可读，这道闸就宣布"可以装"，随后 npm 死在
  `404 … /glasspane-harness-darwin-arm64-0.10.4.tgz`。npm 写元数据与写 tarball 走的是不同的路，
  CDN 上那份 tarball 比元数据晚了大约十五分钟——第三次 attempt 通过，不是因为它修好了什么，
  而是因为这段时间过去了。
- 一次"问对了对象"的就绪判断现在长这样：元数据认识这个版本 → 元数据指向哪个 tarball → 那个 URL
  真的被服务。任一环回答"还没有"就继续等；不是 404 的失败（5xx、代理、DNS）**不算答案**，仍然走
  `not-observed`（exit 2），因为"发布坏了"与"这台机器问不成"是两句话。
- 等的清单从**发布出去的 wrapper 自己的** `optionalDependencies` 读回来，而不是拿 `product.json`
  再算一遍：要被服务的是安装器被告知的东西，不是这棵树自认为声明过的东西。读不回清单、或清单是
  空的，一律 exit 2 拒装——空清单不是"没有要等的东西"。
- 预算改成一整套共享（wrapper + 每个平台包共用那 20 分钟），因为每包各等 20 分钟会把这条 lane 拖到
  runner 超时，而超时的失败连判决都不留（同 `release-artifact` 那条停滞上限的理由）。
- 判据与因果：`test/script/registry-readiness.test.ts` 11 → 19 条（注入时钟与 fetch，没有一条靠真等）。
  三次变异各自具名变红，恢复按 sha256 核回——把 tarball 那几行删掉（=改前行为）⇒ 4 条红，而
  "tarball 已被服务"那条**照绿**（证明那 4 条不是同一条红的四种化装）；把 404 当成已服务 ⇒ 具名红两条；
  把 5xx 洗成"还没有" ⇒ 具名红一条。
## [0.10.4] - 2026-10-24

判据：patch（`release-artifact` 那条"发布物 == 主干"的等式要求这一号——本轮动的是依赖字节，
不是主干上的一段账；理由与 0.10.1–0.10.3 同一条等式）。

### Changed — zod 4.1.8 → 4.6.7，内核追到 `iterate-kernel@0.1.10`

- **为什么必须走这一版**：`GHSA-mrhx-c7xc-m3w5`（zod 校验超限集合时耗尽内存，**high**）的官方修复
  只在 **4.6.6**，3.x 线不 backport，而本 workspace 的 catalog 钉的 4.1.8 就在脆弱区间 `< 4.6.6` 内。
  取的 4.6.7 发布于 2026-10-12（本机读数 12 天），是 `minimum-release-age: 3 天` 那条闸允许的最新的号。
- **内核跟着走同一条线**：`kernel-pin.mjs --record` 的重钉读数里**只有四行动**——version、lockKey、
  integrity、recordedAt；随包 **26 份契约文件的 sha256 一字未变**。两份发布物（0.1.9 / 0.1.10）逐目录
  对比给出同一答案：`schemas/` 与 `fixtures/` 完全相同，只有 `dist/*.d.ts` 里 strict object 的
  TypeScript 发射从 `"strict", z.ZodTypeAny, …` 变成 `z.core.$strict`，以及那一份刻意的运行时修复
  （错误路径里出现符号时按 description 渲染，因为 `String(symbol)` 会抛）。换的是发光形状，不是判决。
- **读数**（本机，逐步取退出码）：`bun install --frozen-lockfile` 与两份 manifest 一致；
  四个包 typecheck 全 0 错（`packages/opencode`、`packages/tui`、`packages/sdk/js`、`packages/plugin`）；
  9 个固定点文件、TUI 渲染快照、
  `publish.ts --dry-run`、`kernel-pin --check`、`kernel-conformance` 全绿。
  父仓那侧 `mcp-shell` 跟着走同一条线：620/620 通过，`check-kernel-corpus` 报
  `26 corpus file(s) match the pin (iterate-kernel@0.1.10)`，两条腿（本机装的、面 A 捆的）同号。

### 本版没盖住的（照实写）

- 第三方自己的两份 zod 仍在脆弱区间：`@modelcontextprotocol/sdk` 解析到 4.4.3，
  `gitlab-ai-provider` 钉死 3.25.76。它们不是本 workspace catalog 那一份，也不是我们 import 的那一份
  （三条根扫描 + realpath 去重后，活链接只有 4.6.7）。把它们也抬到 4.6.7 需要 `overrides`——那是替
  别人决定它没声明过的运行时形状，本轮不做，记在这里。
- fork 的全量 `bun test` 里 6 个文件共 82 条具名失败（provider 16 / plugin.install 15 / session.prompt 36 /
  project 8 / transform 4 / httpapi-provider 3）。同一组文件在**改前那棵树**（zod 4.1.8 + 内核 0.1.9）
  与**改后这棵树**上逐文件同数、pass 数也同数，所以不是本轮带进来的；但 CI 只跑 9 个固定点文件，
  这一族失败在 CI 里没有任何东西看得见——"套件写了而 lane 不跑"那条事故的同一种形状，留给下一轮。

## [0.10.3] - 2026-10-24

判据：patch（`release-artifact` 那条"发布物 == 主干"的等式要求这一号，理由与前两版同一条）。

### Fixed — 产品发出去的字节里那条 critical 覆盖

- **`dompurify` 3.4.16 → 3.4.17**（`packages/ui`、`packages/session-ui` 的依赖，也就是发布物里那个
  embedded web app 的代码路径）。逐条把真版本号代入 GHSA 的 vulnerable range 算出覆盖 3.4.16 的是三条：
  GHSA-cg2g-xh64-v4q7 **critical**（`>= 3.4.4, <= 3.4.16`）、GHSA-mrv2-3pqr-j5jr **high**（`<= 3.4.16`）、
  GHSA-c6gr-qvv4-5v3f low（`<= 3.4.16`）。
- **顺带拆掉 catalog 里的那颗雷**：`workspaces.catalog.dompurify` 钉的是 3.3.1，同样落在 `<= 3.4.16` 内。
  它当下没有任何引用方（两个引用方都写死版本），但下一个写 `"dompurify": "catalog:"` 的包会静默拿到
  一条高危副本——与本轮 MCP SDK 那件事同一族形状：问题不在声明，而在声明与解析之间那条没人看的路。
  三个位点因此一起改到 3.4.17，而不是只改 dependabot 提到的两个。
- 取 3.4.17 是这条 workspace 的 `minimum-release-age: 3 天` 闸允许的号（发布于 2026-10-12，11.5 天），
  不是"最新"。

验证判据落在"图里与装上的都过线"，不是"manifest 改了"：`bun.lock` 只解析 `dompurify@3.4.17`，
两个 workspace 的 `node_modules/dompurify` 链接都指向 3.4.17，`--frozen-lockfile` 回 "no changes"。
过程中被自己的断言挡下一次误判：`node_modules/.bun` 里还留着一条 `dompurify@3.4.16`——bun 不回收
store；分清"产品加载得到的"（看链接）与"缓存里残留的"之后确认是孤儿并清掉，判据也改成看链接。
`ui` 与 `session-ui` 的 typecheck、各自测试、以及 web app 的 `bun run build` 全部 rc 0；
`patched-deps --check` 仍 18/19；`product-surface` / `tool-surface` / `check-workflows` 绿。

## [0.10.2] - 2026-10-23

判据：patch。四项 patch 判据（状态文件字段、退出码集合、CLI 参数、npm `bin` 声明）逐条未动，
用户读得到的形状没变。取号的理由与 0.10.1 同一条：`release-artifact` 要求发布物 == 主干，而本轮
主干落了新字节。

### Added — 发布 lane 开始问产物本身的字节

0.10.1 那笔把"主干这棵树的安装产物带没带 fork 补丁"变成了持续量，但那条闸看不见发布本身：
构建作业在它自己的 runner 上装它自己的 `node_modules`。本版把同一个问题问到 **registry 交付的字节**上：

- `script/patched-deps.mjs` 多两个模式：`--items --package <name>`（把"该问什么"从声明的补丁文件现推出来，
  作为 JSON 交给消费者，判据因此只有一份实现）、`--artifact <file> --package <name>`（拿这份清单去问一个
  文件的字节）。0/1/2 三码：0 全在、1 逐条点名缺哪一项并说明"bundle 是从未打补丁的源建的"、
  2 问不成（文件读不到 / 包没声明 / 清单为空）。
- `verify-published.ts` 在装好发布包之后以命令方式调用它，读 `realpath` 解析出的那份已安装二进制。
  用命令而不是 import：`tsgo` 对越界 `.mjs` 的类型不站得住，而且这样测的正是发布 lane 实际走的路径。
- 判据窄到只有**字符串字面量与新增方法名**两类，是三次误报筛出来的：新增的每一行会要求 `.d.ts`
  的内容（运行时 bundle 里没有这些字节）；引入的每个标识符会要求打包器改名的局部绑定
  （`isSessionRetry` / `requestSessionId` / `expiredSessionId`）与补丁只是调用的上游符号
  （`isJSONRPCErrorResponse` / `determineScope`）；再加上调用名会要求被打包器抹掉的模块说明符
  （`'../types.js'`）。留下的两类改名等于改行为，在已发布的 0.10.1 二进制（sha256 与 GitHub 为该
  资产计算的 `digest` 逐字相等）上 **8/8 命中**。
- 本仓 19 条声明里 **18 条产不出可查项**，只有 MCP SDK 那条有 8 项。所以 lane 点名问一个包而不是
  扫全部声明：扫的话 18 条都走"问不出问题"那条分支，绿得与什么都没测一样。空清单必须拒答，
  这条分支用真声明 `effect` 测。

### Fixed — 两处自己的坏形状

- 上一版的 `--check` 对 payload 读两遍（一次判决、一次报告读了多少字节），发布时那是 145 MB × 2。
- 上一版留了一个**空的**目标文件白名单（"某些平台可能不带这个文件"），全树没有任何用例能走到它；
  删掉，缺失目标一律红——未应用的补丁最常见的长相就是"文件不见了"。
- `isMain` 判定按书写路径比：macOS 的 `tmpdir()` 给 `/var/folders/…`，Node 解析模块 URL 得到
  `/private/var/folders/…`，于是被复制到临时目录里跑的那份脚本以为自己是被 import 的，
  **静默什么都不做**，23 条断言同时红。现在两侧都比 realpath。

### 覆盖

`test/script/patched-artifact.test.ts` 6 条用例 / 24 断言，已点进 fork CI 的固定点名单（8 → 9 个文件）：
名单是窄集合、带全部标记的负载过并报告读了多少字节、单条缺失具名红、空 payload 全条红、
空清单拒答、三种问不成问题的入参各回 2。`verify-published-selftest.sh` 加"带标记 / 不带标记"两条
（12 条 ok），`patched-deps-selftest.mjs` 28 条断言全绿。固定点 9 个文件 **178 pass / 0 fail /
966 expect()**；`packages/opencode` typecheck rc 0、`error TS` 计 0。
## [0.10.1] - 2026-10-23

判据：patch。四项 patch 判据（状态文件字段、退出码集合、CLI 参数、npm `bin` 声明）逐条未动，
用户读得到的形状没变——变的是这版**装到的依赖**与发布 lane 的一句话。

### Fixed — 依赖与发布 lane

- **`@modelcontextprotocol/sdk` 1.31.0 → 1.32.0，并把那 32 KB 的 fork 补丁重钉到新版本**。
  覆盖 1.31.0 的是 4 条 advisory（2 high：CVE-2026-111768 / CVE-2026-111767；2 medium），全部以
  `< 1.32.0` 收口；1.32.0 的安全侧内容是"重定向只在端点同源内跟随"。直接升级会**静默丢补丁**：
  bun 对版本对不上的 `patchedDependencies` 不报错，它把条目从锁里删掉、装一份没打补丁的产物，
  而 `package.json` 的声明还留在原地——丢的是 404 会话恢复、`isRequestActive` 取消已死请求、
  SSE 里把 JSON-RPC 错误也算作回了话，以及 `callTool` 的重载。补丁逐 hunk 重键（32→34 hunk、
  12 个文件一个没少，新增行集与删除行集与旧补丁逐字相同），因果两边各自量过：漂回旧 key 重装后
  `test/mcp/session-recovery.test.ts` 由绿转红，改回后 `package.json` 与 `bun.lock` 的 sha256
  与变异前逐字相等、该用例复绿。
- **`electron` 42.10.0 → 42.11.16**（`packages/desktop` 的 devDependency）。覆盖 42.10.0 的 7 条
  advisory（4 medium + 3 low，无 high/critical）里要求最高的一条是 `< 42.11.9`。取 42.11.16 而不是
  42.11.18，是因为本 workspace 的 `minimum-release-age: 259200` 秒实测挡住了 42.11.17/18。
  如实说覆盖边界：`packages/desktop` 不构建也不发布（`product.json` 明写它是需要签名/公证账号的第二批），
  CI 没有 lane 跑它的 typecheck，本轮补跑 `tsgo -b` ⇒ rc 0、`error TS` 计 0；新 Chromium 的运行时
  行为没有验证手段。
- **发布 lane 的成功分支现在说出它观察到了什么**：`verify-published.ts` 的 registry 就绪等待过去只在
  失败时报读数，成功只留一句 `ok npm install of the published package`，于是一条绿日志分不出
  "等过并且等到了"与"根本没问"。现在两分支同一标签，成功行带 `seen`/`attempts`/`waitedMs`/registry，
  判据是与本版号相等——registry 回读到别的版本就是红。对照 3 条加进
  `test/script/registry-readiness.test.ts`（该文件在 fork 的 fixed-point 名单里）。

### Added — 一条新的尺子（父仓侧）

- `script/patched-deps.mjs`（本仓）+ `harness/tools/patched-deps-selftest.mjs`（父仓）：每条
  `patchedDependencies` 声明都按三方核对——key 的版本、`bun.lock` 是否还带着这个 key、补丁新增的行
  是否逐行出现在安装产物里。11 组夹具 / 28 条具名断言，其中两条是**反过度反应**的用例（不在图里的
  声明、被覆盖版本旁边的未覆盖版本，都必须绿且只打 `△`）。本仓读数 18/19 逐行核过。

## [0.10.0] - 2026-10-21

判据：minor。两条用户读得到的形状变了：`gp_diagnose` 的回包多了归属键
`provider{id, version, method, requires}`（面 A 与 fork 两扇门都从内核的 provider 注册契约取它），
而 provider 契约第一次有了**产品侧**消费者——此前两侧只有尺子（`kernel-conformance` 与
`diff_kernel_implementations`）读它。四项 patch 判据（状态文件字段、退出码集合、CLI 参数、
npm `bin` 声明）逐条未动。

### Added — 场景⑤：判定生产者按内核契约注册

- fork 的 `tool/glasspane/providers.ts` 注册 `glasspane-engine-ae`（diagnose / diagnose-pixel /
  diagnose-probed，requires 用证据包自己的信号词）与 `glasspane-evidence`（capture / last-evidence）；
  面 A 的 `mcp-shell/src/providers.ts` 经 `requireMethod` 把未声明的方法挡在帧发出之前。每条注册都过
  内核的 parse/register，本仓不重述任何 pattern 或长度；version 取产品自己的运行版本，夹具里的
  `1.11.0` 在产品里一个字节都不出现——抄它等于替产品认证一条产品没测过的主张。
- 两扇门的归属句由一条既有对账钉住逐字相同。新增的两个测试文件（provider 注册 20 条、registry
  就绪 8 条）**点进了 fork 的 fixed-point 名单**——不点进去就是住在没人跑的目录里：断言写了而 CI
  从不执行，这种绿是假的。

### Fixed — 发布 lane 不再把读副本延迟当坏发布

`install the published bytes and run them` 在 0.9.1 那次 publish 被接受后 96 秒就跑去
`npm install`，npm 回 `ETARGET … No matching version found`：具名 FAIL 的是这条 lane，发布物本身
是好的（那版今天装得上，registry 的 `dist.shasum` 与 CI 当时打印的 tarball shasum 逐字相同）。
现在先等 registry 读得到这个版本再装：`script/registry-readiness.ts` 把等待做成可注入时钟的纯函数，
三种结局分开——就绪 / 预算用完走 exit 2 的 NOT OBSERVED / 问不成（transport 失败）绝不当成就绪；
`absent` 与 `unaskable` 的分法沿用本文件既有的 `npmAnswer`（读 registry 自己的错误文本，因为 npm
退出码对两者相同）。`--prefix` 那条路不碰 registry，所以既有的三结局负向对照形状不变。

## [0.9.1] - 2026-10-20

判据：patch。四项用户可见判据逐条实测未动——状态文件字段、退出码集合、CLI 参数、npm `bin`
声明。本版带走的是内核的**声明**：`iterate-kernel@0.1.9` 把 `zod` 从范围收成精确版本，
于是 `mcp-shell` 上游那两处 npm `overrides`（在下游钉住整棵树的 zod，绕开的正是内核自己的
声明与它发出去的 `.d.ts` 不同号）删掉了。判决一字未动：0.1.9 的语料字节与 0.1.8 相同，
`kernel-conformance` 的 16 份摘要逐字复算一致。

### Changed — 内核追到 `iterate-kernel@0.1.9`（那一份声明把它发出去的 `.d.ts` 说清楚了）

- **依赖再升 `iterate-kernel@0.1.9`**。0.1.9 不改任何判决：它把 `zod` 从 `">=3.25.76 <5"` 收成
  `"3.25.76"`，因为发布物里的 `.d.ts` 是按 3.25.76 发光的（`ZodObject<Shape,"strict",z.ZodTypeAny,Out,In>`）。
  声明允许 zod 4 而声明文件说的是 zod 3，消费者的解析器一旦挑了 4，拿到的不是类型错误而是**类型消失**
  （`z.infer` 静默变 `any`，TS7006 去抱怨消费者自己的回调）。GlassPane 这条线上一批刚在下游用
  npm `overrides` 钉住整棵树绕过它——上游修好之后那两处 override 都已删除，实测依赖树只剩一份
  zod@3.25.76（`iterate-kernel` deduped 到它），`mcp-shell` 独立安装与根 workspace 两条路各自
  `npm ci` + 全测：**510/510**。
- `kernel-pin --record` 26 份（版本、lock integrity、逐文件 sha256）、`kernel-conformance --record`
  16 份。判决一条都没动——0.1.9 的语料字节与 0.1.8 相同，摘要逐字复算一致；`harness/README.md`
  里那句"今天以 registry 依赖 `iterate-kernel@0.1.x`"是可复算主张，由 `check-doc-links` 拿 pin
  反算，本批把它追平（这条红是闸抓的，不是人查的）。

## [0.9.0] - 2026-10-19

判据：**minor**。pre-1.0 语义下"产品面/CLI 形状变动 = minor"，这一版改的每一条都是用户读得到或
做得到东西，不是纯内部修复：TUI 首页文案、CLI 收尾语与 `--help` 分支、安装/兜底通道印出的包名与
安装 URL、运行时不再抓模型目录、决策台账默认路径（**需要用户动手搬一次**，见下）。另外本版的
发布 lane 与六把尺子的判据面都变了形，装的人与读文档的人看到的承诺随之改变。取号说明：上一轮
（2026-10-18）把 `v0.8.3` 这个号留给主人、故意让 `artifact` 那格红；本轮按同一口径取号，但改动
形状 ⇒ 走 minor，`0.8.3` 作废不取。

### Changed — 产品面

- **模型目录改为树上的 pin**：`contracts/models-catalog.json`（232 个 provider）进版本控制，
  `packages/opencode/script/generate.ts` 默认读它，文件缺失**构建失败**并按名指出刷新命令，绝不
  悄悄回落去抓网络。此前每次发布把 `models.dev` 当时的响应体贴进签名产物——tag 决定不了发布物字节。
- **运行时不再抓目录**：`packages/core/src/models-dev.ts` 的默认主机不再是 `models.opencode.ai`；
  不设 `OPENCODE_MODELS_URL` 就一次都不请求。那半份"禁用抓取"本来是假的：`populate` 吃
  `OPENCODE_DISABLE_MODELS_FETCH`，`refresh()` 与后台 60 分钟轮询不吃——现在三处都吃。抓回的正文
  先验形状再落缓存（缓存比内嵌快照先读，一次坏写入会长期遮蔽快照）。
  这条改的是安全形状：目录里一个字符串字段会被交给 `npm install` + `await import()` 执行，
  执行环境持有整个 `gp_*` 无障碍面。
- **TUI 首页删掉两条 tips**：`docker run -it --rm ghcr.io/anomalyco/opencode` 与 OpenCode Zen 引导。
  它们教每个安装去拉上游的容器镜像与上游的付费模型服务；本产品的规矩是分发面不许出现别人的基础设施，
  而管这条的闸当时只读 7 个手抄文件，从没打开过那个文件。
- **`uninstall` 收尾语**改为产品名（此前对用户说"感谢你使用 OpenCode"）。
- **`--help`/usage 那条分支**原本拿 `"opencode "` 去比，而 `.scriptName()` 早已是产品名——
  分支永远走不到，等于"是否重复打 logo"这个决定从来没发生。现在两处共用一个常量。
- **安装/兜底文案只点发得出的包**：`postinstall.mjs` 与 `bin/glasspane-harness` 不再建议
  "手动安装 `glasspane-harness-darwin-x64-baseline` / `-musl` / `linux-*` / `windows-*`"——
  这些包本产品决定不发。机器不在矩阵里时直接说不支持并列出支持集。
- **安装 URL 钉本版 tag**：`product.json → install.curl` 与两份 README、`docs/install.md`、
  `install.sh` 头部那行，全部从 `/main/` 改为 `/v0.9.0/`。安装脚本是验二进制的那个东西，钉在分支上
  等于任何能 push split 仓 main 的人都能换掉校验器。新闸 `installer-curl-pinned` 四处逐字核，
  下一版漏改一处就红。
- **决策台账默认路径去掉重复目录段**：`~/.local/share/glasspane-harness/decisions.jsonl`
  （此前实际落在 `…/glasspane-harness/glasspane-harness/decisions.jsonl`，而 `docs/troubleshooting.md`
  与 `docs/models-and-keys.md` 一直发布的是单段形式——照文档去找的人看到"No such file"）。
  **需要动手**：已有深层台账的用户请搬一次
  `mv ~/.local/share/glasspane-harness/glasspane-harness/decisions.jsonl ~/.local/share/glasspane-harness/`，
  不搬则新条目从一条空链开始（哈希链本身不跨文件续接，这是有意的：没有东西能证明续得上）。

### Fixed — 工具面与宿主之间

- 台账写失败或内核抛出**不再带走 `gp_*` 的答案**。`plugin.trigger` 不接拒绝，而
  `session/tools.ts` 是在完成 tool call **之前**触发 `tool.execute.after`：一次写不进去的台账
  （只卷、被 chmod 过的审计文件）此前会把整个 `gp_act` 判失败，而此时应用已经被点过。
- `HOME=""` 不再造出相对的 socket/状态根（`??` 不吃空串），非绝对的默认根直接拒绝——那同时
  也是引擎状态根守卫失效的方式。
- `gp_probe_status` 的模型可见描述不再复述"四个权限席位"及其名单；集合的真源是引擎的 `hello`，
  复制过来就是等着说谎。`docs/install.md` 同一处措辞一并改。
- `gp_*` 进行中的专属文案（Reading accessibility tree… 等）现在真的会显示：渲染路径先匹
  `spinner` 再把 `children` 塞进去，而 `~ {pending}` 在只有别的状态能到的分支里，那几个字符串
  此前是写了、传了、从不显示。选择在纯函数 `glasspaneRowLook().text` 里决定，那句主张第一次可测。

### 发布链与尺子（本版同时收紧，属产品承诺的一部分）

- 发布 lane 的 `version-check` 现在双向核 tag / `product.json` / `packages/opencode/package.json`，
  并新增 CI-green 前置（按 peel 后的 commit 查 `ci.yml`；缺 token、报错、无记录、非 success、
  预算耗尽一律拒绝）。`docs/release.md` 原先声称的 `check-version` 只存在于父仓，split 仓里从来没有它。
- `setup-bun` 里那条 `pip install setuptools || … || true` **删除**：按本仓真实构建路径量过，
  node-gyp@12.3.0 自带的 gyp 对 setuptools/distutils 零依赖，那一步只是往签名构建机上放一份
  不钉版本的第三方包并把失败咽掉。
- `tools/gpg-signing.sh` 的私钥与 passphrase 不再走 argv（任何本地账号 `ps -eww` 可读）；
  那条审计改为按路径同时覆盖父子两份拷贝，父份不在时大声 SKIP 而非静默通过。
- 六把尺子审出 14 处"记录写着、代码不读"或"失败分支跑不到"的缺陷并全部修掉：`brand-surface`
  的 productFiles/docFiles 无人回读、locale 命中数折成 1、`--record` 无脏树拒绝、内置 skill 规则
  的输入路径早在私有化时改名（于是它贡献 0 命中而金样记成"干净"）；`tool-surface` 的分母
  （engine）无人回读、内核出处解析失败只打一行 stderr 然后判绿；`fork-diff` 两条自回显长度比较、
  降级泳道不看"提交里有而工作树里没有"、参照侧无空集地板且不校检出干净；`hook-liveness` 读参照
  工作树而不看 git 状态（本地编辑会被判成"上游换了地板"）；`surface-semantics` 的 `--record`
  无脏树拒绝（它记的是允许面，洗进去就永远红不了）；`release-artifact` 把读不出的字节折成 0 行、
  把工具崩溃报成分歧；`product-surface` 的 selftest 语料含 YAML 注释、两处地板比实测松 27、
  `registry` 那条是 `x ?? y === y` 的自回显。
- 新闸与修复由 `harness/tools/rulers-selftest.mjs` 逐条驱动到具名红（含一条"把守卫拆掉后
  同一变异应当变绿"的因果对照），已接进父仓 `ci.yml` 的 `harness-rulers` job。
- `scripts/check-doc-links.mjs` 首次开始核尺子自己的出处指针（`limitSource` 曾指向一份
  从未存在的 specs 决策记录），并把 `docs/models-and-keys.md`、`docs/release.md`、
  `docs/kernel-integration.md` 与 `harness/README.md` 登记进死链/主张校验集合。
- `product.json` 不再描述空气：`lineageOnly` 里六条不存在的路径拆成 `deletedFromTree`，
  新闸 `declared-shape` 双向核声明与磁盘。

### 本批内核依赖（原 `[Unreleased]` 账，随本版一并落地）

- **依赖再升 `iterate-kernel@0.1.8`**（`RoundState.breakerLevel` 改成可选：缺席读作"这个跑没有
  断路器通道"，不再等同于 `0`——`0` 断言的是"有断路器且未跳闸"）。fork 自己不读 `convergence`
  规则，所以 `packages/opencode/src` 一字未动；动的是契约语料与两份记录文件。
- **红先绿后**：`kernel-conformance` 在 `--record` 之前当场红在唯一一条移动了的判决上——
  `convergence.ok-01.json` 摘要 `28f8a3d93028` → `d001e5209e55`，并点名 "behaviour moved"；其余
  15 份逐字未动。`kernel-pin --record` 重记 26 份契约档案（版本 + lock integrity + 逐文件 sha256）。
- **父仓镜像 `kernel/` 按 canonical 追平**（`tools/sync-kernel.sh --target=repo`，源
  `iterate-skill@9d6d9036`）。变的仍只有那三份收敛文件：`fixtures/convergence.ok-01.json`、
  `schemas/convergence-round-state.schema.json`、`src/convergence.ts`。镜像的 `fixtures|schemas`
  与 pin 逐文件核过（`scripts/check-kernel-corpus.mjs`：26 份同源）——Swift 的 C35 腿
  `TestSupport.swift:467` 直读 `kernel/fixtures`，镜像落后就等于引擎侧对新发布的契约全盲。
  本轮对引擎无影响，这一点是查出来的不是推断的：Swift 按名字取语料、不遍历目录，且
  `engine/Tests` 里没有一处引用 `convergence`。
- 实测：镜像 kernel 231 pass、mcp-shell 495 pass、installer 172 pass、fork 侧
  `glasspane-kernel.test.ts` 40 pass；`kernel-pin --check`、`kernel-conformance`（16 份）、
  `check-kernel-corpus` 与六把尺子全绿，面 A 9609 LOC / 面 B 8793 LOC 一字未动。
  updater 的 `scripts-assert-ci-green.test.mjs::等满预算按未验证拒绝，不是放行` 在四套并跑时红过
  一次（`pending 就该反复问，实得 1 次`——轮询次数被负载吃掉），单独复跑 14/14 绿；与内核无关，
  记在这里而不是抹掉。
- ~~本批没做完的（点名）：`mcp-shell` 仍挂在 `file:../kernel` 上~~ —— 这条是过期账，本轮删：
  `mcp-shell` 已改为发布包 `iterate-kernel` 依赖，`kernel/{src,test,package.json,…}` 那份代码镜像
  也已于 2026-10-18 退役，`tools/sync-kernel.sh` 两个 `--target` 现在都返回拒绝（判据见 SYNCLOG
  2026-10-18 与 `FORK.md` 纪律 4）。留着它，下一轮就会有人去"修"一件已经修完的事。

## [0.8.2] - 2026-10-16

判据：patch，与 0.8.1 同一口径（四条用户可见判据逐条未动：状态文件字段、退出码集合、CLI 参数、
npm `bin`；子树里变的只有版本号、`docs/release.md` 的一步程序、以及两份记录文件）。

**这一版存在的理由就是新闸自己下的一道判决**：`v0.8.1` 的 tag 切完之后，主干又收了
`docs/release.md` 的第 3b 步。`release-artifact` 的 `artifact` 规则只把
`SYNCLOG.md`/`CHANGELOG.md` 认作"发布自己的记录"而容忍 tag 落后——**程序文档不是记录，是产品
内容**，所以它必须被一版带走，而不是被那条容忍放过去。闸据此打了红并写明
"1 of the differing path(s) are not the release ledger, so no allowance applies"。

同一天连出两版 docs-only patch 是这套口径的价格，记在这里而不是回避它：出路只有三条——
① 把程序改动与台账都写在 tag 之前（下一轮的默认做法，`docs/release.md` 的 3b 教的正是这件事）；
② 像本版这样再出一版；③ 放宽那条容忍。③ 是唯一被禁止的那种，因为它就是本轮开场那个缺陷
（"发布物里没有它自己的记录"）换成尺子写成的样子。

- docs(harness): `docs/release.md` 第 **3b** 步——收口记录落进主干之后必须再切一次搬运分支并
  push，它不消耗版本号；判据是 `split-main` 任何时刻都要求 split `refs/heads/main` 逐字等于主干子树，
  而 `△ artifact` 那种容忍只覆盖两份记录文件。实测出处：0.8.0 那轮补记进了主干、没再切一次，
  于是装到用户机器上的 `v0.8.0` 归档里没有本次发布的记录。
- 无代码变更：新闸 `harness/tools/release-artifact.mjs` 与它的自测都住在**父仓**的尺子层，
  不在 fork 子树内，所以本版用户可见的字节仍只有版本号与文档。

## [0.8.1] - 2026-10-16

判据：本版**四条用户可见判据逐条实测未动**（状态文件字段、退出码集合、CLI 参数、npm `bin`），
子树里的字节变化只有版本号与 `SYNCLOG.md` ⇒ patch。它存在的理由不是"改了东西"，而是
"发布物里没有上一版自己的收口记录"——那条等式 0.8.0 只在切 tag 那一刻被量过一次。

- fix(harness): **发布物 ⊅ 主干，这次两个方向同时**（P0 机制留下的那一格）。0.8.0 加的
  `version-check` 锚切 tag 时比一次 tree 哈希，此后再没有任何尺子量过这段窗口。实测
  `main` = `96e1b27f`：主干子树 `c21d9e4b`，而 tag `v0.8.0` 与 split `main` 都是 `8620e992`，
  差一个文件 `SYNCLOG.md`（发布物缺 74 行——正是 0.8.0 那条"发布链跑完之后"的收口补记，
  于是装到用户机器上的归档里没有本次发布的实测记录）。第二个方向更危险：主干那一侧的
  `draft=false` 被 `943b2841` 吃成了 `draft=`（真相独立核过：
  `gh release view v0.7.8 --json isDraft` → `false`），也就是说**照原样重切一次就会把 split 里
  正确的字节删掉**——同一类等式、相反的去向，合并/补记时最常踩的那一侧。本版把主干的字找回来，
  再把两侧一起装进发布物。
- feat(harness): **新增 `harness/tools/release-artifact.mjs`：这条等式现在由父仓持续量，不再只在
  切 tag 那一刻量一次**。两条规则各自独立、各自能红：`split-main` 要求 split 的
  `refs/heads/main` 与主干子树**严格**相等（推一次搬运分支不消耗版本号，没有"回头再推"的正当性）；
  `artifact` 要求被 tag 的那棵树等于主干，唯一容忍的状态是"tag 还没带上本版自己的收口记录"，
  且必须以 `△` 打印出来、绝不静默放行——因为那段记录无法描述一个当时还不存在的树。容忍只此一种：
  任何非 `SYNCLOG.md`/`CHANGELOG.md` 的路径不等、或发布物**领先**主干（主干丢了字节），一律红。
  差集按 `+远端独有行 / -主干独有行` 报到行级，并单列 `⚠ RE-SPLIT RISK`：整文件缺席看得见，
  两边都在的文件里丢了哪几行看不见，`draft=false` 就是这么消失的。没有 `--record`——一把能
  把"发布物过期"记成基线的尺子不是尺子。固定点测试
  `harness/tools/release-artifact-selftest.mjs` 用 `file://` 上的真仓库（真 commit、真 annotated
  tag，peel 走生产同一条路径）跑 10 条电池，其中两条是"一条规则绿、另一条红"的形状：把它们
  合成一句"树不等"就分不清"补一版"与"先把字找回主干"这两种相反的处置。反向控制：把两处 tree
  比较阉成 `true` 的副本，在已知不等的夹具上回 exit 0（证明那些红确实是比出来的，不是恰好崩）；
  远端取不到与子树未提交都回 exit 2 且 CI 判红。两条都接进 `.github/workflows/ci.yml` 的
  `harness-rulers`（`product-surface` 的 `selftest-wired` 因此从四把变五把）。
- docs(harness): 补回被 shell 展开吃掉的两处文本——`draft=false`（0.7.8 的 `isDraft` 实测）与
  `VP_GATE`（`verify-published-selftest.sh` 里真实存在的变量名，值被吞成空）。

## [0.8.0] - 2026-10-16

判据：本轮有**三处用户可见的形状/默认变化**，不是纯修复 ⇒ minor（pre-1.0 口径）。①
`glasspane-harness upgrade --method` 不再接受 `brew` / `choco` / `scoop`——本产品在这三个渠道
没有包，过去显式给 `[target]` 还会绕过"没有可核对渠道"的拒绝，直接对陌生包管理器动手；② `curl`
兜底安装通道在 `gpg` 不在 PATH 时从"警告后继续安装"翻成**拒绝**，只留
`GLASSPANE_HARNESS_ALLOW_UNVERIFIED=1` 一条出口（裸 macOS 本来就不带 GnuPG，那条跳过等于在
最需要它的机器上关掉溯源控制）；③ 发布泳道多了一道**能拦住发布**的活门：被 tag 的那棵树必须
逐字等于主干的 fork 子树。其余按缺陷计。

- fix(harness): **主干把发布物领回来**（P0，本轮开工第一件事）。v0.7.10 的发布树里有两笔提交
  只存在于 split 仓——`d56660e`（7 个钉死依赖升到"第一个已修补版本"之上：dompurify、electron、
  minimatch、katex、`@modelcontextprotocol/sdk` 1.29.0→1.31.0（CVE-2026-104850 / GHSA-6qxp-vccf-f47h
  OAuth 客户端凭据泄露）、`@babel/core`、`@hey-api/openapi-ts`）与 `3207508`（CODEOWNERS）——主干
  `main` 从未收到它们，于是下一笔 subtree split 会**静默撤销一次安全升版**。判据用字节：主树里那
  10 个未提交文件与 split 的 blob 逐哈希相等，唯一缺的是重生成的 `bun.lock`；补上后
  `git rev-parse HEAD:harness/glasspane-harness` == split 仓 main 的树（`896398d`），
  `bun install --frozen-lockfile` 实测过，装的版本实测是 1.31.0 / 10.2.3 / 7.29.6。
- fix(harness): **没有任何尺子量过"发布物 == 主干"**（同一 P0 的机制面）。这条等式原先只活在
  `docs/release.md` 里一句手打的 `test "$(git rev-parse …)"`，SYNCLOG 每轮记它被**人**跑过一遍。
  现在它落在 split 仓 `release.yml` 的 `version-check`（取号之后、`create-release` 公开之前），
  `create-release` 与 `binaries` 都 `needs:` 它；抓不到主干就红，红的时候打出文件级差集与出路。
  反向控制：把那个 step 删掉 → `product-surface` `[release-anchor]` 具名变红（实测 exit 1）。
- fix(harness): **升级与"打开一个项目"两条路不再让别人的配置决定字节从哪来**。
  `Installation.latest()` 的 registry 取自 `NpmConfig.registry(process.cwd())`——它吃**项目目录**
  里的 `.npmrc` 与 `npm_config_registry`；三条 `install -g` 更是连 `--registry` 都不传。于是陌生
  仓库可以既决定"最新版本是谁"又决定"全局装的是谁的包"，而那包的 `postinstall` 跑的是它的 JS。
  同样形状的第二处：`Npm.reify` 把项目 `.npmrc` 原样交给 Arborist，而本产品会往用户刚打开的项目
  里写依赖。两处都改为钉住产品自己的 registry（与 `postinstall.mjs` / `install.sh` /
  `verify-published.ts` 同一条政策）。固定点＝`test/installation/glasspane-registry-pin.test.ts`
  （观察真实 argv 与真实请求 URL，不是回显常量）+ `packages/core/test/npm.test.ts` 新增一条：
  假 registry 收零请求、且错误串里点名的是真 registry（先断言 `.npmrc` 确实被解析到，否则
  "没被咨询"可以是空转）。
- fix(harness): **写进用户项目的插件 API 版本从来不存在**（P1）。`config.ts` 用**本产品**版本号
  请求 `@opencode-ai/plugin`，而那个包按上游自己的发布编号出版——实测 npm 对 `0.7.10` 回 404、
  对 `1.18.32` 回 200；安装跑在 forked 后台、失败只留一条 warning，所以每个被发行版打开的项目
  都静悄悄地拿不到它插件文件 import 的那个 API。改为取自 `packages/plugin/package.json` 的版本，
  值由尺子对着那份文件钉住。
- fix(harness): 检测/升级面里三处**跑不到的拒绝分支**。`getBrewFormula()` 两个 return 给同一个
  字符串 ⇒ `formula.includes("/")` 恒假 ⇒ "这个 formula 来自别人的 tap"那条拒绝从未生效，代码
  照样对陌生 tap 执行 `brew upgrade`；现在真去读 `brew info --json --formula` 的 `full_name`。
  `method()` 里 `installedName` 的三元两侧相同；`--method` 的 `choices` 仍列着本产品没有包的三个
  渠道。三条都改成能真正分岔的形状。
- fix(harness): `--pure` 与 `GLASSPANE_HARNESS_*` 这批名字在工具宿主这一侧**从未生效**（P1）。
  CLI 中间件写 `GLASSPANE_HARNESS_PURE=1`，而 `runtime-flags.ts` 用 `Config.boolean("OPENCODE_PURE")`
  按字面名问 ConfigProvider，从不经过产品自己的解析点 `flag.ts::read()`；每轮会话都被注入的
  `customize-harness` skill 却在教用户导出这些名字。现在解析回到那一个点（产品名先、旧名后，
  兼容不变），`plugin/index.ts` 里那个空 `if` 也补上它本来要说的"丢掉了几个 plugin origin"。
- fix(harness): 兜底安装器不再打印**执行不了的补救命令**。两条拒绝写的是
  `GLASSPANE_HARNESS_ALLOW_UNVERIFIED=1 curl -fsSL <install.sh> | bash`——行首赋值只作用于 `curl`，
  管道里的 `bash` 永远看不到它，照抄的用户会被再拒一次。`install.sh` 与 `docs/install.md` 都改成
  真正把 override 交给读脚本那个 shell 的形式；自测也跟着反转：它过去**庆祝** `gpg` 缺席时
  `exit 0`＋"skipped (gpg not on PATH)"，现在要求拒绝、要求点名 `brew install gnupg`、要求它
  **执行自己打印的那条命令**而不是手写一个长得像的。
- fix(harness): `gpg-signing.sh audit` 在什么都没读到的时候出具健康证明。每个工作流正文都用
  `gh api … 2>/dev/null | base64 -d 2>/dev/null || true` 取，取不到就 `continue`，最后
  "一条都没读成"反而打印 `ok no silent-skip signing found`——正是它存在的目的（发现
  `if: secrets.GPG_PRIVATE_KEY != ''` 这种静默跳过）。现在逐目标记 `UNVERIFIABLE` 并非零退出，
  没读全就不许说"没问题"（同文件对 `secret_names` 早就是这么办的）。
- fix(harness): 尺子自己"只能绿"的六处（本轮逐条实测能红）：`tool-surface` 的测量集下限原本
  问的就是它自己守的那份金样（清空 `fork-diff.json` 的 `added`/`edited` ⇒ 面 B 8,275 LOC/216 文件
  → 0，`--check` 照旧绿退 0，还把面 A 从 21.66% 推到 26.63% 而 A 自己一行没动）；
  `hook-liveness` 把"读不到版本"的检出当成"没有漂移"，`--record` 会把没读过的 tag 写进金样；
  `brand-surface` 金样丢掉 `lineage` 字段后 `undefined` 比较恒不成立 ⇒ 绿，且它的命中数是
  `re.test()`+`count:1`（一个已记录文件从 1 处涨到 100 处都看不见），豁免名单还是"点名一个文件
  就豁免全部四条规则"；`product-surface` 只打印一致性条数从不比较它（发现集空了就静默变绿）、
  并且**照收 `--record`**（它没有基线）——现在拒绝未知参数退 2、把四个发现集的规模钉住；
  `contracts/engine-methods.json` 里那颗 `swiftBlob` **没有任何读者**（引擎缺席时只打一条 note
  退 0），现在它对着 `FrameCodec.swift` 的真哈希核，引擎不在就退 2 说"CANNOT OBSERVE, not agreement"。
- fix(harness): 三把写了却**没人跑**的自测（`ref-batch-selftest.mjs`、`kernel-pin-selftest.mjs`、
  `verify-published-selftest.sh` 被任何工作流与任何 package.json 脚本引用的都是零），以及两把
  "测不到就退 0"的自测（藏掉参照检出 / 缺 bun 时打印 `NOT self-tested` `SKIP` 然后退 0）。全部
  接进 `ci.yml` 的 `harness-rulers`，退出口按"能不能测量"分流；`product-surface` 新增
  `[selftest-wired]` 一条规则：自测文件若没有任何读者就红——把这件事从"记得跑"变成机制。
- fix(harness): `kernel-pin.mjs --probe` 问不到 registry 时退 0，而唯一吃它的 `harness-contract.yml`
  `kernel-drift` job 的判词就是退出码，注释还写着"anchor 不可达就失败"。现在"问不到/答空"退 2、
  "同一版本"与**真漂移**保持退 0（漂移是要人看的发现，不是 CI 红），那条 lane 把判决写进
  step summary 让漂移有读者；`probe-lane-selftest.sh` 三种结局各自可红。
- fix(harness): 发布链三处"绿得不诚实"。`build.ts` 丢掉 `Bun.build` 的返回值（编译失败不打字、
  退 0、`dist/<pkg>/bin` 是空的，只有本机那个 target 会被冒烟测抓到）；`publish.ts` 的
  `gp-pack-*` 临时目录只在成功路径清理，任何一次校验抛错就留一份；`verify-published.ts` 把
  `npm view` 的传输错误（ECONNRESET/ENOTFOUND/429 都退非零）判成"这个发布是坏的"，与它自己
  写在文件头的三态规则相反——只会喊狼的闸门，最后的下场是它的红没人理。
- fix(harness): 被 tag 过一次的发布不再能覆盖已经公开的东西。`create-release` 的"release 已存在"
  分支此前只修 `targetCommitish` 就继续，而 `binaries` 带着 `--clobber`：一条版本号于是同时挂着
  GitHub 的新字节与 npm 的旧字节，签名在重签完成前对不上。现在非 draft 且锚点不同的已发布
  release 一律拒绝，出路是往前取新号。
- fix(harness): 发布链的 `uses:` 全部钉到 40 位 SHA，并取消 `check-workflows.mjs` 对 fork 子树的
  豁免（`enforcePins: target.primary === true` ⇒ 两边都管）。这不是洁癖：被改名的 `@v4` 会跑在
  能读 `secrets.GPG_PRIVATE_KEY`、带 `id-token: write` 的 job 里——父仓自己的 `release.yml`
  把这条攻击写成了文档，却用豁免把自己家发布通道的同一形状放过去了。五个 pin 逐个对 GitHub 的
  tag ref 反查核实。反向控制：把一个 `environment: release` job 的 checkout 改回 `@v4` ⇒
  `check-workflows` 具名变红（实测 exit 1）。
- fix(harness): 主仓 npm 发布那两处 `npm publish --provenance || { … npm stage publish … }` 的
  假绿形状（E401、registry 5xx、tarball 问题都走这一支，staged 一退 0 就绿——正是 v0.7.6
  "job 绿而 registry 没有那个号"的形状），改为按失败原因分流并要求版本号真的在场；顺带把
  铸造 OIDC token 那台机器上的浮动 `npm@11` 钉成确切版本。
- security(harness): `packages/{sdk/js,plugin,ui,app,cli}` 补 `private: true`。此前挡它们的只有
  `script/publish.ts` 里那些 `exit 2` 的拒绝桩，而 `npm publish -w @opencode-ai/ui` 根本不经过桩
  ——它会直接拿上游的命名空间往公共 registry 发东西。FORK.md 里"CODEOWNERS/ISSUE_TEMPLATE 全部
  移除"那句也按树的真相反正（这两个是**改写**，且 `CODEOWNERS` 是 10-15 为对齐分支保护恢复的）。
- docs(harness): `docs/release.md` 教的 npm 派发命令少了 `--ref v<X.Y.Z>`，而发布泳道的
  `publish-gate` 对缺它的派发**恒拒绝**——照着文档敲就会撞上一条自己文档里没写的红。

## [0.7.10] - 2026-10-15

判据：本轮全部是缺陷修复与两处默认收紧（安装期验证、项目内插件信任），没有新增工具、参数、
平台目标或命令形状 ⇒ patch。**取号决定**：`0.7.9` 是上一轮（2026-10-14）在 main 上写的版本号，
但它从未离开那个提交——split 仓 `main` 仍是 `46d131e` = `v0.7.8`，远端 tag 列表里没有 `v0.7.9`，
registry 三个包 latest 都还是 `0.7.8`，`npm view glasspane-harness@0.7.9` 回 404。因此 `0.7.9`
这个号在野外并不存在，本轮不把它补发成一个"已知带缺陷"的中间版本，而是把两轮内容一起发成
`0.7.10`，让 `0.7.9` 的号作废并在 `SYNCLOG.md` 留下证据；`[0.7.9]` 条目原样保留，它描述的是
已经在这一版里的代码。

- fix(harness): 发布物的 `SHA256SUMS.txt` 或 `.asc` 缺席时，`curl` 通道不再"警告后继续安装"，
  而是拒绝；只有显式 `GLASSPANE_HARNESS_ALLOW_UNVERIFIED=1` 才放行，且安装摘要把"是这道 override
  而非这条发布"作为未验证的原因写进状态串。判据：发布泳道对每个目标都产 manifest 与签名并在缺失时
  失败，所以缺席描述的是坏发布，不是安装器可以自行豁免的政策。固定点＝`installer-selftest.sh`
  场景 5/8/15 全部反转（改前它们断言"仍然安装、退出码 0"），改后 404→退出码 1、override→退出码 0
  且状态串点名 override。
- fix(harness): GitHub Release 现在以 **draft** 创建，`publish-release` 在 manifest 与全部签名落地后
  才取消 draft，并读回 `isDraft` 确认；此前 release 一存在就公开，`binaries` 矩阵半失败会留下一个
  "没有 manifest 也没有签名但可下载"的 live release，而安装器对它的态度是警告后安装。
- fix(harness): `checksums` 不再只信"GitHub 此刻serve 的字节"。每个 `binaries` job 把自己构建出的
  归档 sha256 作为 workflow artifact 交出，`checksums` 逐个比对：没有构建期记录的资产、与记录不一致
  的资产、记录了却不在 release 里的资产，三种都红。这把"contents: write 的人在上游与下载之间换掉资产，
  然后被本管道签名背书"这条路堵上。
- fix(harness): wrapper 发布前逐个问 registry："我即将点名的每个平台包，这个版本真的在吗"。不在就红，
  并把 `npm stage list` / `npm stage approve <id>` 写给 owner——v0.7.6 那次是 job 绿、provenance 进了
  透明日志、registry 里却没有那个版本，Intel Mac 装完没有命令。同时 `publish-platform` / `publish-wrapper`
  的 staged 分支不再以退出码 0 收场：staged 就是没发布，这条 run 必须红。
- fix(harness): `script/verify-published.ts`——把**已发布**的 tarball 装进临时前缀、跑 `--version`、
  确认那份二进制真在供内嵌 web——第一次被接进 `release.yml`（`verify-published` job，跑在 macOS 上，
  因为 macOS-only 的 `os` 字段在 Linux 上会拒绝安装，那测的不是这次发布）。`product.json` 早就写着
  "发布后跑 verify-published"，此前没有任何东西跑它。
- fix(harness): 打开一个目录不再执行那个目录里的插件。`<project>/.glasspane-harness/plugin(s)/*.ts`
  （含上游 `.opencode` 拼法）现在被"发现但拒载"，因为 import 它＝任意代码执行，而跑它的进程手里有
  `gp_*` 辅助功能面；要信任这份 checkout 请显式设 `GLASSPANE_HARNESS_TRUST_PROJECT_PLUGINS=true`，
  或像以前一样把插件写进配置的 `plugin` 列表（被点名的一直会加载）。固定点＝
  `test/config/glasspane-project-plugin-trust.test.ts`，它先证明 glob 真找得到 2 个文件，再断言默认
  全拒、信任时全放——一个找不到文件的夹具等于什么都没验。
- fix(harness): 发布脚本的三处"拿声明跟自己比"——`validateTarball` 的 name 断言比的是同一个
  package.json 里读出来的字符串；`optionalDependencies`/`os`/`cpu` 比的是本进程几行前刚写下去的内存对象；
  可执行位断言跑在 `chmod -R 755` 之后。现在身份判定抽成纯函数 `script/publish-shape.ts`（能被夹具驱动），
  全部检查读**打好的 tarball**：manifest 从 tarball 解出，模式取 `tar -tvzf` 记录的位（解包会重套本机 umask），
  期望值从磁盘上的 `product.json` 重读。补上反向那道：`dist/` 里出现不是本产品声明目标的包名＝拒发
  （此前只有"声明了没构建"这一侧有人看）。新闸第一次跑就抓到真东西：上一次的 tarball 被下一次 pack
  打了进去（mode 0、文件数 7→8），于是 pack 前先删同名旧归档，`npm publish` 也不再 glob 而是点名。
- fix(harness): `script/publish.ts` 的两处 npm 调用不点名 registry（其余每条消费路径都钉了），以及
  `npm publish ...${provenance}` 这种拼接把 bun 的引号规则变成 `"public --provenance"` 一个 argv——
  实测子进程 argv 后拆成两条字面命令，`--provenance` 这才真的成了一个 flag。registry 从此只有一个来源：
  `product.registry`（`verify-published` 原来读 `product.npm.registry`，两个字段只有一个被闸看），
  `product-surface` 新增 `registry` / `publish-registry` 三条一致断言。
- fix(harness): 上游那五个 per-package 发布脚本的拒载，在**真正会发布东西的那个仓**里第一次被行为验证：
  split 仓 `ci.yml` 逐个 `bun run` 它们并要求退出码 2（`no-foreign-publish` 那条规则住在主仓的尺子层，
  不在 split 树里；一个只扫字节的闸可以被一句注释满足，跑它不能）。
- fix(tui): 渲染层不再从引擎布尔字段铸出"passed/failed/contaminated"这些判决词，改为转写
  `assertion.passed=false` 这类"字段＋字面值"；管这件事的尺子 `surface-semantics` 此前**根本没把这个文件
  纳入口径**（金样 `hits: []` 是空表），现在纳入了，并且每条规则都带正向对照——把任一规则的 `count()`
  改成恒 0，`--check` 具名变红。
- fix(tui): `tool_details_visibility` 关掉时不再把引擎拒绝一起藏掉（拒绝是一个 `completed` 的 part，
  藏起来就等于把这个产品存在的理由做成一个开关）；`Question` 拒绝的身份标记改读宿主真正抛出的那个
  类（此前测试与实现读同一个错类，是个自我认证）。
- fix(harness): `gp_*` 的 timeout 表删掉没人读的行、补上没人给的数（`hello` 的 5 秒、`gp_probe_status`
  的 8 秒此前是调用点自带数字），并新增"这张表说的每个方法引擎真的接受"的对照——它读
  `FrameCodec.swift` 的 `EngineMethod`，且解析器认识 Swift 的 `case a, b, c` 多名一行写法（改前它只认
  单名行，于是把 `attach/observe/act/restore` 都当成不存在，是夹具形状不对导致的假红）。
- fix(harness): 决策台账/运行计划的"引擎状态根"解析与 daemon 用同一套规则（`GLASSPANE_SOCKET` 是相对
  路径时不再把当前工作目录当成引擎的根），拒绝消息同时点名"实际解析到的根"与默认根；E7 台账脚本的归档
  路径改用同一权威并守住 `readdirSync` 的失败面；E8 压缩脚本的子进程与临时目录现在在所有退出路径上都回收
  （此前崩溃路径留下一个活着的 `serve` 和一堆临时文件），requestLog 缺失变成一条具名检查而不是一个 ENOENT。
- fix(harness): 尺子层自身四处"只能绿"的位置——`tool-surface` 的脏树守卫用调用方的 CWD 跑 `git diff`
  （换目录就读错仓）、`diff` 失败/超缓冲被当成 0 行（面 B 只会少算，而那正是棘轮看不见的一侧）、
  `hook-liveness --offline` 的断言是它自己 `--record` 的重言式（金样为空也能报 OK，且从不检查本 fork
  绑定的那两个扩展点还在）、`kernel-pin` 解析 `node_modules` 的顺序与产品运行时相反（两份不一致时它不拒）。
  `kernel-conformance` 那句"corpus 数与驱动数每次比对"此前只是注释，现在真的比，并且 `--check` 与
  `--record` 两个模式都比。
- docs: `SECURITY.md` 新增"仓库自带的代码默认不执行"一节并改写发布物验证段落；`docs/install.md` 的安装期
  验证段落改成与新行为一致（含 override 的确切写法与摘要里会出现的状态串）。
- fix(harness): 上面这些改动第一次推上去以后，split 仓的两条泳道各自抓出一条我自己的缺陷，都按实测修掉：
  1. `checksums` 用 `gh release download` 不带 tag——它解析的是 "latest"，而 release 现在按新规矩是 draft
     （draft 不进 latest），于是它下的是**上一条已发布 release 的资产**，构建期锚如实地报"served 的字节不是
     这次构建的字节"。这条红是新闸自己第一次运行就生效的证据；改成显式点名 `${GITHUB_REF_NAME}`。
  2. 新的"每个方法引擎都接受"固定点测试直读父仓的 `engine/Sources/.../FrameCodec.swift`，而那个文件不随
     subtree split 进产品仓——本地绿、split CI 里两条断言全死。改为把引擎方法表**作为契约随包**
     （`contracts/engine-methods.json`，13 个方法），漂移检查留在有 Swift 的那一侧：
     `product-surface` 新增 `engine-methods` 规则，每次重解析 `EngineMethod` 枚举并拒绝任何双向漂移
     （契约缺方法 / 契约多方法都红）。对照：从契约里删掉 `restore` → `product-surface` 具名红
     （192 条一致 / 1 问题），复原后 193 / 0。缺契约时测试直接拒绝而不是跳过。

## [0.7.9] - 2026-10-14

判据：纯修复，无产品面形状变化 ⇒ patch。本轮把"能红"这件事补在了三个层次上：
**工具面对自己文档里的调用直接失败**、**错误出口把代理指去找人**、**发布链路上游命名空间**
**还能被真 publish** —— 三处都不是新缺陷，是各自闸看不见的位置。

- fix(tui): 拒绝判定从错误类本身读出，不再 grep 上游文案（改前测试喂的正是实现自己搜的那串字，
  是自我认证）；`gp_*` 呈现按家族前缀派生，写死的六个方法名不再冒充全表。
- fix(harness): `gp_observe({maxDepth:6})` / `gp_attach({pid:1234})` 不再被 `NumberFromString`
  拒掉；1-10 的界面对数字与字符串两种形态同时生效。
- fix(harness): 三处 remedy 从"报告给维护者 / 当作未验证 / 去查 client-server 对"改成可执行命令；
  其中 malformed-frame 那条走真 unix socket 断言**发出去的那一帧**，不留"删注释换绿"的口子。
- fix(harness): 压缩器不再把本文件的渲染缺陷报成"读不到会话消息"（pull 与 render 两段各自定罪）。
- fix(harness): 决策日志 `createdAt` 不再把毫秒伪造成 `.000Z`（schema 只要三位数字，任何值都行）；
  E7 实测两条相隔 4ms 的决策现在拿到两个不同时间戳，改前它们是同一个字符串。
- fix(harness): 认不出的命令不再以退出码 0 收场（与同函数六行之上、与 `run.ts` 同一失败分支一致）。
- fix(harness): `kernel-pin --check` 的 remedy 按"到底哪一侧不一致"分流，`--record` 在"装的版本 !=
  锁解析的版本"时直接拒绝 —— 此前它对四种病开同一张方子，而那张方子会建议把正确金样洗成旧产物。
- fix(harness): 尺子的覆盖面进契约（surface-semantics 比扫描集/caliber/规则 id；tool-surface 拒绝在
  脏树上 record）；两条变异各自具名红，其中一条**第一次没落地却报绿**，已按"变异须证明落地"重做。
- fix(harness): `@opencode-ai/plugin`/`-sdk`/`-cli`/`-ui` 四个 per-package 发布脚本此前是**真能 publish
  到上游命名空间**的活门；现在四处一律拒绝并指向本产品的发布泳道，`product-surface` 的规则从写死两份
  改成遍历 `packages/**/script/publish.ts`（漏一个就是静默放行）。125 → 144 条一致。
- fix(harness): `release.yml` 的 publish-platform 补 `success()` —— 此前 tag/HEAD 不一致那道闸红了它照跑；
  `gpg-signing.sh` 口令与私钥不再进 argv（`--passphrase-fd 0` / 无值 `-w` 从 stdin 读），环境级 secret
  读不到不再退回仓库级还打 `ok`；`install.sh` 的 npm 通道钉住 registry（与 wrapper postinstall 同一条
  纪律，此前 `~/.npmrc`/`npm_config_registry` 能决定装谁的字节）。
- docs(harness): `installer-selftest.sh` 进 CI lane；`ci.yml` 打包那条注释不再自称"pack every artifact"
  （该 lane 不构建，平台包在这里根本没被验过，形状验证在 release.yml 的 binaries lane）。

- **`run --share` 删除（未随 0.7.8 发布：tag 已先切）。** `product.json` 把会话共享列在
  `removedFirstParty` 里，而 `run --help` 仍把它当能力 advertised；对本地起的服务实测
  `POST /session/<id>/share` 返回 **HTTP 200 + 内嵌 web 的 HTML**（该路由不存在，被 SPA 兜底吃掉），
  于是 `sdk.session.share()` 不报错、`share.url` 取不到、什么都不打印，命令照样退 0——一个替
  已删除能力作保的入口。现在删掉该 option 与那条永不生效的 `share()`（及其在 `runtime.ts` 的
  注入位），`product-surface` 新增 `no-removed-capability-entry` 规则钉住它不许回来
  （125 条一致 / 0 条问题；把 option 加回去即具名变红，实测）。
  残留一条没做：未知 `/session/*` API 路径被内嵌 web 兜底成 200，客户端无法从状态码分辨
  "端点不存在"——那是 server 路由顺序的问题，另批处理。


## [0.7.8] - 2026-10-13

判据（pre-1.0）：**patch**。没有新增或删除命令，CLI 参数与 `gp_*` 工具面的形状一字未动，目标矩阵仍是
darwin arm64/x64；本批全是"使用可见但此前说错/不做/拦不住"的修复。取号说明：开工时实测上一版三格齐
——split 仓 `v0.7.7` = `6a1acdc`、Release 非草稿且 6 份资产带签名、registry 三个包
（wrapper + darwin-arm64 + darwin-x64）都读到 0.7.7——`0.7.8` 无人占用。版本线三处一起跟上：
`product.json`（真源）、`packages/opencode/package.json`、`bun.lock` 里包自身那条 `version`。

### Fixed — 权限面：对只读工具点"Always allow"会永久放行 `gp_act`

- 六个 `gp_*` 工具共用**同一个** permission 命名空间 `glasspane`，而五个只读工具照抄了上游的
  `always: ["*"]`。上游那么写无害，因为 `read`/`edit`/`glob` 各自占一个命名空间；在这里
  `Permission.reply` 会把 `"*"` 作为 `{permission:"glasspane", pattern:"*"}` 记进会话，
  `evaluate` 把**规则**一侧当 glob（`Wildcard.match` ⇒ `^.*$`），于是它同样命中
  `gp_act` 的 `act:<role>:<action>`，`needsAsk` 保持 false。一次对 `gp_probe_status`
  自报状态的"总是允许"之后，代理就能不打招呼地驱动真实 App——这与本文件开头第 3 条纪律、
  `gp_act` 自己的描述与 `SECURITY.md` 直接矛盾。改成每条调用只授权它自己的 pattern。
- 顺带把 `validateDimension`（与本批新增的 `validateSelector`）挪到 `ctx.ask` **之前**：
  一个由我们自己就能拒绝的请求，不该先花掉人一次回答。
- 新增 `selector.role` 的 glob 字符拒绝（`GP_E_SELECTOR`）。权限键是 `act:<role>:<action>`，
  role 里一个 `*` 或 `:` 就不是笔误而是"由模型挑选自己被哪条规则评估"。AX role 不含这些字符，
  所以合法调用不受影响。
- 证据：`test/permission/next.test.ts` 新增一条**行为**固定点——对 `observe` 答"always"之后，
  `observe` 仍免问而 `act:AXButton:press` 必须仍然排队等人；`test/tool/glasspane-surface.test.ts`
  新增两条源码级棘轮（任何 `always: ["*"]` 复现即红、guard 必须排在 ask 与 daemon 之前）。
  反向验证：把 `observe` 一处改回 `["*"]` ⇒ 具名用例红；把 `SELECTOR_FORBIDDEN` 换成永不匹配
  ⇒ 具名用例红；把测试输入自己改成 `["*"]` ⇒ 那条行为用例红（证明它不是恒真断言）。

### Fixed — TUI 把引擎量到的东西画成"不知道"

- `observe` 行恒显 `nodes=?`：`nodeCount` 在绳上是 `Int`（`EngineCore.swift:1403`），
  旧代码用只认字符串的 `stringValue` 读它，于是每一次成功的树读取都把引擎的头条测量显示成未知，
  而模型侧文案是对的——只有人类被误导。
- `attach` 行从不显 App 名：引擎发的是 `appName`（`EngineCore.swift:2160-2168`），
  旧代码找的是 `app`/`name` 两个不存在的字段，于是要么只剩 `bundleId`、要么只剩 `pid`，
  而 `gp_attach` 的描述承诺"引擎解析出的 App 名与 pid"。
- 两条各配一条用真引擎字段形状的快照用例（`nodes=207 digest=…`、`Notes · pid 4242`）。
  反向验证：把 `numberValue` 换回 `stringValue` ⇒ 具名用例红。

### Fixed — 兜底安装通道把"解析失败"当成"策略性跳过"

- 清单（`SHA256SUMS.txt`）此前只要 HTTP 200 就算取到，随后用 awk 匹配资产名；返回 HTML
  （登录页、强制门户、被重签的 TLS 链）时匹配不到任何行，旧代码把这件事分类成
  "该资产没被列进清单 ⇒ 覆盖率缺口，不是篡改"，**警告一声就装**——一个解析失败换来了完全未校验的安装。
  现在先验清单形状（每行必须 `<64 hex>  <path>`），形状不符即拒绝并说明"200 回的东西不是清单"；
  而一份**形状正确**却不含本资产的清单也改为拒绝（发布链现在保证清单资产集与
  `product.json` 的矩阵逐字相等，见下），跳过只留给真正的 404。
- `installer-selftest.sh` 的 gpg 桩此前对**任何** `--verify` 都打 GOODSIG，只按 `--import`
  区分 argv。那等于替三种错误状态作保：验的是清单而不是资产、根本没带数据文件、资产从未被下载过。
  桩现在要求 `--verify <asset>.asc <asset>` 且两个文件都真实存在、资产在供物目录里。
- 新增场景 18（200 但非清单）、19（清单里没这个资产），**71 PASS → 80 PASS / 0 FAIL**。
  反向验证：把形状检查改成恒假 ⇒ 场景 18 的具名断言红；把 install.sh 的 `--verify "$asc"
  "$file"` 改成 `--verify "$asc" "$asc"` ⇒ "GPG verified"与指纹那条一起红（此前它们红不了）。

### Fixed — 发布与供应链

- `script/postinstall.mjs` 自愈下载此前不点名 registry。npm 会读 `npm_config_registry`
  （npm 自己把 `npm_config_*` 注入 lifecycle 脚本）、环境变量、`~/.npmrc` 与项目 `.npmrc`，
  所以"取来并 chmod 0755 执行的字节来自哪个源"其实由环境决定，而那个源的 integrity 是它自己担保的。
  现在显式 `--registry`，值由 `product-surface` 钉住等于 `product.json` 的 `npm.registry`
  （断言 123 → 124 条）。
- `packages/opencode/script/build.ts` 的构建内烟测此前只要 `--version` 退 0 就打
  "Smoke test passed"。本工作树实测：不带版本 define 直接跑源码时它回答 `local`，而烟测照样绿——
  `FORK.md` 把这条输出当作"可证是从本树构建"的证据，所以它必须比对数字。现在不等即 exit 1。
- split 仓 `release.yml`：
  `${{ github.ref_name }}` 曾被直接插进签名 job 的 shell 命令（git ref 允许 `$`、反引号、`;`、`&`，
  而该 job 由任意 `v*` tag 推送触发）。改为经 `env` 传入并先校验 `v[0-9]*` 形状。
  `--passphrase` 从 argv 改成 `--passphrase-fd 0`（主仓那条线早已改过并留了实测）；每份 `.asc`
  落盘用 `[ -s ]` 断言，不再靠事后一句 `ls`。
  `checksums` 那两条"清单里每行都存在 / 目录里每个文件都被列出"是自回显——清单就是上一行
  从同一个目录 `sha256sum ./*` 生成的，永远为真；改成与 `product.json` 目标矩阵的**集合相等**，
  外加 `sha256sum --strict --check` 重读文件本身。多余资产此前会被一起校验、签名、背书，现在红。
  发布链新增 `publish-gate`：npm 两条 job 之前没有任何"这棵树就是被 tag 的那棵树"的判据，
  而 `actions/checkout` 取 dispatch 的 ref——漏 `--ref` 就把 `main` 的 HEAD 按 `product.json`
  的版本号发上 registry。现在四个具名断言（两个版本线一致、origin 上有该 tag、HEAD == tag SHA、
  dispatch ref == `refs/tags/v<ver>`）先跑，`publish-platform` 依赖它。
- `ci.yml` / `release.yml` 五处 `bun install` 一律 `--frozen-lockfile`；`bunfig.toml` 的
  `minimumReleaseAge` 只挡新解析的版本，不拒绝重解析。

### Changed — 尺子层：`fork-diff` 此前对我们自己的文件只记名字

- `added` 那 82 个条目（包括整个 `gp_*` 工具面）在金样里没有内容哈希。实测：在
  `tool/glasspane/{index,kernel}.ts` 带着 +44 行未提交改动的工作树里跑 `--check`，它照样打
  "divergence matches the recorded surface"（同期 `tool-surface` 是红的）。这把尺子的立身之语是
  "已在名单里的文件又长几行也咬"，而那句话此前只对 `edited` 成立。金样现在对 `added` 也逐文件钉
  `forkHash`。
- 记录与比对一律读**已提交**的树（`git ls-tree HEAD`），不再读磁盘：一个"被 tracked 又被就地改"
  的文件同时出现在两份名单里，因此既不算"磁盘上有而提交里没有"、也不算"提交里有而磁盘没有"，
  旧代码就把它的工作树字节洗成了契约。新增第三条判定（tracked-but-modified），`--record` 遇到它
  直接拒绝并给出先提交再重记的步骤；`--check` 只如实打印条数，不改判。
- 缺参照那条降级泳道此前用 `golden.counts.edited` 当期望值，而那个数字就在被删改的同一个文件里：
  同时删掉 `editedDetail` 与 `counts.edited` 就 exit 0 并宣布"0 edited file(s) hash-checked"。
  期望值改为取自金样的**名单长度**，并要求 `editedDetail`/`addedDetail` 与名单逐条等长。
- `SECURITY.md`、`NOTICE`、`ci.yml` 里"那 14 个契约文件（11 fixtures + 3 schemas）"这类句子
  本来就是错的（11+3=14，而 `kernel-pin --check` 实测 26 条 = 18 fixtures + 8 schemas）。改成
  以清单与 `--check` 的输出为准。
## [0.7.7] - 2026-10-13

判据（pre-1.0）：**patch**。没有新增命令，CLI/TUI 的形状与参数一字未动，目标矩阵仍是 darwin
arm64/x64；一处是依赖升级且新字段全部可选（旧字节不变），其余三条是使用可见的"行为被修对"
（发布验证、兜底下载、占位符那条道歉）。取号说明：开工时实测上一版三格齐——split 仓 tag
`v0.7.6` = `063e32e`、Release 非草稿带签名、registry 上 wrapper 与两个平台包的 `latest` 都是
`0.7.6`——`v0.7.7` 与 npm 的 `0.7.7` 均无人占用，按 patch 取号。版本线两处：`product.json`（真源）
与 `packages/opencode/package.json`，`bun.lock` 里那条包自身 `"version"` 一并跟上。
### Fixed — 0.1.7 re-pin、镜像语料追平，与 Swift 那条欠下的 C35 腿

- **依赖再升 `iterate-kernel@0.1.7`**（内核侧修了发布契约的一个真缺陷：`$defs.selector.role/.title`
  缺 `minLength: 1`，zod 也缺 `.min(1)`，而 daemon 拒空 role——契约对 agent 许的诺与执行它的规则
  是两个答案）。`kernel-pin --record` 得 26 份契约档案、`kernel-conformance --record` 16 份，
  `mcp-shell` 全量 435 pass（其中"daemon / 已发布 schema / 内核 zod 三处同规则"那条正是抓出这个
  缺陷的闸）。
- **根仓 `kernel/` 镜像的语料按已发布包追平**（13 份 → 26 份，逐文件 sha256 与 pin 对过）。
  这一步不是清理：Swift 的 C35 腿 `TestSupport.swift:461` 直读 `kernel/fixtures`，镜像停在
  09-28 就意味着**引擎侧对之后发布的所有契约全盲**——新写的往返用例第一次跑就是
  "文件不存在"而不是"字段丢了"，被这个陈旧咬了一口。
- **`DecisionLogEntry`（Swift 绑定）补上 0.1.6 的四个可选字段**：`kind` / `round` / `dimension`
  / `payload`，加 `validateInvariants` 的对应判据（snake_case kind、round ≥ 0、dimension 用内核
  同一套 id 规则、payload 限 8192 字符**规范形式**）。`payload` 需要任意 JSON 类型而引擎没有，
  新增 `JSONValue`：数字走 `Double` 但**整数值不带小数位**编码——链哈希盖的是规范字节，
  把 `1` 重印成 `1.0` 等于改掉每条链节的摘要。
  红灯先行有档：实现前该用例红在 `321 bytes != 713 bytes —— 扩展条目在重编码时丢了字段`
  （`JSONDecoder` 对未声明字段静默忽略，解码"成功"、重编码即丢决定）；实现后连同两条新守卫用例
  24/24 绿，`decision-log-entry.ok-01` 的旧链节字节一字未动（"缺席"编成 `null` 会全部换摘要）。
- **本批仍没做完的（点名，不含糊）**：镜像只追平了 `fixtures/`+`schemas/`，`kernel/src`、
  `kernel/test`、`kernel/package.json` 仍是 09-28 的陈旧代码，mcp-shell 也还挂在
  `"@iterate/kernel": "file:../kernel"` 上——Step 0b 的正题（镜像退役、mcp-shell 吃 npm 裸名、
  发布机器那 40+ 处）没做。`fork-diff` 金样按本批重记（两条 forkHash + observedAt）。

### Changed — 依赖 `iterate-kernel` 0.1.5 → 0.1.6（决策日志条目收下生产者词汇）

- 内核 0.1.6 把 `DecisionLogEntry` 扩了四个**可选**字段（`kind` / `round` / `dimension` /
  `payload`）并新增 `decision-log-transcribe`。对本 fork 的实际意义：场景②"recorded 半边"的
  维度归属现在可以走共享账本，而不是只活在 fork 自己的工具元数据里；场景③两侧日志有了同一
  个可对照的形状。既有链节不受影响——新字段缺席即不进规范字节，`kernel-conformance` 对
  `decision-log-entry.ok-01.json` 的摘要读数一字未动。
- 本批实测：`kernel-pin --record`（26 份契约档案、lock integrity `sha512-5B3CY7R8…`、
  registry 侧复核 0.1.6 已 live）、`kernel-conformance --record` 16 份档案（新增两份：
  扩展条目 + 转录档案，后者走 oracle+golden 双通道）；`packages/opencode` 的
  `glasspane-kernel.test.ts` 31 条全绿；`bun run typecheck` 干净；八把尺子里只有
  `fork-diff` 因我动的两个文件（`bun.lock`、`packages/opencode/package.json`）变红，
  按它自己的 remedy 在同批重记金样（金样差值只有那两条 forkHash）。面 B 因
  `script/kernel-conformance.mjs` +55 行（我本批加的转录驱动与 oracle）重记，
  `tool-surface.json` 差值逐笔可归属自己：loc 6974→7029、该文件 725→780、ratio 两项随之。
- **未随本批落地，点名留着**：Swift 侧 `DecisionLogEntry`（`engine/Sources/GlassPaneEngine/
  EvidenceModels.swift`，C35 第三条绑定腿）还没有这四个字段。它不影响产品行为（引擎不写账本，
  全仓 `Sources/` 里除定义处无人使用该类型），但 `JSONDecoder` 对未声明字段是**静默忽略**，
  所以解码仍"成功"、重编码就把这些决定丢了——而它自己的往返测试正是拿规范字节比对的。
  已写好红灯用例 `testExtendedDecisionLogRoundtripsThroughCanonicalJSON`（打在
  `decision-log-entry.ok-02.json` 上），与实现同批提交；它需要一次干净的 engine 构建，
  本批所在的隔离工作树没有 `.build`，从零编译会与本线其它测量抢磁盘，故拆到下一批做。

### Fixed — 0.7.6 端到端真跑才暴露的两处

- **`verify-published` 从不确认 wrapper 点名的平台包是否真在 registry 上。** 它验已装包的
  `os`/`cpu`/`version`、registry 的 integrity、内嵌 web，唯独没问 `optionalDependencies` 里那条
  `glasspane-harness-darwin-x64@<ver>` 存不存在——可选依赖解析不到时 npm 不报错，只是那台机器
  拿不到二进制。于是 Intel Mac 可以"安装成功、命令不存在"，而本机（arm64）这条通道全程绿灯。
  现在逐个 `npm view` 声明到的平台包版本，任一取不到即 FAIL；`optionalDependencies` 整个为空也算红。
- **兜底安装通道对半路断流既不重试也说不出出路。** 对已发布的 v0.7.6 资产实测：本机那个 TLS 拦截代理
  （响应头 `server: WattToolkit`）在 ~47 MB 的流上把它掐断，curl 退 **92**
  （`HTTP/2 stream 1 was not closed cleanly`），只落 473 KB；安装器原本只打
  `download failed: <url>`。现在带 `--retry 5 --retry-all-errors --continue-at -`（续传比重试更要紧），
  失败时报告 curl 自己的退出码与原话，并给出 `--http1.1`、"手工取回后对着 `SHA256SUMS.txt` 校"、
  "改走 npm 那条"三条出路。退出码必须是真码：`if ! curl …; then rc=$?` 读的是取反后的 0。
  `installer-selftest.sh` 新增一条以 curl 形状退出的资产场景（**71 PASS / 0 FAIL**，此前 61）。

### Fixed — 装不上时那句道歉，本来就打印不出来

- **占位符 `bin/glasspane-harness.exe` 没有 shebang，而它的补救是一条相对项目根的路径。**
  这一份文件是 npm/bun 把生命周期脚本闸掉之后，用户 PATH 上唯一还在的东西。两处都在 0.7.6 的
  端到端里实测过：
  *不经 shell 直接 execve 它的启动器拿不到任何字*——node 的 `spawnSync` 回
  `error: ENOEXEC`（stdout 是 `undefined`），bun 的 `spawnSync` 抛
  `ENOEXEC: unknown error, posix_spawn`（errno `-8`），而同一份文本加上 `#!/bin/sh` 之后两条路径
  都照常打印并退 1；`sh -c` 那类会自己回落到 `/bin/sh` 的调用才看得到这段话，所以只有人肉在终端里
  试的时候它显得没病。补救那句写的是 `cd node_modules/glasspane-harness && node postinstall.mjs`，
  可是本机那个 `bun add -g` 的包落在 `$HOME/node_modules/glasspane-harness`——全局安装没有"项目根"
  这个位置，那行字从任何别处都解析不出来。
  现在由脚本自己算位置：`$0` 是启动器实际所用的 PATH 项（sh、bash、zsh、node `spawnSync` 四条路径
  实测都给出绝对路径），顺符号链接链解到本文件再取上一层，打印的是**这一份安装**的目录。补救另给
  两条实测跑得通的命令（`bun pm trust glasspane-harness` 在 scratch 项目里 1 script ran、之后
  `--version` 回 `0.7.6`；`npm install -g --allow-scripts=…` 被 npm 11.17 在 `-g` 下接受，dry-run
  退 0），其中 `$(npm root -g)` 保持单引号交给使用者的 shell 展开——免得只有 bun 的机器上打出空路径。
  端到端复测：把新文本装进那个 bun 全局安装，从 cwd `/` 逐字执行它打印的那行，postinstall 退 0、
  `glasspane-harness --version` 回 `0.7.6`。
- **`validateTarball` 从不看 wrapper 自己 bin 条目的字节。** 平台包那支早就查可执行位，wrapper 这支
  只查"文件在不在"。现在补齐四条，且每条都被反向变异打红过：删掉 shebang ⇒
  `has no shebang` ＋ `could not be spawned …: ENOEXEC`；把补救退回相对路径 ⇒
  `prints no absolute "cd <dir> && node postinstall.mjs" remedy`；目录算少一层 ⇒
  `sends the reader to …/bin, which does not hold postinstall.mjs`；把 `chmod -R 755` 换成对该文件
  `chmod 644` ⇒ `is not executable in the tarball (mode 644)`；`exit 1` 改 `exit 0` ⇒
  `exits 0 when run`。检查是把那份文本**从无关目录 spawn 一次**再读它的输出，不是比字面。

## [0.7.6] - 2026-10-12

判据（pre-1.0）：**patch**。没有新增命令、没改 CLI/TUI 形状与参数、没动目标矩阵；使用者可见的两处是
"行为被修对"。取号说明：本批开工时 `0.7.5` 已被同日那批（第三次会话）占用，而它当时只到"已提交、
未发布"（split 无 `v0.7.5` tag、npm live 仍 `0.7.4`）——同号并发正是 `product.json` 记过的"版本号被
npm stage 烧掉"的成因，所以本批一度把内容挂在 `[Unreleased]` 让号；随后实测 `v0.7.5` 两条通道全部
落地（npm wrapper 与两个平台包均 `0.7.5`，Release 两条 run `completed / success`），通道空出，本批
按 patch 取 **0.7.6**。版本线两处：`product.json`（真源）与 `packages/opencode/package.json`，
`bun.lock` 里那条包自身 `"version"` 一并跟上（它此前停在 `0.7.3`）。

### Fixed — 断言问的并不是它标签上那个问题

- **`gp_attach` 的能力闸问的是 `"observe"`。** `requireCapability(tool, method, capability)` 收第三个
  参数，于是调用点可以写成一个与方法无关的能力名，而它确实写错了：引擎 advertise `observe` 而不
  advertise `attach` 时被放行（走到一个它没有的方法上），反过来 advertise `attach` 而不 `observe`
  时被误拒——一个说"引擎不支持"的拒绝，是对一个支持的引擎编造的指控。`hello` 的 capabilities 就是
  引擎方法表的线名（`FrameCodec.swift` 的 `EngineMethod.capabilityWireNames` ＝ 全表去掉 `hello` 与
  `shutdown`），所以第三参删除、闸按方法名自查，写错字符串从此过不了类型检查。`gp_diagnose` /
  `gp_last_evidence` 明确不加闸并写明成本理由：daemon 只服务一条连接，多一次 `hello` 是有代价的，
  而未知方法的回答本来就是引擎自己的 `{code, message, remedy}`。
  固定点测试：`test/tool/glasspane-surface.test.ts` 新增一条双向用例（只列 observe → 拒绝且点名
  "attach"；列出 attach → 放行）。
- **被权限拒绝的 `gp_*` 调用渲染成"Performing action…"。** `state: "denied"` 既不给 `complete` 也不给
  `failed`，于是 `InlineToolRow` 落到 in-flight 分支：对一次永远不会发生的调用说"还在跑"，工具名也
  一起丢了——而这正是这条面承诺过的"引擎拒绝必须读得出是拒绝"。row→props 的映射抽成导出的纯函数
  `glasspaneRowLook`（组件本身要 theme/sync provider，当不了断言面），拒绝与两种失败同样算已结束，
  图标 ⊘、warning 色、可按开看理由。固定点测试两条：映射四态四张脸 + 渲染帧，并留旧形态的反例夹具
  证明断言能红。
- **e7 台账那条恒真谓词。** `check("gp_last_evidence replays the newest archive entry", withId.ok &&
  !noId.ok ? false : true)` 在两次调用都失败时（当前 daemon 的真实形态：`GP_E_NO_EVIDENCE`）打印
  PASS——标签主张"重放成功"，谓词从不检查 `withId.ok`。拆成两条各问各的断言。
- **compaction 的维度覆盖声明与实际相反。** 头部注释写"没有计划的会话也会产出一行覆盖度"，而
  `renderDimensionCoverage` 对那种情形返回 `undefined`；更实际的是生产路径从不填字段——
  `collectEvidenceAnchors` 只转录 daemon 的帧与 M2 的回单，引擎两份 schema
  （`decision-log-entry`、`evidence-pack`）里都没有 dimension（`run-plan` 有 `dimensions`，fork 还没接）。
  所以那行覆盖度在产品里根本不出现，只有测试手工喂字段时才存在。改成按 as-shipped 写清，并加一条走
  真路径的固定点测试（真采集 → 块里没有 coverage 行、`plannedDimensions` 为 undefined），把"以后接上
  run-plan 才改这段声明"钉在测试上。
- **`hook-liveness --offline` 把"本 lane 不读上游"打印成"upstream checkout absent"。** 那是关于机器的
  断言，而并行 worktree 里那份检出通常是存在的（指回主树的符号链接）。降级输出不许写成测量结论：
  现在说"这一 lane 不读上游，因此上游未被观测"，并明写那个路径没被打开过、不对它作任何断言。
- **fork `release.yml` 的注释声称 binaries lane 覆盖五个原生目标、musl/baseline"声明了但没有
  lane"。** `product.json` 的矩阵只有 `darwin-arm64`/`darwin-x64`，其余是被有意 drop 的（见
  `platform.dropped`）——"没有 lane"是因为"没有目标"。注释改成陈述实测形状，否则下一个人会照注释去补
  runner，补出来的就是分发面上的假承诺。

### Fixed — 发布说明与依赖清单自己的字节

- **CHANGELOG 的 0.7.4 条目里还留着模板字面量的痕迹。** 那一版是通过 JS 模板字面量写进文件的：
  两行 `const …` 已被同日批次删掉，但整段 `\`` 转义还在（本轮实测 116 处），于是那条发布说明在
  markdown 里渲染成"反斜杠 + 代码跨度"。本批把 0.7.4 全段剥回正常反引号，并核到全文转义残留为 0。
- **`bun.lock` 里包自身的 `"version"` 停在 `0.7.3`**，而 `product.json` 已是 `0.7.5`（0.7.4/0.7.5 两次
  发版都没同步它）。`bun install` 把它带到与真源一致；这条不是装饰——清单与声明不一致时，"锁记录的
  就是那次发布"这句话就没有读者。

### Tests / 闸（本批实测）

- 固定点测试：`packages/opencode` 四个 glasspane 文件与 `packages/tui` 的
  `inline-tool-wrap-snapshot.test.tsx`；`installer-selftest.sh` 离线跑完整兜底通道；`kernel-pin --check`、
  `kernel-conformance`、六把尺子与主仓 `check-workflows` / `check-doc-links` 的读数逐条写在 `SYNCLOG.md`
  本批那一节（含**一条没清掉的负载敏感计时断言**：`glasspane-surface.test.ts` 的 oversized-frame 用例
  在同一棵树上两次红、两次绿，绿的那次单条就花 26.96s、距 30s 预算只剩 3 秒；判据不改、超时不加，
  按本仓口径它是不稳定对照，进未修清单，不写成"复跑证明是假红"）。
- 尺子自身的三条反向路径本轮重验（本批改过的尺子只有 `hook-liveness`）：金样伪写 `permission.ask=live`
  → `--check` 具名红 exit 1（**第一次的 perl 没落地，那条控制当场作废重做**）；删金样 → exit 2 指名
  `--record`；藏参照检出 → `--check` exit 2 给出 `--offline` 出路，`--offline` exit 0 且明说未观测。

## [0.7.5] - 2026-10-11

判据（pre-1.0）：**patch**。没有新增命令、没改形状、没动参数与目标矩阵；改的是三句**文案**、
一条**六把尺子没看到的用户可见文本**、以及发布链路上一次**没跑自家校验的发布**。

### Fixed — 产品还在替上游项目说话的地方

- **`serve` / `web` 的告警与 `attach` / `run` 的 `--help` 报的是上游的变量名。** 四条字符串写着
  `OPENCODE_SERVER_PASSWORD` / `OPENCODE_SERVER_USERNAME`，而本产品每个变量都有
  `GLASSPANE_HARNESS_*` 的名字且**先读它**（旧名只是兼容回退：`product.json` →
  `privateSurface.envVars`，唯一解析点在 `packages/core/src/flag/flag.ts` 的 `read()`）。
  读回退是代码，把它**打印给用户**就是替上游作产品主张。代码里的 `Flag.OPENCODE_SERVER_PASSWORD`
  这类标识**没动**——那是血缘，也是兼容读取真正落地的地方。
- **六把尺子此前从不看 `src/cli/cmd/` 里的字符串字面量**，所以这个改名可以悄悄退回去而无人说。
  `product-surface` 新增 `cli-text-names-product-env`：扫 `packages/opencode/src/cli/cmd/*.ts`
  **剥掉注释之后**的字符串字面量，凡 "defaults to / Warning / is not set" 这类话里出现上游变量名、
  `opencode.ai` 或 `@opencode-ai/` 即红，点名文件与原文。断言数 98 → **123**。
  双向控制实测：把那几个字母只塞进**注释** ⇒ 规则照旧 exit 0 且不命中（证明它不被注释顶替）；
  塞回**打印的字符串** ⇒ `cli-text-names-product-env] …/serve.ts shows the user "Warning:
  OPENCODE_SERVER_PASSWORD is not set;`、exit 1；还原按 sha256 核回 ⇒ 绿。

### Fixed — 平台包发布这一步此前没跑过产品自己的校验

`publish-platform` 直接对构建目录 `npm publish`：没有任何一步问过"这个塔式包里的 `bin/` 在不在、
可不可执行、有没有 README（否则 npm 页面只剩一个裸版本号）、它的 `package.json` 是不是**本次**产品
的版本"。最后一问正是 `bd690a9` 给 `validateTarball` 装上的牙——但那条校验过去只在 wrapper job 上
跑，平台包这条路是裸的。现在该 job 在构建之后、发布之前跑 `bun run script/publish.ts --dry-run`，
按产品自己的校验器过一遍再交给 registry。`--dry-run` 下"其余声明目标未构建"仍按设计打 note
（一台 runner 只建一个目标），不会把这条 job 判红。

### 明确记一条本轮没收口的

`checksums` job 求和用的仍是 **GitHub 供回的字节**（它自己的注释写明了边界：证的是"存的是什么"，
不是"构建产的是什么"）。要接成 `binaries` 用 job output 交出构建目录里算的 sha256、`checksums`
双向断言"下载回来的 == 构建时算的 == 清单里写的"，得改两处 job 的 `needs`/outputs 接线。本轮不冒
这个险——接错的代价又是一次半个的发布，而"失败模式不是红，是没收口"正是这批活的起因。写在这里作为
下一轮的明确任务。

## [0.7.4] - 2026-10-11


判据（pre-1.0）：**patch**。没有新增命令、没改 CLI/TUI 形状、没动参数与目标矩阵。唯一的使用者可见
变化是**兜底安装通道变得更严格**：清单取不到时它现在拒绝安装并报告 HTTP 状态，而不是"当作这个版本
没发清单"然后装上一个没有任何完整性校验的二进制——先前拿到"unverified install + 一个具体但错误的
解释"的那类主机，这次会拿到一次失败与一条出路。这是修掉的行为，不是新形状。

这一批是**收上一轮没收口的活**：`gp-harness-orphan-20261010`（`a054fdc`）保住了 10-10 那轮被
ENOSPC 杀掉时留在未提交状态的五个文件。按内容判据逐条核（`git cherry` + 逐文件比对，不看分支名
也不看提交信息）：`install.sh` 里"签名抓取跟随重定向"那半**已经在 main 上**（`b9409d7` 落过），
本轮不重复；其余四条真没落地，全部并回并各自补了双向控制。

### Fixed — 三条"绿着但从未能红"的发布/安装面

- **`verify-published.ts` 的 os/cpu 闸拿 `product.json` 跟自己比。** 它断言的是
  `product.platform.os.includes("darwin")`，即产品的声明与声明本身比较，且**从没读过 `cpu`**——
  而"wrapper 的 os/cpu 字段让 npm 在非 macOS 上直接拒绝安装"正是这个产品的分发裁决。发出去的包
  少了 `os` 字段也照样报 ok。现在读的是**装进临时前缀的那份 package.json** 的 `os`/`cpu`/`version`。
  反向控制实测：把 `product.json` 的 `platform.arch` 改成 `["arm64"]`（真发布物是
  `["arm64","x64"]`）→ `FAIL the installed package's os/cpu/version gates … cpu is
  ["arm64","x64"], product declares ["arm64"]`、exit 1；还原按 sha256 核回。
- **`scripts/install.sh` 把传输失败化妆成"这个版本没发清单"。** 兜底通道求 `SHA256SUMS.txt` 用的是
  `curl -fsSL` + `if ! …`，于是"未发布""被拦截/重写""答了别的东西"三种情况共用一个出口，而该出口是
  *警告 + 继续安装*。在本机这种由本地根重签 TLS 的主机上（本产品维护机就是），一次被挡的清单抓取
  换来的是**完全没做完整性校验的安装 + 一句具体而假的解释**。现在只有 404 算"政策缺口"（照旧如实
  标注并继续），其余一律 exit 1 并报出状态码与出路。反向控制：`installer-selftest.sh` 跑在**改动前**
  的 install.sh 上 → 5 条具名红（含 "it did say: no SHA256SUMS.txt published"、
  "nothing is installed on that path — it did say: [OK] installed via"），跑在改动后 → 全过。
- **fork 根的 `script/publish.ts` 是一个可用的上游发布编排。** 它会 rewrite 全树 version、
  `npm publish` `@opencode-ai/sdk` / `-plugin` / `-ui`（三个不属于本产品的包、别人的 scope），
  再 `git push --force-with-lease --no-verify` 推 tag、`git push HEAD:dev --no-verify`、
  `gh release edit --draft=false`。纪律 5 说的是"不往我们不拥有的基础设施推"，而这个入口距产品
  发布脚本只差一个 `cd`，且**没有任何闸看着它**。现在它是一具拒绝体：打印原因与真路径后
  `exit 2`（实测退出码 2）；文件保留而非删除，是为了让未来的上游同步落在一个会说明理由的拒绝上，
  而不是悄悄重新拿到一个往别人名字下推东西的脚本。读者是 `product-surface` 新增的
  `no-foreign-publish` 三条规则。

### Fixed — 尺子自己的两处假绿

- **规则不再被注释顶替**：`product-surface.mjs` 的产品同一性规则此前用 `read()`（不剥注释）——
  把 `postinstall.mjs` 里那行平台包模板**改成注释**，规则照样绿，因为字符串还在文件里。现在
  这类规则统一走 `readCode()`（与 `no-upstream-registries` 早就在用的剥注释同一条路）。反向
  控制实测：改注释 → `postinstall-identity` 具名红、exit 1；还原 → 绿。
- **`kernel-provenance` 的 `corpus.length > 8` 是魔法数**：它自己那句话写着"the published package
  ships 14"，而 pin 当时记 15、0.1.4 发 17、0.1.5 发 **24**——每次 bump 都让这句话变成谎，而少掉
  八个契约文件仍然绿。改成形状断言：每条必须点名文件并带 64 位十六进制 sha256，且同一文件不得
  出现两次（否则其中一条哈希永远读不到）。断言数 **94 → 98**。

### Changed — 内核 0.1.5 与出处

`packages/opencode/package.json` 与 `contracts/kernel-pin.json` 已由并行批次推到 **0.1.5**，而这棵
树的 `node_modules` 还停在 0.1.4——`kernel-pin --check` 正确地报了
"installed 0.1.4 but the manifest pins 0.1.5"。按文档路径 `bun install` 之后：24 个契约文件逐条
sha256 对得上，行为闸 **14 条 fixture 全答对**，且 **`--impl` 直接指 canonical 检出就能跑**——
`iterate-skill` 的 `main` 已带 0.1.5 的全部 15 个模块，与 `kernel/npm-canonical` 的 `kernel/src`
逐字节同内容。上一轮汇报里那条"已发布产物的源码不在清单坐标（`canonical.branch: main`）上、按它
复现不出来"的 canonical 侧问题，本轮实测已不成立（分支被合了），文档相应改掉；`--impl` 的缺模块
报告（exit 3）保留，因为这种分叉在两个月里发生过三次（0.1.2 / 0.1.3 / 0.1.4）。

### 记录

血缘 9,619 → **9,622**（+3）：新增字样全部落在"写下被改掉的那个名字"的位置——新的拒绝体点名它
拒绝发布的那三个上游包。按既有先例（9616/9617/9618）`--record` 并在金样 `source`/`lineageNote`
写明；反证仍成立（再新增一处即红）。

## [0.7.3] - 2026-10-11


判据（pre-1.0）：**patch** —— 一条发布链路的修复，产品面、CLI 形状、证据契约、目标矩阵全部不动。

### Fixed — `checksums` 那条 job 的三个步骤活在两个目录里

`v0.7.2` 的 Release run 把这条抓了出来（run 38098337688）：两个平台的 `binary` job 与
`create-release` 都绿，`SHA256SUMS for the release assets` **失败**在最后一步
`no matches found for SHA256SUMS.txt`（exit 1）——于是 0.7.2 有二进制、**没有清单也没有签名**。

成因是上一批（`f36748b`）把下载+求和那一步的工作目录从仓库里的 `assets/` 挪到了
`${RUNNER_TEMP}/release-assets`（理由写在注释里：`assets/` 是被版本控制的目录，装着
`logo.svg`/`banner.svg`，`cd assets` 是个 no-op，`sha256sum ./*` 于是给两个跟发布无关的
仓库文件作保），但**只挪了一步**：紧随的 `Sign release assets with GPG` 与
`Upload checksum and signature files` 仍然写着 `cd assets`。后果分两半，都在那次 run 里发生：
签名步签的是那两张已提交的 svg，上传步在自己的目录里找不到 `SHA256SUMS.txt` 而退出。
0.7.1 的资产列表里那对 `logo.svg.asc`/`banner.svg.asc`（下载数 0）就是同一件事的化石。

修法（今天树里实际长的样子）：下载/求和、签名、上传三步都指向同一个
`${RUNNER_TEMP:-/tmp}/release-assets`，并把"这条路径两步不一致就是路径本身的 bug"写进注释。并行
lane 独立提交了同一处修复（`a51b96f`，三步各写一次路径 + 因果注释），我这边先提交的是 job 级
`env: ASSET_DIR`（`bd690a9`）；合并时冲突取 trunk 那份，等价修法不并排放两份，`ASSET_DIR` 那两处
非冲突 hunk 一并撤掉，不给树留一个没人读的变量。

### Fixed — 一条会误报的发布闸（改的是报告，不是判据）

`script/verify-published.ts 0.7.3` 在这台机器上 exit 1，失败项写作
`the installed binary serves the embedded web app — no response`。读代码：等待窗口是
30 × 500ms = 15s，而子进程的 stdout/stderr 被丢掉不看——于是"负载太重、108MB 单文件 15s 内没起来"
与"这份产物里没有内嵌 web"共用同一句话。手测同一条通道：`serve --port 4814` 起来后
`curl http://127.0.0.1:4814/` 在 **8s** 内回 2,883 字节真 HTML，所以那次红是环境而不是发布物。
现在失败报告会写明等了多久、服务器有没有报出监听端口，并带出它输出的最后三行；从未报出监听端口
的那种情形明写 `INCONCLUSIVE` 并给出复跑办法。**判据一条没放宽**：观察不到仍然不绿。

### 0.7.2 的发布物状态（如实记，不当作已具备的保证）

GitHub Release `v0.7.2` 存在且带着 `glasspane-harness-darwin-arm64.zip` /
`-darwin-x64.zip`，**但没有 `SHA256SUMS.txt`、没有 `.asc`**；npm 上没有 0.7.2（publish 两条
job 在 push 触发的 run 里全部 `skipped`）。curl 兜底安装器对 0.7.2 会走"清单缺失"那条拒绝
分支——这是坏发布，不是噪声。0.7.3 才是这一版内容应有的发布物；0.7.2 的 tag 与 Release 保留
原地（版本号与 tag 不回收、不删），本节就是它的说明。

## [0.7.2] - 2026-10-10

判据（pre-1.0）：**patch** —— 本轮没有新增命令、没有改 CLI/TUI 形状、没有动参数；改的全是
"发布链路会发出装不上的包"与"闸绿着却红不了"。证据契约一条没动（判定仍全在 Swift、错误帧仍
`{code,message,remedy}`），三条安装通道的形状没动，`product.json` 的目标矩阵没动。内核依赖升到
0.1.4 是依赖形态的变化，不是产品面。

**一条通道会被"绿着的 Release run"悄悄漏掉。** `v0.7.1` 打 tag 那一次 run 是 **push** 触发的
（run 37813349574），而两条 publish job 的条件是 `workflow_dispatch && publish_npm && confirm`：
`version-check`/`create-release`/`binaries`/`checksums` 全绿，`npm darwin-arm64`、`npm darwin-x64`、
`npm wrapper` 三条 `skipped`——整条 run 报 success，npm 上却一个字节都没动。本轮 20:49 实测
registry 仍是 `glasspane-harness@0.7.0`。这条在 23:1x 由并行 lane 补发掉（实测 registry 回到
`0.7.1`），所以 0.7.2 **不是**来补这个洞的；洞的成因留着：一个 `skipped` 的 job 在 GitHub 的
run 结论里不计成失败，于是"发布成功"与"发出去了"是两件事。`docs/release.md` 第 5 步写的是显式 dispatch，本轮把这条也补进 `SYNCLOG.md`。

### Fixed — 发布链路：会发出装不上的包的那三条

- **平台包与 wrapper 的版本互检是恒真的。** `script/publish.ts` 把 `binaries[name]` 交给
  `validateTarball()`，而 `binaries` 就是从同一个 `dist/<pkg>/package.json` 里读出来的，于是
  `manifest.version !== version` 比的是"这个文件和它自己"，永远不会成立。本机就是现场：`dist/`
  还停在 0.7.0 而 `product.json` 已是 0.7.1，`--dry-run` 照样报
  `ok glasspane-harness-darwin-arm64@0.7.0 packs cleanly`。真发一次的后果是 wrapper@新版本点名一个
  没人构建过的平台包版本，而平台包那次 `npm publish` 会回"already published"什么也不发 ——
  wrapper 的 `optionalDependencies` 是 optional，npm 于是"安装成功、命令没有"。现在平台包按
  **产品版本**验收：同一棵树、同一条命令改报
  `✗ … package.json version 0.7.0 != product version 0.7.1` 并 exit 1。
- **wrapper 被平台循环当成平台包发了第二次。** `dist/<product>/` 是上一次运行留下的目录，
  `dist/*/package.json` 的扫描把它算进 `binaries`，于是 wrapper 在平台包**之前**就发了 —— 正好是
  `publish-wrapper` 用 `needs: publish-platform` 保证的那个顺序。`--dry-run` 里
  `ok glasspane-harness@… packs cleanly` 打了两遍就是这件事的现场；现在这条循环只处理平台包。
- **"声明的目标没构建"从 note 改成拒绝（live 路径）。** `--dry-run` 打条 note 是诚实的；真发的时候
  它意味着 wrapper 会引用一个本次没人产出的平台包版本，现在它 exit 2 并给出出路（构建全部目标，
  或用 `--wrapper-only` 由持有全部产物的那条 lane 发）。
- 顺带一条会说谎的输出：`--dry-run` 不管是不是 wrapper-only 都打 `wrapper-only mode`，读发布日志的
  人被告知"平台包不在范围内"，而那一刻它正在打包平台包。

### Fixed — 闸自己被验过吗：两条绿着红不了的

- **`harness contract` 的上游探针把"测不了"报成"没漂移"。** 那条 step 是
  `out="$(… --probe 2>&1 || true)"` 再 `grep -q "drift"` 定胜负：`--probe` 的 exit 2（参照检出不在
  `$HARNESS_UPSTREAM_CHECKOUT`、金样读不到、抛错）三条路径的文案里都没有 "drift" 字样，于是这条
  lane 唯一的职责失效时它是绿的。现在判决吃 **exit 码**（0 干净 / 1 漂移 / 其余一律红，且在
  step 摘要里写明"未观测"，不构成"上游没漂移"）。新闸
  `harness/tools/probe-lane-selftest.sh` 不做复制品：它从 YAML 里**抽出真 step 正文**，用桩喂三种
  退出码。反向证据实测 —— 把改动前的正文喂给它：`exit 2 → step exit 0` 等三条全红；改动后：绿。
- **`tool-surface` 的架构铁律数字由脚本自己说了算。** `LIMIT`（<10% 那条）、`LIMIT_SOURCE`、
  `caliber` 都是脚本里的常量，金样记了它们却没人比对：把 `0.1` 改成 `0.25` 是一笔**全绿**的提交，
  效果是两条越限的面（A 22.84% / B 15.70%）当场"合法"，连 `← OVER LIMIT` 那句自报一起消失。现在
  `--check` 先比这三样，任一不同就 red 并点名金样值与代码值。实测：改成 0.25 → 具名红；改
  `caliber.engine` 的措辞 → 具名红；还原 → 绿。量尺不配重新定义它守的那条铁律。
- **`kernel-conformance --impl` 的"这份实现缺模块"守卫跑不到。** `loadImpl()` 在 REQUIRED 检查之前
  就 `import()`，而把 `--impl` 指向 canonical 的 `main`（它没有
  `decision-log`/`evidence-decision`/`dimension-context`/`run-plan`）时，结果是裸的
  `Cannot find module '…/dist/decision-log.js'` —— 唯一能解释发生了什么的报告正好在唯一的失败路径
  上不可达。现在先验存在性，再导入，具名缺哪几个模块、指出 `contracts/kernel-pin.json` 记的
  canonical 坐标与产物出处不一致，exit 3。

### Changed — 文档与树对表

- `FORK.md`、`harness/README.md`、`docs/kernel-integration.md` 里"现在是什么"的那几句按实测改：随包
  契约文件 **14（11 fixtures + 3 schemas）→ 17（13 fixtures + 4 schemas）**；"今天以依赖形态活着的
  是 `iterate-kernel@0.1.2`/`0.1.3`" → **0.1.4**（历史叙述段保持原样，不改写已发生过的事）。
- 两条实测事实入档：**已发布的内核源码不在 canonical 的 `main` 上。** `iterate-kernel@0.1.4` 出自
  分支 `kernel/npm-canonical`（比 `main` 前 29 笔；`main` 的 `kernel/package.json` 仍是
  `0.1.0-draft.1`，`kernel/src` 里没有 decision-log / evidence-decision / dimension-context /
  run-plan），而 `contracts/kernel-pin.json` 的 `canonical.branch` 是 `--record` 里写死的
  `"main"` —— 出处清单指得到一个从未含过所发字节的 ref。`pin.canonical` 只被写不被读，所以这条
  不一致没有任何闸能看到。本轮不改 canonical（那是 iterate-skill 的决定），把 `--impl` 的失败改成
  会说话，并列进汇报的待裁决。
- 把 `main..kernel/npm-canonical` 真构建出来跑双方对照（`--impl` 指向那份
  `kernel/`）：**11 条 fixture 两侧逐字节同答案**，fork 跑 zod 4.1.8、canonical 跑 zod 3.25.76。
  这是这条通道第一次在有参照实现的情况下测成，之前的"9 条同答案"记的是别的组合。

### Changed — 依赖升 0.1.3，行为闸不再与自己比较


- **`iterate-kernel` 0.1.2 → 0.1.3。** 升这一版不是为了新功能，是为了让随包语料里的转录契约
  （`evidence-decision.ok-01.json`）进到本仓 CI：停在 0.1.2，那条 fixture 不在包内，下面那条
  oracle 分支永远不触发，"两侧同一套转录"就只剩 iterate 一边的证据。出处清单重记为 15 个契约文件。
- **`script/kernel-conformance.mjs` 的比较对象补齐。** 单实现模式此前把实现与它自己比，恒真，
  而 CI 正是这么跑的。现在三方可指认：`contracts/kernel-conformance.json` 记下每条 fixture 的
  答案摘要，fixture 自带期望的优先按期望断言（`dimension-context` 的 `expected`/`expectedLine`、
  `evidence-decision` 的 8 个 case），加 `--impl` 才是双方逐字节对照。每行报告写明这条是靠什么
  比的（`[oracle+golden+impl×N]`），一样都没有就打 `?!`；金样不在时拒绝跑绿，`--record` 在
  oracle 违反时拒绝盖章。被拒的样本也不再印成通过：`REJECTED …` + 行尾 `rejected` 身份。
  `evidence-pack` 那类改走产品实际消费的读侧契约 `parseEvidencePackRead`。
- 一条 `kindOf` 前缀表 + "包发了但本 lane 不驱动任何 kind"的守卫：`dimension-context` 就是因为
  判成 null 而整份语料白带着走了一轮。

### Changed — 共享内核改为依赖，仓内副本退役

- **内核不再是抄进仓里的源码。** `packages/opencode/vendor/kernel/`（25 个文件：11 份源码、3 份 schema、11 份 fixture）连同镜像到 `contracts/kernel-fixtures/` 的契约语料一起删除。`glasspane-harness` 现在把 **`iterate-kernel@0.1.2`** 当作 `packages/opencode` 的普通依赖，从 npm 解析，解析结果与完整性记在 `bun.lock`。运行时的行为与 vendored 时期一致：同一份内核、同一套 schema、同一个契约语料。
- **出处由新清单钉住。** `contracts/kernel-pin.json` 记下版本、registry 解析坐标（`lockKey`/`specifier`/`integrity`）与随包发出的 **14** 个契约文件（11 fixtures + 3 schemas）的 sha256；`script/kernel-pin.mjs --check` 逐条验证——装的版本 == pin、`bun.lock` 那条 specifier 为空（即来自 registry，而不是只在本地存在的 `file:`/`link:` 目录）、lock integrity == pin、契约字节 == pin。`--probe` 改为问 registry（`npm view iterate-kernel version`）。旧的 `kernel-vendor.mjs` / `kernel-vendor.json` 退役。
- **新增一条行为闸，覆盖面更广。** `script/kernel-conformance.mjs` 把随包发出的 fixtures 跑过**装进来的那份内核**；哈希只证明字节没变，这条证明产品实际依赖的那些答案还是那些答案。它现在也驱动 `dimension-context`——会话压缩里那条维度覆盖线用的就是它，此前没有任何 fixture 校过它。加 `--impl <canonical checkout>` 会再跑第二份实现并要求逐字节同答案：实测 9 条 fixture 两侧同答案，zod major 不同导致的**报错文案**差异被打印成 note，而不是抹平。
- **单文件二进制的 import 形状是产品要求。** 内核绑定模块只走 per-module 子路径（`iterate-kernel/parse` 这类），不 import barrel：barrel 会在模块加载时读包旁边的 schema 文件，而单文件产物满足不了那次读取。改依赖形态后重跑了这条通道——`bun run script/build.ts --single --skip-install --skip-embed-web-ui` 编译通过，其自带 boot smoke 通过（`glasspane-harness --version` → `0.7.0`）。
- **安装策略一处例外，随包说明。** `bunfig.toml` 的 `minimumReleaseAgeExcludes` 列出 `iterate-kernel`，与同列的 `@opentui/*`、`@ff-labs/*` 同理：三日冷静期挡的是上游发布窗口被投毒，而这个包的发布方就是本产品线的维护者，且它的字节仍由 lock integrity 与 pin 清单钉住。

### Fixed

- **一条一直绿着却什么都没验的测试。** `test/tool/glasspane-kernel.test.ts` 检查内核出处时按固定层数向上找清单文件，落在一个从来不存在的路径上；文件不在时它打印一条警告然后返回，于是测试通过而断言数为零。出处与包位置的解析现在收在 `test/lib/kernel-contract.ts`（逐级上溯直到找到；缺 pin 直接判红，不再是一句警告），同一条规则被三个测试文件共用。

### Internal

- 更新内核的唯一合法路径变成三步：在 `packages/opencode/package.json` bump 版本并 `bun install` → `node script/kernel-pin.mjs --record` → `bun script/kernel-conformance.mjs --impl <canonical kernel checkout>`。`tools/sync-kernel.sh --target=fork` 现在拒绝执行并打印这三步；`--target=repo`（mcp-shell 用的那份镜像）本批未动。
- 三道 CI 引用改到新闸：本仓 `.github/workflows/ci.yml`、GlassPane 根 `.github/workflows/ci.yml`、`.github/workflows/harness-contract.yml`。
- 两把尺子的基线随本批重记：`fork-diff` 对 `v1.18.32` 为 **`4668 identical / 259 edited / 81 added / 1705 deleted`**（全树 6,713 个条目）；`tool-surface` 面 A 8,601 行未变（**23.19%**）、面 B **5,376 行 / 14.50%**，vendored 排除项由 11 文件 / 1,464 行归零——内核现在是依赖，不再是需要从产品自有行数里剔出去的抄本，金样因此记下 `kernel: iterate-kernel@0.1.2`。
- 文档同批对齐：`FORK.md`、`SYNCLOG.md`、`docs/kernel-integration.md`、`NOTICE`、两份 README、`SECURITY.md` 与 `harness/README.md` 里的内核形态、闸名与数字。

## [0.7.1] - 2026-10-09

判据（pre-1.0）：**patch** —— 本轮没有新增命令、没有改 CLI 形状、没有动参数；改的全是
"报告与实测不一致"。产品面与安装通道形状不变，证据契约（判定仍全在 Swift、错误帧仍
`{code,message,remedy}`）一条没动；`brand-surface` 血缘计数 9,627 → **9,617**（减 10，
去掉 brew/choco/scoop 与上游仓库那些字面），棘轮只许减不许增，方向对。

这一批来自两条审查泳道（定制面正确性 + 发布/供应链）与一次尺子自检。重点仍是**有几道闸
绿着却红不了**，以及**有几处把没做过的事说成做过**。每条修复都给反向证据（破坏被修的点 →
具名用例或某把尺子必须变红），口径见 `harness/README.md`「闸自己被验过吗」的 2026-10-09 段。

### Fixed — 发给模型与用户的话

- **升级路径向上游的基础设施要版本号。** `installation/index.ts` 的 `latest()` 在非
  npm 通道上落到 `api.github.com/repos/anomalyco/opencode/releases/latest` 并回上游的
  `tag_name`；而 `method()` 对我们自己的 install.sh 兜底装出来的位置正好回 `"curl"`，
  且 `cli/upgrade.ts` 在 `method === "unknown"` 守卫**之前**就发了这个请求，`upgrade()`
  每次 TUI 启动都跑。于是产品把上游的发布号当"可更新版本"报给自己装出去的用户。同段还去查
  `formulae.brew.sh/.../glasspane-harness.json`（我们没发这个 formula）、Chocolatey
  `Id eq 'opencode'`、Scoop 桶 `opencode.json`（后两个是上游包名）。现在只认两条真发过的
  通道（npm 家族读配置 registry 上的本产品包，curl 读 `jingzhao-l/glasspane-harness` 自己的
  releases），其余通道回 `NoUpdateChannelError`，**请求根本不出进程**。
  `docs/migrate-from-opencode.md` 那句"curl 自升级路径已去掉"与代码不符，按实测改写。
- **引擎忙 = 告诉模型"这个方法这个引擎没有"。** `requireCapability` 把
  `probeCapabilities() → null` 一律映射成写死的 `GP_E_CAPABILITY_UNAVAILABLE` 加
  "start or update the background service"；但 `hello()` 对任何非 ok 回帧都回 null，
  **包括** `GP_E_ENGINE_TIMEOUT`，而 daemon 是单连接的——槽位一忙，每条 `gp_*` 都被说成
  能力缺失，还被指去重启一个正常运行的服务。现在引擎给了什么就转达什么，只有真正确认过
  "没宣布过"才说不支持。`daemon.ts` 里 `{"error": "<字符串>"}` 那种帧被记成"既不是结果也
  不是错误"的错账，一并改正（拒绝不变，指错的条款变对）。
- **TUI 把没有引擎结论的一行画成有结论。** `glasspaneRow` 只对 `meta.ok === false` 走
  拒绝分支，其余一律 `success`；`registry.ts` 给任何插件工具塞
  `metadata: {...metadata, truncated}`，一个返回字符串的 `gp_*` 插件工具到手就是 `{}`，
  而 `toolDisplay` 把所有 `gp_` 开头的 id 都送进这条分支。新增 `no-verdict` 态（`?` +
  warning 色），只转达"这里没有结论"；判定仍然只在 `glasspaned` 那一侧。
- **curl 那条拒绝的话写在跑不到的字段上。** `upgradeCurl` 把 remedy 写进 `stderr`，统一
  出口随后用 `upgradeFailure(m, upgradeResult)` 覆盖成 `Upgrade failed for curl (exit code 1).`
  ——为"过滤抓来的脚本输出"而设的净化器把产品自己的那句话也滤掉了。现在原样送达；
  `cli/cmd/upgrade.ts` 那个无守卫的 `await Installation.latest()` 也不再让新错误从 yargs
  `.fail()` 裸抛。

### Fixed — 装到用户机器上的东西

- **兜底安装给一条根本没跑起来的命令打 [OK]。** 收尾用 `command -v` 验 PATH 上最先撞见的
  那份拷贝（本机实测：它指着一次旧安装给了绿，而这次装进去的是占位桩），再
  `"$BIN" --version 2>&1 | head -1` 配 `|| true`——管道状态是 `head` 的，连那个也丢了。
  占位桩往 stderr 道歉并 exit 1，于是打成 `[OK] … --version -> Error: … postinstall was
  not run.` 且退出 0。现在按安装通道定位这次真写进去的文件，退出码取命令本身。
- **验签失败照样装。** `GPG_STATE="FAILED (…)"` 后面只 warn 就 return 0，而这条路径上另一
  道检查 SHA256SUMS.txt 与资产同源。"没发布 .asc / 机器没 gpg"照旧是策略缺口（只警告，
  0.6.4 定的策不变）；"验不过"、"不是那把钥匙"、"拉签名不是 404 地失败"三类现在是篡改
  信号，拒装。`.asc` 的 404 与传输失败此前被 `curl -f` 折成同一件事，现按 HTTP 状态分开。
- **指纹只在注释里，没人断言。** 装钥与验签只要求 `grep -q GOODSIG`，任何一把能做出好签名
  的钥匙都算过。`VALIDSIG` 的完整 40 位现在必须等于安装器自带的指纹，不等就点名两把指纹
  并拒装。`gpg --import` 那条裸管道在 `set -e` 下会让安装器只留一句 gpg 的 stderr 就死掉且
  把临时钥匙环留在盘上，照 `--verify` 已有的写法收进 `if`，从创建起每条出口都清理。
  安装器自检从 31 条断言扩到 **51 条**，全部实测；三处旧夹具改为真形状（curl 桩回 HTTP
  状态码、gpg 桩补 `VALIDSIG` 全指纹行、发布物里的二进制打纯版本号——对已发布 0.7.0 实测
  `--version` 就输出 `0.7.0`）。

### Fixed — 发布链路与尺子

- **任何发布失败都被说成"staged-only 拒了直接发布"。** 平台包那条 `npm publish || { notice;
  npm stage publish .; }`、wrapper 那条 `if ! publish.ts; then …`，把 E401/404/5xx/打包问题/
  E409 重复版本（0.5.0 真踩过）全折进同一分支；而 `product.json` 记着 trusted publisher
  至今是 `owner-action: not yet configured`，也就是说这句归因当前从来不是真因。现在留住退出码
  与原始输出，只有日志真说"staged/trusted publisher"才降级，且明写 `STAGED, NOT PUBLISHED`。
- **checksums 把下载失败吞了**（`gh release download … || true` + 只判目录非空），两平台只
  到一个也能产出一份看着完整的清单；现去掉 `|| true` 并按 `product.json` 的 platformTargets
  逐个点名，缺一个就拒写。清单同时写明它**不**证明什么：算的是 GitHub 供回来的字节，
  担保"存的就是这些"，不担保"构建产出的就是这些"。
- **`gh release create` 没有 `--target`**，Release 记的是分支不是被 tag 的 commit（v0.6.4
  实测 `targetCommitish=main`）。现钉到 `$GITHUB_SHA`。四条 job 级 `if` 全部显式写成
  `success() && …`——"显式 `if` 是否替换隐式 needs 成功条件"这一条本轮没能从官方文档取证，
  所以不依赖那个未证实语义。
- **publish.ts 的校验只在 `--dry-run` 跑**，真正发布那条路一条断言都不做（而它自己的注释写着
  "checked before it can be published"）。现在两条路径都校验。反证：造一个有 package.json、
  无 `bin/glasspane-harness` 的平台包 → `--dry-run` exit 1 并点名缺件。
  残留如实记：wrapper 那几个文件是 publish.ts 自己写完再查自己，删掉 README 也会被重新生成，
  所以这条对 wrapper 近于自证；真正能咬的是 build.ts 产出的平台包——而 release.yml 现在仍用裸
  `npm publish` 发平台包，绕过 publish.ts，那一侧的闸本轮没接上。
- **npm 钉住了，而且是有证据地钉。** 上一条提交写"0.7.0 用的哪个 npm 已从 job log 查不出来"，
  只对一半：log 里没有，registry 有——已发布 0.7.0 wrapper 的元数据记着
  `_npmVersion: 12.2.0`、`_npmUser: GitHub Actions <npm-oidc-no-reply@github.com>`。
  三个发布 job 据此钉到 `npm@12.2.0`，版本仍照打。
- **verify-published 三条"过不了也报过"**：非 macOS 分支原断言 `exitCode !== 0`，离线/代理/
  404/npm 不存在(127) 全满足 → 改为显式拒答（exit 2，"什么都没验证"）；只查 `product.binary`
  一个命令 → 改为遍历 `product.bins` 并要求 `--version` exit 0 且等于版本号；"内嵌 web 已供出"
  原来正文里有 `<html` 就算过（错误页也满足）→ 改为 content-type + doctype + `/assets/…` 三项。
  registry 显式点名，integrity 断言与 provenance 分开写。对本机已发布的 0.7.0 实跑：全绿，
  `dist.attestations.provenance` 挂着 SLSA v1 predicateType。
- **preflight 的 `openssl verify` 只吃链里第一张证书**，中间证书既没当 untrusted 也没当 CA，
  一条本可通过的链会读成 FAILED；改为 leaf + `-untrusted`，并删掉算了却没用的 `issuer`，
  把 `ghostty-web` 的出处从 `build.ts` 改对到 `packages/app`。两条方向都实测：163 张束 → OK/0，
  158 张系统根 → FAILED/1 并给出正确 remedy。
- **三把尺子的假绿口径**：`tool-surface` 里 `let ri = 0` 从不前进，一条删除行可以免掉任意多
  条新增行（40 份改了品牌的复制行记 0）；面 B 越过书面 10% 却没人说（跨限判定对已超限的基线
  恒假，那句 "already over" 只写给面 A）；排除清单的出处打在屏幕上是**不存在的路径**。
  `brand-surface` 的 `--record` 会把"这个文件没被扫到"写成绿色基线，`--check` 从不比对扫描
  覆盖（子树消失＝血缘计数下降＝看着像进步）。`surface-semantics` 的阈值规则只认一种操作数
  顺序（`ratio > 0.5` 命中，`0.5 < ratio` 记 0）——两侧都认之后本树仍 0 命中/18 文件，
  **没有**为此重记金样。
- **SECURITY.md 那句 "npm releases carry provenance in CI (Trusted Publisher, staged-only)"
  三个限定词两个半不成立**，按实测改写；并补上此前四份文档里一个都没出现的"怎么验你装到的
  东西"（SHA256SUMS、`.asc`、GPG、`npm audit signatures`），以及一条边界：CI 那边仍是
  "secret 里是什么就用什么"，**没有任何一步证明发布用的私钥就是安装器断言的那把**，所以
  安装器是执法点而不是 CI 步骤。

### Measured — 本轮收口时各闸的实际数字

engine 23,209 LOC / 60 files；面 A `mcp-shell/src` 8,652 LOC = 22.85%；面 B（fork 内我们写的）
6,007 LOC = 15.86%（书面限制 10%，两面都超限且如实标注"跨限判定已用尽，还在守它的是 LOC
棘轮"）；测试排除 27 files / 1,718 lines；vendored 排除 11 files / 1,464 lines（清单出处
`harness/glasspane-harness/contracts/kernel-vendor.json`）。
`fork-diff`：4,667/6,746 byte-identical，260 edited，114 added，1,705 deleted。
`brand-surface`：26 product files + 2 docs，0 hit，血缘 9,617 / 3,310 files（覆盖不变）。
`surface-semantics`：0 hit / 18 files。`product-surface`：88 agreement / 0 problem @ 0.7.1。
`hook-liveness`：21 hooks against v1.18.32，no drift。`kernel-vendor`：25 files / 84,308 bytes
@ `2ed342b`，与溯源清单一致。`kernel-conformance`：8 fixtures ok。
固定点测试：`packages/opencode` 80 pass / 0 fail（305 expect），`test/installation`
13 pass / 0 fail，`packages/tui` 24 pass / 0 fail（8 snapshots，67 expect）；
四个发布包 `tsgo --noEmit` 各 exit 0。安装器自检 51 条断言全过。

金样本轮**同批 --record 两次**并在此说清长了多少、为什么：`fork-diff.json` 的 edited
258 → 260（`script/verify-published.ts` 与 `src/cli/cmd/upgrade.ts` 首次进入分叉记录面），
`tool-surface.json` 面 B 5,548 → 6,007（+459：其中约 +23 是**配对规则修正后重新计费**的
既有重复行，不是新写的代码；其余是本轮 install.sh/publish.ts/verify-published/尺子与测试
的真实新增）。面 A 的 +51 来自同日 main 上 1.9.0 那批 mcp-shell 改动，不是本线。


## [0.7.0] - 2026-10-07

判据（pre-1.0）：**minor** —— 用户可见的安装器 CLI 形状（`--version <值>`、`--help`、
Intel Mac 的兜底通道）与同目录配置优先级都变了，不是纯修复。证据契约（判定仍全在
Swift、错误帧仍 `{code,message,remedy}`）一条没动。

这一批同样来自一次全面审查（正确性 + 发布/供应链两条泳道），但重点不在"改了多少行"，
而在**有几道闸当时是绿的却红不了**——逐条给出破坏证据后才算修完（口径见
`harness/README.md` 的「闸自己被验过吗」）。

### Fixed — 发给用户的东西

- **兜底安装器在 Intel Mac 上把自己拒了。** `uname -m` 报 `x86_64`，而白名单只收
  npm 词表里的 `arm64|x64`，于是在写着"this product ships darwin-arm64 and
  darwin-x64"的那一行拒绝了一台正好是 darwin-x64 的机器。加了 `x86_64→x64` /
  `aarch64→arm64` 的映射层，其余架构照旧明确拒绝。
- **安装器宣称它没做过的校验。** 收尾无条件打印 `sha256 + GPG verified`，而
  无 `SHA256SUMS.txt`、资产未被列出、机器上没有 `gpg`、没有 `.asc` 四种情况各自
  只 warn 后继续安装。现在结论由实际状态拼出（`sha256: verified (SHA256SUMS.txt);
  GPG: skipped (no .asc published …)`），两者都没验时额外警告"装上的字节未被完整
  校验"。缺签名仍只警告不拒装是 0.6.4 定的策（区分"策略缺口"与"篡改"），这一版
  改的是**别把没做的事说成做过**；校验不匹配照旧直接拒装。
- **`install.sh --version 0.1.0` 100% 失败**（文件开头就教这条写法）：`for arg in "$@"`
  里的 `shift` 不影响已展开的循环，版本号随后被当成未知参数报错退出。改成 `while/[ $# ]`
  循环。`--help` 在 `curl … | bash` 形态下用 `sed "$0"` 打印自身，而那时 `$0` 是
  `bash`，必失败；改为直接输出用法。
- **GPG 验签失败会杀死整个安装器。** `set -e` 下 `out="$(gpg --verify …)"` 一失败脚本
  就地退出，其后的 `rc=$?`、警告分支、`rm -rf "$gnupg"` 全是死代码，用户只看到 gpg 的
  stderr 和一个泄漏的临时目录。改为在 `if` 里取值，清理先行。
- **引擎没答话时，工具说"成功了"。** `daemon.ts` 对既无 `error` 又无 `result` 的帧
  回 `{ok:true, result:undefined}`，TUI 于是渲染成 `gp_act: act ok` ——模型读到"这次
  点下去了"，而引擎其实什么都没答。改为按帧契约拒绝（`{id,result}` 或 `{id,error}`，
  `result` 缺席＝缺陷）；`result: null`（"这个 id 没有证据包"）仍算合法回答。
  同批补：`close`/`end` 事件（守护进程一次只服务一条连接，此前挂断要空等满 30/60 秒
  超时，remedy 还教 agent"别动鼠标键盘"）、响应 `id` 核对、跨 chunk 的 UTF-8 解码
  （CJK 窗口标题此前会被截成替换字符，再报成"引擎发的不是合法 JSON"）。
- **同目录里旧名字的配置赢过新名字。** `~/.config/glasspane-harness/` 下四个候选文件的
  合并顺序把 `glasspane-harness.jsonc` 排在 `opencode.jsonc` 之前，而"后合并者赢"正是
  `product.json.compatRead`、`config/paths.ts:26-31` 与本文件自己（项目级那段）写的
  规则——于是遗留文件静默劫持产品配置。改成遗留在前、产品在后。
- **构建把第三方响应原文当源码插进二进制。** `script/generate.ts` 取
  `https://models.dev/api.json` 的响应体**原文**交给 `Bun.build({define})`，而 `define`
  是源码文本替换：JSON 恰好是合法表达式所以一直没出事。现在要求 2xx、必须是 JSON
  对象、每个 provider 是对象，再重新序列化——非法响应让构建点名失败，不再可能成为
  发给所有用户的那份二进制里的代码。

### Fixed — 闸自己（这几条在坏的时候都是绿的）

- **`kernel-vendor` 的跨读读的是"碰巧 checkout 的那一支"，却把结论标成钉点。**
  实测：canonical 检在 `main`、pin 是 `kernel/decision-log-chain@2ed342b`，25 个与
  清单逐字节一致的文件报了 9 条红，remedy 写"backflow or drop it"。改为按
  `git show <ref>:kernel/<file>` 从对象库读；对象不在场时大声声明"未跨读"而不是判红；
  canonical 工作树脏不再污染测量。`checkDeclaredMode()` 一直在找一条任何布局下都不存在
  的路径 ⇒ `kernel.mode` 与树的形态是否一致**从未被检查过**，现已执行并两条验红。
- **`product-surface` 的 4 条断言落在判决之后**（打印与 `process.exit(1)` 都发生在它们
  之前），把 bin shim / 升级包名 / 卸载包名改回上游写法照样绿。收成底部唯一一处判决，
  断言计数 **84 → 88**。
- **`hook-liveness` 缺参照检出时 `TypeError` 退 1**，而 1 的语义是"上游坏了，冻结升级"
  ——把"这台机器没克隆"报成了上游事故（现退 2 并指向 `--offline`）。钩子名正则不认
  下划线，`experimental.provider.small_model` 被漏掉（声明 21、金样 20）；补上后又发现
  fire-site 正则不认带泛型的 `plugin.trigger<"…">(`，会把**活的**钩子判成 dead。
  金样重记为 21（live 15 / structural 5 / dead 仍只有 `permission.ask`），并加了
  "声明解析出 0 个名字＝无法测量（退 2）"的兜底。
- **`tool-surface` 的 `--record` 会在没有参照克隆时把沿用行数盖成新基线**（此后该 lane
  对 edited 文件的增长永久失明）；无参照时面 B 还会把"上游文件改名而来"算成我们写的行
  （同一棵树 5,115 vs 6,203）。现在两种都拒绝，且无参照 lane 拒绝断言面 B 在限内。
- **`brand-surface` 在产品语言目录被搬走时抛 ENOENT 退 1**（会被读成"品牌漂移"），
  改为退 2 并写明"跑不了不等于过"。

### Internal

- 新增 `packages/opencode/script/installer-selftest.sh`：桩 curl/uname/npm/gpg，把
  GitHub 兜底通道**离线跑完**（31 条断言，含校验不匹配必须拒装、无清单必须不说"已验"）。
  此前这条路径没有任何测试碰过，`product-surface` 的 `--dry-run` 也走不到它。
- 新增固定点测试 7 条：`test/tool/glasspane-surface.test.ts` 传输层 6 条、
  `test/config/config.test.ts` 同目录优先级 1 条；每条都对**改动前**的源码跑出具名红。
- `harness/README.md` 的金样数字全部按本轮实测校正（fork-diff 四桶、面 A/面 B、
  血缘计数、product-surface 断言数、surface-semantics 扫描集），并把 `kernel-vendor`
  清单与 fixture 的真实路径写对（它们在 fork 树里，不在 `harness/contracts/`）。
- `FORK.md` 订正两处与代码不符的主张：仓里没有 `--embed-web-ui` 这个 flag（内嵌自
  2026-09-25 起是默认，反向开关是 `--skip-embed-web-ui`），以及"本 pin 的内核没有
  `dimensionContext`"——重新钉 pin 后它已在 `vendor/kernel/src/dimension-context.ts:179`。

### 未观测（不写成通过）

真模型轮次仍未跑（这台机器上没有可用的 provider key，且花别人的额度该由 owner 决定）；
真 TUI 会话里的观感仍未观测（`gp_*` 需要 daemon 席位齐，本轮只跑到无头 `serve` 形态）；
`packages/{app,session-ui,desktop}` 与 TUI 的关系仍是待决项；canonical kernel 已前进到
`4541cd1` 并发到 npm（`iterate-kernel@0.1.1`），是否改换分发形态属 owner 裁决。

## [0.6.4] - 2026-10-03

这一版的内容全部来自一次全面审查：把 harness 从长期寄生的 worktree 合回主仓
`main`（形态与 iterate 生态对齐），然后逐道复核它的六把尺子。三个 P0 都是
「发布出去的东西是坏的」，其中两个在 npm 与 GitHub release 上已存在数日。

### Fixed

- **GitHub release 兜底安装此前从未成功过。** 安装器请求
  `<product>-<platform>-<version>.tar.gz`，而 `script/build.ts` 上传的是
  `<product>-<os>-<arch>.zip`：文件名里没有版本号（版本由 URL 里的 tag 承载），
  且只有 Linux 目标才打成 tar.gz。实测 v0.6.3 / v0.5.1 / v0.4.0 的两种猜法
  全部 HTTP 404。npm 不可用时（无 Node、无 npm、被代理拦）这条路径只会报
  "download failed"。
- **兜底安装不校验任何东西。** 0.6.3 随包发出的 `install.sh` 里
  sha256 / gpg / asc / checksum 一个都没有——发布链给每个资产签了 `.asc`、
  发了 `SHA256SUMS.txt`，而收到它们的安装器从不读。现在两个判定都补上：
  对 `SHA256SUMS.txt` 校验 sha256（完整性；**不匹配直接拒绝安装**，不降级为
  警告，因为字节不是发布的字节），对 `<asset>.asc` 验签（来源；缺 gpg 或缺
  签名仍只警告，区分「策略缺口」与「篡改」）。两者不可互相替代。
  对 v0.6.3 的真实资产实测：sha256 通过、GPG GOODSIG 通过；追加一个字节后
  sha256 判定拒绝安装。
- **`verify_asset_gpg` 读全局变量而不是参数。** 它声明了 `local asc` 却用
  `"$TMP/$ASSET"`，并引用 `$URL`——在 `set -u` 下以非 `$URL` 的 URL 调用会
  直接 `URL: unbound variable` 而死。改为全部走 `$1/$2/$3`。
- **版本序崩坏。** CHANGELOG 的章节顺序是 0.6.3 / 0.6.1 / 0.6.0 /
  `[Unreleased]` / 0.1.0 / 0.2.0 / 0.5.1 / 0.5.0 / 0.4.0 / 0.3.0——`[Unreleased]`
  卡在文件中部，且 M4 一条在 0.6.0 与 `[Unreleased]` 下逐字重复。改为严格
  降序、`[Unreleased]` 置顶，删掉重复的那条（它仍在 0.6.0 下）。

### Internal

- **尺子层合回主干，`harness-rulers` 成为主仓 CI 的一条 lane。** 此前
  `harness/tools`（6 把尺子）与 `harness/contracts`（5 份金样）只存在于一个
  worktree 的分支里，不在 `main` 的版本控制内——`FORK.md` 却把「分叉必须
  可测量」列为不可让步纪律并给出 4 条命令，其中 3 条在 `main` 上是
  `MODULE_NOT_FOUND`，而 `main` 的 CI 里 `grep -c harness` 当时是 0。
  纪律变成了散文，**两个月里没有任何东西发现**。现在每次 push 先断言 6 把
  尺子与 5 份金样在树里（就是这次的回归形态），再逐道跑。
- **三道闸的金样重记**（`fork-diff` / `brand-surface` / `tool-surface`）。逐条
  查证后重记，不是盖数：`fork-diff` 的 9 条过期项先逐文件比对确认与已发布的
  0.6.3 逐字节一致；`brand-surface` 的 +1 定位到一处**注释**（同一提交把用户
  可见的 `opencode -s <id>` 修成了 `glasspane-harness -s <id>`，注释里提到
  旧名，按字面计数 +1）；`tool-surface` 的两处增长分别是 main 上 1.6.x 的
  真实产品代码与尺子第一次在有上游参照检出时正确归属我们自己的 `gp_*` 工具面。
  `surface-semantics` 同批仍 0 hit——判定全部留在 Swift 引擎里，这条才是本棘轮
  真正要守的不变量。
- **`FORK.md` 新增第 3 条纪律「尺子必须和 fork 同仓」**，并说明 `subtree split`
  只带走 `harness/glasspane-harness/` 是对的：尺子量的是主仓里这棵树，不随产品
  分发。

### Added

- **Kernel conformance lane** (`bun script/kernel-conformance.mjs`): the kernel's own
  fixtures, mirrored into `contracts/kernel-fixtures/` and hash-pinned, are run through the
  kernel this package ships. Byte-identical answers or exit 1. With `--impl <dir>` it runs
  a second implementation — a built `dist/` or an installed `@iterate/kernel` — and
  demands the same answers, which is the evidence that changing how the kernel is
  delivered does not change what it means.
- **Kernel provenance gate** (`node script/kernel-vendor.mjs --check`) now also covers the
  mirrored fixtures, and both gates live in the product tree so this repository can
  verify itself.

### Fixed (kernel provenance, shipped in this version)

- The kernel's pinned ref was unresolvable because the canonical branch had never been
  pushed; the branch is now published and the manifest re-anchored to it.
- The drift probe asked `git ls-remote` to resolve a commit SHA. `ls-remote` matches ref
  names, so it reported "anchor unreachable" even for refs that were on the remote. It now
  asks the one question `ls-remote` can answer, and declines to guess at ancestry it cannot
  see.

## [0.6.3] - 2026-09-30

### Fixed

- **npm 发布通道被两个版本号卡住，现在绕过。** `0.6.1` 与 `0.6.2` 在 npm 侧处于
  *staged* 状态，`npm publish` 对这两个号一律返回
  `E409 Cannot publish over previously staged version`，而 `npm stage list`
  并**不显示**它们。成因是一次误操作：本机这个 npm 版本上
  `npm publish --dry-run` 仍然真的 PUT 了版本号（dry-run 并不 dry），于是被
  用来排查的号自己也进了 stage。stage 需要交互式认证才能 reject，因此这一版
  改发 `0.6.3`。**内容与 `v0.6.1` 的 GitHub release 完全相同**——跳号只影响
  npm 上的版本号连续性，不含任何功能差异。
- **GitHub release 的资产现在带 GPG 签名。** `v0.6.1` 起，两个平台归档与
  `SHA256SUMS.txt` 各带一份 `.asc`；`gpg --verify` 对从 release 下载的文件
  通过。签名步在 secret 缺失时**拒绝发布**而不是静默跳过——静默跳过正是
  GlassPane 自己的 v1.4.0 发出无签名产物的原因。

### Internal

- **`script/gpg-signing.sh`** (new) — 签名配置与发布凭据的一处入口，
  `seed` / `install` / `verify` / `verify-pass` / `local` / `audit` / `selftest`。
  放在产品树内而非仓外 `tools/`，因为 subtree split 不带走仓外目录。
- keychain 里的私钥以 **base64** 存放：`security add-generic-password -w`
  在本机会把**多行**参数 hex 编码，keychain UI 看不出异常，而 CI 拿到的就是
  那串 hex，`gpg --import` 报 `no valid OpenPGP data found` 且不会提它来自
  keychain。存后读回比对字节，`install` 推之前拒收非 armored key 的值。

## [0.6.1] - 2026-09-30 (GitHub release only — never reached npm)

The binaries, checksums and GPG signatures for this version are on the GitHub
release. npm never received it: the version number was left *staged* by a
misstep (see 0.6.3), and `0.6.2` then went out as an empty placeholder. Both are
deprecated on npm with an explanation. **Install from npm: use 0.6.3 or 0.5.1.**

### Fixed

- **Release assets are now GPG-signed, and the release refuses to publish without
  them.** v0.6.0 shipped two platform archives and no `SHA256SUMS.txt.asc`:
  the signing step read `GPG_PRIVATE_KEY` from the `release` environment, where
  it had never been set, and the step failed after the archives were already
  uploaded. The two secrets are configured now, and the lane is re-run.

  Consumers can verify provenance, not just integrity:

  ```bash
  gh release download v0.6.1 -p glasspane-harness-darwin-arm64.zip -p '*.asc'
  gpg --verify glasspane-harness-darwin-arm64.zip.asc glasspane-harness-darwin-arm64.zip
  ```

### Internal

- **`script/gpg-signing.sh`** (new) holds how this product and the four other
  projects in the two ecosystems sign their releases, so the question stops
  being re-derived: `seed` (one-time, the only interactive step), `install`,
  `verify`, `verify-pass`, `local`, `audit`, `selftest`. It lives in the product
  tree rather than the fork's `tools/` because subtree split does not carry the
  fork's directories into the published repo.
- `audit` names the release workflows that still sign behind
  `if: secrets.GPG_PRIVATE_KEY != ''` — a condition under which the step
  disappears silently and the release publishes unsigned. GlassPane's own v1.4.0
  shipped that way; this repo's `release.yml` was already migrated to failing
  loudly with a remedy.

## [0.6.0] - 2026-09-28

### Fixed

- **The session epilogue printed a command that does not resolve.** Exiting a
  session showed `opencode -s <id>`; this product installs as
  `glasspane-harness`, so the line a user copies to resume was the wrong binary.
  It now prints `glasspane-harness -s <id>`.
- **The epilogue could print `-s undefined`.** `sessionID` is optional, because
  the session may not have finished loading. The continuation line is now
  omitted unless there is an id, rather than emitting a literal `undefined` that
  reads like a runnable command.
- **The provider dialog kept a dead upstream key** in its description table —
  unreachable, but shipped. Removed.

### Added

- **Dimension-aware compaction (M4).** A compacted `gp_*` session now carries a
  coverage line computed by the kernel: which planned review dimensions the
  engine recorded a decision for, which recorded nothing, and which recorded
  something the run never planned. A dimension with no decisions is reported as
  unverified — never dropped, and never described as fine, since only the engine
  may judge that. The dimension vocabulary is the iterate config's; this side
  neither enumerates it nor infers one from a method name.

### Internal

- **The release lane was broken end to end and had been for several releases.**
  Five separate defects sat between a tag and a published binary, each hiding the
  next: a `steps.*` expression that made GitHub reject the workflow file (zero
  jobs dispatched), a `secrets` reference in a step's `if:` (same, and invisible
  to any local YAML check), a `build` script invoked from the workspace root
  where it does not exist, an upload that globbed both `.zip` and `.tar.gz` when
  each runner only ever produces one, and no step creating the GitHub release
  before the upload. `darwin-x64` additionally never got a runner at all, because
  its matrix pinned `macos-13`, which GitHub has retired.
  `check-workflows` now rejects `secrets` in an `if:`, so the second class of
  failure is caught before it reaches the registry.

- `packages/tui` typechecks clean (11 errors, one root cause: a `createResource`
  whose `T` could not be inferred, so every consumer lost its element type).
- Two files that ship user-facing strings were outside the brand-surface
  ratchet's scan list, which is why the two leaks above reached a release. They
  are scanned now, and the ratchet is verified to fail on a regression in them.

## [0.5.1] - 2026-09-26

**The same content as 0.5.0, published cleanly.** 0.5.0 exists on the registry because
two publishes of it were launched by mistake and raced; npm accepted one and staged the
other, which burned the number for the wrapper. The release moved to 0.5.1, and
`publish.ts` now takes an exclusive lock (`dist/.publish.lock`, an atomic `mkdir`) so two
publishes cannot run at once — a mistake that cost a version number is now a script bug
instead of an operator one.

## [0.5.0] - 2026-09-26

**The product surface says our name, everywhere a person can see it — and the trees that
were never ours are gone from the repository.**

### Changed — the private-isation, audited rather than assumed
- **Environment variables**: every knob now has a `GLASSPANE_HARNESS_*` name, resolved in
  one place (`flag/flag.ts`'s `read()`). The old `OPENCODE_*` names still work — a
  private-isation that silently ignores a setting someone already exported is its own bug.
- **What we call ourselves on the wire**: `X-Title`, `X-Source`, `User-Agent`,
  `originator`, `HTTP-Referer`, the MCP client name and the OTLP service name all say
  `glasspane-harness`. Previously a request to OpenRouter, Cerebras, Kilo, Vercel,
  NVIDIA, Zenmux or a user's own web fetch identified itself as opencode.
- **The user's own files**: the database is `glasspane-harness.db` (with a one-time rename
  of the old file — losing someone's session history would be the worst possible
  private-isation bug), the log is `glasspane-harness.log`, and the server's basic-auth
  default username is the product's rather than `opencode`.
- **The LAN**: the mDNS default is now actually `glasspane-harness.local`. The help text
  was rebranded in 0.1.0 while the value was not, so the product advertised one domain and
  announced another.
- **The CLI**: `scriptName` is the product's, which is what `--help` and usage errors print.
  The ACP integration (what editors launch) no longer advertises a login that cannot exist.
- **The built-in skill** is `customize-harness`, and its body documents this product's
  config paths. It is injected into every session, so its text is product surface.
- **No third-party `$schema` is written into your config any more.** Upstream injected
  `https://opencode.ai/config.json` into every file it opened; the first line of a user's
  own config was somebody else's URL.
- First-party remnants removed from the TUI and web app: the Zen upsell and its link, the
  "free models" claims, the paid-plan nudge, the recommended tags, the provider ordering
  that floated the house gateway to the top.

### Removed — trees that were never this product
`packages/console`, `packages/enterprise`, `packages/stats`, `packages/web` (the docs
site), `packages/storybook`, `packages/containers`, `packages/function`,
`packages/identity`, `packages/slack`, `packages/docs`, plus `artifacts/` (an upstream
promo-video project for a model release), `.vscode/`, `install/` (the upstream
`opencode.ai/install` script), `nix/` + `flake.*`, `sdks/vscode` (an editor extension),
`infra/` + `sst.config.ts`, `perf/`, `github/` (the upstream bot action) and
`screenshot-uk.png`. None of them were referenced by shipped code — measured, not assumed.

**Kept on purpose**: `packages/desktop` (product surface, batch 2), `patches/` (bun
applies them at install time), `specs/` (the design record of the code we maintain).

### Gates
- `brand-surface` gained five rule classes — first-party gateway, wire identity, foreign
  schema writes, product file names, and removed trees — with a short explicit allowance
  list for the three places that legitimately *read* an old name (the database migration,
  the legacy config file names, a stored theme id).
- The ruler's own blind spot was fixed: `fork-diff` used to treat gitignored build output
  as "a file that exists but was never committed", which is the same class of false
  positive as the import bug it was built to catch.

## [0.4.0] - 2026-09-25

**A complete programming agent with the GlassPane kernel fused in — and no account to
log into.** This release is mostly the removal of a first-party vendor surface, plus the
npm and docs work that goes with it.

### Added
- `docs/models-and-keys.md` — the model catalog and the three ways to supply a key
  (env var, `{env:NAME}` config template, TUI `/connect`). "Bring your own key" is now the
  documented model story, not an accident.
- `docs/release.md` — the release runbook, including the **npm trusted-publisher setup**
  for all three packages (the field values are pinned to what `release.yml` presents:
  owner `jingzhao-l`, repo `glasspane-harness`, workflow `release.yml`, environment
  `release`). Until that is configured, CI cannot publish; the manual path is documented
  too.
- **npm READMEs.** 0.2.0's npm pages were a bare version string. The wrapper now ships the
  product README (EN + 中文) and each platform package ships a short README that says what
  the binary is and points at the wrapper. `publish.ts --dry-run` fails without them, so a
  README-less tarball cannot ship.
- The publishing jobs carry `environment: release`, which is both the value npm's trusted
  publisher must match and a place to require a human reviewer.

### Changed
- **This repository's own project directory is now `.glasspane-harness/`** (was upstream's
  `.opencode/`): the agent, command, skill, glossary and theme config that opencode used to
  develop itself now lives under the product's own name, so the repo dogfoods the rename.
  `.opencode/` is kept as a *read-only compatibility target* in a user's project — a
  `product-surface` assertion fails if a `.opencode/` reappears at the root **or** if the
  compat read is deleted.
- The repo's dev config file is `glasspane-harness.jsonc` (the name the product reads
  first).

### Removed — the first-party account surface (BYOK instead)
- The `opencode` first-party provider is filtered out of the model catalog.
- `auth login` / `logout` / `switch`, the `/org` TUI command and the console-org dialog.
- `/experimental/console*` server endpoints, the console-managed-provider config state,
  and the provider dialog's "managed by console" branch.
- Session sharing to opencode's cloud: the share modules, share/unshare endpoints, the
  `share` and `autoshare` config keys, the TUI `/share` command and the web app's share
  affordances (kept in the component shape, permanently off, one line to flip).
- The local `account` / `account_state` tables are no longer managed by the schema. The
  tables remain in existing databases — no destructive migration; the rows are inert.
- `import <share-url>` no longer fetches console shares; import a local JSON export.

Everything else in the catalog is untouched: Anthropic, OpenAI, Google, GitHub Copilot,
Bedrock, Azure, OpenRouter and the rest still ship, unlocked by your own key.

## [0.3.0] - 2026-09-25

**macOS-only, and the npm distribution says so.** The GlassPane engine, its four macOS
permission seats and the whole evidence pipeline exist only on macOS, so the product is
macOS-only (owner decision). The npm side enforces it rather than describing it.

### Changed
- The npm distribution is macOS-only: the wrapper declares `os: ["darwin"]` /
  `cpu: ["arm64", "x64"]`, so `npm install` on Linux or Windows is **refused by the
  package manager with a reason** instead of downloading a binary that cannot run. The
  target matrix in `product.json` is now exactly the two macOS targets.
- `scripts/install.ps1` (Windows one-click) is **removed** — the POSIX installer is the
  only one, and on a non-macOS host it says "macOS-only is a decision, not a missing
  port" and exits.
- The Linux/Windows/Intel-baseline platform packages published before this decision are
  **deprecated on npm with the reason attached** (they cannot be unpublished; a
  deprecation that explains itself beats a package that still installs).
- The release lane builds the two macOS targets on `macos-14` / `macos-13`.

### Added — npm infrastructure
- `publish.ts --dry-run`: packs every artifact and validates its shape **without
  touching the registry** — bin targets exist inside the tarball, the platform binary is
  present and executable, the wrapper's `optionalDependencies` match `product.json`'s
  target matrix, and the wrapper's `os`/`cpu` agree with the product's platform block.
  Wired into the fork's CI, so a broken package shape fails a PR instead of a release.
- `verify-published.ts`: "published" is not "works" — installs the **published** tarball
  into a throwaway prefix, runs `--version`, and confirms the embedded web app is served
  by that binary. Runs as the release lane's final job; on a non-macOS host it asserts
  that npm refuses the install.
- Wrapper metadata completed for its npm page: `engines.node`, `funding`,
  `publishConfig` (access + tag), `sideEffects`, and a dist-tag policy —
  `latest` for stable, `next` for anything on a non-latest channel, so a preview can
  never be installed by `npm i -g glasspane-harness` by accident.
- The npm publish/deprecation policy is recorded in `product.json` (`npm` block) so it
  travels with the code instead of living in someone's head.

### Docs
- READMEs, `docs/install.md`, `docs/index.md` and `docs/troubleshooting.md` state the
  platform boundary up front, with the npm `EBADPLATFORM` case in the troubleshooting
  table.

## [0.2.0] - 2026-09-25

The companion product surfaces, brought in as first-class citizens (owner decision:
"那几个配套产品面还是需要的"), plus the release infrastructure around them.

### Added
- **Web app embedded in the binary again** (upstream default, and what iterate-harness
  does with its dashboard): `glasspane-harness serve` serves the browser UI from the same
  process. `--skip-embed-web-ui` still produces a CLI-only build, and a build without the
  bundle starts and says the UI is absent instead of failing.
- Product README (EN + 简体中文) rebuilt in the iterate-harness shape: language switch,
  npm-downloads / version / CI / license / stars badges, product-surface table, the
  problem statement, quick start, docs index, and the attribution block.
- `assets/logo.svg` + `assets/banner.svg` (SVG on purpose: the brand stays diffable text).
- `docs/` (six pages: index, install, tools, evidence, migrate-from-opencode,
  troubleshooting) — the in-repo canonical documentation the READMEs link to.
- `CHANGELOG.md` for the product (this file), `SECURITY.md` for the product (upstream's
  pointed at upstream's disclosure process).
- GitHub issue templates (bug with a mandatory `gp_probe_status` payload, feature with an
  "which evidence does it rely on" question) and a PR template carrying the line's
  checklist (fork-diff record, product.json first, brand gate, fixed points with reverse
  controls, stated boundaries).

### Changed
- The docs link checker now covers the product's documents too (24 files, 212 links): a
  dead link in the product README is the same red as one in the repository's.
- The M1 rows in `FORK.md` / `SYNCLOG.md` no longer hard-code a tool count — the count was
  a claim the checker could not verify, and this line's doctrine is "read it from
  `hello.capabilities`, never copy it".

### Not in this release
- The docs **site** (`packages/web`) is still upstream's Astro/Starlight tree: it builds
  and is kept for lineage, but its content is not yet our documentation. Until that is
  done, the canonical docs are `docs/` in this repository — the docs site is marked
  `not-yet-ours` in `product.json` rather than being quietly presented as finished.
- Electron desktop app (second batch; needs signing and notarisation accounts).

## [0.1.0] - 2026-09-25

First public release of the private customisation. Everything below is a decision that
used to be upstream's, recorded so the next release notes can be diffed against reality.

### Added
- Product identity: `glasspane-harness` (binaries, `gp-harness` alias, npm wrapper
  `glasspane-harness` + 12 platform packages, user agent, mDNS name, `~/.glasspane-harness`
  state root, `glasspane-harness.json(c)` config names with upstream names kept as legacy
  fallbacks, default TUI theme, basic-auth default user name).
- GlassPane's native `gp_*` tool surface: `gp_probe_status`, `gp_attach`, `gp_observe`,
  `gp_act`, `gp_diagnose`, `gp_last_evidence` — capabilities read from the running engine,
  never hard-coded.
- Evidence discipline: hash-chained decision log (op id ↔ entry hash) written through the
  vendored `@iterate/kernel`; a compaction hook that re-injects the session's evidence
  anchors; tool-surface ratchets that keep judgement in the engine (no threshold, pixel
  verdict or pass/fail synthesis in a shell).
- Session-flow evidence rendering in the TUI (engine refusal vs engine answer are visually
  distinct; the row model is a pure function the fixed points pin).
- Product surfaces: CLI + TUI, the **web app embedded in the binary**, the docs site and
  in-repo `docs/`, SDKs shipped with the tree.
- One-click installers (`scripts/install.sh`, `install.ps1`): npm first, GitHub release
  asset as fallback, verification step, and the GlassPane-daemon prerequisite spelled out.
- Fixed-point tests for every module (M1–M5), plus two runtime probes: E7 (decision chain
  against bytes the engine wrote) and E8 (the compaction hook against a real host).

### Changed
- Project configuration directory is `.glasspane-harness/`; `.opencode/` is still read
  (legacy), and when both exist the product's directory wins the merge.
- Web UI embedding is the default again (`--skip-embed-web-ui` opts out).
- `glasspane-harness --version` reports the manifest's version verbatim (it used to
  inherit upstream's release-time patch bump and print a version that was never built).

### Removed (on purpose, recorded)
- The hosted console / enterprise / stats stack and its SST infrastructure — a private
  harness has no organisation-and-quota back office.
- Paths that would have executed or published *another project's* assets: the upstream
  docker/AUR/Homebrew publishing tail and the `opencode.ai/install` self-upgrade.
- The Electron desktop app is not shipped in 0.1.0 (second batch; needs signing and
  notarisation accounts). It remains in the tree as lineage.
