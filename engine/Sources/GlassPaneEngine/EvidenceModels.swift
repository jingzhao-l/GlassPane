import Foundation

// MARK: - Primitive value wrappers

/// Explicit JSON null. Z5 channel has no in-process probes; handler/state
/// signals are encoded as *required* nulls (honest absence, P0 spec §4.2).
public struct JSONNull: Codable, Equatable {
    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard container.decodeNil() else {
            throw DecodingError.typeMismatch(
                JSONNull.self,
                .init(codingPath: decoder.codingPath, debugDescription: "expected null")
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encodeNil()
    }
}

/// JSON `string | boolean` union used by assertion expected/actual.
public enum StringOrBool: Codable, Equatable {
    case string(String)
    case bool(Bool)

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let boolValue = try? container.decode(Bool.self) {
            self = .bool(boolValue)
        } else if let stringValue = try? container.decode(String.self) {
            self = .string(stringValue)
        } else {
            throw DecodingError.typeMismatch(
                StringOrBool.self,
                .init(codingPath: decoder.codingPath, debugDescription: "expected string or boolean")
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        }
    }
}

// MARK: - Enumerations (raw values are the wire contract)

public enum AttributionLevel: String, Codable {
    case soft, strong, weak
}

/// Integer 0–3 is enforced by the raw-value enum: decoding 4 throws.
public enum CircuitBreakerLevel: Int, Codable, Equatable {
    case normal = 0
    case degraded = 1
    case actFailedChannelAlive = 2
    case channelFault = 3
}

public enum Action: String, Codable, CaseIterable {
    case press, increment, decrement
    case showMenu, confirm, cancel, pick
}

public enum AssertionProperty: String, Codable, CaseIterable {
    case title, value, role, enabled, focused
}

public enum DiagnosisClass: String, Codable {
    case t0 = "T0", t1 = "T1", t2 = "T2", t3 = "T3", t4 = "T4"
    case t5 = "T5", t6 = "T6", t7 = "T7", t8 = "T8", t9 = "T9"
    case noAnomaly = "NO_ANOMALY"
    case inconclusive = "INCONCLUSIVE"
}

// MARK: - Signal structures

public struct Selector: Codable, Equatable {
    public let role: String
    public let title: String?
    public let identifier: String?

    public init(role: String, title: String? = nil, identifier: String? = nil) {
        self.role = role
        self.title = title
        self.identifier = identifier
    }
}

public struct Bounds: Codable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct ActSignal: Codable, Equatable {
    public let selector: Selector
    public let action: Action
    public let actConfirmed: Bool

    public init(selector: Selector, action: Action, actConfirmed: Bool) {
        self.selector = selector
        self.action = action
        self.actConfirmed = actConfirmed
    }
}

public struct AxEventSignal: Codable, Equatable {
    public let treeDigestBefore: String
    public let treeDigestAfter: String
    public let nodeCount: Int
    public let axChanged: Bool
    public let latencyMs: Double

    public init(
        treeDigestBefore: String,
        treeDigestAfter: String,
        nodeCount: Int,
        axChanged: Bool,
        latencyMs: Double
    ) {
        self.treeDigestBefore = treeDigestBefore
        self.treeDigestAfter = treeDigestAfter
        self.nodeCount = nodeCount
        self.axChanged = axChanged
        self.latencyMs = latencyMs
    }
}

public struct PixelDiffSignal: Codable, Equatable {
    public let changedPixelRatio: Double
    public let bounds: Bounds?
    public let windowId: Int
    /// Provenance, not measurement: this archive **never carried** the `bounds` key.
    ///
    /// The frozen schema (`kernel/schemas/evidence-pack.schema.json`, L130-147)
    /// requires the key and types it `oneOf [bounds, null]` — so there is no byte
    /// shape inside the contract that means "nobody wrote this field". Pre-freeze
    /// packs (the Swift synthesized encoder omitted the key whenever bounds was
    /// nil) therefore arrive as `nil`, which this file defines as the measured
    /// answer "no pixel changed". Refusing to read them is not the fix either:
    /// `EvidenceStore` is the audit trail, and "cannot prove ⇒ refuse" is the move
    /// this project keeps rejecting (R1-06, and the `resolvedPack` comment that
    /// says an entry this process never wrote is *unknown*, not contradicted).
    ///
    /// So the read stays lenient and the fact travels the one channel the repo
    /// already uses for "a measurement channel that did not run":
    /// `circuitBreaker.reason`, stamped by `markingMissingBoundsProvenance` at
    /// read time — same doctrine as `late-arrivals-unmeasured`. Re-encoding still
    /// adds the explicit null (that asymmetry is ok-05's documented point), but
    /// now it says what it is.
    ///
    /// Deliberately excluded from `==` below: two packs with the same three
    /// measurements are the same measurement record; this flag describes where the
    /// bytes came from, and it is a read-time annotation, never a stored field.
    public var boundsWasAbsentInArchive: Bool

    public init(
        changedPixelRatio: Double,
        bounds: Bounds?,
        windowId: Int,
        boundsWasAbsentInArchive: Bool = false
    ) {
        self.changedPixelRatio = changedPixelRatio
        self.bounds = bounds
        self.windowId = windowId
        self.boundsWasAbsentInArchive = boundsWasAbsentInArchive
    }

    enum CodingKeys: String, CodingKey {
        case changedPixelRatio, bounds, windowId
    }

    /// Equality is the three measured fields only — see
    /// `boundsWasAbsentInArchive` for why provenance is not part of it.
    public static func == (lhs: PixelDiffSignal, rhs: PixelDiffSignal) -> Bool {
        lhs.changedPixelRatio == rhs.changedPixelRatio
            && lhs.bounds == rhs.bounds
            && lhs.windowId == rhs.windowId
    }

