import XCTest
import Foundation
@testable import GlassPaneEngine

/// P5 批三：保留策略按天数/项目维度（spec v5.0 §9，验收 P5-C1..C6）。
///
/// 时钟策略：所有用例注入固定 `now`（2027-01-15 UTC）。磁盘上文件的真实
/// mtime 是测试运行当刻（真实日历时间），相对注入时钟恒为"过去"——这恰好
/// 让"createdAt 优先 / 损坏回退 mtime"两条判定路径都能写出可判定用例。
final class EngineP5Batch3Tests: XCTestCase {

    private let injectedNow = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - Fixtures

    private func iso(_ date: Date) -> String {
        EvidenceStore.isoDateFormatter.string(from: date)
    }

    private func daysAgo(_ days: Int) -> String {
        iso(injectedNow.addingTimeInterval(-TimeInterval(days) * 86_400))
    }

    private func opId(_ seed: UInt64) -> String {
        OperationID.generate(
            milliseconds: seed,
            entropy: [UInt8](repeating: UInt8(seed & 0xFF), count: 10),
            prefix: "op_"
        )
    }

    private func pack(createdAt: String, seed: UInt64) -> EvidencePack {
        EvidencePack(
            operationId: opId(seed),
            createdAt: createdAt,
            attribution: Attribution(level: .soft, contaminated: false),
            circuitBreaker: CircuitBreaker(level: .normal),
            signals: Signals(
                act: ActSignal(
                    selector: Selector(role: "AXButton", title: "X"),
                    action: .press,
                    actConfirmed: true
                )
            )
        )
    }

    /// 写盘用的存储默认无 TTL——写时修剪是独立判定的（P5-C4 有专项用例），
    /// 常规 TTL 用例用 `prune(olderThanDays:)` 一次性阈值显式触发。
    private func makeStore(
        dir: String,
        maxAgeDays: Int? = nil
    ) -> EvidenceStore {
        EvidenceStore(directory: dir, maxAgeDays: maxAgeDays, now: { self.injectedNow })
    }

    /// Every scratch directory in this file goes through `TestSandbox`, so the
    /// isolation verdict (`TestSupport.assertIsolated`) is computed before a
    /// store can be pointed at a path — a locally composed temp path here was a
    /// route around the gate that W5-A exists to close, and `EvidenceStore`
    /// deletes from whatever directory it is handed.
    private func makeTempDir(_ name: String) throws -> String {
        TestSandbox.directory("p5-b3-\(name)")
    }

    // MARK: - P5-C1 TTL pruning

    func testPruneRemovesAgedKeepsFresh() throws {
        let dir = try makeTempDir("ttl")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let store = makeStore(dir: dir)

        XCTAssertTrue(store.write(pack(createdAt: daysAgo(40), seed: 1)))
        XCTAssertTrue(store.write(pack(createdAt: daysAgo(10), seed: 2)))
        XCTAssertEqual(store.stats().count, 2)

        let removed = store.prune(olderThanDays: 30)
        XCTAssertEqual(removed, 1, "the 40-day-old entry must be pruned")
        XCTAssertEqual(store.stats().count, 1)
        XCTAssertNotNil(store.read(operationId: opId(2)), "the fresh entry must survive")
        XCTAssertNil(store.read(operationId: opId(1)))
    }

    func testPruneExactlyAtBoundaryKeepsEntry() throws {
        let dir = try makeTempDir("boundary")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let store = makeStore(dir: dir)
        // 30 days exactly: age > maxAgeDays is strict, so the boundary stays.
        XCTAssertTrue(store.write(pack(createdAt: daysAgo(30), seed: 7)))
        XCTAssertEqual(store.prune(olderThanDays: 30), 0)
        XCTAssertEqual(store.stats().count, 1)
    }

    // MARK: - P5-C2 clamping

    func testZeroAndNegativeMaxAgeDaysClampToDisabled() throws {
        for value in [0, -1, -100] {
            let dir = try makeTempDir("clamp\(value)")
            defer { try? FileManager.default.removeItem(atPath: dir) }
            let store = EvidenceStore(directory: dir, maxAgeDays: value, now: { self.injectedNow })
            XCTAssertNil(store.maxAgeDays, "maxAgeDays \(value) must clamp to disabled")
            XCTAssertTrue(store.write(pack(createdAt: daysAgo(400), seed: 1)))
            XCTAssertEqual(store.prune(olderThanDays: value), 0, "clamped values must not prune")
            XCTAssertEqual(store.stats().count, 1, "aged entry must survive a disabled TTL")
        }
    }

