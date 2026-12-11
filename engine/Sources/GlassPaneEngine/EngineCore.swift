import Foundation

/// Engine orchestration: attachment state, the act pipeline (P0 spec §3.3
/// 语义细则), evidence assembly, and the bounded in-memory evidence history.
/// All observable behavior goes through RuntimeChannel, so the complete
/// walking-skeleton loop is unit-testable without accessibility permission.
public final class EngineCore {

    /// Settle interval between performing the action and the post-capture.
    public static let actSettleInterval: TimeInterval = 0.15
    /// X-10: one definition, not two. This *is* the messaging timeout `AXChannel`
    /// installs on the app element, so it is derived from that constant: a lone
    /// edit there used to leave the reported ping latency disagreeing with the
    /// real hang budget. `performanceLatencyBudgetMs` is NOT a copy of
    /// `AXChannel.treeTimeoutSeconds` despite both reading 10 s: one budgets the
    /// whole act pipeline, the other a single tree walk.
    public static let pingTimeoutMs: Double = AXChannel.messagingTimeoutSeconds * 1000
    /// Evidence packs kept in memory (P0: recent entries only, never on disk).
    public static let historyLimit = 64
    /// Performance circuit-breaker budget (P1 spec v1.1 §2.2): an act whose
    /// full pipeline exceeds this wall-clock budget is flagged so diagnosis
    /// can separate "channel slow" from "channel broken".
    public static let performanceLatencyBudgetMs: Double = 10_000
    /// In-memory snapshot retention cap (P1 spec v1.1 §1.5).
    public static let snapshotHistoryLimit = 8

    /// Label `diagnose` writes into `circuitBreaker.reason` when an archived
    /// pack's `handlerProbe.lateCount` can no longer be measured (defect 3,
    /// 2026-10-19 review) — since defect 1 (2026-10-22) also when it cannot be
    /// measured *yet*, because the grace period had not closed at read time; the
    /// basis text names which of the two, and `removingLateArrivalsBasis` is what
    /// takes the sentence back out once a later diagnose can measure. Matched by
    /// `Qoder20261019ProbeHonestyTests` and by
    /// readers of the archive; same "label: detail" shape as the
    /// `input-contamination-*` and `pixel-capture-*` labels, which Classifier
    /// also pattern-matches rather than guesses.
    public static let lateArrivalsUnmeasuredLabel = "late-arrivals-unmeasured"

    /// The act-time sibling of the sentence `diagnose` writes when it cannot refresh
    /// a late count (finding A2, 2026-10-27). One label, one owner, one removal path
    /// (`removingLateArrivalsBasis`) — which is why the text here carries **no `"; "`
    /// inside it**: that separator is what makes the split-and-rejoin lossless, and a
    /// sentence containing it would be half-removed by a later `diagnose`.
    static func appendingActTimeLateBasis(_ reason: String?) -> String? {
        let basis = "\(EngineCore.lateArrivalsUnmeasuredLabel): handlerProbe.lateCount=0 was archived at act time "
            + "while the \(Int(ProbeInbox.lateGraceSeconds))s grace after this window closed is still open, so the 0 "
            + "means nothing had landed YET rather than nothing arrived late, and T8 stays undecidable until "
            + "gp_diagnose runs after the grace elapses"
        let stripped = EngineCore.removingLateArrivalsBasis(from: reason)
        return stripped.map { $0 + "; " + basis } ?? basis
    }

    /// `capture_view` 超帧预算的 remedy。建议倍率下界是 0.1（`PngEncoding.suggestedScale`），
    /// 而 `Dispatcher.handleCaptureView` 拒绝一切 <0.1 的 scale。当建议**已经被钳在下界**时，
    /// "retry with scale: 0.1" 要么点的是调用方刚传进来的数、要么是一个 <0.1 而被拒的数——
    /// 同一次调用、同一个失败、自指死循环（A5 的形状）。那个分支老实的下一步只有分窗口/
    /// 分区域再看。判据是"建议已在下界"，不是"建议 <= 请求值"：requested=1.0 时建议 0.4 是
    /// 一条真能解决问题的重试，仍要点名它。抽成纯函数是因为端到端几乎够不到下界那一支：
    /// 0.1 只剩 1% 像素，正常截图压不超预算。
    static func payloadTooLargeRemedy(
        byteCount: Int, limit: Int, suggested: Double, requestedScale: Double
    ) -> String {
        if suggested <= PngEncoding.minScale {
            return "this capture is already at the 0.1 floor (the smallest scale this tool offers), "
                + "so retrying cannot shrink it further — capture a smaller window or a narrower "
                + "region instead; the PNG is \(byteCount) bytes against a \(limit)-byte frame "
                + "budget and no scale at or above \(PngEncoding.minScale) encodes it under that budget"
        }
        return "retry with scale: \(suggested) (smaller windows or lower scale keep the image "
            + "legible to a vision model without breaking the frame limit)"
    }

    /// A wall-clock step (NTP correction, sleep/wake) makes an elapsed-time
    /// measurement come out **negative**. The frozen schema pins
    /// `latencyMs`/`pingMs` at `minimum: 0` (kernel
    /// `schemas/evidence-pack.schema.json`, axEvent L109-112, responsiveness
    /// L152-159), so the honest options are "refuse the number" or "write a number
    /// that is not a measurement" — and absence is not available, because those
    /// keys are required. This clamps to the schema floor *and says so*, because a
    /// silent clamp is the fabricated default in the other direction: `pingMs: 0`
    /// reads as "the app answered instantly", which nobody measured.
    ///
    /// Same doctrine as `ArchiveFieldBounds` (EvidenceModels L199-233) — bound the
    /// value where the bytes are made, not at each reader — extended from lengths
    /// to elapsed times, which is the channel the 2026-10-27 review found unbounded.
    public static let clockStepUnmeasuredLabel = "wall-clock-stepped-back"

    /// Clamp one elapsed-milliseconds reading to the schema floor, and report
    /// whether that is what happened. `Double` is also guarded against `NaN`/
    /// `infinity`, which JSON cannot carry and `JSONSerialization` turns into a
    /// write failure for the whole pack.
    static func clampElapsedMs(_ raw: Double) -> (ms: Double, clamped: Bool) {
        guard raw.isFinite else { return (0, true) }
        return raw < 0 ? (0, true) : (raw, false)
    }

    /// Stack the clock-step basis onto `circuitBreaker.reason` once, naming which
    /// channels it touched. Idempotent by label (the late-arrivals precedent): a
    /// repeated `diagnose` must not accumulate copies of the same sentence.
    static func appendingClockStepBasis(_ reason: String?, channels: [String]) -> String? {
        guard !channels.isEmpty else { return reason }
        if reason?.contains(EngineCore.clockStepUnmeasuredLabel) == true { return reason }
        let basis = "\(EngineCore.clockStepUnmeasuredLabel): \(channels.joined(separator: ", ")) "
            + "came out negative because the wall clock stepped during this operation; "
            + "the archived value is the schema floor 0, not a measured duration"
        return reason.map { $0 + "; " + basis } ?? basis
    }

    /// Drop **this label's own basis** out of a stacked `circuitBreaker.reason`,
    /// leaving every other segment untouched (defect 1(d), 2026-10-22). Needed
    /// because a later `diagnose` can turn the earlier refusal into a measurement:
    /// the pack then still carries "this late count can never be verified", written
    /// by a run that could not verify it, and a stale refusal reads to an agent as
    /// "T8 is undecidable for this pack" when T8 just went red.
    ///
    /// `reason` is one segment per channel joined with `"; "` (see the `reasons`
    /// array in `act`), and `diagnose` never writes that separator inside its own
    /// basis, which is what makes this split-and-rejoin lossless rather than a
    /// rewrite of someone else's sentence.
    static func removingLateArrivalsBasis(from reason: String?) -> String? {
        guard let reason, reason.contains(EngineCore.lateArrivalsUnmeasuredLabel) else { return reason }
        let kept = reason
            .components(separatedBy: "; ")
            .filter { !$0.hasPrefix(EngineCore.lateArrivalsUnmeasuredLabel) }
        return kept.isEmpty ? nil : kept.joined(separator: "; ")
    }

    /// The one release-version literal in this target. `scripts/version-sites.mjs`
    /// keys its daemon site on exactly this line's shape, `hello` reads it, and
    /// `glasspaned --version` reads it — so the version a client sees on the socket
    /// and the version a one-shot process prints cannot drift apart.
    public static let buildVersion = "1.31.23"

    /// 兼容位：**装了 1.10.0 之前那份 updater 的机器**读暂存树时，只认「public let version
    /// 等于一个带引号的字面量」这一种形状（1.6.2 的 `updater/lib/selfcheck.js` 里那条正则
    /// 原样如此）。把这一行改成转读 static，那批机器就把每一份新树都判成
    /// `version-line-broken`：本机实测——`~/.glasspane/update-state.json` 自 2026-10-11 起
    /// 恒 `check-failed / version-line-broken`，指针还钉在 1.6.2 那份 CLI 上，自动更新这条路
    /// 对任何已装机器都是死的。
    ///
    /// 注意：这一段的注释里**不许**出现被扫描的那两种形状——`check-version`、
    /// `DaemonVersionFlagTests` 与旧读者都在原文上跑正则，注释里举一次例子就会让闸去断言
    /// 一句注释（本仓真栽过：源码扫描把注释当代码）。
    ///
    /// 两处字面量会漂——所以三件事同时成立：`scripts/set-version.mjs` 是唯一入口（两个位点
    /// 一起写）、`scripts/check-version.mjs` 两个位点都核、`DaemonVersionFlagTests` 与
    /// `updater/test/legacy-selfcheck-compat.test.mjs` 断言这两个常量同号。
    public let version = "1.31.23"
    public let protocolVersion = "0"
    public private(set) var attachedApp: AttachedApp?
    /// Currently active project (P1 spec v1.4 §1.3). Set via attach with projectId.
    public private(set) var activeProjectId: String?
    // `shutdownRequested`（S3-2）的声明与锁移到了 `activeOperationId` 旁边——同一个
    // 跨线程读批次的字段共用一把 `crossThreadStateLock`。

    private let channel: RuntimeChannel
    private let clock: () -> Date
    private let settle: () -> Void
    private var history: [EvidencePack] = []
    /// Which attachment each pack this process archived belonged to (defect 6,
    /// 2026-10-19 review). Bounded FIFO for the same reason the memory ring is
    /// capped: a long-running daemon may not grow state without limit.
    ///
    /// The frozen evidence schema (`additionalProperties: false`) has no field
    /// naming the app a pack was written against, and `attach` clears only the
    /// in-memory history, so the on-disk archive is the one surface with no app
    /// scope at all. Without this ledger `resolvedPack(operationId: nil)` handed
    /// `assert_element` the newest-mtime pack of *whatever app wrote it* — another
    /// app's "strong" attribution, another app's `signals.act`, another app's
    /// crash and AX measurements — and filed it as this attachment's.
    private var archivedUnderApp: [(operationId: String, app: AttachedApp)] = []

    /// Why the most recent `operationId`-less resolution refused the archive, or
    /// nil when it did not. A refusal here is not "nothing was found": an
    /// operation *was* found and is not this attachment's to reuse, and the
    /// caller has to be able to tell those two sentences apart.
    private var archiveFallbackRefusal: String?
    /// Recent app-state snapshots (P1 spec v1.1 §1.5); FIFO-evicted.
    private var snapshots: [AppStateSnapshot] = []
    /// Project registry (P1 spec v1.4 §1). `nil` means **this engine instance
    /// has no registry at all** — it does not open a file. C-03: the initializer
    /// used to fold `nil` into `ProjectRegistry()`, i.e. the developer's own
    /// `~/.glasspane/projects.json`, and 47 of the test call sites never passed
    /// the argument, which is how a `swift test` run replaced 71 real
    /// registrations with two fixtures. A registry-less engine answers every
    /// project lookup with `GP_E_NOT_FOUND` and says that in the message.
    public let projectRegistry: ProjectRegistry?
    /// File-persisted evidence archive (P1 spec v1.5 §9). Empty disk side
    /// when `nil` is injected — used to disable persistence in tests that
    /// assert pure in-memory behavior.
    private let evidenceStore: EvidenceStore?
    /// The state root this instance reads and writes, published in `hello` as the
    /// additive `stateRoot` key. Without it the console cannot say which root a
    /// socket serves — and `http-gateway` instructs agents to run maintenance
    /// "against the same --state-dir this socket serves", an instruction nobody can
    /// follow from a hello frame that omits it. Set by the daemon once the root is
    /// resolved; nil means "not resolved yet", which the panel shows as such.
    public var stateRootPath: String?
    /// Concurrency attribution guard (P2 spec v2.0 §15.4). Nil disables C33 —
    /// act() then behaves exactly like v1.6.
    private let attributionGuard: AttributionGuard?
    /// Progressive degradation tracker (P2 spec v2.1 §18.3). Nil disables T9 —
    /// act() then behaves exactly like v2.0.
    private let degradationTracker: DegradationTracker?
    /// Process metrics adapter feeding memory/handle signals into the tracker.
    /// Nil means those signals are absent: the joint verdict can then never
    /// reach .degrading (honest degradation instead of fake slopes).
    private let metricsProbe: ProcessMetricsProviding?
    /// Approval ledger (P5 spec v5.0 §3.5): nil disables registration and
    /// restore behaves exactly as before. Non-nil registers a high-risk record
    /// before each executed restore.
    private let approvalGate: ApprovalGate?
    /// Tier-1 probe signal slot (P5 spec v5.0 §6.4): invoked at every snapshot
    /// capture to attach a `SnapshotProbeInfo` payload. The daemon does not
    /// inject a probe (this repo ships none), so it yields nil; tests inject
    /// scripted payloads to exercise the rollback_full pipeline.
    private let snapshotProbe: (() -> SnapshotProbeInfo?)?
    /// Probe inbox (P6 spec v6.0 §5.2). Nil or connection-less means the
    /// Z5-only black-box form: handlerProbe/stateDiff stay null and act()
    /// behaves exactly like v5.0 — the honest absence is preserved verbatim.
    private let probeInbox: ProbeInbox?
    /// `probeListener` 在「没有监听者」一侧说的那一个原因，由**起这个引擎的那一段**
    /// 申报——与 `inputMonitorAbsenceReason` 同一个形状：引擎量不到自己没被起来的东西。
    ///
    /// 为什么这一句非要说：这一面缺席有三条路，而三条对 agent 的下一步**不一样**。
    /// `--no-probe` 是这一趟不想起；A-18（`main.swift:1955-1962`）是这个名字已经被
    /// 别的监听者占着，此时"给 app 接上探针"会把 app 接到**另一个**引擎上，那个引擎
    /// 记的证据不是眼前这份 `probe_status` 在回答的那一份；`server.start()` 抛则是
    /// 想起而没起来。没有申报时只说量到的那一句（这个进程没有监听者），不猜原因——
    /// 一个编出来的原因与一个没有原因的缺席，是同一件事的两种说法，都不诚实。
    public enum ProbeListenerAbsence: String, Equatable {
        case noProbeFlag = "--no-probe"
        case nameOwnedByAnotherListener = "name owned by another listener"
    }
    private let probeListenerAbsence: ProbeListenerAbsence?
    /// TCC 席位自报钩子（P1 spec v1.2 §11.2）：daemon 注入自身探针，`hello`
    /// 因此带上 `identity` + `permissions`，让设置面板读到的是**授权主体
    /// （daemon 进程）**的状态而非面板进程的。缺省 nil 表示不上报（旧行为，
    /// 面板据此如实降级为"未验证"，不猜测）。
    private let permissionsReport: (() -> DaemonPermissionSnapshot?)?
    /// A-08: why this instance has **no** `attributionGuard`, stated by the
    /// daemon that built it (`--no-c33`, or the event tap could not be created).
    ///
    /// Without a guard the contamination of an act window is not measured, and
    /// the archive used to record that as `contaminated: false` + `.soft` while
    /// the sibling path — a tap that stops mid-window — records the conservative
    /// `true` + `.weak`. One state, two conclusions, and the lying one was the
    /// artifact. With a reason supplied both paths now answer the same way;
    /// `nil` stays only where no daemon made the claim (an engine built by a
    /// test), and the act response says so instead of inventing a cause.
    private let inputMonitorAbsenceReason: String?
    /// R3-1: the operator's **declaration** that no human input reaches this
    /// machine during the window (`--unattended-window`). It is not a
    /// measurement, and it can never override one: it changes the verdict only
    /// where nothing was watched at all, so a window with an observed human
    /// event stays `contaminated: true` no matter what was declared.
    ///
    /// Why a declaration is allowed to stand where a measurement may not: the
    /// `contaminated: true` that an unwatched window produces is an *inference*
    /// from the absence of a channel ("we cannot rule it out"), not a fact the
    /// daemon observed. A maintenance run — a smoke harness, a CI box, a headless
    /// host — knows something the daemon does not: that there is nobody at the
    /// keyboard. Without that third input, the strongest attribution level
    /// (`.strong`, P6 §2.3) is unreachable for every daemon started with
    /// `--no-c33`, which is exactly how the only end-to-end probe gate
    /// (`engine/.p6_smoke.py`) was pinned red: it asserted a `.strong` canary
    /// against a daemon that could only ever answer `.weak`. The declaration is
    /// recorded in the archive as a declaration (`contaminationBasis`), so a
    /// reader can always tell "nobody was there" from "somebody watched and saw
    /// nothing".
    private let declaresUnattendedWindow: Bool
    /// C33 这张通道**订阅了哪些事件种类**（见 `act` 里 `contaminationBasis` 那段）。
    ///
    /// 默认取自 `CGEventInputMonitor` 的名单——daemon 的操作权监测源就是它，而那份名单
    /// 同时生成 tap 的蒙版，所以"句子里说的种类"与"系统会投递的种类"是同一份数据。
    /// 用别的输入源嵌入本引擎的调用方要自己申报：一个不申报种类的源得到的是一句
    /// "没有量到种类"，而不是替别人的蒙版作保。
    private let inputEventKindsProvider: () -> [String]
    /// A-01: per-snapshot record of a checkpoint export that **ran and failed**,
    /// keyed by snapshotId, so `restore(mode: rollback_full)` can distinguish
    /// "this snapshot has no probe payload because nothing was exported" from
    /// "the probe answered and the answer was unusable". Bounded with the
    /// snapshot ring it belongs to.
    private var checkpointExportFailures: [String: String] = [:]
    /// 上一次证据**落盘失败**（R1-07）。`EvidenceStore.write` 返回 Bool，`persist()`
    /// 过去把它丢掉：档案没落盘时响应照旧带 `evidenceId`，整段审计只在内存 64
    /// 环里、重启即蒸发。写盘仍按规范不抛（v1.5 §11.2），失败改由这个面表达。
    public struct EvidencePersistenceFailure: Equatable {
        public let operationId: String
        public let directory: String
        public let at: String
    }
    public private(set) var lastEvidencePersistenceFailure: EvidencePersistenceFailure?
    /// 最近一次 act 实测到的污染输入（R1-09）。冻结的 evidence schema 是
    /// strictObject，装不下这些事件，所以它们走 act 响应与 `hello` 的增量键。
    public struct ContaminationRecord: Equatable {
        public let operationId: String
        public let events: [InputEvent]
    }
    public private(set) var lastContamination: ContaminationRecord?
    /// 此刻正在持有操作权的那一次 act 的 operationId；没有 in-flight act 时为 nil。
    /// 唯一的读者是收尾路径（`glasspaned` 的 SIGTERM/SIGINT waiter）：被打断的那一次 act
    /// 不会留下档案，所以"少了一份证据"必须由日志具名说出来的那个 id 来说。
    /// 刻意不进 `hello`、不进证据包——它不是对外能力，是本次进程自己的一次在途事实。
    ///
    /// S3-2（每日 2026-10-29）：这个字段与 `shutdownRequested` 从前都是裸的
    /// `public private(set) var`，waiter/socket 线程在读、service 线程在写——修前 TSan
    /// 报两条 race（`act` 的写 :906/:895 vs 测试线程读；`shutdown()` 的写 vs
    /// `SocketServer.serve` 循环顶部 :305 的读）。轻则收尾那句"是被打断不是没产出"
    /// 报上错误的号，重则读到刚释放的 buffer、收尾变 SIGSEGV。读写从此收进同一把锁；
    /// 对外读数面保留原名（计算属性），收尾路径走 `inFlightOperationId()`。
    private let crossThreadStateLock = NSLock()
    private var _activeOperationId: String?
    private var _shutdownRequested = false

    public var activeOperationId: String? {
        crossThreadStateLock.lock()
        defer { crossThreadStateLock.unlock() }
        return _activeOperationId
    }

    /// waiter 侧的取值方法（`glasspaned/main.swift` 的 SIGTERM/SIGINT 收尾唯一的读者）。
    /// 与属性同一个事实源、同一把锁——两问答案不许分叉。
    public func inFlightOperationId() -> String? { activeOperationId }

    public var shutdownRequested: Bool {
        crossThreadStateLock.lock()
        defer { crossThreadStateLock.unlock() }
        return _shutdownRequested
    }

    private func setActiveOperationId(_ operationId: String?) {
        crossThreadStateLock.lock()
        _activeOperationId = operationId
        crossThreadStateLock.unlock()
    }

    private func markShutdownRequested() {
        crossThreadStateLock.lock()
        _shutdownRequested = true
        crossThreadStateLock.unlock()
    }