    /// `bounds` stays a required, nullable key (P0 §4.2): a nil bounds is the
    /// measured answer "no pixel changed", not an unknown field. The synthesized
    /// encoder omitted the key whenever bounds was nil, which made every
    /// zero-diff pack fail the frozen schema's required list on read; absence is
    /// therefore written as explicit null, the same way `Signals` writes
    /// `handlerProbe`/`stateDiff`.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(changedPixelRatio, forKey: .changedPixelRatio)
        if let bounds {
            try container.encode(bounds, forKey: .bounds)
        } else {
            try container.encodeNil(forKey: .bounds)
        }
        try container.encode(windowId, forKey: .windowId)
    }

    /// The read side: absence decodes (the archive stays readable) but is
    /// recorded, so `markingMissingBoundsProvenance` can say out loud that the
    /// `nil` this pack now carries was never measured.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        changedPixelRatio = try container.decode(Double.self, forKey: .changedPixelRatio)
        boundsWasAbsentInArchive = !container.contains(.bounds)
        bounds = try container.decodeIfPresent(Bounds.self, forKey: .bounds)
        windowId = try container.decode(Int.self, forKey: .windowId)
    }
}

public struct ResponsivenessSignal: Codable, Equatable {
    public let responsive: Bool
    public let pingMs: Double

    public init(responsive: Bool, pingMs: Double) {
        self.responsive = responsive
        self.pingMs = pingMs
    }
}

public struct CrashSignal: Codable, Equatable {
    public let processAliveBefore: Bool
    public let processAliveAfter: Bool

    public init(processAliveBefore: Bool, processAliveAfter: Bool) {
        self.processAliveBefore = processAliveBefore
        self.processAliveAfter = processAliveAfter
    }
}

// MARK: - Producer-side field bounds

/// Every length rule the frozen evidence contract states, in the unit it states
/// it in. `kernel/schemas/evidence-pack.schema.json` counts `maxLength` in
/// **Unicode code points** (JSON Schema `maxLength` semantics), and
/// `mcp-shell/src/tools.ts` counts `z.string().max()` in the same unit (zod 4.6.7
/// `$ZodCheckMaxLength` uses `util.codePointLength`); `kernel/dist/evidence-pack.js`
/// names the remaining producer-side divergence (Swift counting a different unit).
/// 2026-12-28 改正：此前这里按 UTF-16 码元截断，而契约按码点计数——600 个 emoji
/// （600 码点 / 1200 码元）是 schema 收下的合法值，却会被 `bounded` 错截成
/// "… (1200 UTF-16 units total)"，一份契约两个判决。现在按码点截。
///
/// Clipping is always said out loud: a truncated value that looks complete is
/// the same dishonesty in a smaller font, and the reader has to be able to tell
/// "the probe reported 4 KiB and the archive kept the head" from "the probe
/// reported exactly this". Same rule `RecipeLoader.capped` applies to error text.
enum ArchiveFieldBounds {
    static let stateKeyMaxCodePoints = 512
    static let stateValueMaxCodePoints = 1024
    static let handlerFileMaxCodePoints = 512
    static let probeVersionMaxCodePoints = 64

    /// `value`, in Unicode code points, cut to `limit` with the elision named.
    static func bounded(_ value: String, maxCodePoints limit: Int) -> String {
        let scalars = Array(value.unicodeScalars)
        guard scalars.count > limit else { return value }
        let marker = "… (\(scalars.count) code points total)"
        let markerPoints = marker.unicodeScalars.count
        // Keep at least one code point of the value itself: `key` and `file` carry
        // `minLength: 1`, and an empty clipped value would read as "there was
        // nothing here" rather than "this was clipped from N".
        let keep = max(1, limit - markerPoints)
        var kept = String.UnicodeScalarView()
        kept.append(contentsOf: scalars.prefix(keep))
        return String(kept) + marker
    }
}

// MARK: - Probe signals (P6 spec v6.0 §3.1, Z1–Z4.5 channel)

/// One handler hit localized by source location (Z1 macro instrumentation).
public struct HandlerRef: Codable, Equatable {
    public let file: String
    public let line: Int

    public init(file: String, line: Int) {
        // §2.2 wire text of arbitrary length, `maxLength: 512` in the schema.
        self.file = ArchiveFieldBounds.bounded(file, maxCodePoints: ArchiveFieldBounds.handlerFileMaxCodePoints)
        self.line = line
    }
}

/// Handler-probe signal: present when a GlassPaneProbe connection was alive
/// for the act window (§2/§3). `lateCount` is refreshed at diagnose time
/// (async arrivals within the 2s grace window, T8 evidence).
public struct HandlerProbeSignal: Codable, Equatable {
    public static let maxHandlers = 32

    public let probeVersion: String
    public let hitCount: Int
    public let handlers: [HandlerRef]
    public let lateCount: Int
    /// 这个窗口**量到**过多少个不同的 handler 站点——截断之前的那个数。
    ///
    /// 它不进编码、不进 `==`，因为它不是发布面的一部分，而是**生产端的来源信息**：
    /// `handlers` 被 `maxHandlers` 截掉的那几条在档案里没有任何键可以安身
    /// （`kernel/schemas/evidence-pack.schema.json` 的 `handlerProbeSignal` 是
    /// strictObject 且 `handlers` 带 `maxItems: 32`），于是"40 条进、32 条归档"
    /// 这件事从前一个字都没说。`EngineCore.act` 拿它与 `handlers.count` 一比，
    /// 就知道要不要往 `circuitBreaker.reason` 里追加
    /// `handler-list-truncated`——那是这个 pack 里"有一条测量通道没测完"的既有归宿
    /// （`probe-events-evicted` / `late-arrivals-unmeasured` 用的同一个家）。
    ///
    /// 从档案读回来时它只能等于留下的条数：磁盘上那一份无法对没留下的几条作保，
    /// 而那句实话已经随 `circuitBreaker.reason` 一起持久化了。
    let distinctHandlersInWindow: Int

