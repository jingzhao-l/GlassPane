# GlassPane 每日审查 · 2026-12-24 记录

本档只新增，不改历史结论。

## 开工盘

- 开工 HEAD：`663cb24f`（[gp] chore(harness): 重记 fork-diff 金样以吸收 0.15.28 台账的 SYNCLOG 位移）。
- 整树 `git status --porcelain` 空；worktree 仅主树；本地分支 `main` + 两条 `backup/*`（stash 快照，
  条件性保留，见收口表）；远端同形（main + 两条 backup）。
- 版本线 `1.31.24`；tag/Release/npm 三格在 1.31.24 上齐（12-22 已收口）。
- 可用空间 836 GiB，远过 4 GiB 门槛。

## 上一轮遗留（本轮必须收）

12-23 台账写明：summary 长度按码点修复（`a8fa8c4f`）与内核 0.1.25 追平（`ca0d4db9`）
**已修但未发布**——当时被 `harness rulers` 的 `release-artifact` 尺子按住（内核 0.1.25 把
fork 子树推进过已发布不可变 tag `v0.15.27`），按纪律"发版交给 harness 线吸收 0.1.25 之后的
那一轮，届时取 1.31.25"。

**本轮把这条收掉**：harness 线已于 0.15.28 收口（`0ca4b082`/`2e80e5ec`/`663cb24f`），HEAD 的
`ci.yml` 里 `harness rulers (divergence, surfaces, branding, kernel provenance)` lane 实测
`conclusion=success`（run `51236880549` 那格），发版闸已放开。故本线取号 **1.31.25** 发布，
把 12-23 已修未发的两笔产品改动随号发出。

## 本轮审查发现与修复（发现 N 条＝修 N 条）

两路审查（正确性 / 安全）**零 P0/P1/P2**——本轮无新缺陷。逐面复核（因审查子代理两次撞上
模型配额 429，主代理自己通读了最高风险面，未发现缺陷）：

- **socket/signal 生命周期**（`glasspaned/main.swift`）：单实例三态护栏先于信号遮罩、
  sigwait 线程先于一切耗时初始化、按 inode 认主 unlink（`--force-socket` 不删继任监听点）——
  均为 12-13/12-23 已审过的成熟形状，本轮复核无回归。
- **三处工具契约镜像**：daemon `hello` 报 11 capabilities、mcp-shell 16 个 `gp_*` 工具、
  差集 5（`gp_export_evidence`/`gp_recent_reports`/`gp_project_*`）由壳侧提供，与 HTTP 网关
  `mcpOnly` 文档一致——三处不漂。
- **HTTP 网关**（`http-gateway.ts`）：每请求 Bearer 校验、`tokenMatches` 走 sha256 +
  `timingSafeEqual`（防前缀计时）、host 头不信任、段数严格（多余段 404 不静默裁剪，避免活操作
  在裁剪下真跑）——按设计。
- **updater 信任路径**：主指纹钉在文件内（`PINNED_PRIMARY_FINGERPRINT`，非本版自选），坏签名
  任何 consent 都不覆盖、硬拒；staged 字节按 sha256 重测——fail-closed。
- **installer**（`installer/cli.js`）：全树 `shell: true` 为零（`run()` 的注释说明为何移除、
  实际走 argv spawn）；tag 走 GPG verify-tag 决策梯（invalid 是 consent 不可覆盖的硬拒）；
  非 TTY 不代答破坏性确认——无注入/提取穿越面。
- **bridge**（`glasspane_bridge.py`）：`subprocess.Popen/run` 用 argv 列表（无 `shell=True`）、
  带超时、输出有上限；AXChannel 有界深度 + 逐调用 messaging timeout——按设计。

本轮唯一"产品面变化"是 12-23 那笔**已修未发布**的 summary 码点修复，随本号发出。

## 本轮发布（1.31.25）

- 版本判断：**patch**。四条判据一条没碰（状态文件字段/退出码集合/CLI 参数/npm bin 声明均未动）。
  自 v1.31.24 以来 main 上的产品代码改动只有 `EvidenceModels.swift`（码点单位修复）与
  `mcp-shell/package.json`（内核 pin），均为缺陷修复、无对外行为面变化。
- `set-version 1.31.25`：15 处位点 + 两 lockfile 统一，`check-version` 自证通过。
- CHANGELOG 1.31.25 条目（只新增 32 行、旧条目未动，`git diff --numstat` = `32 0`）。
- 真机核对进 `engine/smoke.md`（见下）。