    /// `humanInputEvents` 的投递上限；`humanInputEventCount` 始终是真实总数
    /// （样本可截断，计数不截断）。
    public static let humanEventWireLimit = 32
    /// Busy-input retry budget before surfacing GP_E_BUSY_INPUT.
    public static let idleRetryCount = 5
    /// Interval between busy-input retries.
    public static let idleRetryInterval: Double = 0.05
    /// op_end → window-close drain slack for probe-delivered state diffs.
    public static let probeEndDrainSeconds: TimeInterval = 0.06

    public init(
        channel: RuntimeChannel,
        clock: @escaping () -> Date = { Date() },
        settle: (() -> Void)? = nil,
        projectRegistry: ProjectRegistry? = nil,
        evidenceStore: EvidenceStore? = nil,
        attributionGuard: AttributionGuard? = nil,
        degradationTracker: DegradationTracker? = nil,
        metricsProbe: ProcessMetricsProviding? = nil,
        approvalGate: ApprovalGate? = nil,
        snapshotProbe: (() -> SnapshotProbeInfo?)? = nil,
        probeInbox: ProbeInbox? = nil,
        probeListenerAbsence: ProbeListenerAbsence? = nil,
        permissionsReport: (() -> DaemonPermissionSnapshot?)? = nil,
        inputMonitorAbsenceReason: String? = nil,
        declaresUnattendedWindow: Bool = false,
        inputEventKindsProvider: (() -> [String])? = nil
    ) {
        self.channel = channel
        self.clock = clock
        self.settle = settle ?? { Thread.sleep(forTimeInterval: EngineCore.actSettleInterval) }
        self.projectRegistry = projectRegistry
        self.evidenceStore = evidenceStore
        self.attributionGuard = attributionGuard
        self.degradationTracker = degradationTracker
        self.metricsProbe = metricsProbe
        self.approvalGate = approvalGate
        self.snapshotProbe = snapshotProbe
        self.probeInbox = probeInbox
        self.probeListenerAbsence = probeListenerAbsence
        self.permissionsReport = permissionsReport
        self.inputMonitorAbsenceReason = inputMonitorAbsenceReason
        self.declaresUnattendedWindow = declaresUnattendedWindow
        // 默认就是这张 tap 的名单：daemon 的操作权监测源是 `CGEventInputMonitor`，而它的
        // 蒙版由同一份表生成。没有守卫的引擎不会走到那句話（见 `contaminationBasis` 的
        // 未监测分支），所以这里不需要为它另造一份说法。
        self.inputEventKindsProvider = inputEventKindsProvider ?? { CGEventInputMonitor.monitoredEventKinds }
    }

    // MARK: - ISO-8601 timestamp

    private static let isoFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    private func nowISO() -> String {
        Self.isoFormatter.string(from: clock())
    }

    // MARK: - Methods (P0 spec §3.3)

    public func hello() -> [String: Any] {
        var payload: [String: Any] = [
            "engine": "glasspaned",
            "version": version,
            "protocolVersion": protocolVersion,
            "pid": Int(ProcessInfo.processInfo.processIdentifier),
            "capabilities": EngineMethod.capabilityWireNames
        ]
        if let stateRootPath {
            payload["stateRoot"] = stateRootPath
        }
        // P8's other half. `glasspaned --approval-verify` can only ever report the
        // ledger as this one-shot process sees it — it reads the file and never
        // appends, so `persistFailed` there is structurally nil. The instance that
        // CAN fail to persist is the running daemon, and until now that fact died
        // inside it: the panel could print 「签名链完整」 about a chain whose newest
        // record never reached disk. `hello` is where a caller can ask.
        if let persistFailure = approvalGate?.persistFailed {
            payload["approvalPersistFailed"] = persistFailure
        }
        // P1 v1.2 §11.2：带上 daemon 自身的授权主体与四类席位（未注入钩子时
        // 整段省略——面板据此如实显示"未验证"，不以面板进程的权限冒充）。
        if let snapshot = permissionsReport?() {
            payload["identity"] = snapshot.subject.wireValue
            payload["permissions"] = snapshot.permissionsWire
        }
        // R1-07 / R1-09：两个"已经测到但冻结证据 schema 装不下"的事实走同一
        // 先例（hello 的增量可选键，方法表未变，旧客户端忽略即可）。
        // 读者现状，如实记录（A-12）：本仓库里**没有**这两个键的消费者。面板走
        // `DaemonProbe.parseHelloResponse`，它只挑 version/protocolVersion/pid/
        // identity/permissions 五个字段；协议方法表里也没有 `gp_hello` 工具，
        // 所以面板与 gp_act 都读不到它们。两键的同一事实另有两条**有读者**的
        // 出口：act 响应的 `evidencePersisted` / `humanInputEvents`，以及
        // `lastEvidencePersistenceFailure` / `lastContamination`（本类属性）。
        // 保留键本身不是为了兼容既有读者，而是给任何直接读 socket 帧的对端；
        // 接线一个真读者属于后续批次。
        if let failure = lastEvidencePersistenceFailure {
            payload["evidencePersistenceError"] = [
                "operationId": failure.operationId,
                "directory": failure.directory,
                "at": failure.at,
                "message": "the last evidence archive write failed; that operation exists only in the bounded in-memory history and is lost on daemon restart",
                "remedy": "make the evidence directory writable and check its free space (the archive directory is reported above), then re-run the operation; until then treat evidenceId values as non-durable"
            ]
        }
        if let contamination = lastContamination {
            payload["contamination"] = [
                "operationId": contamination.operationId,
                "count": contamination.events.count,
                "events": Self.humanEventsWire(contamination.events),
                "message": "human input events measured inside the last act window (attribution weak + contaminated=true)"
            ]
        }
        return payload
    }

    public func attach(bundleId: String?, pid: pid_t?, projectId: String? = nil) throws -> [String: Any] {
        // R1-01: the state transition is atomic. `channel.attach` rebinds the
        // AX target for the whole daemon, so the projectId is resolved against
        // the *requested* target BEFORE that rebind, and the checks that need
        // the resolved app roll the channel back on every throw. Before this, a
        // rejected projectId left the channel pointed at app B while
        // `attachedApp` still named app A: the next act went into the app the
        // user believes is untouched, with crash signals from B and attribution
        // recorded for A.
        let entry: ProjectEntry?
        if let projectId {
            let registry = try requireRegistry()
            guard let found = registry.get(projectId) else {
                throw GPError(code: .notFound, message: "unknown projectId \(projectId)")
            }
            if let mismatch = Self.projectTargetMismatch(
                projectId: projectId, entry: found, bundleId: bundleId, pid: pid
            ) {
                throw mismatch
            }
            // A-14 belt, checked *before* the channel rebinds so the refusal
            // cannot leave the AX target pointed at an app nobody approved
            // (same atomicity rule as R1-01).
            if let refusal = Self.evidenceStorageRefusal(projectId: projectId, entry: found) {
                throw refusal
            }
            entry = found
        } else {
            entry = nil
        }

        let previousApp = attachedApp
        let app: AttachedApp
        do {
            app = try channel.attach(bundleId: bundleId, pid: pid)
        } catch let error as ChannelError {
            throw EngineCore.map(error)
        }

        // Attaching by pid says nothing about bundleId and attaching by bundleId
        // says nothing about a moved pid: the resolved app can still contradict
        // the registry entry. That rejection must not outlive the rebind.
        if let projectId, let entry, let mismatch = Self.projectMismatch(
            app: app, projectId: projectId, entry: entry
        ) {
            throw restoreChannel(afterFailed: mismatch, previous: previousApp)
        }

        // State commit happens only after every check passed. The stickiness of
        // `activeProjectId`/store directory on a projectId-less attach is the
        // existing (registered A-2) semantics and is deliberately untouched.
        if let projectId {
            activeProjectId = projectId
        }
        // The stored path was vetted by `evidenceStorageRefusal` before the
        // rebind; the only fall-through left is a project that never named one
        // (spec v1.5 §9.3). The directory is **reset on every attach**: a
        // project without an `evidenceStoragePath` returns the store to its
        // default directory, otherwise "attach A (has path) then attach B (no
        // path)" keeps writing B's evidence into A's archive — cross-project
        // cross-write, and the attribution is wrong on the record (v1.5 §9.3).
        if let evidenceStore {
            if let dir = entry?.evidenceStoragePath {
                evidenceStore.setDirectory(dir)
            } else {
                evidenceStore.useDefaultDirectory()
            }
        }
        // Re-attach to the same app is idempotent; a different app
        // invalidates the evidence history and the degradation window
        // (T9 traces are scoped to the app-under-test session, §18.3).
        if attachedApp != app {
            attachedApp = app
            history.removeAll()
            degradationTracker?.reset()
        }
        return attachResult(app)
    }

    /// Every project surface goes through here, so "no registry" and "registry
    /// unreadable" are both answered instead of being silently treated as an
    /// empty table.
    ///
    /// B-1 read half: a registry that could not be loaded reads as an empty
    /// table, so answering "unknown projectId" from it would be a fabricated
    /// negative — the registration may exist and be perfectly attachable. The
    /// refusal says what was measured instead (nothing), with the repair path.
    /// C-03 adds the other absence: an engine built without a registry has no
    /// file to be wrong about, and says that rather than opening one.
    private func requireRegistry() throws -> ProjectRegistry {
        guard let projectRegistry else {
            throw GPError(
                code: .internalError,
                message: "no project registry is configured for this engine instance, so no projectId can be resolved and nothing can be registered — this is not an answer about \(EngineCore.redactHome(ProjectRegistry.defaultProjectsPath)): nothing was read and nothing was written",
                remedy: Self.noRegistryRemedy
            )
        }
        guard !projectRegistry.loadFailed else {
            throw GPError(
                code: .internalError,
                message: "the daemon cannot answer any project lookup: \(projectRegistry.unreadableReport ?? "projects.json is unreadable"), so the \(projectRegistry.count) entries it holds are not the registered set",
                remedy: projectRegistry.unreadableRemedy
            )
        }
        return projectRegistry
    }

    /// The one answer every surface gives for a registry-less engine, so the
    /// lookup refusal and the list note cannot drift apart.
    static let noRegistryRemedy = "call the daemon started by `glasspaned` (it always configures a registry) and check what it sees with `\(DaemonInvocation.command) --list-projects`; attaching without projectId also works — that path needs no registry at all"

    // MARK: - Evidence archive location (A-14: the daemon is the last line)

    /// Trees that are never project data, checked against the *resolved* path.
    /// Mirrors `PROTECTED_SUBTREES` in mcp-shell/src/project-registry.ts: that
    /// guard only sees writes made through the shell, so a project registered
    /// before it existed — or by any other writer of projects.json — can still
    /// name one of these, and the daemon both writes evidence into the
    /// directory and deletes expired entries out of it.
    static let systemOwnedStorageTrees: [String] = [
        "/System", "/Applications", "/Library", "/private/etc",
        "/usr", "/bin", "/sbin", "/dev",
    ]

    /// Listed explicitly because `realpath` maps `/tmp` onto `/private/tmp`, a
    /// two-component path the generic "top-level directory" rule lets through.
    static let sharedScratchStoragePaths: [String] = [
        "/tmp", "/private/tmp", "/private/var/tmp",
    ]

    /// APFS firmlink: `realpath` reports data-resident paths as
    /// `/System/Volumes/Data/...`. Un-map it before the location rule, or every
    /// real path under the user's home reads as "inside /System".
    static let firmlinkPrefix = "/System/Volumes/Data"

    /// Why the stored shape itself is unusable, or nil. Pure — no filesystem.
    static func storedPathShapeDefect(_ stored: String) -> String? {
        guard stored.hasPrefix("/") else { return "is not an absolute path" }
        for component in stored.split(separator: "/", omittingEmptySubsequences: true)
        where component == "." || component == ".." {
            return "contains a \"\(component)\" component"
        }
        return nil
    }

    /// Why a *resolved* location is unusable, or nil when it is. Pure, so the
    /// whole rule set is testable without touching the filesystem.
    static func resolvedStoragePathDefect(
        resolved: String, home: String = NSHomeDirectory()
    ) -> String? {
        let stripped = stripFirmlink(resolved)
        let components = stripped.split(separator: "/", omittingEmptySubsequences: true)
        if components.isEmpty { return "the filesystem root" }
        // Subtree-matched, exactly like `systemOwnedStorageTrees` below. It used
        // to be `sharedScratchStoragePaths.contains(stripped)` — an equality
        // test — so `/private/tmp/x` passed here while the MCP shell (which
        // treats the same names as trees) refused it: the round that unified the
        // two *lists* left the *matching* apart, and a shared scratch directory
        // one level down is the same exposure as the directory itself.
        for scratch in sharedScratchStoragePaths
        where stripped == scratch || stripped.hasPrefix(scratch + "/") {
            return "inside the world-writable shared scratch directory \(scratch)"
        }
        if components.count == 1 { return "the top-level directory /\(components[0]) of the boot volume" }
        if components[0] == "Volumes", components.count == 2 { return "the root of a mounted volume" }
        for tree in systemOwnedStorageTrees where stripped == tree || stripped.hasPrefix(tree + "/") {
            return "inside the system-owned tree \(tree)"
        }
        let strippedHome = stripFirmlink(home)
        if stripped == strippedHome { return "the current user's home directory itself" }
        if stripped == "\(strippedHome)/Library" || stripped.hasPrefix("\(strippedHome)/Library/") {
            return "inside the current user's Library folder"
        }
        // Somebody else's home, and the shared one. The MCP shell has refused
        // these since B-13 while the daemon's list-based rule let them through,
        // so the same stored value passed the process that *writes*
        // `projects.json` and failed the one that archives into the directory —
        // the split this round is closing (J). This stays a name rule (pure, so
        // the whole set is testable without a filesystem); the ownership and
        // world-writable checks the shell performs need `stat` and are recorded
        // as the remaining gap, not silently claimed here.
        if components[0] == "Users", components.count >= 2 {
            let owner = String(components[1])
            if owner == "Shared" {
                return "the shared home tree /Users/Shared, which every local account can read"
            }
            if "/Users/" + owner != strippedHome {
                return "another user's home directory (/Users/\(owner))"
            }
        }
        return nil
    }

    static func stripFirmlink(_ path: String) -> String {
        if path == firmlinkPrefix { return "/" }
        if path.hasPrefix(firmlinkPrefix + "/") {
            return "/" + path.dropFirst(firmlinkPrefix.count + 1)
        }
        return path
    }

    /// `realpath` of the nearest existing ancestor with the not-yet-created tail
    /// re-appended (the sibling of `resolveExistingAncestor` in
    /// mcp-shell/src/project-registry.ts), so a link above the archive is judged
    /// on where it lands. nil = unmeasurable, and unmeasurable is refused.
    static func resolveStoragePath(_ stored: String) -> String? {
        var cursor = URL(fileURLWithPath: stored, isDirectory: true)
        var missingTail: [String] = []
        while true {
            do {
                let values = try cursor.resourceValues(forKeys: [.canonicalPathKey])
                guard let canonical = values.canonicalPath else { return nil }
                var url = URL(fileURLWithPath: canonical, isDirectory: true)
                for component in missingTail.reversed() {
                    url = url.appendingPathComponent(component, isDirectory: true)
                }
                return url.path
            } catch {
                let parent = cursor.deletingLastPathComponent()
                if parent.path == cursor.path { return nil }
                missingTail.append(cursor.lastPathComponent)
                cursor = parent
            }
        }
    }

    /// Why a location is not safely ours to archive into, judged by **ownership**
    /// on the nearest existing ancestor.
    ///
    /// The name rules in `resolvedStoragePathDefect` are a deny list; a deny list
    /// only ever covers what somebody thought to name. Measured on this machine:
    ///   * a real per-user temp dir (`getconf DARWIN_USER_TEMP_DIR`) is
    ///     `drwx------` owned by the user — admissible, and this must not refuse it;
    ///   * `/Users/Shared` is `drwxrwxrwt` owned by root — world-writable, so a
    ///     pack written "into a directory nobody owns" is readable-and-replaceable
    ///     by every local account;
    ///   * `/private/var/folders` is `drwxr-xr-x` owned by root, so a *fabricated*
    ///     `<folders>/<zz>/<zy>/T/<name>` path (which the name rules let through,
    ///     since `/T/` looks private) has no ancestor this process owns at all.
    ///
    /// That last case is a deliberate change to a previously-accepted shape: the
    /// MCP shell already refuses it (`project-registry.ts` ownership rule, tested
    /// at `project-registry.test.mjs:494`), and the daemon accepting what the
    /// write path refuses is the same split R4/J has been closing. The asymmetry
    /// was never safe — evidence archives are the audit trail, and one written
    /// into a directory another account can write can be edited by that account.
    ///
    /// Not pure (it stats the filesystem), so it is a separate predicate from
    /// `resolvedStoragePathDefect`, which stays a pure name rule the whole table
    /// can be tested against without touching disk.
    ///
    /// Two outcomes of a `stat` are not one absence. Measured on this machine:
    /// a path that is not there fails with `NSCocoaErrorDomain` 260 (POSIX ENOENT)
    /// while a path behind a directory the process may not search fails with 257
    /// (EACCES) — including the case where *nothing* under that directory can be
    /// named. The loop used to fold both into an empty attribute set and climb to
    /// the parent, so an unsearchable ancestor quietly certified everything below
    /// it. That is the same mistake the ledger fix made in the other direction
    /// ("cannot read" reported as "private"): the check's answer has to be about
    /// what it saw.
    static func ownabilityDefect(path: String) -> String? {
        var cursor = URL(fileURLWithPath: path, isDirectory: true)
        while true {
            let attributes: [FileAttributeKey: Any]
            do {
                attributes = try FileManager.default.attributesOfItem(atPath: cursor.path)
            } catch let failure as NSError where failure.domain == NSCocoaErrorDomain
                && failure.code == NSFileReadNoSuchFileError {
                attributes = [:]  // genuinely not there: ask the directory above it
            } catch let failure as NSError {
                return "\(redactHome(cursor.path)) cannot be examined (\(failure.domain) \(failure.code)), "
                    + "so nothing here can say who would be able to write into it"
            } catch {
                return "\(redactHome(cursor.path)) cannot be examined (unclassified stat failure), "
                    + "so nothing here can say who would be able to write into it"
            }
            if !attributes.isEmpty {
                guard let number = attributes[.posixPermissions] as? NSNumber else {
                    return "\(redactHome(cursor.path)) exists but its permissions cannot be read"
                }
                let mode = Int(truncating: number)
                if mode & 0o022 != 0 {
                    return "\(redactHome(cursor.path)) is writable by group or other (mode "
                        + String(format: "%04o", mode) + "), so an evidence pack under it is not tamper-evident"
                }
                // 读不到主人就说不出主人是谁：从前这里 `?? -1`，于是"属性缺席"既触发了拒绝、
                // 又把一个从没量过的 `uid -1` 写进了句子（与上面 `.posixPermissions` 那一支
                // 的"exists but its permissions cannot be read"同一条规矩，2026-11-05 复审 R-13）。
                guard let owner = attributes[.ownerAccountID] as? NSNumber else {
                    return "\(redactHome(cursor.path)) exists but its owner cannot be read, "
                        + "so nothing here can say whether this process owns it"
                }
                if owner.intValue != Int(getuid()) {
                    return "\(redactHome(cursor.path)) is owned by uid \(owner.intValue), not this process (uid \(getuid()))"
                }
                return nil
            }
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path {
                return "\(redactHome(path)) has no existing ancestor this process can examine"
            }
            cursor = parent
        }
    }

    /// Everything wrong with a stored `evidenceStoragePath` (nil = adoptable).
    /// Public because the `glasspaned` maintenance CLI is a second *deleting*
    /// reader of the same stored value and must apply this exact rule (A-07).
    public static func evidenceStoragePathDefect(_ stored: String) -> String? {
        if let shape = storedPathShapeDefect(stored) { return shape }
        guard let resolved = resolveStoragePath(stored) else {
            return "cannot be located (`realpath` failed all the way up its path), and the daemon will not archive into or prune a directory it cannot resolve"
        }
        if let nameDefect = resolvedStoragePathDefect(resolved: resolved) { return nameDefect }
        // Ownership last: it is the one step that touches disk, and it answers the
        // question the deny list cannot — "is this directory ours to archive into".
        return ownabilityDefect(path: resolved)
    }

    /// The refusal, worded so the caller sees both honest options: fix the
    /// registration, or attach without a project.
    public static func evidenceStorageRefusal(projectId: String, entry: ProjectEntry) -> GPError? {
        guard let stored = entry.evidenceStoragePath else { return nil }
        guard let defect = evidenceStoragePathDefect(stored) else { return nil }
        return GPError(
            code: .badParams,
            message: "project \(projectId) stores evidenceStoragePath \"\(redactHome(stored))\", which \(defect). The daemon writes evidence files into that directory and deletes expired ones out of it, so it refuses to adopt the stored value — and it will not quietly archive somewhere else while reporting this project's path either.",
            remedy: evidenceStorageRemedy
        )
    }

    /// A path echoed onto the wire keeps the account name out of it.
    ///
    /// WHY. `Dispatcher.swift`'s own rule is that this frame reaches any same-user process
    /// holding the socket *and the opt-in loopback gateway, which other local accounts can
    /// address with one bearer token*. A registered archive directory is almost always under
    /// the user's home, so printing it verbatim publishes the account name across accounts —
    /// the same reason `gp_last_evidence`'s late-reply note names the state root's *shape*
    /// rather than its bytes. `~` keeps every fact the caller needs to act (which subtree,
    /// which defect) and drops the one the caller can already read from their own registry.
    static func redactHome(_ path: String, home: String = NSHomeDirectory()) -> String {
        let strippedHome = stripFirmlink(home)
        if path == strippedHome { return "~" }
        if path.hasPrefix(strippedHome + "/") { return "~" + path.dropFirst(strippedHome.count) }
        return path
    }