    public init(probeVersion: String, hitCount: Int, handlers: [HandlerRef], lateCount: Int = 0) {
        // `maxLength: 64`, same $defs block as `handlers[].file`.
        self.probeVersion = ArchiveFieldBounds.bounded(
            probeVersion, maxCodePoints: ArchiveFieldBounds.probeVersionMaxCodePoints
        )
        self.hitCount = hitCount
        self.distinctHandlersInWindow = handlers.count
        self.handlers = Array(handlers.prefix(Self.maxHandlers))
        self.lateCount = lateCount
    }

    /// 冻结的四个键，一个字不多（`additionalProperties: false`）。显式实现
    /// `Codable` 只为把 `distinctHandlersInWindow` 挡在编码面之外。
    enum CodingKeys: String, CodingKey {
        case probeVersion, hitCount, handlers, lateCount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.probeVersion = try container.decode(String.self, forKey: .probeVersion)
        self.hitCount = try container.decode(Int.self, forKey: .hitCount)
        self.handlers = try container.decode([HandlerRef].self, forKey: .handlers)
        self.lateCount = try container.decode(Int.self, forKey: .lateCount)
        self.distinctHandlersInWindow = self.handlers.count
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(probeVersion, forKey: .probeVersion)
        try container.encode(hitCount, forKey: .hitCount)
        try container.encode(handlers, forKey: .handlers)
        try container.encode(lateCount, forKey: .lateCount)
    }

    /// 显式实现：来源信息不参与相等判定，比较的就是发布的那四个字段——与加入
    /// `distinctHandlersInWindow` 之前合成出来的 `==` 逐字等价。
    public static func == (lhs: HandlerProbeSignal, rhs: HandlerProbeSignal) -> Bool {
        lhs.probeVersion == rhs.probeVersion
            && lhs.hitCount == rhs.hitCount
            && lhs.handlers == rhs.handlers
            && lhs.lateCount == rhs.lateCount
    }
}

public enum StateDiffSource: String, Codable {
    case z1Macro = "z1-macro"
    case z2Mirror = "z2-mirror"
    case z3KVC = "z3-kvc"
}

/// One before/after pair; values are canonical strings, bounded on the way in
/// by the unit the frozen schema counts (`maxLength: 1024`, Unicode code points)
/// with any elision said out loud — the probe side's "≤1 KiB" rule was never
/// enforceable from here, so an oversized frame used to be archived verbatim and
/// then refused by the published reader.
public struct StateEntry: Codable, Equatable {
    public let key: String
    public let before: String
    public let after: String

    public init(key: String, before: String, after: String) {
        self.key = ArchiveFieldBounds.bounded(key, maxCodePoints: ArchiveFieldBounds.stateKeyMaxCodePoints)
        self.before = ArchiveFieldBounds.bounded(before, maxCodePoints: ArchiveFieldBounds.stateValueMaxCodePoints)
        self.after = ArchiveFieldBounds.bounded(after, maxCodePoints: ArchiveFieldBounds.stateValueMaxCodePoints)
    }
}

public struct StateDiffSignal: Codable, Equatable {
    public static let maxEntries = 64

    public let source: StateDiffSource
    public let changed: Bool
    public let entries: [StateEntry]
    /// 这一轮真的变了多少个键（截断之前的数），与 `HandlerProbeSignal
    /// .distinctHandlersInWindow` 同一个道理：`entries` 被 `maxEntries` 截到 64 条时，
    /// 档案里只剩 `changed: true`，"64 之外的还有 6 个键"这件事没有一个字说过。
    /// 它不进编码、不进 `==`；从档案读回来时只能等于留下的条数。
    let changedKeysInWindow: Int

    public init(source: StateDiffSource, changed: Bool, entries: [StateEntry]) {
        self.source = source
        self.changed = changed
        self.changedKeysInWindow = entries.count
        self.entries = Array(entries.sorted { $0.key < $1.key }.prefix(Self.maxEntries))
    }

    /// 冻结的三个键（`stateDiffSignal` 同样是 strictObject）。
    enum CodingKeys: String, CodingKey {
        case source, changed, entries
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.source = try container.decode(StateDiffSource.self, forKey: .source)
        self.changed = try container.decode(Bool.self, forKey: .changed)
        self.entries = try container.decode([StateEntry].self, forKey: .entries)
        self.changedKeysInWindow = self.entries.count
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(source, forKey: .source)
        try container.encode(changed, forKey: .changed)
        try container.encode(entries, forKey: .entries)
    }

    public static func == (lhs: StateDiffSignal, rhs: StateDiffSignal) -> Bool {
        lhs.source == rhs.source
            && lhs.changed == rhs.changed
            && lhs.entries == rhs.entries
    }
}

/// Decodes a strictly-optional object signal: absent key -> nil;
/// present-but-null or wrong shape -> throws (mirrors the JSON Schema which
/// allows absence but not null for object signals).
extension KeyedDecodingContainer {
    public func decodePresent<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T? {
        guard contains(key) else { return nil }
        return try decode(T.self, forKey: key)
    }
}

