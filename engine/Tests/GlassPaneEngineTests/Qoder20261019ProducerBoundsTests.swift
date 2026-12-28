import XCTest
@testable import GlassPaneEngine

/// 2026-10-19 review lane, the pack-writing side.
///
/// These are the fields the frozen contract bounds and the Swift producer never
/// bounded: `kernel/schemas/evidence-pack.schema.json` counts `maxLength` in
/// **Unicode code points**, `mcp-shell/src/tools.ts` counts `z.string().max()` in
/// the same unit (zod 4.6.7 `$ZodCheckMaxLength` → `util.codePointLength`), and the
/// reader says so in its own words (`kernel/dist/evidence-pack.js`: "the Swift
/// writer counts Characters and never bounds these fields"). A pack the daemon
/// wrote and then certified with `evidencePersisted: true` is refused by the shell
/// that reads it back.
///
/// 2026-12-28 改正：本文件此前按 UTF-16 码元断言（并写了"schema 数码元"的错误主张）。
/// 实测证伪：JSON Schema `maxLength` 与 zod 4.6.7 的 `.max` 都按码点计数，内核 0.1.26
/// 也把三处上限统一到码点。`ParamValidation.length` 与 `ArchiveFieldBounds` 同批改正。
final class Qoder20261019ProducerBoundsTests: XCTestCase {

    // The caps, spelled as the schema spells them, so a change here must be a
    // change there (and this file goes red if only one side moves).
    private static let stateKeyMaxCodePoints = 512      // $defs.stateDiffSignal…key
    private static let stateValueMaxCodePoints = 1024   // …before / …after
    private static let handlerFileMaxCodePoints = 512   // $defs.handlerProbeSignal…handlers[].file
    private static let probeVersionMaxCodePoints = 64   // $defs.handlerProbeSignal.probeVersion
    private static let selectorMaxCodePoints = 512      // $defs.selector role/title/identifier

    private func hello(
        pid: Int32 = 4242,
        capabilities: [String] = ["z1", "z2"],
        probeVersion: String = "gp-probe/0.1.0"
    ) -> ProbeHello {
        ProbeHello(
            pid: pid, bundleId: "com.example.app", appName: "Example",
            probeVersion: probeVersion, capabilities: capabilities
        )
    }

    // MARK: - defect 4: producer-side bounds on the probe strings

    /// A 4 KiB `before` from a real state frame must land in an archive the
    /// frozen schema accepts, and the elision has to be readable as an elision —
    /// a clipped value that looks complete is the same dishonesty in a smaller
    /// font (`RecipeLoader.capped` says this out loud for the same reason).
    func testOversizedStateValuesAreBoundedAndMarkedInTheStoredPack() throws {
        let inbox = ProbeInbox(now: { Date(timeIntervalSince1970: 1_758_200_000) })
        inbox.register(hello())
        inbox.beginWindow(pid: 4242, opId: "op_oversized")
        let big = String(repeating: "x", count: 4096)
        let bigKey = String(repeating: "k", count: 4096)
        inbox.ingest(
            pid: 4242,
            frame: .state(key: bigKey, before: big, after: "y", source: "z2-mirror", ts: 0)
        )
        let signals = try XCTUnwrap(inbox.endWindow(pid: 4242, opId: "op_oversized"))
        let entry = try XCTUnwrap(signals.stateDiff?.entries.first)

        XCTAssertLessThanOrEqual(
            entry.before.unicodeScalars.count, Self.stateValueMaxCodePoints,
            "revert: a 4096-point `before` was archived verbatim and the frozen reader refuses the pack"
        )
        XCTAssertLessThanOrEqual(entry.key.unicodeScalars.count, Self.stateKeyMaxCodePoints)
        XCTAssertTrue(
            entry.before.hasSuffix("code points total)"),
            "a truncated value must be tellable from a short one: \(entry.before.suffix(60))"
        )
        XCTAssertTrue(entry.before.contains("4096"), "the elision names how much was there")
        XCTAssertEqual(entry.after, "y", "a value inside the cap is left byte-for-byte alone")

        // And the whole pack survives the archive path a reader uses.
        let store = TestSandbox.evidenceStore(at: TestSandbox.directory("oversized-pack"))
        let pack = EvidencePack(
            operationId: "op_0123456789ABCDEFGHJKMNPQRS",
            createdAt: "2026-10-19T00:00:00.000Z",
            attribution: Attribution(level: .strong, contaminated: false),
            circuitBreaker: CircuitBreaker(level: .normal),
            signals: Signals(
                act: ActSignal(
                    selector: Selector(role: "AXButton", title: "Submit"),
                    action: .press, actConfirmed: true
                ),
                handlerProbe: signals.handlerProbe,
                stateDiff: signals.stateDiff
            )
        )
        XCTAssertTrue(store.write(pack), "the archive write itself must succeed")
        let read = try XCTUnwrap(store.read(operationId: pack.operationId))
        let stored = try XCTUnwrap(read.signals.stateDiff?.entries.first)
        XCTAssertLessThanOrEqual(stored.before.unicodeScalars.count, Self.stateValueMaxCodePoints)
        XCTAssertLessThanOrEqual(stored.key.unicodeScalars.count, Self.stateKeyMaxCodePoints)
    }