    /// 把**长句里任意位置**出现的主目录折成 `~`。
    ///
    /// 为什么 `redactHome` 不够：Foundation 的 `NSError.description` 自带
    /// `UserInfo={NSFilePath=/Users/<账号>/…}`，主目录在句子中间而不是开头，`hasPrefix`
    /// 那一支永远走不到（2026-11-05 复审量到的：拒绝报文折过了，紧跟其后的那句
    /// `(Error Domain=… NSFilePath=/Users/ethanlin/…)` 又把账号名原样带了回去）。
    /// 只用于**散文**；命令位仍走真路径，由 `DailyRound20261105RemedyWordUsableTests` 钉着。
    static func redactHomeWithin(_ text: String, home: String = NSHomeDirectory()) -> String {
        let strippedHome = stripFirmlink(home)
        guard !strippedHome.isEmpty else { return text }
        return text.replacingOccurrences(of: strippedHome, with: "~")
    }

    /// 错误描述进报文之前先过一遍上面那一条。
    static func described(_ error: Error) -> String {
        redactHomeWithin("\(error)")
    }

    /// A project that never named a directory owns no archive. Pruning
    /// `EvidenceStore.defaultDirectory` in its place would delete from an
    /// archive the caller never pointed at.
    public static func noArchiveRefusal(projectId: String) -> GPError {
        GPError(
            code: .badParams,
            message: "project \(projectId) has no evidenceStoragePath, so it owns no evidence archive of its own; the shared default directory (\(EngineCore.redactHome(EvidenceStore.defaultDirectory))) is not its substitute and nothing was deleted",
            remedy: "name the archive you mean instead of leaving the target implicit. This project's own: gp_project_set with \"evidenceStoragePath\": \"\(evidenceStorageExample)\" and then restart the background service (`launchctl kickstart -k gui/$(id -u)/com.glasspane.daemon`) so it reloads projects.json. The shared archive: `\(DaemonInvocation.command) --prune-evidence --older-than <days>` with no `--project` — that is the process which owns it; an engine instance built without one has no shared archive to fall back to and says so, and leaving projectId out of a call on such an instance deletes nothing."
        )
    }

    /// The same rule seen from the other side: an engine that was handed **no
    /// archive** owns no directory to prune or to measure. `pruneEvidence` used
    /// to fold that absence into `EvidenceStore.defaultDirectory` and delete
    /// aged entries from the shared archive, which is the substitution
    /// `noArchiveRefusal` already refuses for a project that named no directory
    /// — and the textual isolation gate cannot see it, because the shared
    /// archive is reached by *omitting* an argument rather than by naming a
    /// path token. "No store injected" means no disk side effect.
    ///
    /// Public for the same reason as `noArchiveRefusal`: the words are a
    /// contract a test pins by equality, and they have to send the agent to the
    /// surface that *does* own the shared archive — `glasspaned --prune-evidence`
    /// with no `--project` — instead of to a store this instance lacks.
    public static func noStoreArchiveRefusal() -> GPError {
        GPError(
            code: .badParams,
            message: "this engine instance has no evidence archive injected, so it has no directory to prune or measure: the shared default directory (\(EngineCore.redactHome(EvidenceStore.defaultDirectory))) is not its substitute and nothing was deleted",
            remedy: "name the archive you mean. Either give this instance one where it is built — EngineCore(evidenceStore:) with a store over a directory, the way the background service injects EvidenceStore.at(stateRoot:) with the root --state-dir named (or the home default when nothing was named) — or scope the call to a project that owns one: gp_project_set {\"projectId\": \"<that prj_…>\", \"displayName\": …, \"bundleId\" or \"pid\": …, \"evidenceStoragePath\": \"\(evidenceStorageExample)\"} (repeat the project's other fields — the update replaces them), restart the background service so it reloads projects.json (`launchctl kickstart -k gui/$(id -u)/com.glasspane.daemon`), then call again with that projectId. To prune the shared archive itself use the process that owns it: `\(DaemonInvocation.command) --prune-evidence --older-than <days>`, after looking at what is there with `\(DaemonInvocation.command) --evidence-stats` and counting without deleting via `--dry-run`"
        )
    }

    /// The single resolution of "which archive directory does this project
    /// own", or the refusal that says why none may be touched. Shared by
    /// `pruneEvidence` (the embedded Swift API — it has no wire method, see the
    /// REACHABILITY marker on it) and `glasspaned --prune-evidence` /
    /// `--evidence-stats --project` (A-07/C-06): the half that deletes used to
    /// hand the stored value straight to `EvidenceStore` while `attach` refused
    /// to adopt the same value.
    public static func projectArchiveDirectory(
        projectId: String, entry: ProjectEntry
    ) -> Result<String, GPError> {
        if let refusal = evidenceStorageRefusal(projectId: projectId, entry: entry) {
            return .failure(refusal)
        }
        guard let stored = entry.evidenceStoragePath else {
            return .failure(noArchiveRefusal(projectId: projectId))
        }
        return .success(stored)
    }

    static let evidenceStorageExample = "/Users/you/work/notes-app/.glasspane/evidence"

    /// The same remedy for whichever of the three path fields was refused.
    ///
    /// `evidenceStorageRemedy` spells its own key exactly once (pinned by
    /// `EngineCoreTests.testAllThreePathFieldsAreCheckedAtWriteTimeAndTheRemedyNamesTheRightOne`),
    /// so naming the rejected field here is a substitution on that single
    /// occurrence rather than a second copy of the sentence that could drift. An
    /// agent told to re-set `evidenceStoragePath` after `recipeConfigPath` was
    /// refused would run a command that changes nothing about its own error.
    public static func pathRemedy(field: String) -> String {
        evidenceStorageRemedy.replacingOccurrences(of: "\"evidenceStoragePath\":", with: "\"\(field)\":")
    }

    public static let evidenceStorageRemedy = "re-point the registration at a project-owned directory and reload: gp_project_set with {\"projectId\": \"<that prj_…>\", \"displayName\": …, \"bundleId\" or \"pid\": …, \"evidenceStoragePath\": \"\(evidenceStorageExample)\"} (repeat the project's other fields — the update replaces them), then restart the background service, which read projects.json once at startup: `launchctl kickstart -k gui/$(id -u)/com.glasspane.daemon`. Attaching without projectId is the other honest choice: the daemon then keeps its own archive directory instead of adopting this project's."

    /// 注册表条目与**请求参数**的对照（`channel.attach` 之前，R1-01）。
    /// 只能判断两侧都给出了同一个字段的情形；跨字段（attach by pid vs
    /// entry.bundleId）留给 `projectMismatch`。
    private static func projectTargetMismatch(
        projectId: String, entry: ProjectEntry, bundleId: String?, pid: pid_t?
    ) -> GPError? {
        if let expectedBundleId = entry.bundleId, let bundleId, expectedBundleId != bundleId {
            return GPError(
                code: .badParams,
                message: "projectId \(projectId) expects bundleId '\(expectedBundleId)' but attach requested '\(bundleId)'"
            )
        }
        if let expectedPid = entry.pid, let pid, expectedPid != pid {
            return GPError(
                code: .badParams,
                message: "projectId \(projectId) expects pid \(expectedPid) but attach requested pid \(pid)"
            )
        }
        return nil
    }

    /// 注册表条目与**已解析 app**的对照（`channel.attach` 之后，R1-01）；
    /// 错误码与文案沿用既有口径。
    private static func projectMismatch(
        app: AttachedApp, projectId: String, entry: ProjectEntry
    ) -> GPError? {
        if let expectedBundleId = entry.bundleId {
            guard expectedBundleId == app.bundleId else {
                return GPError(
                    code: .badParams,
                    message: "projectId \(projectId) expects bundleId '\(expectedBundleId)' but attached '\(app.bundleId ?? "nil")'"
                )
            }
        }
        if let expectedPid = entry.pid {
            guard expectedPid == app.pid else {
                return GPError(
                    code: .badParams,
                    message: "projectId \(projectId) expects pid \(expectedPid) but attached \(app.pid)"
                )
            }
        }
        return nil
    }

    /// R1-01: a rejected attach after the channel already rebound must put the
    /// channel back where it was. Best-effort re-attach to the previous app
    /// (pid wins in `AXChannel.resolveRunningApplication`, so it is the same
    /// process). When even that fails, the engine drops its attachment: acting
    /// on a channel whose target cannot be vouched for is exactly the failure
    /// this fix exists to prevent, so `act`/`observe` now fail closed with
    /// GP_E_NOT_ATTACHED until the caller attaches again — and the thrown error
    /// says so.
    private func restoreChannel(
        afterFailed rejection: GPError, previous: AttachedApp?
    ) -> GPError {
        guard let previous else {
            // Nothing was attached before: `attachedApp` stays nil, so every
            // channel-using method already refuses with GP_E_NOT_ATTACHED.
            return rejection
        }
        do {
            _ = try channel.attach(bundleId: previous.bundleId, pid: previous.pid)
            return rejection
        } catch {
            attachedApp = nil
            return GPError(
                code: rejection.code,
                message: rejection.message + "; the previously attached app '\(previous.appName)' (pid \(previous.pid)) could not be restored either",
                remedy: rejection.remedy + "; the engine dropped its attachment — call attach again (act/observe fail with GP_E_NOT_ATTACHED until then)"
            )
        }
    }