    func testSetRetentionRestoresAndClamps() throws {
        let dir = try makeTempDir("retention")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let store = EvidenceStore(directory: dir, now: { self.injectedNow })
        XCTAssertNil(store.maxAgeDays)

        store.setRetention(maxAgeDays: 7)
        XCTAssertEqual(store.maxAgeDays, 7)
        store.setRetention(maxAgeDays: 0)
        XCTAssertNil(store.maxAgeDays, "0 must clamp back to disabled")
    }

    // MARK: - P5-C3 expiry basis

    func testCreatedAtTakesPriorityOverMtime() throws {
        let dir = try makeTempDir("createdat-prio")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let store = makeStore(dir: dir)
        // Fresh by createdAt (10 days < 30) but old by mtime — createdAt must win → kept.
        XCTAssertTrue(store.write(pack(createdAt: daysAgo(10), seed: 3)))
        // Pin the mtime to a fixed point BEFORE the injected now instead of trusting the
        // real wall clock: the precondition below ("mtime older than injected now") is what
        // makes this test prove the priority, and once the real clock reaches `injectedNow`
        // (2027-01-15) a real-clock mtime would no longer be "old", silently turning the
        // setup into a no-op. 40 days before injectedNow keeps "old mtime, fresh createdAt"
        // true on every future run.
        try FileManager.default.setAttributes(
            [.modificationDate: injectedNow.addingTimeInterval(-40 * 86_400)],
            ofItemAtPath: dir + "/" + opId(3) + ".json"
        )
        let mtime = (try? FileManager.default.attributesOfItem(
            atPath: dir + "/" + opId(3) + ".json"
        )[.modificationDate] as? Date)
        XCTAssertNotNil(mtime)
        XCTAssertLessThan(mtime!, injectedNow, "precondition: mtime older than injected now")

        XCTAssertEqual(store.prune(olderThanDays: 30), 0)
        XCTAssertEqual(store.stats().count, 1, "createdAt (fresh) governs over mtime (old)")
    }

    func testCorruptEntryFallsBackToMtime() throws {
        let dir = try makeTempDir("corrupt")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let store = makeStore(dir: dir)
        XCTAssertTrue(store.write(pack(createdAt: daysAgo(10), seed: 4)))
        // Corrupt the file: read() now yields nil, so age falls back to mtime,
        // which is old relative to the injected now → expired.
        let fileURL = URL(fileURLWithPath: dir + "/" + opId(4) + ".json")
        try Data("{corrupt".utf8).write(to: fileURL)
        // Pin the mtime to a fixed point BEFORE the injected now, rather than relying
        // on the real wall clock being old enough. The fallback reads mtime, and a write
        // stamps it with the real clock: while `injectedNow` (1_800_000_000 = 2027-01-15)
        // minus the 30-day cutoff (2026-12-16) stayed in the future this passed by luck,
        // and on 2026-12-16 the real clock crossed it — the corrupt entry then read as
        // "fresh" and prune removed 0, failing for a reason that has nothing to do with
        // the fallback the test exists to prove. 40 days before injectedNow is unambiguously
        // expired and stays expired on every future run.
        try FileManager.default.setAttributes(
            [.modificationDate: injectedNow.addingTimeInterval(-40 * 86_400)],
            ofItemAtPath: fileURL.path
        )

        let removed = store.prune(olderThanDays: 30)
        XCTAssertEqual(removed, 1, "corrupt entry must be removable via mtime fallback")
        XCTAssertEqual(store.stats().count, 0)
    }

    // MARK: - P5-C4 write-time pruning

    func testWriteTimePruneTriggersWithTtl() throws {
        let dir = try makeTempDir("writeprune")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        // Seed an aged entry through the legacy (no-TTL) write path, then a
        // TTL-configured store's fresh write must clear it.
        let legacy = makeStore(dir: dir)
        XCTAssertTrue(legacy.write(pack(createdAt: daysAgo(40), seed: 1)))
        XCTAssertEqual(legacy.stats().count, 1)

        let ttlStore = makeStore(dir: dir, maxAgeDays: 30)
        XCTAssertTrue(ttlStore.write(pack(createdAt: daysAgo(1), seed: 2)))
        XCTAssertEqual(legacy.stats().count, 1, "write-time TTL must remove the aged entry")
        XCTAssertNotNil(legacy.read(operationId: opId(2)))
    }