public struct Signals: Codable, Equatable {
    public var act: ActSignal
    public var axEvent: AxEventSignal?
    /// P6 §3.1: `null | object`. The key is always present; null remains the
    /// honest absence marker when no probe connection served the window.
    public var handlerProbe: HandlerProbeSignal?
    public var stateDiff: StateDiffSignal?
    public var pixelDiff: PixelDiffSignal?
    public var responsiveness: ResponsivenessSignal?
    public var crash: CrashSignal?

    public init(
        act: ActSignal,
        axEvent: AxEventSignal? = nil,
        handlerProbe: HandlerProbeSignal? = nil,
        stateDiff: StateDiffSignal? = nil,
        pixelDiff: PixelDiffSignal? = nil,
        responsiveness: ResponsivenessSignal? = nil,
        crash: CrashSignal? = nil
    ) {
        self.act = act
        self.axEvent = axEvent
        self.handlerProbe = handlerProbe
        self.stateDiff = stateDiff
        self.pixelDiff = pixelDiff
        self.responsiveness = responsiveness
        self.crash = crash
    }

    enum CodingKeys: String, CodingKey {
        case act, axEvent, handlerProbe, stateDiff, pixelDiff, responsiveness, crash
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        act = try container.decode(ActSignal.self, forKey: .act)
        axEvent = try container.decodePresent(AxEventSignal.self, forKey: .axEvent)
        // Required keys, nullable values: JSON null -> nil, object -> decoded,
        // wrong shape -> throws (mirrors the JSON Schema oneOf [null, object]).
        // Absence is a decode error: the keys stay required (§3.1).
        guard container.contains(.handlerProbe) else {
            throw DecodingError.keyNotFound(
                CodingKeys.handlerProbe,
                .init(codingPath: container.codingPath, debugDescription: "handlerProbe is required (null allowed)")
            )
        }
        guard container.contains(.stateDiff) else {
            throw DecodingError.keyNotFound(
                CodingKeys.stateDiff,
                .init(codingPath: container.codingPath, debugDescription: "stateDiff is required (null allowed)")
            )
        }
        handlerProbe = try container.decodeIfPresent(HandlerProbeSignal.self, forKey: .handlerProbe)
        stateDiff = try container.decodeIfPresent(StateDiffSignal.self, forKey: .stateDiff)
        pixelDiff = try container.decodePresent(PixelDiffSignal.self, forKey: .pixelDiff)
        responsiveness = try container.decodePresent(ResponsivenessSignal.self, forKey: .responsiveness)
        crash = try container.decodePresent(CrashSignal.self, forKey: .crash)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(act, forKey: .act)
        try container.encodeIfPresent(axEvent, forKey: .axEvent)
        if let handlerProbe {
            try container.encode(handlerProbe, forKey: .handlerProbe)
        } else {
            try container.encodeNil(forKey: .handlerProbe)
        }
        if let stateDiff {
            try container.encode(stateDiff, forKey: .stateDiff)
        } else {
            try container.encodeNil(forKey: .stateDiff)
        }
        try container.encodeIfPresent(pixelDiff, forKey: .pixelDiff)
        try container.encodeIfPresent(responsiveness, forKey: .responsiveness)
        try container.encodeIfPresent(crash, forKey: .crash)
    }
}

public struct Attribution: Codable, Equatable {
    public var level: AttributionLevel
    public var contaminated: Bool

    public init(level: AttributionLevel, contaminated: Bool) {
        self.level = level
        self.contaminated = contaminated
    }
}

public struct CircuitBreaker: Codable, Equatable {
    public var level: CircuitBreakerLevel
    public var reason: String?

    public init(level: CircuitBreakerLevel, reason: String? = nil) {
        self.level = level
        self.reason = reason
    }

    enum CodingKeys: String, CodingKey {
        case level, reason
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        level = try container.decode(CircuitBreakerLevel.self, forKey: .level)
        reason = try container.decodePresent(String.self, forKey: .reason)
    }
}

public struct Assertion: Codable, Equatable {
    public let kind: String
    public let selector: Selector
    public let property: AssertionProperty
    public let expected: StringOrBool
    public let actual: StringOrBool
    public let passed: Bool

    public init(
        selector: Selector,
        property: AssertionProperty,
        expected: StringOrBool,
        actual: StringOrBool,
        passed: Bool
    ) {
        self.kind = "element_property"
        self.selector = selector
        self.property = property
        self.expected = expected
        self.actual = actual
        self.passed = passed
    }

    enum CodingKeys: String, CodingKey {
        case kind, selector, property, expected, actual, passed
    }
}

public struct DiagnosisReport: Codable, Equatable {
    public let path: String
    public let anomaly: String
    public let evidence: String
    public let next: String

    public init(path: String, anomaly: String, evidence: String, next: String) {
        self.path = path
        self.anomaly = anomaly
        self.evidence = evidence
        self.next = next
    }
}

public struct Diagnosis: Codable, Equatable {
    public let `class`: DiagnosisClass
    public let report: DiagnosisReport

    public init(`class`: DiagnosisClass, report: DiagnosisReport) {
        self.class = `class`
        self.report = report
    }

    enum CodingKeys: String, CodingKey {
        case `class` = "class"
        case report
    }
}

// MARK: - Evidence pack

public struct EvidencePack: Codable, Equatable {
    public static let schemaVersionConst = "glasspane.evidence/0.1"
    /// 冻结（Phase B 入口第 0 步）读取兼容：draft 期落盘的历史包仍可解码，
    /// 新写入恒用 v0.1。draft 字符串自此只读不写。
    public static let legacySchemaVersions: Set<String> = ["glasspane.evidence/0.1-draft"]