    /// `degrade`（P6 §11 / R21）：输入窗口忙时不再抛 GP_E_BUSY_INPUT，而是
    /// 放行并把本次证据如实标注 weak + contaminated=true——remedy 里承诺的
    /// "proceed in degrade mode" 从此是真参数。缺省 false：既有语义逐字不变。
    public func act(selector: Selector, action: Action, degrade: Bool = false) throws -> [String: Any] {
        guard attachedApp != nil else {
            throw GPError(code: .notAttached, message: "no app attached")
        }
        // C33 concurrency attribution protection (P2 spec v2.0 §15.4): the
        // daemon must hold the operation right before acting. If real user
        // input keeps the input window busy, retry a bounded number of times
        // then surface GP_E_BUSY_INPUT instead of silently running polluted —
        // unless the caller declared `degrade`, which admits the act with the
        // contamination charged into evidence (never silently clean).
        var contaminationVerdict: OperationRightVerdict?
        if let attributionGuard {
            var acquisition: OperationRightAcquisition = .idleNotMet
            var attempts = 0
            while attributionGuard.isHolding == false {
                acquisition = attributionGuard.acquireOperationRight(degradeOnBusy: degrade)
                if acquisition == .acquired {
                    break
                }
                attempts += 1
                guard attempts < EngineCore.idleRetryCount else { break }
                Thread.sleep(forTimeInterval: EngineCore.idleRetryInterval)
                acquisition = .idleNotMet
            }
            guard acquisition == .acquired else {
                throw GPError(
                    code: .busyInput,
                    message: "input window stayed busy for \(attempts) retries; refusing a possibly contaminated act"
                )
            }
        }
        // Safety net: any throw path below still releases the operation right.
        defer {
            if let attributionGuard, attributionGuard.isHolding {
                _ = attributionGuard.releaseOperationRight()
            }
            setActiveOperationId(nil)
        }

        let started = clock()
        // P6 §2.3: the operationId is generated up-front so probe events can
        // be windowed against it. Still a fresh ULID per act, same contract.
        let operationId = OperationID.generateLive()
        // 这一次 act 的 id 挂在核心上，直到操作权交回。收尾路径（SIGTERM waiter）唯一的
        // 用途是把"有一份证据不会进档案"写进行业日志——被 SIGTERM 打断不是"做完了"，
        // 而档案里从来不会有这一条，所以那句话必须落在日志里，否则这段历史只剩
        // "调用方拿到一个连接被掐断"这一种读法。
        setActiveOperationId(operationId)

        let aliveBefore = channel.isProcessAlive()

        // AX responsiveness probe.
        // The timeout arm reports the **measured** elapsed time, not the budget:
        // `ChannelError.pingTimeout` carries no payload (`AXChannel` measures the
        // round trip and can only hand back a number on the success path), so the
        // elapsed is read off the operation's own start stamp — `started` is taken
        // one line above the liveness lookup and the ping, so what it times is
        // this probe attempt plus the two daemon-side calls in front of it, never
        // the settle or the captures. Writing `Self.pingTimeoutMs` into `pingMs`
        // was a fabricated answer time: the classifier prints that field as how
        // long the app took to answer, and on this path the app never answered.
        var responsiveness: ResponsivenessSignal
        do {
            let pingMs = try channel.ping()
            responsiveness = ResponsivenessSignal(responsive: true, pingMs: pingMs)
        } catch let error as ChannelError where error == .pingTimeout {
            responsiveness = ResponsivenessSignal(
                responsive: false,
                pingMs: max(0, clock().timeIntervalSince(started) * 1000)
            )
        } catch let error as ChannelError {
            // R1-04: every other channel fault (Accessibility seat revoked
            // mid-session, `apiDisabled`, …) maps onto its protocol code like
            // the sibling sites below. Left unmapped it escaped as a bare
            // ChannelError, which the dispatcher folds into
            // GP_E_INTERNAL/"check the daemon log" — dropping the
            // GP_E_AX_UNAVAILABLE remedy the agent can actually execute.
            throw EngineCore.map(error)
        }

        // Pre-capture.
        var treeBefore: AxTreeSnapshot?
        if aliveBefore && responsiveness.responsive {
            do {
                treeBefore = try channel.treeSnapshot(maxDepth: Self.defaultObserveDepth)
            } catch let error as ChannelError {
                if case .axUnavailable = error { throw EngineCore.map(error) }
                treeBefore = nil
            }
        }
        var captureBefore: WindowCapture?
        // X-6: why a capture did not happen is itself a measurement, and
        // `SCKCapturer` now states it precisely; `captureBefore == nil` alone
        // mis-diagnosed three different failures as a missing seat.
        var captureBeforeFailure: String?
        if aliveBefore && responsiveness.responsive {
            do {
                captureBefore = try channel.captureWindow()
            } catch {
                captureBefore = nil
                captureBeforeFailure = Self.pixelCaptureFailureReason(for: error)
            }
        }

        // P6 §5.2: open the probe attribution window right before the action
        // is performed. A window only exists for a live probe connection to
        // the attached pid; otherwise the Z5-only form proceeds untouched.
        let probePid: Int32? = {
            guard let inbox = probeInbox, let app = attachedApp,
                  inbox.connection(for: app.pid) != nil else { return nil }
            return app.pid
        }()
        // X-11: `sendCommand` answers whether the bytes left the daemon. A
        // probe never told the window opened cannot have diffed it, so the
        // silence that explains is never reported as an observation.
        var probeCommandFailure: String?
        var probeBaselined = true
        if let inbox = probeInbox, let pid = probePid {
            inbox.beginWindow(pid: pid, opId: operationId)
            if !inbox.sendCommand("op_begin", to: pid) {
                probeCommandFailure = inbox.lastDeliveryError ?? "op_begin was never delivered to pid \(pid)"
                probeBaselined = false
            }
        }

        // Perform the action.
        var actConfirmed = false
        var actRejectReason: String?
        var actRejectRemedy: String?
        if !aliveBefore {
            actRejectReason = "target process is not alive"
        } else if !responsiveness.responsive {
            actRejectReason = "app unresponsive (AX ping timeout)"
        } else {
            do {
                try channel.performAction(selector: selector, action: action)
                actConfirmed = true
            } catch let error as ChannelError {
                if case .axUnavailable = error { throw EngineCore.map(error) }
                // X-9: the reason alone used to carry no remedy, so every
                // rejection answered with GP_E_ACT_FAILED's default "try
                // another action or verify the selector" — wrong advice for a
                // channel that timed out mid-search.
                let rejection = Self.actRejection(for: error)
                actRejectReason = rejection.reason
                actRejectRemedy = rejection.remedy
            }
        }

        // Settle, then post-capture.
        if actConfirmed {
            settle()
        }
        var treeAfter: AxTreeSnapshot?
        var axAfterCaptureFailure: String?
        if treeBefore != nil, aliveBefore, actConfirmed {
            do {
                treeAfter = try channel.treeSnapshot(maxDepth: Self.defaultObserveDepth)
            } catch {
                // R1-03: the post-action tree is a *measurement*, and this is
                // the case where it did not happen. Folding it into
                // `axChanged: false` reported "the UI did not react" — an
                // unmeasured verdict — while the breaker stayed green.
                axAfterCaptureFailure = "\(error)"
            }
        }
        var captureAfter: WindowCapture?
        var captureAfterFailure: String?
        if captureBefore != nil, aliveBefore {
            do {
                captureAfter = try channel.captureWindow()
            } catch {
                captureAfter = nil
                captureAfterFailure = Self.pixelCaptureFailureReason(for: error)
            }
        }

        // P6 §2.3: close the probe window after the post-captures (t1) and
        // pull the [t0, t1] handler/state signals out of the inbox.
        var probeSignals: (handlerProbe: HandlerProbeSignal?, stateDiff: StateDiffSignal?)?
        // Defect 3 (2026-10-22): how many of this window's probe events the daemon
        // had already dropped from its 512-event ring when the window closed. Read
        // right after `endWindow`, before any later act can recycle the ring.
        var probeRingEvictions: Int?
        if let inbox = probeInbox, let pid = probePid {
            let opEndDelivered = inbox.sendCommand("op_end", to: pid)
            if !opEndDelivered {
                let reason = inbox.lastDeliveryError ?? "op_end was never delivered to pid \(pid)"
                probeCommandFailure = probeCommandFailure.map { "\($0); \(reason)" } ?? reason
            }
            // Drain slack: the probe emits its op_end-baseline mirror diff
            // synchronously on command handling; 60 ms covers loopback
            // delivery before the window closes (P6 §2.3, probe-connected
            // acts only — Z5-only acts pay nothing). A command that never
            // left has nothing to wait for.
            if opEndDelivered {
                Thread.sleep(forTimeInterval: EngineCore.probeEndDrainSeconds)
            }
            probeSignals = inbox.endWindow(pid: pid, opId: operationId, includeMirrorDiff: probeBaselined)
            probeRingEvictions = inbox.eventsEvictedDuringWindow(opId: operationId)
            // X-11: `changed == false` after an undelivered op_begin/op_end is
            // not "the state did not move", it is "the probe was never asked".
            // A diff that *did* report movement stays (those frames are their
            // own measurement, §3.1 presence rule). The handler count needs no
            // command — the SDK emits Z1 frames unconditionally — so a measured
            // zero stays a measurement and is kept verbatim.
            if probeCommandFailure != nil {
                if var signals = probeSignals, signals.stateDiff?.changed == false {
                    signals.stateDiff = nil
                    probeSignals = signals
                }
            }
            // X-11's other half, and the one that mis-attributed rather than
            // under-reported: with `op_begin` undelivered the probe still answered
            // `op_end`, diffing against the END of the previous window. That diff
            // legitimately reports movement — from an act that is not this one — so
            // the "a measured `changed: true` is its own measurement" rule cannot
            // cover it. `includeMirrorDiff: false` drops exactly those entries and
            // keeps the window-independent KVO/macro frames, which need no command.
        }

        // A wall-clock step (NTP, sleep/wake) inside the operation makes this raw
        // difference negative; the schema floor is 0, and the clamp has to be said
        // out loud (`wall-clock-stepped-back`), because 0 ms reads as "instant".
        let latency = Self.clampElapsedMs(clock().timeIntervalSince(started) * 1000)
        let latencyMs = latency.ms

        // Signals.
        let axChanged = Self.axChanged(before: treeBefore, after: treeAfter)
        let axEvent: AxEventSignal?
        if let before = treeBefore, let after = treeAfter, let axChanged {
            axEvent = AxEventSignal(
                treeDigestBefore: before.digest,
                treeDigestAfter: after.digest,
                nodeCount: after.nodeCount,
                axChanged: axChanged,
                latencyMs: latencyMs
            )
        } else {
            axEvent = nil
        }
        let pixelDiff: PixelDiffSignal?
        // nil = 像素通道没有给出测量（R1-03 同一口径：未测量不折算成 false）。
        var pixelChanged: Bool?
        // X-6: the diff itself can fail after both captures succeeded. That is
        // a third fact, and it used to be reported with the capture's label.
        var pixelDiffFailure: String?
        if let before = captureBefore, let after = captureAfter, before.windowId != after.windowId {
            // 前后两次截的**不是同一个窗口**（应用换窗、新开了一个同尺寸窗口）。
            // 逐像素比出来的数字仍然在 0...1 之间，看起来完全像一次正常测量，但它说的是
            // "两个不同窗口的差别"，不是"这次操作改变了界面"——那是伪造的证据。
            // 这条路径在 2026-09-25 之前从未被走到（窗口查找的键名写错，捕获恒失败），
            // 现在它真的会跑到，所以这里必须能拒绝。
            // 标签由 `pixelCaptureFailureLabel` 生成，不自己拼一个：像素通路的成因
            // 分类只能有一套（R2-06 的教训）。
            pixelDiff = nil
            pixelChanged = nil
            let raw = "the frontmost window changed between captures: before=\(before.windowId) after=\(after.windowId)"
            pixelDiffFailure = "\(Self.pixelCaptureFailureLabel(reason: raw)): \(raw)"
        } else if let before = captureBefore, let after = captureAfter,
                  !Self.captureBoundsMatch(before.bounds, after.bounds) {
            // 同一个 `windowId` 只说"截的还是那个窗口"，不说"截的是同一块屏幕"。
            // `WindowCapture.bounds` 是每次采集各自解析的：窗口在操作中间被拖走
            // （尺寸没动）时，SCKCapturer 按**当时**的 frame 裁屏，两张图于是是两块
            // 不同屏幕区域的裁剪。逐像素比出来的仍然是一个 0...1 的数字，可它说的是
            // "两块区域的差别"，不是"这次操作改变了界面"——同一个窗口号不足以让它
            // 变成一次同域比较，所以这里同样只能报"未测量"并命名成因。
            pixelDiff = nil
            pixelChanged = nil
            let area0 = before.bounds
            let area1 = after.bounds
            let raw: String
            if abs(area0.width - area1.width) > Self.captureBoundsTolerancePoints
                || abs(area0.height - area1.height) > Self.captureBoundsTolerancePoints {
                raw = "the two captures of window \(before.windowId) have no common pixel domain: "
                    + "the window resized (before=\(area0.width)x\(area0.height) at \(area0.x),\(area0.y), "
                    + "after=\(area1.width)x\(area1.height) at \(area1.x),\(area1.y)); no ratio was measured"
            } else {
                raw = "the capture area of window \(before.windowId) moved between the two captures "
                    + "(window moved, same size): before=\(area0.width)x\(area0.height) at \(area0.x),\(area0.y), "
                    + "after=\(area1.width)x\(area1.height) at \(area1.x),\(area1.y); no ratio was measured"
            }
            pixelDiffFailure = "\(Self.pixelCaptureFailureLabel(reason: raw)): \(raw)"
        } else if let before = captureBefore, let after = captureAfter {
            do {
                let outcome = try PixelDiffer.diff(before: before.image, after: after.image)
                pixelDiff = PixelDiffSignal(
                    changedPixelRatio: outcome.changedPixelRatio,
                    bounds: outcome.bounds.map {
                        Bounds(x: $0.x, y: $0.y, width: $0.width, height: $0.height)
                    },
                    windowId: before.windowId
                )
                pixelChanged = outcome.changedPixelRatio > 0
            } catch let error as PixelDiffError {
                // 尺寸不同＝没有共同定义域可比：报"未测量"并说清是哪两个尺寸，
                // 而不是让差分函数替它编一个 1.0 极值冒充测量结果。
                pixelDiff = nil
                pixelChanged = nil
                switch error {
                case let .geometryChanged(bw, bh, aw, ah):
                    pixelDiffFailure = "pixel-capture-window-resized: the two captures have no common "
                        + "pixel domain (before=\(bw)x\(bh), after=\(aw)x\(ah)); no ratio was measured"
                case .bitmapUnavailable:
                    pixelDiffFailure = "pixel-diff-computation-failed: \(error)"
                }
            } catch {
                pixelDiff = nil
                pixelChanged = nil
                pixelDiffFailure = "pixel-diff-computation-failed: \(error)"
            }
        } else {
            pixelDiff = nil
            pixelChanged = nil
        }

        // Circuit breaker level: 3 > 2 > 1 > 0 (P0 spec §3.3/P0 熔断口径).
        var level: CircuitBreakerLevel = .normal
        var reasons: [String] = []
        if !aliveBefore {
            level = .actFailedChannelAlive
            reasons.append("process-exited")
        } else if !responsiveness.responsive {
            level = .actFailedChannelAlive
            // `pingMs` 现在装的是实测值，所以"超时"这个结论必须把预算一起带在
            // 文本里——没有预算，2000 以下的一个数字读起来就像一次普通过慢回答。
            reasons.append(
                "ax-ping-timeout: the app answered no accessibility call within the "
                    + "\(Int(Self.pingTimeoutMs))ms budget (measured "
                    + "\(Int(responsiveness.pingMs.rounded()))ms elapsed)"
            )
        } else if !actConfirmed {
            level = .actFailedChannelAlive
            if let actRejectReason { reasons.append(actRejectReason) }
        } else {
            // R1-03: a missing post-action tree capture is a channel degradation
            // in its own right — the verdict it would have supported ("the UI
            // did not react") must never be reported as a measurement. Each
            // unmeasured channel is named independently.
            if let axAfterCaptureFailure {
                level = .degraded
                reasons.append("ax-after-capture-failed: \(axAfterCaptureFailure)")
            }
            if pixelDiff == nil {
                level = .degraded
                // X-6: whichever pixel-channel fact actually happened, in its
                // own words. `captureBefore == nil` used to mean exactly one
                // label — "screen-recording-denied" — so a capture that timed
                // out, an app with no on-screen window and a window outside
                // every display were all reported (and diagnosed) as a missing
                // Screen Recording seat.
                // 这一条从前还多带一个 `treeBefore != nil`：树**也**失败的时候，
                // 像素通道的名字（席位被拒/超时/取不到图）整句消失，只剩下面那句
                // `ax-tree-capture-failed`。这个 `else` 分支里捕获一定被发过，所以
                // 它有没有结果是一个独立成立的事实，不与树的状态做与运算。
                reasons.append(
                    captureBeforeFailure ?? captureAfterFailure ?? pixelDiffFailure ?? "pixel-capture-failed"
                )
            }
            if treeBefore == nil {
                level = .degraded
                reasons.append("ax-tree-capture-failed")
            }
            if let probeCommandFailure {
                // X-11: the probe window is a measurement channel too, and this
                // one did not run. Naming it here is what keeps a dropped
                // `stateDiff` from reading as "no state change".
                level = .degraded
                reasons.append("probe-window-command-not-delivered: \(probeCommandFailure)")
            }
            if let probeRingEvictions, probeRingEvictions > 0 {
                // Defect 3 (2026-10-22): the daemon's own ring threw events away
                // while this window was open, so `handlerProbe.hitCount` is a lower
                // bound and its `handlers` list truncated — published until now as a
                // complete measurement, with the loss itself uncounted and unsaid.
                // Same channel that did not run, same home: this pack has no spare
                // key (the evidence schema is `additionalProperties: false`), so the
                // caveat rides `circuitBreaker.reason` next to the label above, and
                // the per-pid figure reaches an agent through `probe_status`.
                level = .degraded
                reasons.append(
                    "probe-events-evicted: \(probeRingEvictions) probe event(s) were dropped from the "
                        + "daemon's \(ProbeInbox.eventRingCapacity)-event ring while this window was open, so "
                        + "handlerProbe.hitCount and its handler list are a lower bound, not a complete measurement"
                )
            }
            // 每日 2026-10-30 缺陷 1：同一个通道还在**更里一层**被静默截短。
            // 环没溢出的时候（40 条不同 handler 装得下 512 的环），上面那一句不 fire，
            // 而 `HandlerProbeSignal.init` 仍然把清单截到 32 条、`StateDiffSignal.init`
            // 截到 64 条——于是这份档案对外宣称"一共 32 个 handler 站点"，
            // `EvidenceReportGenerator` 那句 `+N more` 也就跟着少算 8 条（一个假数，
            // 不只是没说）。截断发生在归档这一步、由这份代码亲手做，所以实话必须由
            // 这一边说；它没有新键可装（strictObject），家还是 `circuitBreaker.reason`。
            if let handlerProbe = probeSignals?.handlerProbe,
               handlerProbe.distinctHandlersInWindow > handlerProbe.handlers.count {
                level = .degraded
                reasons.append(
                    "handler-list-truncated: \(handlerProbe.handlers.count) of "
                        + "\(handlerProbe.distinctHandlersInWindow) distinct handlers kept, "
                        + "\(handlerProbe.distinctHandlersInWindow - handlerProbe.handlers.count) dropped by the "
                        + "\(HandlerProbeSignal.maxHandlers)-handler archive cap; handlers[] is a truncated set, "
                        + "not the complete one"
                )
            }
            if let stateDiff = probeSignals?.stateDiff,
               stateDiff.changedKeysInWindow > stateDiff.entries.count {
                level = .degraded
                reasons.append(
                    "state-entries-truncated: \(stateDiff.entries.count) of "
                        + "\(stateDiff.changedKeysInWindow) changed keys kept, "
                        + "\(stateDiff.changedKeysInWindow - stateDiff.entries.count) dropped by the "
                        + "\(StateDiffSignal.maxEntries)-entry archive cap; entries[] is a truncated set, "
                        + "not the complete one (changed: true alone does not say how many moved)"
                )
            }
        }
        let reason: String? = reasons.isEmpty ? nil : reasons.joined(separator: "; ")

        // Performance circuit breaker (P1 spec v1.1 §2): an act that exceeded
        // the wall-clock budget is flagged. Escalation only — never lowers an
        // existing channel-fault level, and level 2/3 are untouched by max.
        var finalLevel: CircuitBreakerLevel
        var finalReason: String?
        if latencyMs > Self.performanceLatencyBudgetMs {
            finalLevel = CircuitBreakerLevel(rawValue: max(level.rawValue, CircuitBreakerLevel.degraded.rawValue)) ?? level
            let perfReason = "performance-act-latency-over-budget: \(Int(latencyMs.rounded()))ms > \(Int(Self.performanceLatencyBudgetMs))ms"
            // 量到的那句耗时必须留在文本里：从前有既有原因时它被整个换成
            // "performance|" 这个前缀，于是"这一轮跑了 NNNNms、超预算" 这件
            // 实测到的事实从证据里消失了，读者只剩一个没有数字的标记。
            // 规格 v1.1 §2 要求的是 `performance|` **可解析前缀**，前缀保留。
            finalReason = reason.map { "performance|" + perfReason + "; " + $0 } ?? perfReason
        } else {
            finalLevel = level
            finalReason = reason
        }

        // T9 progressive degradation (P2 spec v2.1 §18.3): record a sample,
        // then let the joint verdict escalate the circuit breaker level —
        // escalation only, never lowering an existing channel-fault level.
        if let degradationTracker, let attached = attachedApp {
            let probeMetrics = metricsProbe?.metrics(for: attached.pid)
            degradationTracker.record(
                DegradationSample(
                    timestamp: clock().timeIntervalSince1970,
                    pingMs: responsiveness.responsive ? responsiveness.pingMs : nil,
                    memoryBytes: probeMetrics?.memoryBytes,
                    handleCount: probeMetrics?.handleCount
                )
            )
            let t9Verdict = degradationTracker.verdict()
            if t9Verdict.tier == .degrading {
                finalLevel = CircuitBreakerLevel(
                    rawValue: max(finalLevel.rawValue, CircuitBreakerLevel.degraded.rawValue)
                ) ?? finalLevel
                let degradation = "degradation|" + t9Verdict.drivers.joined(separator: "+")
                    + "; longSession=\(t9Verdict.longSession)"
                finalReason = finalReason.map { degradation + "; " + $0 } ?? degradation
            }
        }

        // C33 verdict: scan the input stream for the whole operation window,
        // then release the operation right. Contamination downgrades the
        // attribution to weak + contaminated=true (spec v2.0 §15.4).
        if let attributionGuard {
            attributionGuard.monitorInput()
            contaminationVerdict = attributionGuard.releaseOperationRight()
        }
        // X-17 + A-08: `contaminated == false` means two opposite things
        // depending on whether anything was watching the input stream, and the
        // archive used to carry the *optimistic* one whenever no guard existed
        // (`false` + `.soft`) while a tap that dropped mid-window produced the
        // conservative one (`true` + `.weak`). Same unmeasured state, two
        // conclusions, and the artifact — what diagnosis and export actually
        // read — was the lying side. One rule now: **not measured is not
        // observable**, so every window nobody watched records the conservative
        // verdict, and the reason travels in `circuitBreaker.reason`, the field
        // this pack already has for "a measurement channel that did not run"
        // (the frozen `Attribution` schema is `additionalProperties: false`, and
        // `circuitBreaker.reason` is an unconstrained string inside it).
        //
        // One rule, two causes. A monitor that existed and stopped reporting
        // mid-window is a channel fault; no monitor at all is a *declared*
        // startup state — the operator opted out with `--no-c33` (P4 v4.0 §33.1:
        // an explicit maintenance switch, act never waits on user input) or the
        // tap could not be created for lack of Input Monitoring. P2 v2.0 §17.2
        // folds every one of those into the same pure-operation-right-mutex
        // form, so they share the verdict and differ only in the reason text —
        // which is why they carry different labels rather than different
        // attributions: "somebody turned this off" and "it broke" must stay
        // tellable apart from the archive alone, without a second evidence shape.
        // Which of the two startup forms it was stays in the daemon's own words,
        // because the string below is the only thing it hands over.
        //
        // Stated precisely, because there is a third shape and it is not the
        // conservative one: an engine with **no monitor and no stated reason**
        // (`inputMonitorAbsenceReason == nil`, `contaminationVerdict == nil`)
        // answers `contaminated: false` + `.soft`, and only the act response's
        // `contaminationBasis` says "'false' here is not an observation". That is
        // deliberate — inventing a reason nobody gave would be the fabricated
        // default this block exists to remove — but it means the one-rule claim
        // above holds for *a daemon*, not for every embedding. A `glasspaned`
        // process cannot reach it: both branches that leave the guard out set a
        // reason, which is what
        // `EngineCoreTests.testDaemonAlwaysStatesAReasonWhenNoMonitorRuns` pins.
        let contaminationMonitored = contaminationVerdict?.monitored ?? false
        let monitorWasLost = contaminationVerdict?.monitored == false
        let monitorFault: String? = {
            if let contaminationVerdict {
                guard !contaminationVerdict.monitored else { return nil }
                return contaminationVerdict.monitoringFault
                    ?? "the input monitor stopped reporting mid-window and named no reason"
            }
            return inputMonitorAbsenceReason
        }()
        // R3-1: the declaration reaches only the inference, never an
        // observation. An event the guard actually caught keeps the verdict
        // `contaminated: true` whatever was declared, and a window that really
        // was watched is decided by what the watch saw.
        let observedHumanInput = !(contaminationVerdict?.humanEvents ?? []).isEmpty
        let declaredUnattended =
            declaresUnattendedWindow && !contaminationMonitored && !observedHumanInput
        let contaminated = declaredUnattended
            ? false
            : (contaminationVerdict?.contaminated ?? (monitorFault != nil))
        let contaminationBasis: String
        // C33 订阅了**哪些**事件种类。`contaminationBasis` 从前只说"整段操作窗口都被
        // 看着"，那是关于整条输入流的主张，而 tap 的蒙版只覆盖它订阅的那几种事件——
        // 只在 act 期间滚动滚轮、抬起拖拽或按下修饰键的人因此一个种类都不会投递，
        // "零事件"就被发布成"这段有人看着，且没人在场"。
        // 蒙版由同一份名单生成（`CGEventInputMonitor.monitoredEventMask`），所以句子与
        // 投递之间没有可以各自漂移的两份文本；用别的源嵌入本引擎的调用方必须自己申报
        // （`inputEventKindsProvider`），否则句子就会替一个没人订阅的种类作保。
        let watchedEventKinds = inputEventKindsProvider()
        if declaredUnattended {
            // No new response key: `contaminationMonitored: false` together with
            // `contaminated: false` is already an unambiguous pair — it can only
            // mean "the window was watched by nobody and somebody declared that
            // as unattended", because every other unwatched path above answers
            // `true`. The monitor's own fault stays quoted in this same string,
            // so declaring a window unattended cannot launder a broken channel
            // into a clean one, and `circuitBreaker.reason` keeps its
            // `input-contamination-*` label (see below) either way.
            contaminationBasis = "no input monitor watched this window and the operator declared it unattended (--unattended-window): the contaminated=false verdict here is a declaration, not a measurement"
                + (monitorFault.map { " — the monitor's own state stays on record: \($0)" } ?? "")
        } else if contaminationMonitored {
            contaminationBasis = watchedEventKinds.isEmpty
                ? "the input stream was watched for the whole operation window, but this monitor declared no event kinds — which kinds the watch covers is not measured here, so an empty window is not evidence that nobody touched the machine"
                : "the input stream was watched for the whole operation window, for these event kinds only: \(watchedEventKinds.joined(separator: ", ")) — a human input outside that list is not attributed by this channel"
        } else if monitorWasLost, let monitorFault {
            // S3-1（每日 2026-10-29）：这一支从前无条件说"依据是没人在看通道，不是
            // 观测到的输入"，可掉线**和**抓到人类输入可以同时成立——那时同一帧旁边就挂着
            // `humanInputEventCount`/`humanInputEvents`，这句话把真实点击从判据里抹掉了，
            // 事后档案（`circuitBreaker.reason` 同话）只剩"没人碰过机器"一种读法。
            // 按 `observedHumanInput` 分支出两句，各自只说自己那半；对照臂（只有掉线、
            // 没有观测输入）逐字保住原句——负例不许被顺手改掉。
            if observedHumanInput, let humanEvents = contaminationVerdict?.humanEvents {
                contaminationBasis = "the input monitor stopped reporting inside this window: \(monitorFault) — the contaminated=true verdict here rests on \(humanEvents.count) observed human input event(s) the guard drained in this same window; the channel loss is the monitor's own fault on record, it is not the basis of this verdict"
            } else {
                contaminationBasis = "the input monitor stopped reporting inside this window: \(monitorFault) — the contaminated=true verdict is the absence of a watching channel, not an observed input"
            }
        } else if let monitorFault {
            contaminationBasis = "no input monitor was installed for this window: \(monitorFault) — the contaminated=true verdict is the absence of a monitor, not an observed input"
        } else {
            contaminationBasis = "no input monitor is installed and this engine instance reported no reason for it; contamination was not measured, so \"false\" here is not an observation"
        }
        if let monitorFault {
            let label = monitorWasLost
                ? "input-contamination-monitor-lost"
                : "input-contamination-not-monitored"
            var basis = "\(label): \(monitorFault)"
            // S3-1 的另一半：这句话随 `circuitBreaker.reason` 进档案，判据必须与
            // `contaminationBasis` 同一口径——同一条件下不许断言相反的话。掉线且有
            // 观测输入时，进档案那半点名观测到的输入；没有观测输入时逐字不变。
            if monitorWasLost, observedHumanInput, let humanEvents = contaminationVerdict?.humanEvents {
                basis += " — the guard drained \(humanEvents.count) human input event(s) in this window; those observed inputs are part of what the contaminated=true verdict rests on, and this label names only the channel's own fault"
            }
            finalReason = finalReason.map { $0 + "; " + basis } ?? basis
        }
        // R1-09: AttributionGuard already measured *which* human inputs
        // contaminated this window; dropping them left a disputed attribution
        // unable to tell a real click from a stray one. The frozen evidence
        // schema is `additionalProperties: false` (kernel
        // evidence-pack.schema.json), so the events cannot join the pack
        // without breaking it — they ride the act response and `hello`
        // alongside the persistence failure, and stay readable through
        // `lastContamination`.
        if let humanEvents = contaminationVerdict?.humanEvents, !humanEvents.isEmpty {
            lastContamination = ContaminationRecord(operationId: operationId, events: humanEvents)
        } else {
            lastContamination = nil
        }
        // P6 §2.3: an in-window probe event (handler hit OR state change)
        // upgrades soft → strong (first hard attribution surface);
        // contamination still dominates → weak. State-only strong covers the
        // real-world binding-write paths (SwiftUI `$state` writes the author
        // cannot annotate — Z1b), where the state channel is the only, yet
        // genuinely operation-attributable, evidence (P6 §8 H1/H3 refinement).
        var attributionLevel: AttributionLevel = contaminated ? .weak : .soft
        if !contaminated, let signals = probeSignals,
           (signals.handlerProbe?.hitCount ?? 0) > 0 || (signals.stateDiff?.changed ?? false) {
            attributionLevel = .strong
        }
        let attribution = Attribution(
            level: attributionLevel,
            contaminated: contaminated
        )
        // `channel.ping()` measures with `CFAbsoluteTimeGetCurrent`, so it can come
        // out negative for the same reason `latencyMs` can — and the timeout arm
        // already clamps, which is the inconsistency this closes.
        let ping = Self.clampElapsedMs(responsiveness.pingMs)
        let archivedResponsiveness = ping.clamped
            ? ResponsivenessSignal(responsive: responsiveness.responsive, pingMs: ping.ms)
            : responsiveness
        var clockSteppedChannels: [String] = []
        if latency.clamped { clockSteppedChannels.append("axEvent.latencyMs") }
        if ping.clamped { clockSteppedChannels.append("responsiveness.pingMs") }
        let archivedReason = Self.appendingClockStepBasis(finalReason, channels: clockSteppedChannels)
        // Finding A2 (2026-10-27): `endWindow` writes `lateCount: 0` before the grace
        // period has elapsed — its own comment calls that "not the final answer" — and
        // the retracting sentence used to be written *only* by `diagnose`. A pack nobody
        // diagnosed therefore archived the provisional 0 unmarked, and every other reader
        // (`gp_last_evidence`, the panel's evidence tab, the HTML report,
        // mcp-shell/src/evidence-report.ts) showed it as "no late arrivals". The mark now
        // travels with the bytes from birth; `diagnose` strips it when the refresh lands
        // (`.measured`/`.confirmed`) or replaces it with its own unmeasurable reason.
        var lateFromProvisionalWindow = false
        if let inbox = probeInbox, probeSignals?.handlerProbe != nil {
            lateFromProvisionalWindow = inbox.lateCount(opId: operationId) == nil
        }
        let archivedPackReason = lateFromProvisionalWindow
            ? Self.appendingActTimeLateBasis(archivedReason)
            : archivedReason
        let pack = EvidencePack(
            operationId: operationId,
            createdAt: nowISO(),
            attribution: attribution,
            circuitBreaker: CircuitBreaker(level: finalLevel, reason: archivedPackReason),
            signals: Signals(
                act: ActSignal(selector: selector, action: action, actConfirmed: actConfirmed),
                axEvent: axEvent,
                handlerProbe: probeSignals?.handlerProbe,
                stateDiff: probeSignals?.stateDiff,
                pixelDiff: pixelDiff,
                responsiveness: archivedResponsiveness,
                crash: CrashSignal(processAliveBefore: aliveBefore, processAliveAfter: channel.isProcessAlive())
            )
        )
        let persistence = store(pack)

        guard actConfirmed else {
            if let actRejectRemedy {
                throw GPError(
                    code: .actFailed,
                    message: actRejectReason ?? "action failed",
                    remedy: actRejectRemedy
                )
            }
            throw GPError(code: .actFailed, message: actRejectReason ?? "action failed")
        }
        var result: [String: Any] = [
            "operationId": operationId,
            "actConfirmed": actConfirmed,
            "latencyMs": latencyMs,
            "evidenceId": operationId
        ]
        // R1-03: `axChanged`/`pixelChanged` are measurements, not defaults. When
        // a capture did not run or failed, the key is *absent* — the same honest
        // encoding the frozen schema uses for the optional `signals.axEvent`
        // (absence, never a fabricated false) — so the agent cannot read
        // "nothing happened" out of "nothing was measured".
        if let axChanged { result["axChanged"] = axChanged }
        if let pixelChanged { result["pixelChanged"] = pixelChanged }
        // R1-07: an evidenceId that never reached the archive is not an audit
        // trail. Absent only when no archive is configured at all.
        if let persistence { result["evidencePersisted"] = persistence }
        // R1-09: the measured contamination, not just the boolean verdict.
        if contaminated, let record = lastContamination {
            result["humanInputEventCount"] = record.events.count
            result["humanInputEvents"] = Self.humanEventsWire(record.events)
        }
        // X-17: always present — the reader must be able to tell "clean, because
        // it was watched" from "unknown, because nothing watched it".
        result["contaminationMonitored"] = contaminationMonitored
        result["contaminationBasis"] = contaminationBasis
        // 种类只在真的有人看着的时候发布：一份"watched kinds"配 `contaminationMonitored:
        // false` 会被读成"这些种类被看着且没发现输入"，而那正是本批要拆掉的那句话。
        if contaminationMonitored {
            result["monitoredEventKinds"] = watchedEventKinds
        }
        return result
    }