    func testWriteTimePruneOffByDefault() throws {
        let dir = try makeTempDir("no-ttl")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        // Default maxAgeDays nil — legacy "full archive never expires".
        let store = EvidenceStore(directory: dir, now: { self.injectedNow })
        XCTAssertTrue(store.write(pack(createdAt: daysAgo(400), seed: 1)))
        XCTAssertTrue(store.write(pack(createdAt: daysAgo(1), seed: 2)))
        XCTAssertEqual(store.stats().count, 2, "no TTL config → no write-time expiry")
    }

    // MARK: - P5-C1 count/prune contract

    func testCountExpiredMatchesPrune() throws {
        let dir = try makeTempDir("count")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let store = makeStore(dir: dir)
        XCTAssertTrue(store.write(pack(createdAt: daysAgo(40), seed: 1)))
        XCTAssertTrue(store.write(pack(createdAt: daysAgo(10), seed: 2)))
        XCTAssertEqual(store.countExpired(olderThanDays: 30), 1)
        XCTAssertEqual(store.prune(olderThanDays: 30), 1)
        XCTAssertEqual(store.countExpired(olderThanDays: 30), 0)
    }

    /// R6-08: an archive this process cannot read is not an empty archive.
    ///
    /// `archiveEntryURLs` folded a failed `contentsOfDirectory` into `[]`, and
    /// `stats()` published that as `count: 0 / totalBytes: 0` — the same "absence
    /// reported as a measurement" shape this round removed from
    /// `EngineCore.ownabilityDefect`, on the one surface whose job is answering
    /// "how much evidence is there": `glasspaned --evidence-stats`, which the
    /// console panel and `.p6_smoke.py`'s isolation precondition both read.
    /// Listed / absent / unreadable are now three answers.
    func testUnreadableArchiveIsNotReportedAsEmpty() throws {
        let outer = TestSandbox.directory("stats-unreadable")
        let locked = outer + "/archive"
        try FileManager.default.createDirectory(atPath: locked, withIntermediateDirectories: true)
        let store = EvidenceStore(directory: locked, log: EngineLog(quiet: true))
        XCTAssertTrue(store.write(pack(createdAt: iso(injectedNow), seed: 51)))
        XCTAssertEqual(store.stats().count, 1, "precondition: the archive holds one entry")

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked) }
        // Precondition, measured: 0000 removes the read bit as well as the search
        // bit, so even the owner is refused. If that stops being true the case
        // tests nothing and must be rethought, not deleted.
        XCTAssertThrowsError(try FileManager.default.contentsOfDirectory(atPath: locked))

        let stats = store.stats()
        XCTAssertNotNil(stats.listFailure, "a directory that cannot be listed must say so")
        XCTAssertTrue(stats.listFailure?.contains(locked) == true,
                      "the message has to name the archive: \(stats.listFailure ?? "nil")")
        XCTAssertEqual(stats.count, 0, "the zeros stay, and they are meaningless without the failure")
    }

    /// The other two outcomes, so `listFailure` cannot degrade into "always
    /// suspicious": a never-created archive is legitimately empty, and a readable
    /// one counts itself with no failure attached.
    func testAbsentAndReadableArchivesReportNoListingFailure() throws {
        let missing = TestSandbox.pendingDirectory("stats-absent") + "/evidence"
        let absent = EvidenceStore(directory: missing, log: EngineLog(quiet: true)).stats()
        XCTAssertNil(absent.listFailure,
                     "an archive that was never written is empty as a fact, not as a gap")
        XCTAssertEqual(absent.count, 0)

        let readable = TestSandbox.directory("stats-readable")
        let store = EvidenceStore(directory: readable, log: EngineLog(quiet: true))
        XCTAssertTrue(store.write(pack(createdAt: iso(injectedNow), seed: 52)))
        let stats = store.stats()
        XCTAssertNil(stats.listFailure, "\(stats)")
        XCTAssertEqual(stats.count, 1)
        XCTAssertGreaterThan(stats.totalBytes, 0)
    }

    func testPruneMissingDirectoryReturnsZero() throws {
        // A path *inside* the sandbox that was never created: the case under
        // test is "this directory does not exist", not "this path was never
        // checked", so it still goes through `TestSandbox`.
        let missing = TestSandbox.directory("missing") + "/absent-\(UUID().uuidString)"
        let store = makeStore(dir: missing)
        XCTAssertEqual(store.prune(olderThanDays: 30), 0)
        XCTAssertEqual(store.countExpired(olderThanDays: 30), 0)
        XCTAssertEqual(store.stats().count, 0)
    }

    // MARK: - P5-C5 project-dimension maintenance

    func testPruneEvidenceProjectIsolation() throws {
        let dirA = try makeTempDir("projA")
        let dirB = try makeTempDir("projB")
        let dirActive = try makeTempDir("projActive")
        let regPath = try makeTempDir("registry") + "/projects.json"
        defer {
            try? FileManager.default.removeItem(atPath: dirA)
            try? FileManager.default.removeItem(atPath: dirB)
            try? FileManager.default.removeItem(atPath: dirActive)
            try? FileManager.default.removeItem(atPath: regPath)
        }
        let registry = ProjectRegistry(filePath: regPath)
        let projectA = try registry.create(
            displayName: "A", bundleId: "com.a", evidenceStoragePath: dirA
        )
        _ = try registry.create(displayName: "B", bundleId: "com.b", evidenceStoragePath: dirB)

        let storeA = EvidenceStore(directory: dirA, now: { self.injectedNow })
        let storeB = EvidenceStore(directory: dirB, now: { self.injectedNow })
        XCTAssertTrue(storeA.write(pack(createdAt: daysAgo(40), seed: 1)))
        XCTAssertTrue(storeA.write(pack(createdAt: daysAgo(10), seed: 2)))
        XCTAssertTrue(storeB.write(pack(createdAt: daysAgo(40), seed: 3)))

        // The engine's *own* archive — a third directory this call never named.
        // This case used to inject no store at all, so it proved nothing about
        // the active archive; naming one turns the same call into a proof that a
        // project-dimension prune stays inside that project's directory (and the
        // store-less engine is pinned by its own case below).
        let activeStore = EvidenceStore(directory: dirActive, now: { self.injectedNow })
        XCTAssertTrue(activeStore.write(pack(createdAt: daysAgo(40), seed: 9)))

        let core = EngineCore(
            channel: ScriptedChannel(fallbackTree: TestTrees.standard),
            clock: { self.injectedNow },
            projectRegistry: registry,
            evidenceStore: activeStore
        )
        let removed = try core.pruneEvidence(projectId: projectA.projectId, olderThanDays: 30)
        XCTAssertEqual(removed, 1, "only project A's aged entry is pruned")

        XCTAssertEqual(EvidenceStore(directory: dirA).stats().count, 1)
        XCTAssertEqual(EvidenceStore(directory: dirB).stats().count, 1, "project B untouched")
        XCTAssertNotNil(EvidenceStore(directory: dirA).read(operationId: opId(2)))
        XCTAssertEqual(
            activeStore.stats().count, 1,
            "the archive injected into the engine is not a project's substitute either"
        )
        XCTAssertNotNil(activeStore.read(operationId: opId(9)))
    }

    func testPruneEvidenceUnknownProjectThrowsNotFound() throws {
        let regPath = try makeTempDir("unknown") + "/projects.json"
        defer { try? FileManager.default.removeItem(atPath: regPath) }
        let core = EngineCore(
            channel: ScriptedChannel(fallbackTree: TestTrees.standard),
            projectRegistry: ProjectRegistry(filePath: regPath)
        )
        XCTAssertThrowsError(try core.pruneEvidence(projectId: "prj_unknown", olderThanDays: 30)) { error in
            guard let gpError = error as? GPError else {
                return XCTFail("expected GPError")
            }
            XCTAssertEqual(gpError.code, .notFound)
        }
    }

    /// The one legitimate reading of a nil `projectId`: the archive *this*
    /// instance was handed. It has to be a real injected store — the case below
    /// pins what happens when there is none.
    func testPruneEvidenceNilUsesActiveStoreDirectory() throws {
        let dir = try makeTempDir("nilpath")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let activeStore = EvidenceStore(directory: dir, now: { self.injectedNow })
        XCTAssertTrue(activeStore.write(pack(createdAt: daysAgo(40), seed: 1)))

        let core = EngineCore(
            channel: ScriptedChannel(fallbackTree: TestTrees.standard),
            clock: { self.injectedNow },
            evidenceStore: activeStore
        )
        let removed = try core.pruneEvidence(projectId: nil, olderThanDays: 30)
        XCTAssertEqual(removed, 1)
        XCTAssertEqual(activeStore.stats().count, 0)
    }

    /// An engine built with **no archive injected** has no directory to prune.
    /// `pruneEvidence(projectId: nil)` used to fold that absence into the shared
    /// default archive and delete aged entries from it — the substitution
    /// `noArchiveRefusal` refuses from the project side, reached here by
    /// *omitting* an argument, which is why no path-shaped rule saw it and why a
    /// `swift test` run was one argument away from the developer's real archive.
    /// No store now means no disk side effect, and the refusal names both ways
    /// to point at an archive.
    func testPruneEvidenceWithNoStoreRefusesInsteadOfReachingTheSharedArchive() throws {
        let dir = try makeTempDir("no-store")
        let regPath = try makeTempDir("no-store-registry") + "/projects.json"
        defer {
            try? FileManager.default.removeItem(atPath: dir)
            try? FileManager.default.removeItem(atPath: regPath)
        }
        let registry = ProjectRegistry(filePath: regPath)
        let project = try registry.create(
            displayName: "Owned", bundleId: "com.owned", evidenceStoragePath: dir
        )
        let seeded = makeStore(dir: dir)
        XCTAssertTrue(seeded.write(pack(createdAt: daysAgo(40), seed: 1)))
        XCTAssertTrue(seeded.write(pack(createdAt: daysAgo(1), seed: 2)))

        // `evidenceStore` is left out entirely: that is the "no archive
        // configured" instance the daemon never builds and the tests do.
        let core = EngineCore(
            channel: ScriptedChannel(fallbackTree: TestTrees.standard),
            clock: { self.injectedNow },
            projectRegistry: registry
        )
        XCTAssertThrowsError(try core.pruneEvidence(projectId: nil, olderThanDays: 30)) { error in
            guard let gpError = error as? GPError else {
                return XCTFail("expected a GPError, got \(error)")
            }
            XCTAssertEqual(gpError.code, .badParams, "the frozen code of every archive-scope refusal")
            XCTAssertEqual(
                gpError.message, EngineCore.noStoreArchiveRefusal().message,
                "one wording for the same refusal, so a call site cannot paraphrase the fallback back in"
            )
            XCTAssertTrue(gpError.message.contains("nothing was deleted"), gpError.message)
            XCTAssertTrue(
                gpError.remedy.contains("--prune-evidence"),
                "the remedy must name the surface that does own the shared archive: \(gpError.remedy)"
            )
            XCTAssertTrue(
                gpError.remedy.contains("gp_project_set"),
                "…and the way to give this instance a project-scoped one: \(gpError.remedy)"
            )
        }
        // A refusal, not a silent no-op pass: both entries still stand.
        XCTAssertEqual(makeStore(dir: dir).stats().count, 2)
        // Naming an archive still prunes, so the guard did not lock the surface.
        XCTAssertEqual(try core.pruneEvidence(projectId: project.projectId, olderThanDays: 30), 1)
        XCTAssertEqual(makeStore(dir: dir).stats().count, 1)

        // The sibling refusal — a project that named no directory of its own —
        // must not send the reader to "leave projectId out" as an unqualified
        // route either: on an instance with no archive that is exactly the call
        // this case refuses above.
        let homeless = try registry.create(displayName: "Homeless", bundleId: "com.homeless")
        let sibling = EngineCore.noArchiveRefusal(projectId: homeless.projectId)
        XCTAssertFalse(
            sibling.remedy.contains("by leaving projectId out of the call"),
            sibling.remedy
        )
        XCTAssertTrue(sibling.remedy.contains("--prune-evidence"), sibling.remedy)
    }

    /// An `attach` that names no per-project storage path must reset the active
    /// archive to *this* instance's construction directory, not keep the
    /// directory of the previously attached project (which would let two
    /// projects cross-write into each other's archive). This pins the merged
    /// `useDefaultDirectory()` reset from main.
    func testAttachWithoutStoragePathResetsToTheStoresOwnDefault() throws {
        let dirA = try makeTempDir("reset-a")
        let dirB = try makeTempDir("reset-b")
        defer {
            try? FileManager.default.removeItem(atPath: dirA)
            try? FileManager.default.removeItem(atPath: dirB)
        }
        let registry = ProjectRegistry(filePath: dirA + "/projects.json")
        let withPath = try registry.create(
            displayName: "With", bundleId: "com.example.app",
            recipeConfigPath: nil, calibrationAssetsPath: nil, evidenceStoragePath: dirB,
            now: { self.injectedNow }
        )
        let noPath = try registry.create(
            displayName: "NoPath", bundleId: "com.example.app",
            recipeConfigPath: nil, calibrationAssetsPath: nil, evidenceStoragePath: nil,
            now: { self.injectedNow }
        )
        let store = EvidenceStore(directory: dirA)
        let core = EngineCore(
            channel: ScriptedChannel(fallbackTree: TestTrees.standard),
            clock: { self.injectedNow },
            projectRegistry: registry,
            evidenceStore: store
        )

        _ = try core.attach(bundleId: "com.example.app", pid: nil, projectId: withPath.projectId)
        XCTAssertEqual(store.directory, dirB)
        _ = try core.attach(bundleId: "com.example.app", pid: nil, projectId: noPath.projectId)
        XCTAssertEqual(store.directory, dirA, "复位必须回到本实例的构造目录")
        XCTAssertFalse(store.directory.contains("/.glasspane/"), store.directory)
    }
}