    public let schemaVersion: String
    public let operationId: String
    public let createdAt: String
    public var attribution: Attribution
    public var circuitBreaker: CircuitBreaker
    public var signals: Signals
    public var assertion: Assertion?
    public var diagnosis: Diagnosis?

    public init(
        schemaVersion: String = schemaVersionConst,
        operationId: String,
        createdAt: String,
        attribution: Attribution,
        circuitBreaker: CircuitBreaker,
        signals: Signals,
        assertion: Assertion? = nil,
        diagnosis: Diagnosis? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.operationId = operationId
        self.createdAt = createdAt
        self.attribution = attribution
        self.circuitBreaker = circuitBreaker
        self.signals = signals
        self.assertion = assertion
        self.diagnosis = diagnosis
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion, operationId, createdAt, attribution
        case circuitBreaker, signals, assertion, diagnosis
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(String.self, forKey: .schemaVersion)
        operationId = try container.decode(String.self, forKey: .operationId)
        createdAt = try container.decode(String.self, forKey: .createdAt)
        attribution = try container.decode(Attribution.self, forKey: .attribution)
        circuitBreaker = try container.decode(CircuitBreaker.self, forKey: .circuitBreaker)
        signals = try container.decode(Signals.self, forKey: .signals)
        // Null and absent both decode to nil; encoding always writes the key
        // (null when nil) so fixture roundtrips preserve the explicit shape.
        assertion = try container.decodeIfPresent(Assertion.self, forKey: .assertion)
        diagnosis = try container.decodeIfPresent(Diagnosis.self, forKey: .diagnosis)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(operationId, forKey: .operationId)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(attribution, forKey: .attribution)
        try container.encode(circuitBreaker, forKey: .circuitBreaker)
        try container.encode(signals, forKey: .signals)
        try container.encode(assertion, forKey: .assertion)
        try container.encode(diagnosis, forKey: .diagnosis)
    }
}

// MARK: - Invariant validation (patterns Codable cannot express)

public enum EvidencePackError: Error, Equatable {
    case badSchemaVersion(String)
    case badOperationId(String)
    case badCreatedAt(String)
}

public extension EvidencePack {
    private static let operationIdRegex = try! NSRegularExpression(
        pattern: "^op_[0-9A-HJKMNP-TV-Z]{26}$"
    )
    private static let createdAtRegex = try! NSRegularExpression(
        pattern: "^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}\\.\\d{3}Z$"
    )

    /// The label `markingMissingBoundsProvenance` stacks onto
    /// `circuitBreaker.reason` for an archive that never carried
    /// `pixelDiff.bounds`. Same home, same reason as
    /// `EngineCore.lateArrivalsUnmeasuredLabel`: the frozen schema cannot carry the
    /// fact as a key (`additionalProperties: false`, and `bounds` is
    /// `oneOf [object, null]` with no "absent" member), so the one field that means
    /// "a measurement channel that did not run" is the pack's own reason.
    public static let pixelDiffBoundsNotArchivedLabel = "pixelDiff-bounds-not-in-archive"

    /// Return this pack with the missing-`bounds` provenance said out loud, once.
    ///
    /// Only a read of stored bytes can produce the flag (`act` always writes the
    /// key), so this is not a verdict about a live measurement — it is the daemon
    /// refusing to let a pre-fix archive's blank be re-published as "no pixel
    /// changed" after `diagnose → replace → persist` rewrote those bytes. Idempotent
    /// by label, and every other channel's sentence in that reason stays untouched
    /// (the `"; "` split is what `removingLateArrivalsBasis` relies on, so this text
    /// carries no separator of its own).
    func markingMissingBoundsProvenance() -> EvidencePack {
        guard signals.pixelDiff?.boundsWasAbsentInArchive == true else { return self }
        var marked = self
        if marked.circuitBreaker.reason?.contains(Self.pixelDiffBoundsNotArchivedLabel) == true {
            return marked
        }
        let basis = "\(Self.pixelDiffBoundsNotArchivedLabel): this archive was written before the "
            + "write side started emitting pixelDiff.bounds explicitly, so the null now carried there "
            + "is an inherited blank rather than a measured no-pixel-change"
        marked.circuitBreaker.reason = marked.circuitBreaker.reason.map { $0 + "; " + basis } ?? basis
        return marked
    }

    /// Validates the pattern/const invariants the JSON Schema enforces on
    /// the TS side. Call after any decode of untrusted JSON.
    ///
    /// A3 的同一族：`NSRegularExpression` 的 `$` 也匹配"结尾换行之前"，所以从前这两条
    /// `firstMatch` 会放过 `"<op id>\n"` 与 `"<timestamp>\n"`。这里判的是**读入不信任的
    /// JSON 之后**的不变量（`decodeAndValidate`），而那份 operationId 接下来就是档案的
    /// 文件名与 `last_evidence` 的键——所以判据与参数侧必须是同一个函数，不是同一套文案：
    /// 统一走 `ParamValidation.matchesWhole`。
    func validateInvariants() throws {
        guard schemaVersion == Self.schemaVersionConst
            || Self.legacySchemaVersions.contains(schemaVersion) else {
            throw EvidencePackError.badSchemaVersion(schemaVersion)
        }
        guard ParamValidation.matchesWhole(
            operationId, regex: Self.operationIdRegex,
            utf16Length: ParamValidation.operationIdUTF16Length
        ) else {
            throw EvidencePackError.badOperationId(operationId)
        }
        guard ParamValidation.matchesWhole(createdAt, regex: Self.createdAtRegex) else {
            throw EvidencePackError.badCreatedAt(createdAt)
        }
    }

    static func decodeAndValidate(_ data: Data) throws -> EvidencePack {
        let pack = try JSONDecoder().decode(EvidencePack.self, from: data)
        try pack.validateInvariants()
        return pack
    }
}