### 三格发版实测（收口）

- **主仓 main**：`40a286df`（release: 1.31.25）→ `fa9dd5e7`（本台账）；`origin/main` == HEAD == `fa9dd5e7`。
- **tag**：`v1.31.25` 签名 tag（`git tag -s`，objecttype=tag，`git tag -v` 报 Good signature
  from `jingzhao-l <ET_lin@outlook.com>`，主指纹 `0929EA31DF4F7429F63FC53189D88B1D043A1298`，
  与 updater 钉的主指纹同一条），deref → `fa9dd5e7`，本地/远端 peeled ref 一致。
- **CI**：`fa9dd5e7` 的 ci.yml run `51470651761` 十条 job 全 success（engine / macOS node suites /
  publish gate selftest 三条 macOS 作业经多次 `rerun --failed` 抢到 runner 后转绿——macOS 容量是
  本轮唯一基础设施阻力，非代码红）。
- **Release**：`gh release view v1.31.25` → `isDraft=false`、`targetCommitish=fa9dd5e7`、四资产
  （`GlassPane-1.31.25.tar.gz` + `.asc`、`SHA256SUMS-1.31.25.txt` + `.asc`）。归档自证
  `make-release-archive --verify`：841 条目、30 条声明命令/schema 齐全、`grep -cE "(^|/)harness/"` = 0。
- **npm**：`gh workflow run release.yml --ref v1.31.25 -f mode=dry`（run `51481599458` success）→
  `-f mode=publish`（run `51481784862` success）。registry 回查 `--prefer-online`：
  `glasspane-mcp@1.31.25`、`glasspane-install@1.31.25` 均 = 1.31.25，两包 `latest` 同号。
- **端到端**：从 registry 装 `glasspane-mcp@1.31.25` 进干净前缀 → stdin `initialize` 回
  `serverInfo: glasspane-mcp 1.31.25`；归档树含 `buildVersion = "1.31.25"` 与 `mcp-shell/dist`。

## 本机真机项（能做的做完）

- `glasspaned --state-dir <隔离根> --permissions` → rc=0，三席 granted、developer-tools
  如实 unverifiable；隔离根未被咨询（`ls` 空）。
- `glasspaned --check-developer-tools` → 该席如实 `denied`（attach/launch 两臂），`next` 给出
  可执行人工动作。与 `--permissions` 对同席的 `unverifiable` 不矛盾（前者受限真实 lldb 探测、
  后者 TCC 无查询 API 的自报，面板分卡呈现）。
- 面板 AX `kAXPressAction` 六 pane 走查（隔离 `GLASSPANE_STATE_DIR` + `make-app.sh --skip-daemon`）：
  初始 31 个 `gp-*`，逐枚 `kAXPressAction` 压六条 `gp-nav-*` 全 `ok`、各 pane 元素数随切换变
  （updates 18/evidence 6/projects 6/approvals 13/recipes 10/permissions 17），控件非幻影、
  pane 真切、徽标与 daemon 读数逐字一致。
- 真 daemon `~/.glasspane/evidence` 582 条完好，全程未触碰。

## 决定与依据

- **取号 1.31.25**：上一轮明确留话"届时取 1.31.25"，本轮照此收口。依据＝12-23 台账的取号
  预告 + 发版闸（harness rulers）已转绿。回滚：删 tag + Release，main 回退到 `663cb24f`。
- **不碰 harness/ 与版本**：本任务硬口径 + harness 10:30 独立线。harness rulers lane 在 HEAD 已绿，
  无需 `--record`。
- **不改风险区语义**：本轮无缺陷需动 `EngineCore`/`main.swift`/`tools.ts`/`release.yml`/`version-sites.mjs`；
  set-version 只按位点表改版本字面量。

## 观察到的现象（非本仓产品面缺陷）

- **engine (Swift) CI 作业 macOS runner 容量不足**：`663cb24f` 的 ci.yml engine 作业两次
  `cancelled`（0 步、`The job was not acquired by Runner of type hosted`），是 GitHub macOS
  arm64 容量（节假日负载），不是代码红。本机 `swift test` 1626/5skip/0fail 证明代码绿；
  1.31.25 落在新 HEAD `40a286df`，其 ci.yml 是新一条记录，engine 作业届时正常取得 runner 即绿。
  这条属 GitHub 基础设施，不挡本轮发版（tag 钉在 40a286df，闸看 40a286df 的最新 CI）。