/// The two `rollback_full` remedies tell an agent which fields of
/// `gp_probe_status` to read before it spends another act against the socket.
/// Round 2's A-10 moved the drop history out of the live `probes` list into a
/// top-level `recentDisconnections` and turned `disconnections` into a plain
/// count, which left both sites advising a read that now returns an integer and
/// an all-true list — an agent concluding the probe is alive. This pins the
/// advice against the shape the surface actually publishes. Its natural home is
/// `HumanInterventionAuditTests` (the R2-13 phantom-remedy gate); it lives here
/// because that file belongs to another batch this round.
final class EngineTier1RemedyFieldTests: XCTestCase {

    private func repoSource(_ relativePath: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests/GlassPaneEngineTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // engine
            .deletingLastPathComponent()   // repo root
            .appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// What `probeStatus()` publishes after A-10.
    func testStatusSurfacePublishesADropHistoryAndACount() throws {
        let inbox = ProbeInbox(now: { Date() })
        inbox.register(ProbeHello(
            pid: 4242, bundleId: "com.example.app", appName: "Example",
            probeVersion: "gp-probe/0.1.0", capabilities: ["z1"]
        ))
        inbox.disconnect(pid: 4242, reason: "connection closed")
        let core = EngineCore(
            channel: ScriptedChannel(fallbackTree: TestTrees.standard),
            settle: {},
            probeInbox: inbox
        )
        let status = core.probeStatus()
        XCTAssertNotNil(status["disconnections"] as? Int, "`disconnections` is a count")
        XCTAssertTrue(
            ((status["probes"] as? [[String: Any]]) ?? []).isEmpty,
            "a dropped probe is not a live registration"
        )
        let rows = try XCTUnwrap(status["recentDisconnections"] as? [[String: Any]])
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row["disconnectReason"] as? String, "connection closed")
        XCTAssertNotNil(row["disconnectedAt"] as? String)
        XCTAssertEqual(row["drops"] as? Int, 1)
    }

    /// What the shipped remedies say to read — the two sites are every mention
    /// of the method in the file, so a third one that forgets the rule is
    /// reported rather than assumed.
    func testTier1RemediesNameTheDropHistoryNotTheLiveRows() throws {
        let source = try repoSource("engine/Sources/GlassPaneEngine/EngineCore.swift")
        let remedyLines = source.components(separatedBy: "\n")
            .filter { $0.contains("gp_probe_status") }
        XCTAssertEqual(
            remedyLines.count, 2,
            "every gp_probe_status remedy is pinned below; a new one needs its own check"
        )
        for line in remedyLines {
            XCTAssertTrue(line.contains("recentDisconnections"), line)
            XCTAssertTrue(line.contains("disconnectReason"), line)
            XCTAssertTrue(line.contains("`drops`"), line)
            XCTAssertTrue(
                line.contains("only the total number of drops"),
                "`disconnections` must be described as the count it is: \(line)"
            )
            XCTAssertFalse(
                line.contains("each row's"),
                "the per-row `connected` flag no longer distinguishes anything: \(line)"
            )
            XCTAssertFalse(
                line.contains("`connected` flag"),
                "the drop history left `probes` with A-10: \(line)"
            )
        }
    }
}