// MARK: - JSON (de)serialization helpers

public extension EvidencePack {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    func jsonData() throws -> Data {
        try Self.encoder.encode(self)
    }
}

// MARK: - Decision log entry (C35 dual-binding, spec v3.0 §21.3)

public enum DecisionOutcome: String, Codable {
    case pass, fail, blocked, inconclusive
}

/// Structured detail a decision carries alongside its summary — the ledger's `payload`.
///
/// WHY AN EXPLICIT JSON MODEL. The engine has no arbitrary-JSON type, and the shortcuts all
/// corrupt the thing they store: `[String: Any]` is not `Codable`, and letting the decoder read
/// numbers straight as `Double` would reprint the kernel's `1` as `1.0` — the ledger hashes an
/// entry's *canonical bytes*, so re-spelling a number changes what every line hashes to and what
/// the next entry links against. `number` therefore carries a `Double` and prints integral values
/// bare, which is precisely the rule `canonicalJson` states for both TypeScript and Swift:
/// shortest roundtrip form, integral values without a fraction.
///
/// ONE SPELLING, ONE OWNER (2026-10-29 S2-1). That rule is written exactly once, in
/// `CanonicalJSON`; `encode` asks it what a value is spelled as and then picks the *carrier*
/// whose `JSONEncoder` output reproduces those bytes. It used to restate the integral cut as
/// its own literal — one decade below the cut `CanonicalJSON` applies — and then handed
/// everything above that cut to `encode(Double)`. Two writers, two numbers, two spellings:
/// `JSONEncoder` prints `1e16` as `1e+16` (measured on this host) while
/// `canonicalJson` prints `10000000000000000`, and the read side of the ledger compares line
/// bytes against `canonicalJson(entry)` — so such a line is judged corrupt and every hash from
/// that line on stops being recomputable. A restated threshold is also a threshold nobody checks
/// against the other copy, which is how the decade gap survived; `DailyRound20261029Swift1Tests`
/// now fails the moment a magnitude literal reappears in this file.
///
/// The residue the carriers cannot reach is measured and named here, not assumed away: a value
/// whose canonical spelling is a *single-digit negative* exponent (`1e-7`, `1.2345e-8`) has no
/// `Encodable` carrier — `Double` prints `1e-07` (padded) and `Decimal` prints `0.0000001`
/// (fixed), while `JSON.stringify` prints `1e-7`. Those values are why `canonicalJSONText`
/// below, not `encode`, is the spelling a byte-authoritative writer must use; the same test
/// pins the residue against node so it cannot silently grow.
public indirect enum JSONValue: Codable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null; return }
        if let flag = try? container.decode(Bool.self) { self = .bool(flag); return }
        if let text = try? container.decode(String.self) { self = .string(text); return }
        if let value = try? container.decode(Double.self) { self = .number(value); return }
        if let items = try? container.decode([JSONValue].self) { self = .array(items); return }
        if let fields = try? container.decode([String: JSONValue].self) { self = .object(fields); return }
        throw DecodingError.dataCorruptedError(
            in: container, debugDescription: "not a JSON value the ledger can store"
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let text): try container.encode(text)
        case .bool(let flag): try container.encode(flag)
        case .null: try container.encodeNil()
        case .array(let items): try container.encode(items)
        case .object(let fields): try container.encode(fields)
        case .number(let value):
            // 非有限值在两个口径里都是 `null`：`JSON.stringify(NaN)`，以及 `CanonicalJSON` 里
            // 那句 `guard double.isFinite else { return "null" }`。旧代码把它交给
            // `encode(Double)`，实测是抛 `EncodingError`（"Unable to encode Double.nan directly
            // in JSON"）——于是一个带 NaN 的 payload 在 `validateInvariants` 里抛出的是编码错，
            // 不是它本来要判的那条不变量。
            guard value.isFinite else { try container.encodeNil(); return }
            // 拼写只有一个来源（见类型文档那句 S2-1）：先问 `CanonicalJSON` 这个值该长成什么样，
            // 再选一个能把那串字节原样发出去的载体。载体是被**验**过的，不是被猜的——
            // 每一条都拿 outlet 的文本对一次，对不上就换下一条，全对不上才落回 `Double`。
            let spelling = CanonicalJSON.stringify(NSNumber(value: value))
            if let whole = Int64(exactly: value), String(whole) == spelling {
                try container.encode(whole)               // 整数量级：裸十进制，与 `canonicalJson` 同串
            } else if let decimal = Decimal(string: spelling), decimal.description == spelling {
                try container.encode(decimal)             // 固定记数法：`JSONEncoder` 打的是 Decimal 的十进制
            } else {
                try container.encode(value)               // 指数记数法（`1e+21` 一类）：stdlib 与 ECMAScript 同形
            }
        }
    }
}

public extension JSONValue {

    /// 这个 payload 的**规范字节**——决策日志取哈希、读取侧逐行比对的那个口径。
    ///
    /// 它是"一行该长成什么样"的唯一出口：`encode(to:)` 受 `Encodable` 载体所限，发不出负指数
    /// 的裸 token（`1e-7` → `Double` 打 `1e-07`、`Decimal` 打 `0.0000001`，node 打 `1e-7`），
    /// 所以任何要把字节钉下来的写侧都必须以这一条为准，而不是以 `encode` 的输出为准。
    /// 判据不在这里重述一遍：走的是 `CanonicalJSON.stringify`，与内核 `canonicalJson` 同一个函数。
    var canonicalJSONText: String { CanonicalJSON.stringify(canonicalJSONBridge) }