    /// 一次性视觉审查通道：把当前窗口编成 PNG 交给**调用方的**模型看一眼。
    ///
    /// 引擎自己**不落盘**——这套工具对外的主张是"证据里只有测量数字，没有原始截图"，
    /// 而视觉审查要的只是"给模型看一眼"，不是"把画面存下来"。因此这里刻意没有
    /// `path` 之类的落盘参数：那会把一个由模型输出驱动的任意文件写入口放进协议里。
    /// 要留档由调用方自己从会话里存。
    ///
    /// 尺寸受 socket 帧上限约束（见 PngEncoding.defaultMaxBytes）；超限报
    /// GP_E_PAYLOAD_TOO_LARGE 并附建议倍率，而不是悄悄降分辨率——悄悄降会让模型
    /// 以为它看清了，实际看清的是压缩过的版本。
    public func captureView(scale: Double) throws -> [String: Any] {
        // 没挂接时通道会给一句 pixelCaptureDenied("no app attached to the channel")，
        // 而像素拒绝的 remedy 默认讲的是屏幕录制席位——于是"你还没调用 gp_attach"
        // 会被回答成"去系统设置里授权"。和其他需要挂接的方法同一道闸。
        guard attachedApp != nil else {
            throw GPError(code: .notAttached, message: "no app attached")
        }
        let capture: WindowCapture
        do {
            capture = try channel.captureWindow()
        } catch let error as ChannelError {
            // 这句话必须换成视觉通道自己的：这里没有 pixelDiff 可降级，
            // 让代理以为"像素测量还在，只是没了"是另一种假装看过。
            throw Self.map(error, degradation: Self.captureViewDegradation)
        }
        let encoded: PngEncoding.Result
        do {
            encoded = try PngEncoding.encode(capture.image, scale: scale)
        } catch let error as PngEncoding.EncodingError {
            switch error {
            case let .tooLarge(byteCount, limit, suggested):
                let remedy = Self.payloadTooLargeRemedy(
                    byteCount: byteCount, limit: limit, suggested: suggested, requestedScale: scale)
                throw GPError(
                    code: .payloadTooLarge,
                    message: "the PNG came out at \(byteCount) bytes, over the \(limit)-byte frame budget",
                    remedy: remedy
                )
            case .encoderUnavailable:
                throw GPError(
                    code: .internalError,
                    message: "ImageIO could not produce a PNG destination",
                    remedy: "report this: the capture existed but the encoder refused it"
                )
            }
        }
        return [
            "pngBase64": encoded.base64,
            "mimeType": "image/png",
            "byteCount": encoded.byteCount,
            "pixelWidth": encoded.pixelWidth,
            "pixelHeight": encoded.pixelHeight,
            "windowId": capture.windowId,
            // 两个都说：`scale` 是请求的，`appliedScale` 是图像**真的**被缩到的。
            // 只报请求值时，一次静默的降采样失败会让模型以为自己在看 0.6 的版本。
            "scale": scale,
            "appliedScale": encoded.appliedScale,
            "persisted": false,
            "pointSize": [
                "width": capture.bounds.width,
                "height": capture.bounds.height,
            ],
        ]
    }