    /// The handler side of the same field list: `HandlerRef.file` and
    /// `probeVersion` carry the schema's caps too.
    func testOversizedHandlerFileAndProbeVersionAreBounded() throws {
        let inbox = ProbeInbox(now: { Date(timeIntervalSince1970: 1_758_200_000) })
        inbox.register(hello(probeVersion: String(repeating: "v", count: 200)))
        inbox.beginWindow(pid: 4242, opId: "op_bigfile")
        inbox.ingest(
            pid: 4242,
            frame: .handler(file: String(repeating: "S", count: 4096), line: 12, ts: 0, durationNs: nil)
        )
        let signals = try XCTUnwrap(inbox.endWindow(pid: 4242, opId: "op_bigfile"))
        let handlerProbe = try XCTUnwrap(signals.handlerProbe)
        let file = try XCTUnwrap(handlerProbe.handlers.first?.file)
        XCTAssertLessThanOrEqual(
            file.unicodeScalars.count, Self.handlerFileMaxCodePoints,
            "revert: a 4096-point handler path was archived verbatim"
        )
        XCTAssertTrue(file.hasSuffix("code points total)"))
        XCTAssertLessThanOrEqual(
            handlerProbe.probeVersion.unicodeScalars.count, Self.probeVersionMaxCodePoints,
            "probeVersion is `maxLength: 64` in the same $defs block"
        )
    }

    /// An astral character is 1 Character / 1 code point / 2 UTF-16 units, and the
    /// schema counts **code points**: 1200 emoji are 1200 code points (over the
    /// 1024 cap), and the code-point cut must never leave a surrogate half behind.
    /// 2026-12-28 改正：600 emoji（600 码点）是 schema 收下的合法值，旧断言（按 1024
    /// 码元）会把它错截；夹具改成越界（1200 码点）。
    func testTruncationNeverSplitsAnAstralCharacter() {
        let emoji = "\u{1F600}" // 1 Character, 1 code point, 2 UTF-16 units
        let value = String(repeating: emoji, count: 1200) // 1200 code points / 2400 units
        XCTAssertEqual(value.unicodeScalars.count, 1200, "fixture premise — over the cap in code points")
        let bounded = StateEntry(key: "model.avatar", before: value, after: "small")
        XCTAssertLessThanOrEqual(bounded.before.unicodeScalars.count, Self.stateValueMaxCodePoints)
        XCTAssertFalse(
            Self.hasOrphanSurrogate(bounded.before),
            "no orphaned surrogate half may reach the archive"
        )
        // 600 emoji（600 码点）是 schema 收下的合法值：按码点截的新规则不该动它。
        let under = StateEntry(key: "model.avatar", before: String(repeating: emoji, count: 600), after: "small")
        XCTAssertEqual(under.before, String(repeating: emoji, count: 600),
                       "600 code points is inside the 1024 cap and must be left alone")
    }