    /// `CanonicalJSON` 认得的那棵树（`NSNumber`/`[Any]`/`[String: Any]`/`NSNull`）。
    var canonicalJSONBridge: Any {
        switch self {
        case .string(let text): return text
        case .number(let value): return NSNumber(value: value)
        case .bool(let flag): return flag
        case .null: return NSNull()
        case .array(let items): return items.map { $0.canonicalJSONBridge }
        case .object(let fields): return fields.mapValues { $0.canonicalJSONBridge }
        }
    }
}

public struct DecisionLogEntry: Codable, Equatable {
    /// `maxLength` of `summary` in `kernel/schemas/decision-log-entry.schema.json`, in
    /// the unit that validator counts: **Unicode code points** (`SUMMARY_MAX_LENGTH` in
    /// `kernel/dist/decision-log-entry.js`, applied through `z.string().max`; zod 4.6.7's
    /// `.max` measures code points, and so do JSON Schema `maxLength` and Python's `len`).
    /// Not grapheme clusters, and not UTF-16 code units — see `validateInvariants`.
    public static let summaryMaxLength = 2048

    /// Mirror of `PAYLOAD_MAX_CANONICAL_LENGTH` in the kernel: a line whose payload can grow
    /// without bound is a line whose digest has no bound, so the cap belongs to the entry.
    public static let payloadMaxCanonicalLength = 8192


    public let entryId: String        // ^dl_[0-9A-HJKMNP-TV-Z]{26}$
    public let sequence: Int          // ≥ 0
    public let prevEntryHash: String  // ^([0-9a-f]{64})?$（创世条目为空串）
    public let operationId: String?   // 可选，^op_[0-9A-HJKMNP-TV-Z]{26}$；编码时省略而非写 null
    public let summary: String        // ≤ summaryMaxLength，单位是 Unicode 码点（与内核同一条判据）
    public let outcome: DecisionOutcome
    public let createdAt: String      // ISO-8601 毫秒 UTC
    // The four fields 0.1.6 added. All optional, and *absent* (not null) when unset — Codable's
    // synthesized `encodeIfPresent` omits them, which is what keeps the canonical bytes of every
    // pre-0.1.6 line unchanged. Without them the ledger cannot say which round a decision belongs
    // to, which kind it was, or which dimension it served.
    public let kind: String?          // ^[a-z][a-z0-9_]{0,31}$，生产者的词汇，内核不枚举
    public let round: Int?            // ≥ 0
    public let dimension: String?     // 内核 dimension id 规则，≤ 64
    public let payload: JSONValue?

    public init(
        entryId: String,
        sequence: Int,
        prevEntryHash: String,
        operationId: String? = nil,
        summary: String,
        outcome: DecisionOutcome,
        createdAt: String,
        kind: String? = nil,
        round: Int? = nil,
        dimension: String? = nil,
        payload: JSONValue? = nil
    ) {
        self.entryId = entryId
        self.sequence = sequence
        self.prevEntryHash = prevEntryHash
        self.operationId = operationId
        self.summary = summary
        self.outcome = outcome
        self.createdAt = createdAt
        self.kind = kind
        self.round = round
        self.dimension = dimension
        self.payload = payload
    }
}


// MARK: - Decision log entry invariants (patterns Codable cannot express)

public enum DecisionLogEntryError: Error, Equatable {
    case badEntryId(String)
    case badPrevEntryHash(String)
    case badOperationId(String)
    case badCreatedAt(String)
    case badSequence(Int)
    case summaryTooLong(Int)
    case badKind(String)
    case badRound(Int)
    case badDimension(String)
    case payloadTooLong(Int)
    case payloadNotAnObject
}


public extension DecisionLogEntry {
    private static let entryIdRegex = try! NSRegularExpression(
        pattern: "^dl_[0-9A-HJKMNP-TV-Z]{26}$"
    )
    private static let prevEntryHashRegex = try! NSRegularExpression(
        pattern: "^([0-9a-f]{64})?$"
    )
    private static let operationIdRegex = try! NSRegularExpression(
        pattern: "^op_[0-9A-HJKMNP-TV-Z]{26}$"
    )
    private static let createdAtRegex = try! NSRegularExpression(
        pattern: "^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}\\.\\d{3}Z$"
    )
    // The producer's own decision vocabulary: snake_case, bounded, deliberately not enumerated.
    private static let kindRegex = try! NSRegularExpression(pattern: "^[a-z][a-z0-9_]{0,31}$")
    /// Same id rule as `DIMENSION_ID_PATTERN` / `DIMENSION_ID_MAX_LENGTH` in the kernel.
    private static let dimensionRegex = try! NSRegularExpression(pattern: "^[a-z0-9]+(?:-[a-z0-9]+)*$")
    public static let dimensionMaxLength = 64