    /// 界面可操作性审计：一次几何遍历 + `UILayoutAudit` 的确定性规则。
    /// 返回值刻意带 `coverage`：没量到的比例越大，结论越弱；量不到就没有"通过"。
    public func auditUI(maxDepth: Int, minHitTargetPt: Double?) throws -> [String: Any] {
        // 与 capture_view 同一道闸：没挂接时 `geometrySnapshot` 会给一句 AX 不可用，
        // 而它的 remedy 讲的是"去给 daemon 勾辅助功能席位"——审计因此把人支去修一个
        // 根本没坏的东西，真正的原因是这次会话还没 attach 任何窗口。
        guard attachedApp != nil else {
            throw GPError(code: .notAttached, message: "no app attached")
        }
        let snapshot: AxGeometrySnapshot
        do {
            snapshot = try channel.geometrySnapshot(maxDepth: maxDepth)
        } catch let error as ChannelError {
            throw EngineCore.map(error)
        }
        let result = UILayoutAudit.audit(
            snapshot,
            minHitTargetPt: minHitTargetPt ?? UILayoutAudit.defaultMinHitTargetPt
        )
        let data = try JSONEncoder().encode(result)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GPError(code: .internalError, message: "the layout audit did not serialize to an object")
        }
        var payload = object
        payload["latencyMs"] = snapshot.latencyMs
        payload["windowKnown"] = snapshot.window != nil
        // 遍历没走完必须能被机器读到，而不是只躺在某条 finding 的文字里：
        // README 对外承诺的就是这两个字段。截断（overlapScanTruncated）早就有
        // 一等布尔值，不完整却没有——两边不对称，读的人只会以为"没有那条 finding
        // 就是看全了"。
        payload["complete"] = snapshot.complete
        payload["stopReason"] = snapshot.stopReason ?? NSNull()
        // 走过的**范围**同样是一等字段，名字与 `snapshot` 那一面共用（`captureDepth`）：
        // 一份 "verdict: pass, complete: true" 只说明答应走的遍历走完了，走多深是调用方
        // 自己声明的范围。从前这里不报深度，省略 `maxDepth` 的调用方读到 pass 时没有任何
        // 办法知道量到的是哪一层——而审计判定只对走过的部分成立。
        // 诚实边界：这是"允许走到"的深度，不是"树有那么深"。
        payload["captureDepth"] = maxDepth
        return payload
    }

    public func observe(maxDepth: Int, role: String?) throws -> [String: Any] {
        guard attachedApp != nil else {
            throw GPError(code: .notAttached, message: "no app attached")
        }
        // R5-06: the degradation window used to advance only on `act`, so a
        // read-only agent — one that observes, diagnoses and exports but never
        // clicks — could run for hours against a leaking app and see nothing,
        // because nothing was ever sampled. Sampling measures the attached
        // process, not the click, so it belongs on any request that reaches one.
        // `pingMs` is nil here on purpose: observe does not pay for a
        // responsiveness round trip, and nil is an honest absence rather than a
        // number borrowed from another operation.
        if let degradationTracker, let attached = attachedApp {
            let probeMetrics = metricsProbe?.metrics(for: attached.pid)
            degradationTracker.record(
                DegradationSample(
                    timestamp: clock().timeIntervalSince1970,
                    pingMs: nil,
                    memoryBytes: probeMetrics?.memoryBytes,
                    handleCount: probeMetrics?.handleCount
                )
            )
        }
        let snapshot: AxTreeSnapshot
        do {
            snapshot = try channel.treeSnapshot(maxDepth: maxDepth)
        } catch let error as ChannelError {
            throw EngineCore.map(error)
        }
        let roots: [AxNode]
        let nodeCount: Int
        let digest: String
        if let role {
            roots = EngineCore.prune(snapshot.roots, matchingRole: role)
            nodeCount = TreeDigest.nodeCount(roots)
            // 摘要算不出来时不许借用**未过滤**那棵树的摘要：`digest` 与
            // `nodeCount`/`axTree` 是同一个标签下的同一棵树，混进一棵别的树的
            // 摘要就是两条事实共用一个名字。这一层本来就 throws，让它如实抛出
            // ——`Dispatcher.observe` 原样向上递，调用方得到一次失败，而不是
            // 一次带假摘要的成功回答。
            digest = try TreeDigest.digest(roots)
        } else {
            roots = snapshot.roots
            nodeCount = snapshot.nodeCount
            digest = snapshot.digest
        }
        let treeData = try AxNode.arrayEncoder.encode(roots)
        let treeObject = try JSONSerialization.jsonObject(with: treeData)
        // R-12：把"这一趟走到哪一档就停了"跟着树一起交出去。`unexpandedAtDepthLimit` 大于 0
        // 就是说"这些节点下面的子树从没被读过"，调用方不许把那一档读成"界面上没有控件"。
        // 它是从**已经交回的这棵树**数出来的，没有再问一次 AX，所以既不夸大也不缩小。
        let unexpanded = TreeDigest.nodesAtDepth(roots, depth: maxDepth)
        return [
            "axTree": treeObject,
            "nodeCount": nodeCount,
            "digest": digest,
            "latencyMs": snapshot.latencyMs,
            "depthLimit": maxDepth,
            "unexpandedAtDepthLimit": unexpanded
        ]
    }

    public func assertElement(
        selector: Selector,
        property: AssertionProperty,
        expected: StringOrBool
    ) throws -> [String: Any] {
        guard attachedApp != nil else {
            throw GPError(code: .notAttached, message: "no app attached")
        }
        // R1-06: ONE resolution rule. `last_evidence` and `diagnose` both fall back
        // to the archive, so an assert taken right after a daemon restart used to
        // answer GP_E_NO_OPERATION while the operation it wants to reuse was
        // sitting in the archive on disk.
        guard let context = try resolvedPack(operationId: nil) else {
            // P0 §3.3：assert 证据的 signals 复用最近一次 act 的上下文，因此它不能
            // 成为会话的第一个操作。错误码保持 GP_E_NO_OPERATION（错误码表冻结），
            // 但 remedy 必须可执行——原文案"run act or assert_element first"对这条
            // 路径是自指的（真机踩过：用它核验设置面板时循环无解）。
            // Defect 6: the archive fallback can also refuse because the newest
            // entry belongs to another attachment. That is a different fact — the
            // operation exists and was *not* reusable — and it has to be said, or
            // the agent goes looking for an act that already happened.
            let refusal = archiveFallbackRefusal
            throw GPError(
                code: .noOperation,
                message: refusal.map {
                    "no prior operation of this attachment to reuse signal context from: \($0)"
                } ?? "no prior operation to reuse signal context from",
                remedy: refusal == nil
                    ? "run act first — assert_element reuses the most recent act's signal context"
                    : "run act against the attached app first — assert_element reuses the most recent act's signal context, and after re-attaching a different app that context has to come from this app"
            )
        }
        let actual: StringOrBool
        do {
            actual = try channel.readProperty(selector: selector, property: property)
        } catch let error as ChannelError {
            throw EngineCore.map(error)
        }
        let passed = actual == expected
        let operationId = OperationID.generateLive()
        // Signal context is reused from the referenced operation (spec §3.3).
        let pack = EvidencePack(
            operationId: operationId,
            createdAt: nowISO(),
            attribution: context.attribution,
            circuitBreaker: context.circuitBreaker,
            signals: context.signals,
            assertion: Assertion(
                selector: selector,
                property: property,
                expected: expected,
                actual: actual,
                passed: passed
            )
        )
        let persistence = store(pack)
        var result: [String: Any] = [
            "passed": passed,
            "actual": Self.wireValue(actual),
            "operationId": operationId,
            "evidenceId": operationId
        ]
        // R1-07 的同一条规矩，act 已经有、assert_element 从前没有：`evidenceId`
        // 没落到档案里就不是审计线索，只报一个查无此档的 id 等于让 agent 以为
        // 这条断言的证据已经存好了。缺字段只发生在"根本没有档案存储"的时候，
        // 所以这里同样是"缺席即未测"，不编一个 false。
        if let persistence { result["evidencePersisted"] = persistence }
        return result
    }

    public func diagnose(operationId: String?) throws -> [String: Any] {
        guard attachedApp != nil else {
            throw GPError(code: .notAttached, message: "no app attached")
        }
        // R1-06: existence is answered by the same resolver `last_evidence`
        // uses (memory ring + disk archive); only the error code stays
        // diagnose's own.
        guard let resolved = try resolvedPack(operationId: operationId) else {
            // A5: this arm used to fall back on the table's default remedy, and
            // that default told the caller to "run act or assert_element first"
            // — `assert_element` needs a pack to exist, so following it got you
            // this same sentence back. The advice is now per-arm, because the
            // two refusals need different next steps: an unknown id means
            // *something* is recorded, just not this one; no id at all means
            // this attachment has never had an operation to diagnose.
            let refusal = archiveFallbackRefusal
            throw GPError(
                code: .noOperation,
                message: operationId.map { "unknown operationId \($0)" }
                    ?? (archiveFallbackRefusal.map { "no operation of this attachment to diagnose: \($0)" }
                        ?? "no operation to diagnose"),
                remedy: operationId != nil
                    ? "the operationId you named is not in this daemon's in-memory history or in the archive, so nothing was diagnosed. Check it against what is actually stored — `\(DaemonInvocation.command) --evidence-stats` counts and lists the entries in the archive this daemon writes — and re-issue diagnose with one of those ids. Do not 'fix' this by dropping the operationId: with no id diagnose answers the NEWEST recorded operation, which is a different operation than the one you asked about"
                    : (refusal != nil
                        ? "run act against the app that is attached now — diagnose reads a recorded operation, and the newest pack in the archive belongs to a different attachment, so it is not this app's evidence to diagnose"
                        : "run act first — diagnose classifies a recorded operation, and no operation has been recorded in this process or archive yet. Of the methods this daemon answers, only `act` records one from nothing: assert_element and diagnose both need a pack to exist, so neither can be this step")
            )
        }
        var target = resolved
        // P6 §3.1: late probe arrivals (async handlers finishing after the
        // act window) only become visible by diagnose time — refresh the
        // stored signal before classifying so T8 is decidable, then persist.
        if let inbox = probeInbox {
            switch inbox.refreshLateCount(for: target) {
            case let .measured(refreshed):
                target.signals.handlerProbe = refreshed
                // Defect 1(d) (2026-10-22): `diagnose` may run on one pack twice,
                // once inside the grace period (which writes the "this count is
                // unmeasured" basis) and once after it. The second run has a real
                // number, so the first run's sentence is now a false claim about
                // this pack and has to go — only *this label's own* basis, every
                // other channel's reason text (`pixel-capture-*`,
                // `probe-events-evicted`, `degradation|`) stays exactly where it was.
                target.circuitBreaker.reason = Self.removingLateArrivalsBasis(
                    from: target.circuitBreaker.reason
                )
                replace(target)
            case .confirmed:
                // Same reason, the other final answer: the grace elapsed and the
                // final count equals the stored one, which is a measurement of "no
                // late arrivals" — not the missing measurement the stale basis still
                // asserts. Without this arm the pack keeps saying "T8 is undecidable"
                // about a count that just was decided.
                if target.circuitBreaker.reason?.contains(Self.lateArrivalsUnmeasuredLabel) == true {
                    target.circuitBreaker.reason = Self.removingLateArrivalsBasis(
                        from: target.circuitBreaker.reason
                    )
                    replace(target)
                }
            case .notCarried:
                break
            case let .unmeasurable(reason):
                // Defect 3: the stored `lateCount` is the act-time default and no
                // reader can verify it any more. `circuitBreaker.reason` is this
                // pack's existing home for "a measurement channel that did not
                // run" (the frozen evidence schema is `additionalProperties: false`,
                // so the fact cannot travel as a new key or as a null lateCount —
                // `lateCount` is required and `minimum: 0`), and the label keeps it
                // matchable. Silently keeping the 0 is what made an archived pack
                // claim "no late arrivals" for a channel nobody measured.
                // Idempotent, and refreshed rather than skipped (defect 1's two
                // causes): a basis written while the grace was still open says
                // "diagnose again after it closes", which is a dead end once the
                // window has left the ring. One basis per pack, whichever cause
                // speaks last, so repeated `diagnose` cannot stack it.
                let basis = "\(Self.lateArrivalsUnmeasuredLabel): \(reason)"
                let stripped = Self.removingLateArrivalsBasis(from: target.circuitBreaker.reason)
                let stacked = stripped.map { $0 + "; " + basis } ?? basis
                if stacked != target.circuitBreaker.reason {
                    target.circuitBreaker.reason = stacked
                    replace(target)
                }
            }
        }
        let (diagnosisClass, report) = Classifier.classify(target)
        var updated = target
        updated.diagnosis = Diagnosis(class: diagnosisClass, report: report)
        replace(updated)
        return [
            // Finding A3's other half: `diagnose` with no `operationId` resolves *whatever
            // the newest pack is*, and an act that threw archived nothing — so the answer
            // can describe an earlier operation while looking like it describes the one the
            // caller just performed. The id being classified is now echoed, so the caller
            // can see which operation it was told about instead of inferring it.
            "operationId": target.operationId,
            "class": diagnosisClass.rawValue,
            "report": [
                "path": report.path,
                "anomaly": report.anomaly,
                "evidence": report.evidence,
                "next": report.next
            ]
        ]
    }

    /// `probe_status` 里 `probeListener` 那一句，也是 `restore` 的档 1 拒绝要引的那一句。
    /// 三态：有 inbox 就是 `live`；没有 inbox 时，申报过的原因直接进括号，
    /// 没申报过就只能说量到的那一句（这个进程没有监听者）——不猜是 `--no-probe`
    /// 还是名字被占，因为那两个词对 agent 意味着完全不同的下一步。
    private var probeListenerText: String {
        if probeInbox != nil { return "live" }
        if let absence = probeListenerAbsence { return "absent (\(absence.rawValue))" }
        return "absent (no probe listener in this process)"
    }

    /// P6 §5.4: probe connectivity snapshot. Agents use this to learn whether
    /// T4/T5/T7/T8 verdicts are decidable for the attached app *before*
    /// spending a cycle, and to surface the GP_E_PROBE_UNAVAILABLE remedy
    /// (`restore(mode: rollback_full)` on a `gpz1-json-v1` checkpoint produces it).
    ///
    /// 每日 2026-10-30 缺陷 2：`probes` / `attachedHasProbe` 从前是**无条件**放进来的，
    /// 于是没有 inbox 的回话与"有 inbox、app 没接探针"的回话逐字节相同（实测键集就
    /// 是 `["attachedHasProbe", "probes"]`），agent 因此被指去给 app 接探针，而这一侧
    /// 没有任何 socket 能接受它。下面四个兄弟键早就按"`--no-probe` 是这一面不存在，
    /// 而一个测到的零需要有东西去量"省略了（见 `disconnections` 那段）——规矩是对的，
    /// 漏的是这两项。现在由 `probeListener` 把监听者本身的状态说出来；
    /// `probes`/`attachedHasProbe` 保持原义、一个字不动（壳侧发布的工具说明写的就是它们）。
    public func probeStatus() -> [String: Any] {
        let probes = probeInbox?.statusJSON() ?? []
        var attachedHasProbe = false
        if let inbox = probeInbox, let app = attachedApp, inbox.connection(for: app.pid) != nil {
            attachedHasProbe = true
        }
        // 量到的是"这一个进程有没有一个能接受探针的 socket"，不是猜测：
        // inbox 在就是 live（申报过什么原因都不许把它说成缺席），不在就是 absent，
        // 缺席的原因由起 daemon 的那一段报（见 `ProbeListenerAbsence`）。
        // 这句与 `restore(mode: rollback_full)` 的拒绝引的是同一个来源
        // （`probeListenerText`）：一个事实不许有两份说法。
        var payload: [String: Any] = [
            "probes": probes,
            "attachedHasProbe": attachedHasProbe,
            "probeListener": probeListenerText,
        ]
        // X-13: `ProbeInbox` has recorded every drop-off since start; without
        // this number the list of currently-live probes still cannot tell an
        // agent "this one keeps coming and going" from "connected since
        // attach". Omitted when no inbox is wired at all — that is the absence
        // of the surface, not a measured zero.
        if let inbox = probeInbox {
            payload["disconnections"] = inbox.recordedDisconnectionCount
            // A-10: `probes` keeps its frozen meaning ("live registrations") so a
            // reader cannot treat a dropped probe as an attached one; the drop
            // history — with its reason and per-pid counts — rides its own key.
            payload["recentDisconnections"] = inbox.recentDisconnectionsJSON()
            // X-3, closed: a state frame whose `source` token this daemon cannot
            // map is counted process-wide, and until now the count had no reader
            // at all — the same class of defect as a `hitCount: 0` that silently
            // includes frames that never arrived. Per-pid rows carry
            // `stateFramesUnmappedSource` (only when non-zero); this is the total
            // that survives a probe disconnecting. Like `disconnections` just
            // above it, the key exists only when an inbox exists — `--no-probe`
            // is the absence of the surface, and a measured zero needs something
            // that measures.
            payload["unmapableStateFrames"] = inbox.unmapableStateFrameCount
            // Defect 3 (2026-10-22): the daemon-side half of the same figure — probe
            // events this process evicted from its own 512-event rings. The per-pid
            // tally rides the `probes` row as `ringEvictedEvents`; this total survives
            // a probe disconnecting, and without a published number an agent reading
            // `hitCount` has no way to learn that the channel discarded events.
            payload["ringEvictedEventsTotal"] = inbox.ringEvictionCount
            // The fourth figure of the same family, and the one that would otherwise
            // have no reader at all: `handlerDurationOverflow` frames this daemon has
            // ingested since start — handler durations the probe read and this wire
            // cannot carry. Per-pid rows carry `durationOverflowFrames` (only when
            // non-zero) plus the probe's own `durationOverflowCount`; this total
            // survives the probe disconnecting, and it is not the malformed-frame
            // count: a reading the protocol cannot hold is not a peer's protocol
            // violation, which is the confusion this row exists to end.
            payload["durationOverflowFramesTotal"] = inbox.durationOverflowFrameCount
        }
        // R5-06, second half: T9 escalates the circuit breaker only when two
        // drivers trend together (`drivers.count >= 2`), a deliberate false-alarm
        // guard — but until now a single trending channel, and the whole `watch`
        // tier, were invisible to any reader, because the escalation only ever
        // surfaced inside an act's evidence. Publishing the verdict here turns
        // "memory is climbing, handles are not, tier=watch" into an observable
        // fact instead of silence that reads as health. Absent when no tracker is
        // wired (an engine built without T9): never a fabricated zero.
        if let degradationTracker {
            let watch = degradationTracker.verdict()
            var block: [String: Any] = [
                "tier": watch.tier.rawValue,
                // R6-01: `tier` on its own cannot tell "measured clean" from
                // "nothing was judged yet" — and now that this key has readers,
                // that ambiguity would be a published false positive. `judged`
                // says which it is; `basis` carries the measured numbers that
                // explain it, and the two thresholds travel with the reading so
                // nobody has to know the defaults to interpret `samples`.
                "judged": watch.judged,
                "basis": watch.basis,
                "samples": watch.sampleCount,
                "minimumSamples": watch.minimumSamplesForTrend,
                "spanSeconds": watch.elapsedSeconds,
                "minimumSpanSeconds": watch.minimumTrendSpanSeconds,
                "longSession": watch.longSession,
            ]
            if !watch.drivers.isEmpty { block["drivers"] = watch.drivers }
            // A channel with no slope is absent here rather than `0`, the same
            // convention the probe counters use: `memoryBytesPerSec: 0` is a
            // measurement, a missing key means the metrics probe never read it
            // (or read a dead pid), and `pingMsPerSec` means every sample in the
            // window was an unresponsive round trip or an `observe`.
            var slopes: [String: Any] = [:]
            if let ping = watch.pingSlopeMsPerSec { slopes["pingMsPerSec"] = ping }
            if let memory = watch.memorySlopeBytesPerSec { slopes["memoryBytesPerSec"] = memory }
            if let handles = watch.handleSlopePerSec { slopes["handlesPerSec"] = handles }
            if !slopes.isEmpty { block["slopes"] = slopes }
            payload["degradation"] = block
        }
        return payload
    }

    public func lastEvidence(operationId: String?) throws -> EvidencePack {
        // R1-06: the same resolver backs `diagnose`, so the two method surfaces
        // can never disagree about whether an operationId exists.
        if let target = try resolvedPack(operationId: operationId) {
            return target
        }
        // P1 v1.3: a lookup miss means "no such evidence in the bounded
        // history" — a distinct code from "no operation to diagnose".
        switch operationId {
        case .some(let id):
            // A5: 这条从前吃默认 remedy。默认现在（ProtocolErrors）已经不再自指，但
            // "produce evidence first" 对**点名的 id 查无此档**仍然是错的下一步——
            // 档案里有东西，只是没有这一条，而照"先产一份证据"做出来的新 pack 挂的
            // 是另一个 id，调用方还是在找它原本点名的那一条。
            throw GPError(
                code: .noEvidence,
                message: "unknown operationId \(id)",
                remedy: "this id is not in the daemon's in-memory history nor in the archive it writes, so nothing was returned. Compare it against what is stored — `\(DaemonInvocation.command) --evidence-stats` counts and lists the entries of that archive (add --state-dir if this daemon was started with one) — then re-issue last_evidence with an id from that list, or with no operationId at all to read the newest pack this attachment has. An id that came from another machine or another state root is genuinely not here; do not copy bytes until the id you were given is the id you read back"
            )
        case .none:
            // Defect 6: "no evidence recorded yet" is only true when the archive
            // said nothing. When it said *something* and the resolver refused it
            // for belonging to another attachment, the caller has to hear that
            // instead — the evidence exists, it is just not this app's.
            if let refusal = archiveFallbackRefusal {
                throw GPError(
                    code: .noEvidence,
                    message: "no evidence of this attachment: \(refusal)",
                    remedy: "run act against the app that is attached now. The archive does hold packs, but the newest one belongs to a previous attachment, so answering with it would put another app's evidence under this request; there is no method that re-scopes an existing pack to a different app"
                )
            }
            throw GPError(code: .noEvidence, message: "no evidence recorded yet")
        }
    }

    public func shutdown() -> [String: Any] {
        markShutdownRequested()
        return ["bye": true]
    }

    // MARK: - P1 project registry (spec v1.4 §1)
    //
    // 可达性（实测，不是自述）：下面三个 `project*` 响应函数与后面的
    // `pruneEvidence(_:olderThanDays:)` **没有 socket 路线**——`EngineMethod`
    // （FrameCodec.swift）的线名表里没有它们，`Dispatcher.dispatch` 里也没有调用
    // 它们的 case。生产 daemon 上没有任何一帧能走到这里；写 `projects.json` 的是
    // 另外两方（一次性 `glasspaned` CLI 子命令，以及 mcp-shell 的
    // `src/project-registry.ts`，它直接用 fs 改那份文件）。这条注释由
    // `ResponderReachabilityTests` 与 `EngineMethod.allCases` + Dispatcher 源码
    // 对照，所以"把它说成线可达的"从此必须同时改线表才能过闸。

    /// 没有注册表时的统一口径：**报错**，不是回一份空表。
    /// 空列表在 agent 与面板眼里等于"用户没有注册任何项目"，那是一个引擎并没有
    /// 测量过的结论（P0 §8 禁止的就是这个）。生产 daemon 一定注入注册表
    /// （`glasspaned` 里的 `ProjectRegistry.live()`），所以这条只在"核心被脱离了
    /// 它的存储面来使用"时触发。
    private func registryOrThrow(_ doing: String) throws -> ProjectRegistry {
        guard let projectRegistry else {
            throw GPError(
                code: .internalError,
                message: "no project registry is configured for this engine; cannot \(doing)"
            )
        }
        return projectRegistry
    }

    /// List all registered projects.
    ///
    /// REACHABILITY: none — no `EngineMethod` case, no `Dispatcher` route (see the
    /// section comment above; `ResponderReachabilityTests` re-measures it).
    public func projectList() throws -> [String: Any] {
        guard let projectRegistry else {
            // C-03, main-facing contract: with no registry there is nothing to
            // enumerate, and "nothing is registered" is a verdict no measurement
            // supports — refuse rather than answer an empty table.
            throw GPError(
                code: .internalError,
                message: "no project registry is configured for this engine; cannot list projects",
                remedy: Self.noRegistryRemedy
            )
        }
        let entries: [[String: Any]] = projectRegistry.all.map { entry in
            var dict: [String: Any] = [
                "projectId": entry.projectId,
                "displayName": entry.displayName,
                "createdAt": entry.createdAt
            ]
            if let bundleId = entry.bundleId { dict["bundleId"] = bundleId }
            if let pid = entry.pid { dict["pid"] = Int(pid) }
            if let v = entry.recipeConfigPath { dict["recipeConfigPath"] = v }
            if let v = entry.calibrationAssetsPath { dict["calibrationAssetsPath"] = v }
            if let v = entry.evidenceStoragePath { dict["evidenceStoragePath"] = v }
            return dict
        }
        // B-1: an unreadable registry lists zero rows, and zero rows with no
        // note read as "nothing is registered". The absence is stated instead.
        if let unreadable = projectRegistry.unreadableReport {
            return [
                "projects": entries,
                "registryReadable": false,
                "registryFailure": unreadable,
                "remedy": projectRegistry.unreadableRemedy,
            ]
        }
        return ["projects": entries]
    }

    /// Register or update a project.
    ///
    /// REACHABILITY: none — no `EngineMethod` case, no `Dispatcher` route (see the
    /// section comment above; `ResponderReachabilityTests` re-measures it).
    public func projectSet(
        projectId: String?,
        displayName: String,
        bundleId: String?,
        pid: Int32?,
        recipeConfigPath: String?,
        calibrationAssetsPath: String?,
        evidenceStoragePath: String?
    ) throws -> [String: Any] {
        // A-14's path rules, kept here because this function writes the same three
        // fields the registry stores — but the reachability sentence that used to
        // justify it was false, and it is corrected rather than repeated:
        // **this method is not a writer of `projects.json` on any production
        // route.** Measured at HEAD: no `EngineMethod` case names it and
        // `Dispatcher.dispatch` has no call site for it, so no socket frame can
        // reach it, and the mcp-shell registration path (`gp_project_set`) never
        // asked it to — `src/project-registry.ts` rewrites the file itself with
        // `fs.writeFileSync` + `renameSync`. The writers that exist are the
        // one-shot `glasspaned` CLI and that Node module; this method runs only
        // for an embedder that calls `EngineCore` directly (and for tests).
        // What stays true, and what keeps the guard here rather than deleting it:
        // whoever does reach it must not be able to store a path the archive
        // resolver later refuses, because `attach` and the maintenance CLI read
        // the stored value back out and act on it.
        //
        // All three path fields, not just the archive. The MCP shell already
        // checked the other two; the daemon checked one, so a value that the
        // shell would refuse could still reach `projects.json` through this
        // method — and `recipeConfigPath` is read back out and validated by
        // `--recipe-validate` later, which makes it a live input, not a comment.
        for (field, stored) in [
            ("evidenceStoragePath", evidenceStoragePath),
            ("recipeConfigPath", recipeConfigPath),
            ("calibrationAssetsPath", calibrationAssetsPath),
        ] {
            guard let stored, let defect = Self.evidenceStoragePathDefect(stored) else { continue }
            throw GPError(
                code: .badParams,
                message: "\(field) \"\(stored)\" \(defect). Nothing was registered.",
                remedy: Self.pathRemedy(field: field)
            )
        }
        // C-03: with no registry there is nothing to write into, and creating a
        // file under the home directory as a side effect of a registration call
        // is exactly the shape this round removed.
        let registry = try requireRegistry()
        let entry: ProjectEntry
        if let projectId {
            // Update existing.
            entry = try registry.update(
                projectId: projectId,
                displayName: displayName,
                bundleId: bundleId,
                pid: pid,
                recipeConfigPath: recipeConfigPath,
                calibrationAssetsPath: calibrationAssetsPath,
                evidenceStoragePath: evidenceStoragePath
            )
        } else {
            // Create new.
            entry = try registry.create(
                displayName: displayName,
                bundleId: bundleId,
                pid: pid,
                recipeConfigPath: recipeConfigPath,
                calibrationAssetsPath: calibrationAssetsPath,
                evidenceStoragePath: evidenceStoragePath,
                now: clock
            )
        }
        var dict: [String: Any] = [
            "projectId": entry.projectId,
            "displayName": entry.displayName,
            "createdAt": entry.createdAt
        ]
        if let bundleId = entry.bundleId { dict["bundleId"] = bundleId }
        if let pid = entry.pid { dict["pid"] = Int(pid) }
        if let v = entry.recipeConfigPath { dict["recipeConfigPath"] = v }
        if let v = entry.calibrationAssetsPath { dict["calibrationAssetsPath"] = v }
        if let v = entry.evidenceStoragePath { dict["evidenceStoragePath"] = v }
        return ["project": dict]
    }

    /// Get a project by ID.
    ///
    /// REACHABILITY: none — no `EngineMethod` case, no `Dispatcher` route (see the
    /// section comment above; `ResponderReachabilityTests` re-measures it).
    public func projectGet(projectId: String) throws -> [String: Any] {
        guard let entry = try requireRegistry().get(projectId) else {
            throw GPError(code: .notFound, message: "unknown projectId \(projectId)")
        }
        var dict: [String: Any] = [
            "projectId": entry.projectId,
            "displayName": entry.displayName,
            "createdAt": entry.createdAt
        ]
        if let bundleId = entry.bundleId { dict["bundleId"] = bundleId }
        if let pid = entry.pid { dict["pid"] = Int(pid) }
        if let v = entry.recipeConfigPath { dict["recipeConfigPath"] = v }
        if let v = entry.calibrationAssetsPath { dict["calibrationAssetsPath"] = v }
        if let v = entry.evidenceStoragePath { dict["evidenceStoragePath"] = v }
        return ["project": dict]
    }

    // MARK: - P5 evidence maintenance (spec v5.0 §9.3)

    /// Age-prune evidence, either on a registered project's
    /// `evidenceStoragePath` directory or, with `projectId` nil, on the archive
    /// injected into this instance. Returns the number of entries removed; a
    /// missing directory counts 0. Storage-layer primitive — no socket frame,
    /// no method-table change.
    ///
    /// REACHABILITY: none — no `EngineMethod` case, no `Dispatcher` route (see the
    /// section comment above; `ResponderReachabilityTests` re-measures it).
    ///
    /// An instance built with `evidenceStore: nil` has no archive to prune and
    /// refuses (`noStoreArchiveRefusal`) rather than falling back to the shared
    /// default directory: the fallback deleted aged entries from
    /// `~/.glasspane/evidence/` on one omitted argument's say-so, which is the
    /// substitution this round's own `noArchiveRefusal` refuses from the project
    /// side.
    public func pruneEvidence(projectId: String?, olderThanDays: Int) throws -> Int {
        let dir: String
        if let projectId {
            guard let entry = try requireRegistry().get(projectId) else {
                throw GPError(code: .notFound, message: "unknown projectId \(projectId)")
            }
            // Second adoption site, and the destructive one: pruning deletes.
            // Same resolver the CLI maintenance branch uses (A-07).
            switch Self.projectArchiveDirectory(projectId: projectId, entry: entry) {
            case .success(let stored):
                dir = stored
            case .failure(let refusal):
                throw refusal
            }
        } else {
            guard let evidenceStore else { throw Self.noStoreArchiveRefusal() }
            dir = evidenceStore.directory
        }
        // A temporary store over the resolved directory — never mutates the
        // active store's own directory/retention state (P5 §9.3). The engine's
        // injected clock drives age judgment, keeping TTL deterministic in
        // tests that pin `now`.
        return EvidenceStore(directory: dir, now: clock).prune(olderThanDays: olderThanDays)
    }

    // MARK: - P1 snapshot/restore (spec v1.1 §1)

    /// Captures a digest-only baseline of the attached app's AX tree and
    /// stores it in the bounded in-memory snapshot store (§1.2 snapshot).
    public func snapshot(maxDepth: Int) throws -> [String: Any] {
        guard let snapshotOwner = attachedApp else {
            throw GPError(code: .notAttached, message: "no app attached")
        }
        let started = clock()
        let tree: AxTreeSnapshot
        do {
            tree = try channel.treeSnapshot(maxDepth: maxDepth)
        } catch let error as ChannelError {
            throw EngineCore.map(error)
        }
        // P6 §5.5: probe checkpoint export gives snapshots a *real* tier-1
        // probe payload (gpz1-json-v1). The P5 scripted `snapshotProbe` hook
        // keeps priority so existing unit tests stay verbatim; daemon ships it
        // nil.
        //
        // A-01: an export that ran and was refused used to vanish here and then
        // get reported by `rollback_full` as "the snapshot has none — attach the
        // probe and re-snapshot", i.e. a live probe answering with a digest
        // mismatch was laundered into "no probe", and the agent looped on
        // re-snapshotting a probe that was there all along. The reason is now
        // kept with the snapshot and named on both faces.
        let snapshotId = OperationID.generateSnapshotLive()
        var probeInfo = snapshotProbe?()
        var exportFailure: String?
        if probeInfo == nil, let inbox = probeInbox, let pid = attachedApp?.pid,
           let connection = inbox.connection(for: pid) {
            if !connection.hello.capabilities.contains("checkpoint") {
                exportFailure = "no export was attempted: the probe attached to pid \(pid) (\(connection.hello.probeVersion)) does not advertise the `checkpoint` capability"
            } else if let exported = inbox.checkpointExport(pid: pid, ref: snapshotId) {
                probeInfo = SnapshotProbeInfo(
                    probeVersion: connection.hello.probeVersion,
                    exportedDomains: exported.domains.keys.sorted(),
                    stateDigest: exported.digest,
                    checkpointFormat: "gpz1-json-v1",
                    capturedAt: nowISO()
                )
            } else {
                exportFailure = "export attempted and failed: \(inbox.lastCheckpointError ?? "the probe returned nothing and named no reason")"
            }
        }
        let snapshot = AppStateSnapshot(
            snapshotId: snapshotId,
            treeDigest: tree.digest,
            nodeCount: tree.nodeCount,
            maxDepth: maxDepth,
            capturedAt: nowISO(),
            takenUnderApp: snapshotOwner,
            probeInfo: probeInfo
        )
        storeSnapshot(snapshot)
        let latencyMs = clock().timeIntervalSince(started) * 1000
        var result: [String: Any] = [
            "snapshotId": snapshot.snapshotId,
            "treeDigest": snapshot.treeDigest,
            "nodeCount": snapshot.nodeCount,
            // The digest is of a tree walked to `maxDepth`; `restore` re-measures
            // at this same depth, so the agent is told which tree was digested.
            "captureDepth": snapshot.maxDepth,
            "capturedAt": snapshot.capturedAt,
            "latencyMs": latencyMs
        ]
        if let exportFailure {
            result["checkpointExportError"] = exportFailure
            checkpointExportFailures[snapshot.snapshotId] = exportFailure
        }
        return result
    }

    /// Restores from a stored snapshot. With `steps`, replays them via the
    /// standard act pipeline (tier-2 ffwd); without steps, compares the
    /// current tree digest against the baseline. Tier-1 full snapshot
    /// restore requires the Z5 probe SDK and is rejected by design (§1.2).
    public func restore(
        snapshotId: String,
        steps: [(Selector, Action)]?,
        mode: String? = nil
    ) throws -> [String: Any] {
        guard attachedApp != nil else {
            throw GPError(code: .notAttached, message: "no app attached")
        }
        if mode == "restore_snapshot" {
            // Tier-1 full-snapshot restore depends on the Z5 probe SDK
            // (综述 §5.7 不可快照区). Not entered in P1 — surface the honest
            // boundary as a structured error with a concrete remedy.
            throw GPError(
                code: .restoreUnsupported,
                message: "mode 'restore_snapshot' (tier-1 full snapshot restore) requires the Z5 probe SDK, which is not in P1"
            )
        }
        if mode == "rollback_full" {
            // P5 v5.0 §6.4 tier-1 pipeline: noSnapshot invariant first, then
            // no-probe → structured refusal (same code/semantics as the P1
            // tier-1 boundary), probe present → plan + validate. A returned
            // plan carries rollbackExecuted: false — the rollback execution
            // surface is the probe runtime, which this daemon does not ship.
            let snapshot = try scopedSnapshot(snapshotId)
            guard let probe = snapshot.probeInfo else {
                // A-01: "nothing was attached" and "the probe answered and the
                // answer was unusable" are different facts, and only the first
                // one is fixed by attaching a probe.
                if let reason = checkpointExportFailures[snapshotId] {
                    throw GPError(
                        code: .restoreUnsupported,
                        message: "tier-1 restore requires a Z5 probe payload; snapshot '\(snapshotId)' has none because the export never produced one — \(reason)",
                        remedy: "the probe is attached; re-snapshotting alone changes nothing until the reported cause is fixed. For a digest mismatch the state moved underneath the export, so take the snapshot again while the app is quiet. For a delivery/timeout reason run gp_probe_status and read `recentDisconnections` — that is the drop history, one row per dropped registration with its `pid`, `disconnectReason`, `disconnectedAt` and a per-pid `drops` count; `disconnections` is only the total number of drops since start, and `probes` lists live registrations (every row `connected: true`), so a probe that has dropped is simply absent from it rather than flagged inside it. Then re-establish the probe (GP.start() in the app) or restart the background service with `launchctl kickstart -k gui/$(id -u)/com.glasspane.daemon`. For a missing `checkpoint` capability the attached probe SDK predates checkpoint export: update the app's SDK. Tier-2 ffwd needs none of that — pass `steps` and the rollback runs on the UI"
                    )
                }
                throw GPError(
                    code: .restoreUnsupported,
                    message: "tier-1 restore requires a Z5 probe payload; snapshot '\(snapshotId)' has none — attach the probe and re-snapshot"
                )
            }
            guard let plan = RestorePipeline.plan(snapshot: snapshot) else {
                throw GPError(
                    code: .restoreUnsupported,
                    message: "tier-1 restore plan unbuildable for snapshot '\(snapshotId)' (cyclic or inconsistent probe domains)"
                )
            }
            let validation = RestorePipeline.validate(plan: plan, snapshot: snapshot)
            guard validation.valid else {
                throw GPError(
                    code: .restoreUnsupported,
                    message: "tier-1 restore plan invalid for snapshot '\(snapshotId)': \(validation.issues.joined(separator: "; "))"
                )
            }

            // P6 §5.5: gpz1 checkpoints have a live execution surface — the
            // probe retained the export under this snapshot's ref, so the
            // daemon can command a rewrite and verify the post-restore digest
            // against the plan. Any other format keeps the P5 plan-only answer.
            if probe.checkpointFormat == "gpz1-json-v1" {
                guard let inbox = probeInbox, let pid = attachedApp?.pid,
                      inbox.connection(for: pid) != nil else {
                    // 每日 2026-10-30 缺陷 2(b)：`GP_E_PROBE_UNAVAILABLE` 从前没有产地
                    // （`git grep -c "code: \.probeUnavailable" -- engine/Sources` 量得 0），
                    // 而这一条是本仓库里唯一**实现了**、且只有活探针能执行的操作：
                    // gpz1 检查点的重写命令只能从那条 socket 发出去。连接没了的时候
                    // 这里从前不拒绝，而是落到下面那份成功形状的载荷——`planValid:true`、
                    // `consistent:true`（basis 写着 plan-only）、`rollbackExecuted:false`，
                    // 外加一个 `executionSurface:"z5-probe-runtime"`：一个这台机器上
                    // 从来没有的运行面。声明过的码与 remedy 从此有了出处。
                    let listener = probeListenerText
                    let pidText = (attachedApp?.pid).map { String($0) } ?? "the attached pid"
                    let refusal: String
                    let remedy: String
                    // 措辞的约束：`EngineTier1RemedyFieldTests` 会把本文件里每一行点到
                    // 探针状态面的建议按 A-10 之后的真实形状核对（`recentDisconnections`
                    // 才是掉线史，`disconnections` 只是一个总数）。这里要说同一件事，
                    // 就按同一套字段名说，且不再新增一处点名的建议让那条闸被推去放宽。
                    if probeInbox == nil {
                        refusal = "this daemon started no probe listener — `probeListener` reads "
                            + "\"\(listener)\" — so nothing in this process can command the checkpoint "
                            + "export this snapshot's `gpz1-json-v1` payload refers to"
                        remedy = GPError.remedy(for: .probeUnavailable)
                            + " — and here the missing piece is the listener, not the app's SDK: with no "
                            + "probe socket in this process, GP.start() in the app has nothing to connect "
                            + "to, so `probes` stays empty however carefully the app is instrumented. Bring "
                            + "the background service up with a probe listener (drop --no-probe from its "
                            + "arguments, then `launchctl kickstart -k gui/$(id -u)/com.glasspane.daemon`) "
                            + "and re-read this status until `probeListener` says live, then take a fresh "
                            + "gp_snapshot and restore again. Tier-2 ffwd needs none of that — pass `steps` "
                            + "and the rollback runs on the UI"
                    } else {
                        refusal = "the probe connection for pid \(pidText) is gone — `probeListener` reads "
                            + "\"\(listener)\" while `probes` lists live registrations only and has no row "
                            + "for \(pidText) (the drop itself is in `recentDisconnections`, with its "
                            + "`disconnectReason`, `disconnectedAt` and the per-pid `drops` count; "
                            + "`disconnections` is only the total number of drops since start), so nothing "
                            + "here can command the checkpoint export this snapshot's `gpz1-json-v1` payload "
                            + "refers to"
                        remedy = GPError.remedy(for: .probeUnavailable)
                            + " — and this snapshot's checkpoint lives in the app process that exported it, "
                            + "so a dropped connection is not recoverable from the daemon side: re-establish "
                            + "the probe in the app (GP.start()), take a fresh gp_snapshot against the live "
                            + "probe, then restore again. Tier-2 ffwd needs none of that — pass `steps` and "
                            + "the rollback runs on the UI"
                    }
                    throw GPError(
                        code: .probeUnavailable,
                        message: "tier-1 restore of snapshot '\(snapshotId)' has no execution surface: \(refusal)",
                        remedy: remedy
                    )
                }
                if let post = inbox.checkpointRestore(pid: pid, ref: snapshot.snapshotId, domains: plan.domains) {
                    registerRestoreApproval(
                        snapshotId: snapshotId, mode: "rollback_full", hasSteps: false,
                        outcome: "executed via gp-probe"
                    )
                    return [
                        "snapshotId": snapshot.snapshotId,
                        "baselineTreeDigest": snapshot.treeDigest,
                        "domains": plan.domains,
                        "postStateDigest": post,
                        "rollbackExecuted": true,
                        "executionSurface": "gp-probe",
                        "probeVersion": probe.probeVersion,
                        "consistent": post == plan.expectedStateDigest
                    ]
                }
                // X-13: "refused by probe" and "never reached the probe" are two
                // different facts. `sendCommand` answers delivery and the inbox
                // keeps the reason, so the wording can name the one that
                // actually happened instead of telling the agent to go argue
                // with a probe that never heard the request.
                let undelivered = inbox.lastDeliveryError != nil
                let why = inbox.lastResultError ?? inbox.lastDeliveryError ?? "no result"
                throw GPError(
                    code: .restoreUnsupported,
                    message: undelivered
                        ? "tier-1 restore command was never delivered to the probe: \(why)"
                        : "tier-1 restore execution refused by probe: \(why)",
                    remedy: undelivered
                        ? "nothing was rewritten and the app's state is untouched: the checkpoint_restore bytes did not leave the daemon (\(why)). Run gp_probe_status and read `recentDisconnections` — the drop history, one row per dropped registration with its `pid`, `disconnectReason`, `disconnectedAt` and a per-pid `drops` count — because that is where a gone socket shows: `disconnections` is only the total number of drops since start, and `probes` carries live registrations only (every row `connected: true`), so this pid is absent from it rather than listed in it as disconnected. Re-establish the probe (GP.start() in the app, or restart the background service with `launchctl kickstart -k gui/$(id -u)/com.glasspane.daemon`), take a fresh gp_snapshot, then restore again; or roll back on the UI with tier-2 ffwd by passing `steps`"
                        : "the probe answered and refused the rewrite (\(why)): re-snapshot with gp_snapshot against the live probe and restore again, or roll back on the UI with tier-2 ffwd by passing `steps`"
                )
            }
            registerRestoreApproval(
                snapshotId: snapshotId, mode: "rollback_full", hasSteps: false,
                outcome: "planned only (no execution surface)"
            )
            return [
                "snapshotId": snapshot.snapshotId,
                "baselineTreeDigest": snapshot.treeDigest,
                "plan": [
                    "domains": plan.domains,
                    "steps": plan.steps.map { step -> [String: Any] in
                        [
                            "domain": step.domain,
                            "checkpointRef": step.checkpointRef,
                            "action": step.action,
                            "preconditions": step.preconditions
                        ]
                    },
                    "expectedStateDigest": plan.expectedStateDigest,
                    "domainCount": plan.domainCount
                ],
                "planValid": true,
                "rollbackExecuted": false,
                "executionSurface": "z5-probe-runtime",
                "probeVersion": probe.probeVersion,
                // P5 §6.4 原文要求计划态回 consistent:true。这里保留该字段
                // （不改方法表），但补一个 basis 说明它表达的是"计划自洽"，
                // 不是"实测到状态一致"——面板与 agent 都不该把它读成后者。
                "consistent": true,
                "consistentBasis": "plan-only, state not re-measured"
            ]
        }
        let snapshot = try scopedSnapshot(snapshotId)

        // P5 §3.5: 高风险操作的审批登记。登记是 best-effort——台账是审计面，
        // 不是闸门：写失败或原因被拒都不该改变 restore 语义。
        // 但**登记的时机**必须晚于被测动作：此前它在动作之前就写下
        // "restore executed: …"，而 ffwd 可能中途失败、档 1 计划态根本没执行，
        // 于是一条不可抵赖的链上留下了没发生过的事（P5 §3.2 的定位恰是防抵赖）。
        guard let steps else {
            // Baseline-consistency form: compare current tree against the
            // snapshot digest. confirmed/total stay 0 — no step ran.
            let tree = try currentTreeDigest(depth: snapshot.maxDepth)
            let consistent = tree.digest == snapshot.treeDigest
            registerRestoreApproval(
                snapshotId: snapshotId, mode: mode, hasSteps: false,
                // 这一支一步也没回滚：它只把当前树的摘要与基线**比了一次**。
                // 与档 1 那句 "planned only (no execution surface)" 同一口径——
                // 不可抵赖的链上不能把一次比较写成一次回滚。
                outcome: "compared only, no step rolled back"
            )
            return [
                "snapshotId": snapshot.snapshotId,
                "baselineTreeDigest": snapshot.treeDigest,
                "steps": [],
                "confirmed": 0,
                "total": 0,
                "targetDigest": tree.digest,
                "comparedDepth": snapshot.maxDepth,
                "consistent": consistent
            ]
        }

        var stepResults: [[String: Any]] = []
        stepResults.reserveCapacity(steps.count)
        for (index, step) in steps.enumerated() {
            do {
                let outcome = try act(selector: step.0, action: step.1)
                // act() throws GP_E_ACT_FAILED on rejection; reaching here
                // means the step was confirmed.
                stepResults.append(Self.rollForwardStepRow(
                    selector: step.0, action: step.1, outcome: outcome
                ))
            } catch {
                registerRestoreApproval(
                    snapshotId: snapshotId, mode: mode, hasSteps: true,
                    outcome: "failed at step \(index + 1)"
                )
                throw Self.restoreStepFailure(index: index + 1, inner: error)
            }
        }

        // Post-roll-forward target tree for the consistency reference.
        // 这里曾经用 `try?` 吞掉捕获失败：nil 进响应字典后 JSONSerialization
        // 直接抛错，整包退化成一个不相干的 GP_E_INTERNAL（remedy 还在说
        // "缩小 observe maxDepth"），而 `consistent:false` 又宣称了一个根本没
        // 测到的结论。失败必须按它本来的面目上报。
        let target = try currentTreeDigest(depth: snapshot.maxDepth)
        registerRestoreApproval(
            snapshotId: snapshotId, mode: mode, hasSteps: true,
            outcome: "executed \(stepResults.count)/\(steps.count) steps"
        )
        return [
            "snapshotId": snapshot.snapshotId,
            "baselineTreeDigest": snapshot.treeDigest,
            "steps": stepResults,
            "confirmed": stepResults.count,
            "total": steps.count,
            "targetDigest": target.digest,
            "comparedDepth": snapshot.maxDepth,
            "consistent": target.digest == snapshot.treeDigest
        ]
    }

    // MARK: - P1 snapshot/restore internals

    /// ffwd 重演里**一行步骤**的形状（纯函数，所以它有闸：`DurableStepRowTests`）。
    ///
    /// 口径与 `act` 的 `axChanged`/`pixelChanged`（R1-03）和上面选择器字段完全一致：
    /// 没有测到的值是**缺席**，不是一个像样的替身。这一行从前写的是
    /// `outcome["operationId"] as? String ?? ""`，所以任何一次形状漂移都会落成一个
    /// "存在但没有意义"的空 id——而读这行的人（agent）正被指引拿它去问
    /// `gp_last_evidence`，一次空字符串的查询就这样变成了"有证据"的假象。
    /// 判据是 `if let`：cast 不成功就不写这个键。
    static func rollForwardStepRow(
        selector: Selector, action: Action, outcome: [String: Any]
    ) -> [String: Any] {
        // 选择器里**没给的**字段要缺席，不能写成空串：空串读起来像
        // "断言它等于空"，而那是一次从未做出的约束（仓里别处也按
        // absent ≠ empty 区分）。
        var selectorFields: [String: Any] = ["role": selector.role]
        if let title = selector.title { selectorFields["title"] = title }
        if let identifier = selector.identifier { selectorFields["identifier"] = identifier }
        var row: [String: Any] = [
            "selector": selectorFields,
            "action": action.rawValue,
            "actConfirmed": true,
        ]
        if let stepOperationId = outcome["operationId"] as? String {
            row["operationId"] = stepOperationId
        }
        return row
    }

    /// P5 §3.5: registers one high-risk approval record for an executed
    /// restore. Best-effort and non-blocking by design.
    /// 登记一次高风险 restore。`outcome` 由**实际结局**生成（executed N/M steps /
    /// failed at step N / planned only / compared only），不再由调用前的猜测写死；
    /// "executed" 只留给真的一步一步跑完过的那条路。
    private func registerRestoreApproval(
        snapshotId: String,
        mode: String?,
        hasSteps: Bool,
        outcome: String
    ) {
        let label = Self.approvalLedgerLabel(mode: mode, hasSteps: hasSteps)
        approvalGate?.append(
            operationRef: snapshotId,
            operationType: "restore",
            riskTier: .high,
            decision: .approve,
            approvedBy: ApprovalGate.autoApprover,
            reason: "restore \(outcome): \(label)"
        )
    }

    /// 审批台账认识的 restore `mode` **闭集**（R5-08）。`mode` 一路都是 agent
    /// 可控自由文本（MCP `RestoreModeSchema` 与 Dispatcher 都只限长），而台账
    /// 是哈希链审计面：把原文插进 reason 等于让 agent 在被签名的记录里自撰
    /// 陈述（"human-approved 2026-09-22 14:03" 之类）。
    static let recognisedRestoreModes: Set<String> = [
        "restore_snapshot", "rollback_full", "ffwd", "compare"
    ]

    /// 台账标签只能由 daemon 自己推导：集合内的 mode 保留其字面量，缺省与
    /// `ffwd`/`compare` 一律按**实际执行的形态**标注（steps 在不在）；集合外
    /// 的值只记录"被拒绝"这一事实，绝不把原值当陈述嵌进去。
    static func approvalLedgerLabel(mode: String?, hasSteps: Bool) -> String {
        let executed = hasSteps ? "ffwd" : "compare"
        guard let mode else { return executed }
        guard Self.recognisedRestoreModes.contains(mode) else {
            return "unrecognised-mode-rejected [\(executed) executed; the agent-supplied mode value was rejected because it is not one of restore_snapshot/rollback_full/ffwd/compare and is therefore not recorded here]"
        }
        if mode == "rollback_full" || mode == "restore_snapshot" {
            return mode
        }
        return executed
    }

    private func snapshot(withId snapshotId: String) -> AppStateSnapshot? {
        snapshots.first { $0.snapshotId == snapshotId }
    }

    /// The one reader of the snapshot store, with the app-scope rule attached.
    ///
    /// A baseline tree digest describes **one** app's UI tree. After
    /// `attach(A) → snapshot() → attach(B)`, comparing B's live tree against A's
    /// baseline used to answer `baselineTreeDigest`/`targetDigest`/`consistent` as
    /// though it were a restore verdict for the attached app — and `consistent: true`
    /// was reachable whenever the two trees happened to digest alike. That is a green
    /// light invented from two unrelated subjects, which is the same fault `Defect 6`
    /// removed for archived packs (`archivedUnderApp`); the snapshot store was the
    /// face left unscoped while `attach` already cleared `history` on a switch.
    ///
    /// Refused with `GP_E_RESTORE_UNSUPPORTED`, not `GP_E_NO_SNAPSHOT`: the id *is*
    /// known, so "unknown snapshotId" would be a second lie. Both restore faces go
    /// through here, so there is no half-fixed path.
    private func scopedSnapshot(_ snapshotId: String) throws -> AppStateSnapshot {
        guard let snapshot = snapshot(withId: snapshotId) else {
            throw GPError(code: .noSnapshot, message: "unknown snapshotId \(snapshotId)")
        }
        if let attached = attachedApp, attached != snapshot.takenUnderApp {
            throw GPError(
                code: .restoreUnsupported,
                message: """
                snapshot '\(snapshotId)' is a baseline of '\(snapshot.takenUnderApp.appName)' \
                (pid \(snapshot.takenUnderApp.pid), bundle \(snapshot.takenUnderApp.bundleId ?? "unspecified")), \
                while this daemon is attached to '\(attached.appName)' (pid \(attached.pid), \
                bundle \(attached.bundleId ?? "unspecified")) — comparing one app's tree against another's \
                baseline measures nothing, so no digest was compared and no step was rolled back
                """,
                remedy: "re-snapshot while attached to the app you want restored "
                    + "('\(snapshot.takenUnderApp.appName)'), or attach that app first; "
                    + "`gp_observe` on the current app gives this attachment its own baseline"
            )
        }
        return snapshot
    }

    private func storeSnapshot(_ snapshot: AppStateSnapshot) {
        snapshots.append(snapshot)
        if snapshots.count > EngineCore.snapshotHistoryLimit {
            snapshots.removeFirst(snapshots.count - EngineCore.snapshotHistoryLimit)
        }
        // A-01: an export failure is only ever asked about alongside its
        // snapshot, so it ages out with it instead of accumulating per id.
        let live = Set(snapshots.map { $0.snapshotId })
        checkpointExportFailures = checkpointExportFailures.filter { live.contains($0.key) }
    }

    private func currentTreeDigest(depth: Int) throws -> AxTreeSnapshot {
        // Tree capture failures surface as GP_E_AX_UNAVAILABLE, matching
        // observe's error vocabulary (§1.2 restore error codes).
        do {
            return try channel.treeSnapshot(maxDepth: depth)
        } catch let error as ChannelError {
            throw EngineCore.map(error)
        }
    }

    // MARK: - Internals

    static let defaultObserveDepth = 6

    private func attachResult(_ app: AttachedApp) -> [String: Any] {
        var result: [String: Any] = [
            "pid": Int(app.pid),
            "appName": app.appName
        ]
        if let bundleId = app.bundleId {
            result["bundleId"] = bundleId
        }
        return result
    }

    private func latestPack() -> EvidencePack? {
        history.last
    }

    private func pack(withId operationId: String) -> EvidencePack? {
        history.last { $0.operationId == operationId }
    }

    /// 单个 operationId 的**唯一**解析口径（R1-06）：内存 64 环优先，未命中再回
    /// 磁盘档案。`diagnose` 过去只用内存环，而 `last_evidence` 有磁盘回落，于是
    /// 超 64 次或重启后对磁盘上确实存在的档案报 GP_E_NO_OPERATION —— 同一存在
    /// 性问题给出两个相反答案，还连带封死 T8 的迟到事件刷新。两处现在共用它。
    ///
    /// Defect 6 adds the one rule this resolver was missing: the *unnamed*
    /// resolution ("whatever the most recent operation is") is an attribution
    /// claim, so it may only reach an archive entry this attachment can vouch
    /// for. An entry this process wrote under a **different** app is refused, with
    /// `archiveFallbackRefusal` naming the refusal. An entry this process never
    /// wrote (a restarted daemon, an evicted ledger) is unknown rather than
    /// contradicted, and R1-06's restart semantics stay as published: the archive
    /// is the audit trail, and inventing a refusal there would be the same
    /// "cannot prove ⇒ refuse" move this project keeps rejecting.
    private func resolvedPack(operationId: String?) throws -> EvidencePack? {
        archiveFallbackRefusal = nil
        if let operationId {
            if let found = pack(withId: operationId) {
                return found
            }
            guard let evidenceStore else { return nil }
            let stored = evidenceStore.read(operationId: operationId)
            if stored == nil, let reason = evidenceStore.readFailure {
                throw Self.archiveUnreadable(message: """
                    the archive entry named \(operationId) exists but this daemon could not read it: \(reason)
                    """)
            }
            return stored
        }
        if let latest = latestPack() {
            return latest
        }
        // Memory is empty (fresh daemon / history evicted): fall back to the
        // most recently written archive entry so the audit trail survives.
        guard let evidenceStore else { return nil }
        let newestId = evidenceStore.lastOnDisk()
        if newestId == nil, let reason = evidenceStore.listingFailure {
            // 列不出目录 ≠ 档案是空的：把一次失败的列举念成"还没记录任何证据"，
            // 正是本仓在 `--evidence-stats` 上修过的那一族（R-11）。
            throw Self.archiveUnreadable(message: """
                this daemon could not list its own evidence archive, so it cannot say whether an \
                operation was recorded: \(reason)
                """)
        }
        if let newestId {
            if let owner = archiveOwner(of: newestId), let attached = attachedApp, owner != attached {
                archiveFallbackRefusal = """
                the newest archive entry of this store was written while this daemon was attached \
                to '\(owner.appName)' (pid \(owner.pid), bundle \(owner.bundleId ?? "unspecified")), \
                not to the attached '\(attached.appName)' (pid \(attached.pid)); reusing its signal \
                context would file this assertion under another app's attribution, so nothing was \
                reused and no pack was written
                """
                return nil
            }
            let stored = evidenceStore.read(operationId: newestId)
            if stored == nil, let reason = evidenceStore.readFailure {
                throw Self.archiveUnreadable(message: """
                    the newest archive entry this daemon found (\(newestId)) could not be read: \(reason)
                    """)
            }
            return stored
        }
        return nil
    }

    /// 一次读不出来的档案该用什么码答复。`GP_E_NO_EVIDENCE` 说的是"这台机器上没有这一条的
    /// 证据"——那是一句关于档案的陈述，而这里什么都没读到。错误码表是冻住的，所以用
    /// `GP_E_INTERNAL`（后台服务自己的缺陷），并把下一步写成**读得动**的动作而不是"先产一份证据"。
    static func archiveUnreadable(message: String) -> GPError {
        GPError(
            code: .internalError,
            message: message,
            remedy: "this is a daemon-side read failure, not an answer about the operation: the archive entry "
                + "was opened for reading and the read is what failed, so re-issuing the call with a different "
                + "operationId fixes nothing. Ask the same process what it can see — "
                + "`\(DaemonInvocation.command) --evidence-stats` prints `listFailure` when the archive cannot be "
                + "listed at all and `count` when it can — then make the entry readable where it lies "
                + "(`ls -l` the archive directory the `dir` key names, and the file inside it). Do not delete, "
                + "rename or rewrite the entry to get past this refusal: that destroys the only bytes recording "
                + "the operation, and the refusal says nothing was returned rather than that nothing was recorded."
        )
    }

    /// The attachment a stored operation was archived under, or nil when this
    /// process never wrote it (unknown, which is not the same as "belongs to
    /// another app").
    private func archiveOwner(of operationId: String) -> AttachedApp? {
        archivedUnderApp.last { $0.operationId == operationId }?.app
    }

    /// Record which app an archived pack belonged to, capped FIFO. Called on
    /// every persistence path (`store` and `replace` both reach `persist`), so a
    /// pack rewritten by `diagnose` keeps its original owner.
    private func recordArchiveOwner(of pack: EvidencePack) {
        guard let app = attachedApp else { return }
        archivedUnderApp.removeAll { $0.operationId == pack.operationId }
        archivedUnderApp.append((pack.operationId, app))
        let cap = EngineCore.historyLimit * 4
        if archivedUnderApp.count > cap {
            archivedUnderApp.removeFirst(archivedUnderApp.count - cap)
        }
    }

    @discardableResult
    private func store(_ pack: EvidencePack) -> Bool? {
        history.append(pack)
        if history.count > EngineCore.historyLimit {
            history.removeFirst(history.count - EngineCore.historyLimit)
        }
        return persist(pack)
    }

    private func replace(_ pack: EvidencePack) {
        if let index = history.lastIndex(where: { $0.operationId == pack.operationId }) {
            history[index] = pack
        } else {
            history.append(pack)
        }
        // A diagnosed archive entry is appended above, so the documented
        // in-memory bound has to be enforced here too (R1-06 made diagnose able
        // to resolve packs that live only on disk).
        if history.count > EngineCore.historyLimit {
            history.removeFirst(history.count - EngineCore.historyLimit)
        }
        _ = persist(pack)
    }

    /// Best-effort archive write (spec v1.5 §9.3): never throws so a disk
    /// fault cannot break the main pipeline. Returns nil when persistence is
    /// disabled (`evidenceStore == nil`, i.e. "no archive configured" — not a
    /// failure) and otherwise the actual outcome, which is also recorded in
    /// `lastEvidencePersistenceFailure` (R1-07).
    private func persist(_ pack: EvidencePack) -> Bool? {
        recordArchiveOwner(of: pack)
        guard let evidenceStore else { return nil }
        if evidenceStore.write(pack) {
            lastEvidencePersistenceFailure = nil
            return true
        }
        lastEvidencePersistenceFailure = EvidencePersistenceFailure(
            operationId: pack.operationId,
            directory: evidenceStore.directory,
            at: nowISO()
        )
        return false
    }

    /// `nil` = 没有测量（任一次树采集缺席），绝不是"界面没有变化"（R1-03）。
    private static func axChanged(before: AxTreeSnapshot?, after: AxTreeSnapshot?) -> Bool? {
        guard let before, let after else { return nil }
        return before.digest != after.digest
    }

    /// R1-09 的投递形状：`count` 始终是真实总数，数组按
    /// `humanEventWireLimit` 截断（不静默丢数）。
    static func humanEventsWire(_ events: [InputEvent]) -> [[String: Any]] {
        events.prefix(Self.humanEventWireLimit).map { event in
            ["timestamp": event.timestamp, "source": event.source.rawValue]
        }
    }

    /// R1-05: wraps a failed roll-forward step. `GPError` is **not** a
    /// `LocalizedError`, so the previous `error.localizedDescription`
    /// interpolation destroyed the inner code/message/remedy (the agent saw
    /// "The operation couldn't be completed. (GPError error 0.)") and
    /// GP_E_BUSY_INPUT's `degrade: true` escape hatch never arrived. The
    /// wrapper keeps the frozen code GP_E_RESTORE_STEP_FAILED and carries the
    /// inner error verbatim.
    static func restoreStepFailure(index: Int, inner: Error) -> GPError {
        let prefix = "ffwd step \(index) failed"
        guard let inner = inner as? GPError else {
            return GPError(code: .restoreStepFailed, message: "\(prefix): \(inner)")
        }
        return GPError(
            code: .restoreStepFailed,
            message: "\(prefix): \(inner.code.rawValue) \(inner.message)",
            remedy: "step \(index) reported \(inner.code.rawValue): \(inner.remedy) — fix that, then re-run restore with the corrected steps"
        )
    }

    /// `performAction` 的失败成因 + 与该成因一致的 remedy（X-9 后半）。W3-B 之后
    /// `performAction` 会抛 `pingTimeout`（应用在 AX 调用里没答完）与
    /// `treeCaptureFailed`（选择器搜索耗尽预算），两者过去都落进
    /// "action failed: …" 配上 GP_E_ACT_FAILED 的默认文案（"换个动作或核对选择器"）,
    /// 把通道超时说成选择器问题。错误码不动（码表冻结）。
    static func actRejection(for error: ChannelError) -> (reason: String, remedy: String?) {
        switch error {
        case .actRejected(let reason):
            return ("action rejected: \(reason)", nil)
        case .pingTimeout:
            // A-14: since R2-19 the selector search inside `performAction` runs
            // under its own wall-clock budget and every AX call in it is capped
            // at what is left of that budget, so a `pingTimeout` here can be the
            // *search* aborting mid-tree. The old wording asserted the opposite
            // ("the search finished", one fixed duration) and sent the agent to
            // wait on an app that may never have been asked to click.
            return (
                "action not performed: an accessibility call did not answer within its budget (per-call timeout anywhere between \(AXChannel.minMessagingTimeoutSeconds)s and \(AXChannel.messagingTimeoutSeconds)s, inside a search bounded by \(AXChannel.treeTimeoutSeconds)s)",
                "the app did not answer an accessibility call, and this engine cannot tell whether the selector search had already finished: a pingTimeout is also what a search aborted mid-tree reports, so treat the element as never located rather than as clicked-or-ruled-out. Sample the app to see whether its main thread is blocked (`sample <pid>`), and confirm the seat with `\(DaemonInvocation.command) --check-accessibility` before changing anything. If the app answers, repeat the act; narrow the selector (title/identifier) or lower maxDepth only when the reason names the accessibility time budget running out, which is the search itself. Until an answer arrives the outcome is unmeasured, so report diagnose's T2 rather than a dead click"
            )
        case .treeCaptureFailed(let reason):
            return (
                "action not attempted: \(reason)",
                "the selector search ran out of the accessibility time budget, so nothing was clicked and no element was ruled out: retry with a narrower selector (title/identifier) or a shallower tree. The AX channel is alive — verify the seat with `\(DaemonInvocation.command) --check-accessibility` and do not re-grant it on this error alone"
            )
        default:
            return ("action failed: \(error)", nil)
        }
    }

    /// X-6: one unmeasured pixel channel, in its own words. The label classifies
    /// so an agent can branch on it; the verbatim reason follows after the colon
    /// so the true cause survives into the evidence and the report. A new
    /// `ChannelError.pixelCaptureDenied` reason therefore reaches a caller
    /// instead of being folded into the Screen Recording guess.
    static func pixelCaptureFailureReason(for error: Error) -> String {
        guard let channelError = error as? ChannelError else {
            return "pixel-capture-failed: \(error)"
        }
        guard case let .pixelCaptureDenied(reason) = channelError else {
            return "pixel-capture-failed: \(channelError)"
        }
        return "\(pixelCaptureFailureLabel(reason: reason)): \(reason)"
    }

    /// Pure half of the above: which named failure a capture reason states.
    ///
    /// 顺序是有意的：**具体成因先于席位词**。原因文本里有一大半来自 Apple 的
    /// `localizedDescription`（SCKCapturer 会把原文附在稳定主语后面），而"denied /
    /// permission"这种词出现在那里的句子里并不等于"屏幕录制没给"。把席位判断放前面，
    /// 等于让一句偶然的英文措辞把代理支去系统设置——那条路径比"没测到"更贵。
    static func pixelCaptureFailureLabel(reason: String) -> String {
        let lowered = reason.lowercased()
        if lowered.contains("window-changed") || lowered.contains("window changed") {
            return "pixel-capture-window-changed"
        }
        // 同一个窗口、采集区域被拖走（尺寸没动）：两张图是两块屏幕区域的裁剪。
        // 它既不是换窗（id 相同）也不是 resize（尺寸相同），而这三者的下一步不一样，
        // 所以它要自己的标签，不能借用上面两个。
        if lowered.contains("window-moved") || lowered.contains("window moved") {
            return "pixel-capture-window-moved"
        }
        if lowered.contains("window-resized") || lowered.contains("no common pixel domain") {
            return "pixel-capture-window-resized"
        }
        if lowered.contains("timed out") || lowered.contains("timeout") {
            return "pixel-capture-timeout"
        }
        // R7 更正 R6-双失败 的归并：那条理由（不落进通用 `pixel-capture-failed`，
        // 因为通用标签既不在 p6 的容忍表也不给成因）仍然成立，但它被塞进的标签说的是
        // 一句本文件明知为假的事实——窗口是被 `SCShareableContent` 解析出来的，所以它
        // **在屏**，失败的是"拿不到它这张图"（被盖住，且独立窗口采集也失败）。
        // 标签错，下一步就错：`pixel-capture-no-onscreen-window` 的出路是"取消最小化
        // 或重开窗口"，对一只本来就显示的窗口毫无用处。所以给它自己的标签与自己的出路。
        if lowered.contains("no capture surface") || lowered.contains("is on screen but is covered") {
            return "pixel-capture-no-surface"
        }
        if lowered.contains("no on-screen") || lowered.contains("scwindow") {
            return "pixel-capture-no-onscreen-window"
        }
        if lowered.contains("scdisplay") {
            return "pixel-capture-window-outside-display"
        }
        if lowered.contains("permission") || lowered.contains("not granted") || lowered.contains("denied") {
            return "screen-recording-denied"
        }
        return "pixel-capture-failed"
    }

    /// 同一次操作的前后两张图，采集区域是不是**同一块屏幕**。半分点：亚像素的抖动
    /// 不值得把一次真实测量作废，而一次真正的移动至少是整点级的。
    static let captureBoundsTolerancePoints: Double = 0.5

    static func captureBoundsMatch(_ first: Bounds, _ second: Bounds) -> Bool {
        abs(first.x - second.x) <= captureBoundsTolerancePoints
            && abs(first.y - second.y) <= captureBoundsTolerancePoints
            && abs(first.width - second.width) <= captureBoundsTolerancePoints
            && abs(first.height - second.height) <= captureBoundsTolerancePoints
    }

    /// 像素失败被**抛成错误**时，调用方自己补一句"这次失败对你那条通路意味着什么"。
    ///
    /// 这里刻意不留默认值。以前默认写的是 gp_verify 的话（"pixelDiff 保持 null、T6
    /// 降级 INCONCLUSIVE"），而全仓唯一会把 `pixelCaptureDenied` 抛出去的调用方是
    /// `capture_view` — 它根本没有 pixelDiff 可降级；gp_verify 那边捕获失败是被记进
    /// 证据包与熔断原因的（`pixel-capture-*` 标签 + `Classifier.pixelAbsentNextStep`），
    /// 从不经过这个映射。于是一句默认文案服务不存在的调用方，还让"两边共用"的注释
    /// 变成假的。现在没有调用方补话，错误里就没有那句话——不发明任何主张。
    static let captureViewDegradation =
        "gp_capture_view has no fallback: this visual review did not happen, so report it as not-seen — never infer from a missing image that the interface is fine"

    /// Maps channel failures onto protocol error codes (P0 spec §3.4).
    static func map(_ error: ChannelError, degradation: String? = nil) -> GPError {
        switch error {
        case .axUnavailable(let reason):
            return GPError(code: .axUnavailable, message: reason)
        case .appNotFound:
            return GPError(code: .appNotFound, message: "no running app matches the given bundleId/pid")
        case .actRejected(let reason):
            return GPError(code: .actFailed, message: "action rejected: \(reason)")
        case .assertTargetNotFound(let reason):
            // 两档共用渠道那一侧的真源：整树读完的负例与"停在深度档"不许再挤进同一句话。
            return GPError(code: .assertTargetNotFound, message: reason)
        case .attributeUnavailable(let reason):
            // X-9: "I could not read this attribute" is a statement about the
            // read, never about the element. It used to answer
            // GP_E_ASSERT_TARGET_NOT_FOUND — "no element matches the selector" —
            // which hands the agent a fabricated negative: a control that is
            // plainly there gets reported as absent, and the retry advice
            // ("verify the selector") points away from the real cause. The code
            // table is frozen, so the distinction rides on `axUnavailable`, the
            // one existing code that means "the accessibility channel did not
            // answer", with a remedy that denies the absence claim.
            return GPError(
                code: .axUnavailable,
                message: "the attribute could not be read: \(reason) — this is NOT evidence that the element is missing",
                remedy: "the element may be exactly where you expect it; the accessibility channel gave no answer for this one attribute. Run gp_observe to see the node and its role, then repeat gp_assert_element — a busy main thread or a view rebuilt under the selector both read as 'no answer'. Change the asserted `property` only when the app genuinely does not expose it, and do not re-grant Accessibility on this error alone: verify the seat with `\(DaemonInvocation.command) --check-accessibility`"
            )
        case .treeCaptureFailed(let reason):
            // 错误码保持 GP_E_AX_UNAVAILABLE（码表冻结），但 remedy 必须与**成因**
            // 一致：`treeCaptureFailed` 按定义是"通道活着、树抓取部分失败/超时"
            // （RuntimeChannel 注释），此时叫用户去授予辅助功能既是幻影指引又会
            // 把人引向死路（真机踩到：辅助功能已 granted 却被告知去 --grant-accessibility）。
            if Self.isBudgetFailure(reason) {
                return GPError(
                    code: .axUnavailable,
                    message: "tree capture failed: \(reason)",
                    remedy: "narrow the scope: retry observe/snapshot with a smaller maxDepth (1...10) or a more specific selector; the AX channel is alive — only this capture hit its time budget. Do not re-grant Accessibility: verify the seat with `\(DaemonInvocation.command) --check-accessibility`"
                )
            }
            return GPError(code: .axUnavailable, message: "tree capture failed: \(reason)")
        case .pixelCaptureDenied(let reason):
            // X-6 (same rule as the act path): the capture's real cause is part
            // of the answer, and only a cause that actually names the seat gets
            // the grant-the-seat advice. Every variant keeps the honest
            // degradation statement (pixelDiff null → T6 INCONCLUSIVE).
            let label = Self.pixelCaptureFailureLabel(reason: reason)
            let seatAdvice = "grant Screen Recording to the daemon (System Settings > Privacy & Security > Screen Recording), then restart the daemon to pick it up; verify with `\(DaemonInvocation.command) --check-screen-permission`"
            let advice: String
            switch label {
            case "screen-recording-denied":
                advice = seatAdvice
            case "pixel-capture-timeout":
                advice = "the capture query itself ran out of its time budget, so this is not a missing Screen Recording seat (confirm in one line with `\(DaemonInvocation.command) --check-screen-permission` and do not re-grant on this error alone): the window server or ScreenCaptureKit did not answer in time — retry the operation after the app stops redrawing, and narrow the observed window if it repeats"
            case "pixel-capture-no-onscreen-window":
                advice = "the target owns no on-screen window right now, which no permission grant can fix (the seat is verifiable with `\(DaemonInvocation.command) --check-screen-permission`): unminimise or reopen the window, or attach to the pid that owns it, then retry"
            case "pixel-capture-window-outside-display":
                advice = "the window frame intersects no display, so the capture area is off every screen: move the window back on screen (or check its saved frame) and retry — the Screen Recording seat is not the problem, verify it with `\(DaemonInvocation.command) --check-screen-permission` if unsure"
            // R9: `pixel-capture-no-surface` used to fall into `default:`, whose
            // text sends the agent to re-grant Screen Recording and restart the
            // daemon. The MCP shell forwards daemon remedies verbatim, so a
            // covered window produced a restart order — and a restart cancels
            // any act in flight. The classifier already rules on this label
            // (`Classifier.pixelAbsentNextStep`); the advice must say the same
            // thing the label does: the window is on screen, the cover is the
            // cause, and no seat or daemon state is involved.
            case "pixel-capture-no-surface":
                advice = "the window is on screen — the daemon resolved it through SCShareableContent — but no picture of it exists: another window covers it and the window-isolated capture failed too. Nothing is minimised and no permission is missing, so there is nothing to re-grant here; bring the target above whatever covers it (raise it, click its title bar, or move the covering window aside) and retry. Until a capture succeeds the visual channel is not measured: read the structure with gp_observe and report the visual check as not-done rather than as passed"
            case "pixel-capture-window-changed":
                advice = "the frontmost window differed between the two captures, so there is no pixel pair to compare: keep the target window frontmost for the whole operation (a mid-operation click that moves focus re-triggers this) and retry; gp_observe confirms which window is frontmost without needing a capture"
            case "pixel-capture-window-moved":
                advice = "the same window was captured twice but at two different screen areas (its frame moved while its size stayed), so the two crops have no common domain and no pixel ratio exists for this operation: keep the window where it is — or move it back to the same origin — and retry. The Screen Recording seat is not the cause here and nothing about the seat or the daemon process is involved; until one and the same area is captured twice, report the visual channel as not measured"
            case "pixel-capture-window-resized":
                advice = "the window changed size during the operation, so the two captures share no pixel domain: retry while the window keeps its size — a live-autosizing or animating window will keep hitting this — or take a baseline with gp_snapshot before the operation and compare against the AX tree when the size cannot be held"
            case "pixel-capture-failed":
                advice = "the capture failed with a cause this classifier cannot name: the verbatim reason after the label is the daemon's own words and it is the only trustworthy guide here — act on what it states, confirm the seat reads back granted with `\(DaemonInvocation.command) --check-screen-permission` before changing anything about permissions, and report the visual channel as not measured until a capture succeeds"
            default:
                // R10-中5: this arm used to carry the seat sentence, and it was
                // reached by nothing — `pixelCaptureFailureLabel` is a closed set of
                // returns and every one of them has its own case above (the two-way
                // set equality in `mcp-shell/test/remedy-surface.test.mjs` is what
                // keeps that true). Unreachable is not the same as harmless: the text
                // stayed live for the *next* label anyone adds, and it ordered a
                // re-grant and a daemon restart — the second of which cancels an act
                // in flight on the user's screen — for a cause this switch has never
                // measured. Say only what an unclassifiable cause supports: read the
                // verbatim reason, and change nothing about the seat or the process
                // on this line's authority.
                advice = "this failure carries a cause the capture classifier does not recognise, so nothing here can say what it was: read the verbatim reason after the label above, which is the daemon's own words and the only evidence available. Do not re-grant anything and do not recycle the daemon on this answer — neither is implicated by a cause this switch did not name, and restarting cancels an act that is mid-flight on the user's screen. If the reason does state a permission problem, confirm the seat reads back granted with `\(DaemonInvocation.command) --check-screen-permission` before touching it. Until a capture succeeds the visual channel is not measured: read the structure with gp_observe and report the visual check as not-done rather than as passed"
            }
            return GPError(
                code: .axUnavailable,
                message: "window capture unavailable (\(label)): \(reason)",
                remedy: degradation.map { "\(advice). \($0)" } ?? advice
            )
        case .pingTimeout:
            return GPError(code: .actFailed, message: "app unresponsive (AX ping timeout)")
        }
    }

    /// 是否为"时间预算耗尽"类失败（而非权限缺失）。按 reason 文本判定，与
    /// `AXChannel` 的预算措辞同源；未知形态保守回落默认 remedy（不硬猜）。
    static func isBudgetFailure(_ reason: String) -> Bool {
        let lowered = reason.lowercased()
        return lowered.contains("budget") || lowered.contains("timeout") || lowered.contains("timed out")
    }

    /// Keeps subtrees rooted at nodes whose role matches (observe role filter).
    /// 角色拼法与选择器**同一套判据**（`AXChannel.roleMatches` 同时接受
    /// `button`/`Button`/`AXButton`）。逐字比较时这里会返回空数组，而选择器那条
    /// 路同一个拼法能命中——于是 `gp_observe {role:"button"}` 对着一棵满是按钮的
    /// 树答 `axTree: []`、`nodeCount: 0` 加一个"空树"的摘要：一句凭空造出来的
    /// "这里没有按钮"。
    static func prune(_ roots: [AxNode], matchingRole role: String) -> [AxNode] {
        var result: [AxNode] = []
        for node in roots {
            if AXChannel.roleMatches(selectorRole: role, axRole: node.role) {
                result.append(node)
            } else {
                result.append(contentsOf: prune(node.children, matchingRole: role))
            }
        }
        return result
    }

    private static func wireValue(_ value: StringOrBool) -> Any {
        switch value {
        case .string(let string): return string
        case .bool(let bool): return bool
        }
    }
}

extension AxNode {
    static let arrayEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()
}