    /// True when `text` contains a UTF-16 half with no partner — the shape a
    /// code-unit cut produces and the shape no JSON reader can be expected to
    /// agree about.
    private static func hasOrphanSurrogate(_ text: String) -> Bool {
        let units = Array(text.utf16)
        var index = 0
        while index < units.count {
            let unit = units[index]
            switch unit {
            case 0xD800...0xDBFF:
                guard index + 1 < units.count, (0xDC00...0xDFFF).contains(units[index + 1]) else {
                    return true
                }
                index += 2
            case 0xDC00...0xDFFF:
                return true
            default:
                index += 1
            }
        }
        return false
    }

    // MARK: - defect 5: the length unit

    /// `z.string().max(512)` and the schema's `maxLength: 512` count **Unicode code
    /// points** (zod 4.6.7 `$ZodCheckMaxLength` → `util.codePointLength`), while
    /// `String.count` counts grapheme clusters. 2026-12-28 改正：此前这里断言 UTF-16
    /// 码元，并称 schema 按码元——实测证伪。组合序列 512 个是 1024 码点（拒），
    /// 星平面 512 个 emoji 是 512 码点（收）。旧夹具把 astral 当越界，会错拒一个
    /// 契约收下的值。
    func testSelectorLengthIsJudgedInCodePointsNotGraphemesOrUnits() throws {
        let combining = String(repeating: "e\u{0301}", count: 512)   // 512 graphemes, 1024 code points
        let astral = String(repeating: "\u{1F600}", count: 512)      // 512 graphemes, 512 code points
        XCTAssertEqual(combining.unicodeScalars.count, 1024, "combining: fixture premise — over the cap in code points")
        XCTAssertEqual(astral.unicodeScalars.count, 512, "astral: fixture premise — at the cap in code points")
        XCTAssertThrowsError(
            try ParamValidation.optSelector(["selector": [
                "role": "AXButton", "title": combining
            ]]),
            "combining: 1024 code points must be GP_E_BAD_PARAMS"
        ) { error in
            XCTAssertEqual((error as? GPError)?.code, .badParams, "combining")
        }
        XCTAssertThrowsError(
            try ParamValidation.requireExpected(["expected": combining]),
            "combining: `expected` carries the same cap"
        ) { error in
            XCTAssertEqual((error as? GPError)?.code, .badParams, "combining")
        }
        // 星平面 512 个 emoji = 512 码点：契约收下的值，daemon 不许错拒（旧 UTF-16 单位会拒）。
        let astralSelector = try ParamValidation.optSelector([
            "selector": ["role": "AXButton", "title": astral]
        ])
        XCTAssertEqual(try XCTUnwrap(astralSelector).title, astral,
                       "512 emoji is 512 code points — the schema accepts it")
        XCTAssertNoThrow(
            try ParamValidation.requireExpected(["expected": astral]),
            "512 emoji is 512 code points — the schema accepts it"
        )
        // 越界一个码点：1025 个码点（组合序列 512 + 1）。
        let oneOver = String(repeating: "e\u{0301}", count: 512) + "e"
        XCTAssertEqual(oneOver.unicodeScalars.count, 1025)
        XCTAssertThrowsError(
            try ParamValidation.optSelector(["selector": ["role": "AXButton", "title": oneOver]]),
            "1025 code points must be refused"
        )
        // Exactly at the cap: still accepted.
        let atCap = String(repeating: "a", count: 512)
        let selector = try ParamValidation.optSelector([
            "selector": ["role": "AXButton", "title": atCap, "identifier": atCap]
        ])
        XCTAssertEqual(try XCTUnwrap(selector).title, atCap)
        // And an accepted string satisfies the schema cap wherever it lands.
        let pack = EvidencePack(
            operationId: "op_0123456789ABCDEFGHJKMNPQRS",
            createdAt: "2026-10-19T00:00:00.000Z",
            attribution: Attribution(level: .soft, contaminated: false),
            circuitBreaker: CircuitBreaker(level: .normal),
            signals: Signals(
                act: ActSignal(
                    selector: try XCTUnwrap(ParamValidation.optSelector([
                        "selector": ["role": "AXButton", "title": String(combining.prefix(256))]
                    ])),
                    action: .press, actConfirmed: true
                )
            )
        )
        XCTAssertNoThrow(try pack.validateInvariants())
        XCTAssertLessThanOrEqual(
            pack.signals.act.selector.title?.unicodeScalars.count ?? 0, Self.selectorMaxCodePoints
        )
    }