    /// Validates the pattern/const invariants the JSON Schema enforces on the
    /// TS side (mirror of `kernel/schemas/decision-log-entry.schema.json`).
    /// Call after any decode of untrusted JSON.
    func validateInvariants() throws {
        guard Self.matches(Self.entryIdRegex, entryId) else {
            throw DecisionLogEntryError.badEntryId(entryId)
        }
        guard sequence >= 0 else {
            throw DecisionLogEntryError.badSequence(sequence)
        }
        guard Self.matches(Self.prevEntryHashRegex, prevEntryHash) else {
            throw DecisionLogEntryError.badPrevEntryHash(prevEntryHash)
        }
        if let operationId {
            guard Self.matches(Self.operationIdRegex, operationId) else {
                throw DecisionLogEntryError.badOperationId(operationId)
            }
        }
        // Measured in Unicode code points, the unit the published validator of this
        // field uses: `SUMMARY_MAX_LENGTH = 2048` is applied by
        // `z.string().max(SUMMARY_MAX_LENGTH)` in `kernel/dist/decision-log-entry.js`,
        // and zod 4.6.7's length check counts code points (its `$ZodCheckMaxLength` reads
        // `Array.from(value).length`) — the same unit JSON Schema `maxLength` and Python's
        // `len(str)` count. NOT UTF-16 code units: `String.count` (grapheme clusters)
        // under-reads, while `String.utf16.count` over-reads where a summary goes astral
        // or combining — 1100 emoji are 1100 points but 2200 UTF-16 units, so either Swift
        // unit diverges from the kernel on real sentences. Measured 2026-12-23: the kernel
        // accepts a 1100-emoji summary (1100 points) that `utf16.count` (=2200) would have
        // refused, and rejects a 1500-combining-é summary (3000 points) that `count`
        // (=1500 graphemes) would have admitted. One contract, two verdicts — the chain
        // hash covers the bytes that were let in, so the unit must be the kernel's.
        // The reported number is the measurement the rule was decided on, so the
        // message cannot name a count of something else.
        let summaryPoints = summary.unicodeScalars.count
        guard summaryPoints <= Self.summaryMaxLength else {
            throw DecisionLogEntryError.summaryTooLong(summaryPoints)
        }
        guard Self.matches(Self.createdAtRegex, createdAt) else {
            throw DecisionLogEntryError.badCreatedAt(createdAt)
        }
        if let kind {
            guard Self.matches(Self.kindRegex, kind) else {
                throw DecisionLogEntryError.badKind(kind)
            }
        }
        if let round {
            guard round >= 0 else {
                throw DecisionLogEntryError.badRound(round)
            }
        }
        if let dimension {
            // A12 的复核结论：这一条**不是**缺陷，而证据是它前面那条模式，不是运气。
            // `dimension.count` 数的是字素簇，内核的 `DIMENSION_ID_MAX_LENGTH` 数的是
            // UTF-16 码元，两个单位只在非 ASCII 上分开——而 `^[a-z0-9]+(?:-[a-z0-9]+)*$`
            // 的字符类只有 ASCII 小写字母、数字与连字符，任何**过得了这条模式**的值都
            // 满足 `count == utf16.count == unicodeScalars.count`。长度判据永远只作用在
            // 已经过了模式判定的串上（两条 guard 在同一个 `&&` 里，短路顺序就是理由），
            // 所以这里没有可分裂的输入。`kind`/`entryId`/`operationId`/`createdAt`/
            // `prevEntryHash` 同一形状。真正需要统一单位的是**能装非 ASCII** 的那几个：
            // `summary`（按码点判）与 `ProjectRegistry` 的 `displayName`
            // （A12 修的那一处，读者是 `z.string().max(256)`）。
            // 钉在 `Qoder20261024EngineStorageTests` 的 dimension 那条测试上。
            guard Self.matches(Self.dimensionRegex, dimension), dimension.count <= Self.dimensionMaxLength else {
                throw DecisionLogEntryError.badDimension(dimension)
            }
        }
        if let payload {
            // The bound is on the canonical form — the same bytes the chain hashes. Measuring
            // the encoder's output would let key order or spacing hide an oversized payload,
            // and (2026-10-29 S2-1) it would measure **a different spelling**: the encoder and
            // `canonicalJson` disagreed on numbers, so the bound was computed on bytes that are
            // not the ones the chain hashes. `JSONValue.canonicalJSONText` is that one outlet,
            // so this check no longer holds a second writer.
            // 2026-12-28 改正：单位是 **Unicode 码点**，不是 UTF-16 码元。内核 0.1.26 把
            // `decision-log-entry` 的 payload 上限从 `canonical.length` 改成了
            // `codePointLength(canonical)`（`kernel` 侧提交 50145da7），zod 4.6.7 的
            // `.max` 与 JSON Schema `maxLength` 同口径。5000 个 emoji 的 payload
            // （5000 码点 / 10000 码元）内核收下，而 `utf16.count` 会错拒——一个契约两个判决。
            // 12-23 的台账写过"payload 侧不改，实测内核 payload 用 canonical.length"，
            // 那条实测基于 0.1.25；0.1.26 起已不成立。
            let canonical = payload.canonicalJSONText
            let payloadPoints = canonical.unicodeScalars.count
            guard payloadPoints <= Self.payloadMaxCanonicalLength else {
                throw DecisionLogEntryError.payloadTooLong(payloadPoints)
            }
        }
    }

    /// 这一族的每个模式都必须**整条**命中（A3）。`NSRegularExpression` 的 `$` 也匹配
    /// "结尾换行之前"，`firstMatch` 又是"找得到一段就行"，所以从前 `"<entry id>\n"`、
    /// `"<64 hex>\n"`、`"<iso>\n"` 都能过这一关——而这一关是"读入不信任的 JSON 之后"
    /// 唯一的门，过了门的字节又进哈希链。判据与参数侧、档案侧同源：同一个
    /// `ParamValidation.matchesWhole`。
    /// 空串特例照旧成立：`^([0-9a-f]{64})?$` 在 `""` 上命中长度 0，等于全长 0。
    private static func matches(_ regex: NSRegularExpression, _ value: String) -> Bool {
        ParamValidation.matchesWhole(value, regex: regex)
    }

    static func decodeAndValidate(_ data: Data) throws -> DecisionLogEntry {
        let entry = try JSONDecoder().decode(DecisionLogEntry.self, from: data)
        try entry.validateInvariants()
        return entry
    }

    func jsonData() throws -> Data {
        try EvidencePack.encoder.encode(self)
    }
}