    /// The same unit rule for the free-text fields `optString` reads: 100 emoji is
    /// 100 code points (at the cap — accepted), 101 is over.
    /// 2026-12-28 改正：旧夹具用 60 个 emoji（60 码点 / 120 码元）断言拒——那是 UTF-16
    /// 单位的错拒，契约按码点收下。
    func testOptStringRejectsOverCapCodePointsAndKeepsExactCapValues() throws {
        let over = String(repeating: "\u{1F600}", count: 101) // 101 code points
        XCTAssertThrowsError(
            try ParamValidation.optString(["mode": over], "mode", maxLength: 100),
            "revert: `unicodeScalars.count` said 101 > 100 and the value went through"
        )
        let exact = String(repeating: "a", count: 100)
        XCTAssertEqual(try ParamValidation.optString(["mode": exact], "mode", maxLength: 100), exact)
        // 100 个 emoji = 100 码点（200 码元）：契约收下。
        let emojiAtCap = String(repeating: "\u{1F600}", count: 100)
        XCTAssertEqual(try ParamValidation.optString(["mode": emojiAtCap], "mode", maxLength: 100), emojiAtCap,
                       "100 emoji is 100 code points — the published schema accepts it")
    }

    // MARK: - defect 10: the integral fast path's cut

    /// The doc above `JSONValue` states the boundary — shortest roundtrip form,
    /// integral values bare, exactly as `canonicalJson` does in TypeScript — and
    /// the fast path cut one decade early (`9.007_199_254_740_992e14` instead of
    /// 2^53 = 9.007199254740992e15), so every integral payload in that decade was
    /// written as a Double and re-spelled. The ledger hashes canonical bytes, so
    /// one such value changes what every later line links against.
    func testIntegralPayloadInThePetabyteDecadeRoundTripsByteIdentical() throws {
        for raw in [
            "{\"n\":1000000000000000}",        // 1e15 — inside the wrong cut
            "{\"n\":9000000000000000}",        // 9e15
            "{\"n\":9007199254740991}",        // MAX_SAFE_INTEGER - 1
            "{\"n\":1234567890123456}",
            "{\"n\":-1000000000000000}"
        ] {
            let decoded = try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
            let reencoded = try EvidencePack.encoder.encode(decoded)
            XCTAssertEqual(
                String(decoding: reencoded, as: UTF8.self), raw,
                "revert: \(raw) was archived through the Double path"
            )
        }
    }

    /// The boundary itself stays on the Double side: 2^53 and above cannot be
    /// held by `Int` exactly on every path the kernel takes, and the doc says the
    /// exact-integer boundary is MAX_SAFE_INTEGER — so 2^53 itself is the first
    /// value that is no longer promised bare.
    func testIntegralAtOrAboveTwoPowerFiftyThreeIsNotRewrittenAsAnInt() throws {
        for raw in ["{\"n\":9007199254740992}", "{\"n\":9007199254740993}"] {
            let decoded = try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
            let reencoded = try EvidencePack.encoder.encode(decoded)
            let text = String(decoding: reencoded, as: UTF8.self)
            XCTAssertFalse(
                text.contains("9007199254740993"),
                "an unrepresentable integer must not be printed as if it were exact: \(text)"
            )
            // Whatever it prints, it must still parse back to the same value.
            let reparsed = try JSONDecoder().decode(JSONValue.self, from: reencoded)
            XCTAssertEqual(reparsed, decoded)
        }
    }
}
