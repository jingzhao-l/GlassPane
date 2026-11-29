import { describe, expect, test } from "bun:test"
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import path from "node:path"

// The digest is computed from the kernel package itself, not through the doorway the plugin uses:
// a test whose expected value comes from the same call it is testing grades its own work.
import { parseRunPlan } from "iterate-kernel/parse"
import { runPlanDigest } from "iterate-kernel/run-plan"
import { DimensionContextSchema } from "iterate-kernel/dimension-context"
import { zeroPlannedCoverage } from "../../src/tool/glasspane/kernel"

import {
  GlasspaneCompactionPlugin,
  MAX_ANCHORS,
  collectEvidenceAnchors,
  injectEvidenceAnchors,
  renderAnchorBlock,
  renderDimensionCoverage,
  selectAnchors,
} from "../../src/plugin/glasspane-compaction"

import { kernelFixturesDir } from "../lib/kernel-contract"

/**
 * M4 fixed points — the compaction hook's contract with the audit chain.
 *
 * Both halves of the trade have to be able to fail: a session that produced
 * decisions must get them injected, and the injected text must not contain a
 * single field the engine or the kernel did not write. A hook that "improves"
 * the summary by interpreting the evidence would be worse than one that injects
 * nothing — the same trade M2 makes for the ledger, one turn earlier in the
 * session's life.
 */

// The contract corpus ships inside the installed kernel; the path is resolved by
// walking up (see test/lib/kernel-contract.ts) rather than hard-coded into a tree that
// no longer exists.
const FIXTURES = kernelFixturesDir(import.meta.dir)
const pack = (name: string) => JSON.parse(readFileSync(path.join(FIXTURES, `evidence-pack.${name}.json`), "utf8"))

const OP_OK = "op_0123456789ABCDEFGHJKMNPQRS"
const HASH = "a".repeat(64)

/** M2's ledger receipt, the strongest anchor a message can carry. */
const receipt = (over: Record<string, unknown> = {}) => ({
  status: "logged",
  path: "/tmp/gp-ledger/decisions.jsonl",
  sequence: 0,
  hash: HASH,
  outcome: "pass",
  line: 1,
  ...over,
})

/** One assistant message holding one tool part; the shape `session.messages` returns. */
function message(tool: string, options: { status?: string; metadata?: Record<string, unknown> } = {}) {
  return {
    info: { id: "msg_1", role: "assistant" },
    parts: [
      {
        id: "part_1",
        sessionID: "ses_1",
        messageID: "msg_1",
        type: "tool",
        callID: "call_1",
        tool,
        state: {
          status: options.status ?? "completed",
          input: {},
          output: "…",
          title: tool,
          metadata: options.metadata ?? {},
          time: { start: 1, end: 2 },
        },
      },
    ],
  }
}

const okMetadata = (over: Record<string, unknown> = {}) => ({
  ok: true,
  method: "observe",
  code: null,
  message: null,
  remedy: null,
  result: { evidencePack: pack("ok-01") },
  ...over,
})

describe("what the hook preserves", () => {
  test("a receipted gp_* call becomes one anchor using the engine's and kernel's fields", () => {
    const collected = collectEvidenceAnchors([message("gp_observe", { metadata: okMetadata({ decisionLog: receipt() }) })])
    expect(collected.calls).toBe(1)
    expect(collected.withoutDecision).toBe(0)
    expect(collected.anchors).toEqual([
      {
        method: "observe",
        operationId: OP_OK,
        outcome: "pass",
        ledgerLine: 1,
        // The receipt's own chain position. The fixture sets `sequence: 0` and `line: 1` to
        // DIFFERENT numbers on purpose: the block used to print the line and call it the
        // chain position, which an identical pair would have hidden forever.
        ledgerSequence: 0,
        ledgerHash: HASH,
        ledgerPath: "/tmp/gp-ledger/decisions.jsonl",
      },
    ])
  })

  test("the dimension the caller declared is what coverage counts, and nothing else is", () => {
    // The carry-through is the point of the tool parameter: a call recorded without a
    // dimension contributes to no dimension, and one recorded with a bad name is refused
    // upstream rather than silently matching a planned id.
    const collected = collectEvidenceAnchors([
      message("gp_act", { metadata: okMetadata({ method: "act", dimension: "security", decisionLog: receipt() }) }),
      message("gp_observe", { metadata: okMetadata({ decisionLog: receipt() }) }),
    ])
    expect(collected.anchors[0]?.dimension).toBe("security")
    expect(collected.anchors[1]?.dimension).toBeUndefined()
    const line = renderDimensionCoverage({
      calls: collected.calls,
      anchors: collected.anchors,
      withoutDecision: collected.withoutDecision,
      plannedDimensions: ["security", "ui-ux"],
    })
    // One decision, not two: the kernel counts decisions per dimension, and a call that
    // declared no dimension contributes nothing to the arithmetic. Saying "2" here would
    // make an unattributed call read as coverage of something.
    expect(line).toBe("1/2 dimensions verified, 1 unverified (ui-ux), 1 decision")
  })

  test("the rendered block quotes those fields and points back at the ledger", () => {
    const collected = collectEvidenceAnchors([message("gp_observe", { metadata: okMetadata({ decisionLog: receipt() }) })])
    const block = renderAnchorBlock(collected)
    expect(block).toBeDefined()
    expect(block).toContain(`- observe · op ${OP_OK} · outcome pass · ledger seq 0 · entry sha256 ${HASH.slice(0, 16)}…`)
    expect(block).toContain("gp_* calls: 1 · decisions recorded: 1 · without a decision record: 0")
    expect(block).toContain("ledger: /tmp/gp-ledger/decisions.jsonl")
    expect(block).toContain("does not re-judge")
  })

  test("what the production path actually reaches, so the dimension lane is not claimed twice", () => {
    // The coverage-line tests below hand-build an `AnchorCollection` with
    // `plannedDimensions` and per-anchor `dimension`. On the real path an anchor exists only
    // where M2 recorded a decision, and a declared dimension is transcribed only onto one:
    // the engine emits an `evidencePack` on one method, `last_evidence`
    // (`Dispatcher.swift:156`), so a dimension declared on `gp_act` / `gp_observe` /
    // `gp_attach` / `gp_diagnose` sits on a call that produces no anchor at all — see the
    // pair pinned in "only a call that recorded a decision can move the coverage counter",
    // and the count that reports it in "how many declarations the surface actually lost".
    //
    // The collector is the half that stays plan-free by design: a plan reaches the block only
    // through `renderAnchorBlock`'s plan argument, which the host binding fills from
    // `readRunPlan(process.env, input.directory)`. A collection that quietly grew a plan would
    // let one session's plan leak into another's summary, so `plannedDimensions` stays
    // undefined here no matter what the transcript declares — that is what the first
    // assertion below is the ratchet for.
    const collected = collectEvidenceAnchors([
      message("gp_act", { metadata: okMetadata({ method: "act", decisionLog: receipt() }) }),
      message("gp_observe", { metadata: okMetadata({ decisionLog: receipt() }) }),
    ])
    expect(collected.plannedDimensions).toBeUndefined()
    const block = renderAnchorBlock(collected)
    expect(block).toBeDefined()
    expect(block).toContain("decisions recorded: 2")
    expect(block).not.toContain("dimension coverage:")
    // Same transcript, plan supplied: the line now exists, and nothing else about the block
    // changed. This is the production shape — `injectEvidenceAnchors` passes `readPlan()`.
    // Note what the kernel says about decisions: 2 anchors recorded, 0 of them attributable to
    // a dimension, so the line reads "0 decisions". A decision that names no dimension is real
    // history in the chain and still zero coverage — the two numbers are not the same count and
    // a reader who conflated them would call this session verified.
    const planned = renderAnchorBlock(collected, {
      ok: true,
      plan: { path: "/var/tmp/plan.json", digest: "rp_a".repeat(8).slice(0, 67), ids: ["security"], source: "project" },
    })
    expect(planned).toContain("dimension coverage: 0/1 dimensions verified, 1 unverified (security), 0 decisions")
    expect(planned).toContain("decisions recorded: 2")
  })

  test("only a call that recorded a decision can move the coverage counter", () => {
    // DEFECT 5's fixed point, measured as behavior rather than as prose. The engine's act
    // reply is the flat operation dict (`EngineCore.swift:1275-1300`) — it carries no
    // `evidencePack`, so M2 has nothing to chain and records `skipped`, and compaction sees
    // a call without a decision. Declaring a dimension on such a call cannot make it
    // verified, and the line has to say the dimension is unverified rather than go quiet.
    const actReply = {
      operationId: OP_OK,
      actConfirmed: true,
      latencyMs: 12,
      evidenceId: OP_OK,
      contaminationMonitored: true,
      contaminationBasis: "watched",
    }
    const declaredOnAct = collectEvidenceAnchors([
      message("gp_act", {
        metadata: okMetadata({
          method: "act",
          dimension: "security",
          result: actReply,
          decisionLog: { status: "skipped", reason: "this gp_* method returns no evidence frame" },
        }),
      }),
    ])
    expect(declaredOnAct.calls).toBe(1)
    expect(declaredOnAct.anchors).toEqual([])
    expect(declaredOnAct.withoutDecision).toBe(1)
    expect(
      renderDimensionCoverage({
        calls: declaredOnAct.calls,
        anchors: declaredOnAct.anchors,
        withoutDecision: declaredOnAct.withoutDecision,
        plannedDimensions: ["security"],
      }),
    ).toBe("0/1 dimensions verified, 1 unverified (security), 0 decisions")

    // The same session, and the same dimension declared on the one method whose reply the
    // engine does archive: now there is a decision to attribute, and the counter moves.
    const declaredOnLastEvidence = collectEvidenceAnchors([
      message("gp_act", {
        metadata: okMetadata({
          method: "act",
          dimension: "security",
          result: actReply,
          decisionLog: { status: "skipped", reason: "this gp_* method returns no evidence frame" },
        }),
      }),
      message("gp_last_evidence", {
        metadata: okMetadata({ method: "last_evidence", dimension: "security", decisionLog: receipt() }),
      }),
    ])
    expect(declaredOnLastEvidence.calls).toBe(2)
    expect(declaredOnLastEvidence.withoutDecision).toBe(1)
    expect(declaredOnLastEvidence.anchors.map((anchor) => anchor.dimension)).toEqual(["security"])
    expect(
      renderDimensionCoverage({
        calls: declaredOnLastEvidence.calls,
        anchors: declaredOnLastEvidence.anchors,
        withoutDecision: declaredOnLastEvidence.withoutDecision,
        plannedDimensions: ["security"],
      }),
    ).toContain("1/1 dimensions verified")

    // And the block says the first call had no decision record, so a reader cannot infer
    // coverage from the number of gp_* calls it can see.
    expect(renderAnchorBlock(declaredOnAct)).toContain("decisions recorded: 0 · without a decision record: 1")
  })


  test("the block is appended to the context array, and the note names the target", async () => {
    const output: { context: string[]; prompt?: string } = { context: [] }
    const note = await injectEvidenceAnchors("ses_1", output, async () => [
      message("gp_observe", { metadata: okMetadata({ decisionLog: receipt() }) }),
    ])
    expect(note.status).toBe("injected")
    if (note.status !== "injected") return
    expect(note.target).toBe("context")
    expect(note.anchors).toBe(1)
    expect(output.context.length).toBe(1)
    expect(output.context[0]).toContain("## GlassPane evidence anchors (M4)")
  })

  test("a glasspane session with no receipts says so by arithmetic, not by silence", async () => {
    const output: { context: string[]; prompt?: string } = { context: [] }
    const note = await injectEvidenceAnchors("ses_1", output, async () => [
      message("gp_probe_status", { metadata: { ok: true, method: "probe_status", result: { version: "0.1.0" } } }),
    ])
    expect(note.status).toBe("injected")
    expect(output.context[0]).toContain("gp_* calls: 1 · decisions recorded: 0 · without a decision record: 1")
    expect(output.context[0]).toContain("no decision-log entries were recorded in this session")
    expect(output.context[0]).toContain("status-only or failed calls")
  })

  test("every ledger file the anchors were written to is named, not just the newest", () => {
    // The block above the paths promises "the ledger below has the full chain". With one
    // exception this was false: when `GLASSPANE_DECISION_LOG` or the harness data directory
    // moved mid-session, the older anchor's entry lives in a file the block never named,
    // and the reader following that line would find a chain missing its first links.
    // This fixture is the moving case — two anchors, two files.
    const first = collectEvidenceAnchors([
      message("gp_observe", { metadata: okMetadata({ decisionLog: receipt({ path: "/tmp/old/decisions.jsonl" }) }) }),
    ])
    const second = message("gp_diagnose", {
      metadata: okMetadata({ decisionLog: receipt({ line: 2, path: "/tmp/new/decisions.jsonl" }) }),
    })
    const merged = collectEvidenceAnchors([
      message("gp_observe", { metadata: okMetadata({ decisionLog: receipt({ path: "/tmp/old/decisions.jsonl" }) }) }),
      second,
    ])
    expect(first.anchors.length).toBe(1)
    expect(merged.anchors.length).toBe(2)
    const block = renderAnchorBlock(merged)
    // Not a `?.`: a session with two anchors and no rendered block is the bug, and an
    // optional-chain assertion would grade it as "no paths claimed, so nothing wrong".
    if (!block) throw new Error("two receipted anchors produced no anchor block at all")
    expect(block).toContain("ledger: /tmp/old/decisions.jsonl")
    expect(block).toContain("ledger: /tmp/new/decisions.jsonl")
    // Conversation order, so the file the chain starts in reads first.
    expect(block.indexOf("/tmp/old/decisions.jsonl")).toBeLessThan(block.indexOf("/tmp/new/decisions.jsonl"))
    // And a single-file session still prints exactly one path — the fix must not turn the
    // common case into a list of one that reads like a warning.
    const single = renderAnchorBlock(collectEvidenceAnchors([message("gp_observe", { metadata: okMetadata({ decisionLog: receipt() }) })]))
    if (!single) throw new Error("one receipted anchor produced no anchor block")
    expect(single.match(/^ledger: /gm)?.length).toBe(1)
  })
})

describe("how many declarations the surface actually lost", () => {
  // ②'s remaining asymmetry, turned from a paragraph in the module header into a number the
  // block prints. The engine emits an evidence pack on `last_evidence` only, so a dimension
  // declared anywhere else has no decision to ride into the summary. Whether that happened in
  // *this* session is measurable; a comment can only assert it forever.
  const actReply = {
    operationId: OP_OK,
    actConfirmed: true,
    latencyMs: 12,
    evidenceId: OP_OK,
    contaminationMonitored: true,
    contaminationBasis: "watched",
  }
  const noPack = (dimension?: string) =>
    message("gp_act", {
      metadata: okMetadata({
        method: "act",
        ...(dimension === undefined ? {} : { dimension }),
        result: actReply,
        decisionLog: { status: "skipped", reason: "this gp_* method returns no evidence frame" },
      }),
    })

  test("a declaration on a method that records no decision is counted", () => {
    const collected = collectEvidenceAnchors([noPack("security"), noPack("correctness")])
    expect(collected.calls).toBe(2)
    expect(collected.anchors).toEqual([])
    expect(collected.declaredWithoutAnchor).toBe(2)
    expect(renderAnchorBlock(collected)).toContain(
      "dimension declarations that reached no anchor: 2 — those calls recorded no decision, so the dimension they named cannot be shown as verified here",
    )
  })

  test("a call that lost no declaration is not counted, so the number is the subset and not the total", () => {
    // The distinction this test exists for: `withoutDecision` already counts every call with no
    // anchor. If the new number were that same count, the block would report a lost dimension for
    // every status-only call that never declared one, and the reader could not tell a narrow
    // emitting surface from a session that simply did not name dimensions.
    const collected = collectEvidenceAnchors([noPack(), noPack(), message("gp_probe_status", { metadata: { ok: true, method: "probe_status", result: { version: "0.1.0" } } })])
    expect(collected.withoutDecision).toBe(3)
    expect(collected.declaredWithoutAnchor).toBe(0)
    expect(renderAnchorBlock(collected)).not.toContain("reached no anchor")
  })

  test("a declaration that did reach an anchor is not a loss", () => {
    const collected = collectEvidenceAnchors([
      message("gp_last_evidence", { metadata: okMetadata({ method: "last_evidence", dimension: "security", decisionLog: receipt() }) }),
      noPack("correctness"),
    ])
    expect(collected.anchors.length).toBe(1)
    expect(collected.declaredWithoutAnchor).toBe(1)
    // Both readings in one block: what was lost, and what the kernel says about coverage.
    const block = renderAnchorBlock(collected, {
      ok: true,
      plan: { path: "/var/tmp/plan.json", digest: "rp_a".repeat(8).slice(0, 67), ids: ["security", "correctness"], source: "project" },
    })
    expect(block).toContain("dimension declarations that reached no anchor: 1")
    expect(block).toContain("1/2 dimensions verified, 1 unverified (correctness)")
  })

  test("a failed call that declared a dimension is a lost declaration too", () => {
    // THE PART SHAPE IS ONE THE HOST REALLY PRODUCES, and it took the surface changing to make it
    // reachable. `session/processor.ts`'s `failToolCall` writes the errored part with
    // `metadata: match.part.state.metadata` — whatever the tool streamed while it was running, and
    // nothing else, because an execute result that never returned has no metadata to carry. Until
    // `index.ts` streamed the declaration there, a `gp_*` part in the `error` state had NO
    // `dimension` key at all (the running state is created as `{status, input, time}` and the
    // surface never wrote to it), so this fixture described a call the production path could not
    // make, and the branch it pins could have been deleted without anything going red.
    // The path is now real: a user who answers the permission prompt with "reject" fails `ctx.ask`,
    // and the declaration survives because `declareDimension` ran first — pinned by
    // `test/tool/glasspane-surface.test.ts` ("the declaration is streamed onto the running part
    // before the prompt is asked"), which drives the shipped `gp_act` with a rejecting prompt.
    const collected = collectEvidenceAnchors([
      message("gp_act", { status: "error", metadata: { ok: false, method: "act", code: "GP_E_NOT_ATTACHED", dimension: "security" } }),
    ])
    expect(collected.calls).toBe(1)
    expect(collected.withoutDecision).toBe(1)
    expect(collected.declaredWithoutAnchor).toBe(1)
    // The same call as the host writes it for a rejection: only the streamed field, no `ok`,
    // no `method` — and the declaration still counts, which is what the surface now guarantees.
    const rejected = collectEvidenceAnchors([message("gp_act", { status: "error", metadata: { dimension: "security" } })])
    expect(rejected.declaredWithoutAnchor).toBe(1)
    // A rejected call that declared nothing is not a lost declaration: absence renders as absence.
    expect(collectEvidenceAnchors([message("gp_act", { status: "error", metadata: { dimension: null } })]).declaredWithoutAnchor).toBe(0)
  })

  test("a running call is not settled, so it neither counts as a call nor as a loss", () => {
    const collected = collectEvidenceAnchors([
      message("gp_act", { status: "running", metadata: okMetadata({ method: "act", dimension: "security", decisionLog: receipt() }) }),
    ])
    expect(collected.calls).toBe(0)
    expect(collected.declaredWithoutAnchor).toBe(0)
  })
})

describe("which directory the project's own run plan is read from", () => {
  // The plugin binds `readRunPlan(process.env, input.directory)` — the directory this plugin
  // instance was created for — and the comment beside that call site says why: one harness process
  // holds sessions for several projects, and a plan read out of the working directory renders
  // project B's coverage into project A's summary. That claim was unmeasured: replacing
  // `input.directory` with `process.cwd()` in the source left every test in this file green,
  // because none of them ever bound a directory the plan could come from.
  function planAt(directory: string, ids: string[]) {
    mkdirSync(path.join(directory, ".iterate"), { recursive: true })
    writeFileSync(
      path.join(directory, ".iterate", "run-plan.json"),
      JSON.stringify({ schemaVersion: "iterate.run-plan/0.1", dimensions: ids.map((id) => ({ id })) }),
    )
  }

  test("the plan beside the session's directory is the one the block digests", async () => {
    const root = mkdtempSync(path.join(tmpdir(), "gp-compaction-plan-"))
    const project = path.join(root, "project-a")
    const elsewhere = path.join(root, "project-b")
    planAt(project, ["security", "correctness"])
    planAt(elsewhere, ["style-tests"])
    const expected = runPlanDigest(parseRunPlan({ schemaVersion: "iterate.run-plan/0.1", dimensions: [{ id: "security" }, { id: "correctness" }] }))

    const client = {
      session: {
        messages: async () => ({ data: [message("gp_observe", { metadata: okMetadata({ decisionLog: receipt() }) })] }),
      },
    }
    const hooks = await GlasspaneCompactionPlugin({ client, directory: project } as never)

    // The process is standing in the OTHER project, the one with its own plan file: exactly the
    // shape the call site's comment refuses. `GLASSPANE_RUN_PLAN` is out of the way so the project
    // channel — the one under test — is the only one that can answer.
    const previousRunPlan = process.env.GLASSPANE_RUN_PLAN
    delete process.env.GLASSPANE_RUN_PLAN
    const previousCwd = process.cwd()
    process.chdir(elsewhere)
    try {
      const output: { context: string[]; prompt?: string } = { context: [] }
      await hooks["experimental.session.compacting"]?.({ sessionID: "ses_plan_dir" }, output)
      expect(output.context.length).toBe(1)
      const block = output.context[0] ?? ""
      expect(block).toContain(`[plan ${expected} @ ${path.join(project, ".iterate", "run-plan.json")}]`)
      expect(block).toContain("0/2 dimensions verified")
      // Project B's plan is the one the working directory would have produced, and it is absent.
      expect(block).not.toContain("style-tests")
      expect(block).not.toContain(path.join(elsewhere, ".iterate", "run-plan.json"))
    } finally {
      process.chdir(previousCwd)
      if (previousRunPlan !== undefined) process.env.GLASSPANE_RUN_PLAN = previousRunPlan
      rmSync(root, { recursive: true, force: true })
    }
  })

  test("a session whose own directory has no plan is reported as unplanned, not as the cwd's plan", async () => {
    // The other direction: `directory` is what decides, so an unconfigured project must produce no
    // coverage line even when the working directory is fully configured.
    const root = mkdtempSync(path.join(tmpdir(), "gp-compaction-noplan-"))
    const project = path.join(root, "bare-project")
    const elsewhere = path.join(root, "configured-project")
    mkdirSync(project, { recursive: true })
    planAt(elsewhere, ["security"])

    const client = {
      session: {
        messages: async () => ({ data: [message("gp_observe", { metadata: okMetadata({ decisionLog: receipt() }) })] }),
      },
    }
    const hooks = await GlasspaneCompactionPlugin({ client, directory: project } as never)
    const previousRunPlan = process.env.GLASSPANE_RUN_PLAN
    delete process.env.GLASSPANE_RUN_PLAN
    const previousCwd = process.cwd()
    process.chdir(elsewhere)
    try {
      const output: { context: string[]; prompt?: string } = { context: [] }
      await hooks["experimental.session.compacting"]?.({ sessionID: "ses_plan_none" }, output)
      const block = output.context[0] ?? ""
      expect(block).toContain("## GlassPane evidence anchors (M4)")
      expect(block).not.toContain("dimensions verified")
      expect(block).not.toContain("security")
    } finally {
      process.chdir(previousCwd)
      if (previousRunPlan !== undefined) process.env.GLASSPANE_RUN_PLAN = previousRunPlan
      rmSync(root, { recursive: true, force: true })
    }
  })
})

describe("what the hook refuses to invent", () => {
  test("a session with no gp_* calls gets no block and an untouched context", async () => {
    const output: { context: string[]; prompt?: string } = { context: [] }
    const note = await injectEvidenceAnchors("ses_1", output, async () => [message("bash", { metadata: {} })])
    expect(note).toEqual({ status: "skipped", reason: "no gp_* tool calls in this session" })
    expect(output.context).toEqual([])
    expect(renderAnchorBlock(collectEvidenceAnchors(undefined))).toBeUndefined()
  })

  test("a failed call is counted but never given an outcome", () => {
    const collected = collectEvidenceAnchors([
      message("gp_observe", { status: "error", metadata: { ok: false, method: "observe", code: "GP_E_NOT_ATTACHED" } }),
    ])
    expect(collected.calls).toBe(1)
    expect(collected.anchors).toEqual([])
    expect(collected.withoutDecision).toBe(1)
  })

  test("a running call is not history yet", () => {
    const collected = collectEvidenceAnchors([
      message("gp_observe", { status: "running", metadata: okMetadata({ decisionLog: receipt() }) }),
    ])
    // The whole shape, not a field at a time: `collectEvidenceAnchors` always reports the
    // declaration count, and a collector that stopped filling it would leave the block silent
    // about a gap that was never measured.
    expect(collected).toEqual({ calls: 0, anchors: [], withoutDecision: 0, declaredWithoutAnchor: 0 })
  })

  test("a receipt whose pack no longer parses keeps the kernel's fields and names the refusal", () => {
    const broken = okMetadata({
      decisionLog: receipt(),
      result: { evidencePack: { ...(pack("ok-01") as object), attribution: { level: "telepathic", contaminated: false } } },
    })
    const collected = collectEvidenceAnchors([message("gp_observe", { metadata: broken })])
    expect(collected.anchors.length).toBe(1)
    expect(collected.anchors[0].operationId).toBeUndefined()
    const block = renderAnchorBlock(collected)
    // This line used to read `- observe · outcome pass · ledger seq 0` and the one below it
    // (`not.toContain("op ")`) was the whole claim: the block left a blank where the reason for
    // the blank belongs. See the "which blank the block prints" block for the fixed point.
    expect(block).toContain("- observe · pack unreadable (KERNEL_E_SCHEMA) · outcome pass · ledger seq 0")
    expect(block).not.toContain("op ")
  })

  test("garbage in the receipt never becomes a string in the block", () => {
    const garbage = okMetadata({ decisionLog: receipt({ outcome: 42, hash: { nested: true }, line: "7" }) })
    const collected = collectEvidenceAnchors([message("gp_observe", { metadata: garbage })])
    const block = renderAnchorBlock(collected)
    expect(block).toBeDefined()
    expect(block).toContain("- observe · op " + OP_OK)
    expect(block).not.toContain("42")
    expect(block).not.toContain("[object Object]")
    expect(block).not.toContain("nested")
  })

  test("old anchors are capped and the omission is stated with a number", () => {
    const messages = Array.from({ length: 25 }, (_, index) =>
      message("gp_observe", {
        metadata: okMetadata({ decisionLog: receipt({ line: index + 1, outcome: index % 2 === 0 ? "pass" : "fail" }) }),
      }),
    )
    const block = renderAnchorBlock(collectEvidenceAnchors(messages))
    expect(block).toContain("gp_* calls: 25 · decisions recorded: 25 · without a decision record: 0")
    expect(block).toContain("showing the most recent 20 anchors; 5 older anchor(s) omitted")
    expect(block).toContain("entry sha256")
  })
})


describe("where the block goes, and what happens when the pull fails", () => {
  test("a prompt another plugin already replaced wins over context — the block is appended to it", async () => {
    const output: { context: string[]; prompt?: string } = { context: [], prompt: "EXISTING COMPACTION PROMPT" }
    const note = await injectEvidenceAnchors("ses_1", output, async () => [
      message("gp_observe", { metadata: okMetadata({ decisionLog: receipt() }) }),
    ])
    expect(note.status).toBe("injected")
    if (note.status !== "injected") return
    // Upstream computes `prompt ?? [...context]`, so context would be dead letter here.
    expect(note.target).toBe("prompt")
    expect(output.context).toEqual([])
    expect(output.prompt?.startsWith("EXISTING COMPACTION PROMPT")).toBe(true)
    expect(output.prompt).toContain("## GlassPane evidence anchors (M4)")
  })

  test("a pull that throws is reported in-band and never thrown at the host", async () => {
    const output: { context: string[]; prompt?: string } = { context: [] }
    const note = await injectEvidenceAnchors("ses_1", output, async () => {
      throw new Error("socket closed")
    })
    expect(note.status).toBe("failed")
    if (note.status !== "failed") return
    expect(note.code).toBe("GP_E_COMPACTION_MESSAGES")
    expect(note.message).toContain("socket closed")
    expect(output.context.length).toBe(1)
    expect(output.context[0]).toContain("evidence anchors NOT preserved")
    expect(output.context[0]).toContain("remedy:")
    expect(output.context[0]).not.toContain("## GlassPane evidence anchors")
  })

  test("the host plugin exposes exactly the compaction hook", async () => {
    const hooks = await GlasspaneCompactionPlugin({
      client: {} as never,
      project: {} as never,
      directory: process.cwd(),
      worktree: process.cwd(),
      experimental_workspace: { register: () => undefined },
      $: undefined as never,
    } as never)
    expect(Object.keys(hooks)).toEqual(["experimental.session.compacting"])
  })

  test("driven through the host hook, the SDK's reply feeds the same pipeline end to end", async () => {
    const asked: string[] = []
    const client = {
      session: {
        messages: async (options: { path: { id: string } }) => {
          asked.push(options.path.id)
          return { data: [message("gp_observe", { metadata: okMetadata({ decisionLog: receipt() }) })] }
        },
      },
    }
    const hooks = await GlasspaneCompactionPlugin({ client } as never)
    const output: { context: string[]; prompt?: string } = { context: [] }
    await hooks["experimental.session.compacting"]?.({ sessionID: "ses_42" }, output)
    expect(asked).toEqual(["ses_42"])
    expect(output.context.length).toBe(1)
    expect(output.context[0]).toContain(`op ${OP_OK}`)
  })

  test("an SDK error object becomes a failure note, not a silent no-op", async () => {
    const client = {
      session: { messages: async () => ({ error: { data: { message: "Session not found" } } }) },
    }
    const hooks = await GlasspaneCompactionPlugin({ client } as never)
    const output: { context: string[]; prompt?: string } = { context: [] }
    await hooks["experimental.session.compacting"]?.({ sessionID: "ses_404" }, output)
    expect(output.context.length).toBe(1)
    expect(output.context[0]).toContain("evidence anchors NOT preserved")
    expect(output.context[0]).toContain("the host rejected the message pull: Session not found")
  })
})


describe("dimension coverage, computed by the kernel (M4)", () => {
  const anchors = (dimensions: (string | undefined)[]) =>
    dimensions.map((dimension, index) => ({
      method: index % 2 === 0 ? "observe" : "act",
      ...(dimension !== undefined ? { dimension } : {}),
      operationId: `op_${index}`,
    }))

  test("a planned dimension with no decision is reported unverified, not dropped", () => {
    // The sentence this whole structure exists to produce: the summariser must
    // be able to learn what was NOT checked without anyone interpreting evidence.
    const line = renderDimensionCoverage({
      calls: 5,
      anchors: anchors(["correctness", "correctness", "ui-ux"]),
      withoutDecision: 2,
      plannedDimensions: ["correctness", "security", "ui-ux"],
    })
    expect(line).toBe("2/3 dimensions verified, 1 unverified (security), 3 decisions")
  })

  test("a session with a plan and no decisions at all still produces a line", () => {
    const line = renderDimensionCoverage({
      calls: 0,
      anchors: [],
      withoutDecision: 0,
      plannedDimensions: ["security", "correctness"],
    })
    expect(line).toBe("0/2 dimensions verified, 2 unverified (security, correctness), 0 decisions")
  })

  test("a decision recorded against a dimension nobody planned is surfaced", () => {
    // The engine checked something the run never declared. Silently accepting it
    // would be the drift the kernel's `unplanned` status exists to prevent.
    const line = renderDimensionCoverage({
      calls: 1,
      anchors: anchors(["concurrency"]),
      withoutDecision: 0,
    })
    expect(line).toBe("0/0 dimensions verified, 1 unplanned (concurrency), 1 decision")
  })

  test("the zero-planned context the fork builds is validated by the kernel's own schema, not trusted by construction", () => {
    // `zeroPlannedCoverage` hand-assembles a context because the kernel refuses `planned: []`
    // as an INPUT. This guard pins that the hand-built shape still round-trips through the
    // kernel's `DimensionContextSchema` — so if the kernel's context/totals shape ever changes
    // (a new total field, a renamed status), this refuses loudly instead of feeding the
    // formatter a structurally stale object that only looks like a kernel context.
    const line = zeroPlannedCoverage({ correctness: { decisions: 2 }, concurrency: { decisions: 3 } })
    expect(line).toBe("0/0 dimensions verified, 2 unplanned (concurrency, correctness), 5 decisions")
    // And the shape the formatter accepted is exactly what the kernel's schema admits:
    expect(DimensionContextSchema.safeParse({
      planned: [],
      unplanned: [
        { id: "correctness", status: "unplanned", evidence: { decisions: 2 } },
        { id: "concurrency", status: "unplanned", evidence: { decisions: 3 } },
      ],
      totals: { planned: 0, verified: 0, unverified: 0, unplanned: 2, decisions: 5 },
    }).success).toBe(true)
    // A drifted shape — a total the kernel does not know — is refused by that same schema:
    expect(DimensionContextSchema.safeParse({
      planned: [],
      unplanned: [],
      totals: { planned: 0, verified: 0, unverified: 0, unplanned: 0, decisions: 0, invented: 1 },
    }).success).toBe(false)
  })

  test("the declared plan, not the host's field, decides what was planned", () => {
    // Scenario 2's shared channel: the plan file is what both shells read, so the
    // coverage line must follow it even when the host attached no dimensions.
    const line = renderDimensionCoverage(
      { calls: 2, anchors: anchors(["security"]), withoutDecision: 1 },
      { ok: true, plan: { path: "/var/tmp/plan.json", digest: "rp_a".repeat(8).slice(0, 67), ids: ["security", "correctness"], source: "env" } },
    )
    expect(line).toContain("1/2 dimensions verified, 1 unverified (correctness), 1 decision")
    expect(line).toContain("[plan rp_")
    expect(line).toContain("/var/tmp/plan.json")
  })

  test("a plan the fork could not read is said out loud, not rendered as zero coverage", () => {
    // "no plan" and "your plan is unreadable" are different facts; collapsing them
    // turns a broken channel into an unreviewed session.
    const line = renderDimensionCoverage(
      { calls: 1, anchors: anchors(["security"]), withoutDecision: 0, plannedDimensions: ["security"] },
      { ok: false, error: { code: "GP_E_RUN_PLAN_SCHEMA", message: "dimensions.0.id: bad", remedy: "regenerate the plan" } },
    )
    expect(line).toContain("dimension coverage NOT computed")
    expect(line).toContain("GP_E_RUN_PLAN_SCHEMA")
    expect(line).not.toMatch(/verified/)
  })

  test("a method name is never mistaken for a dimension", () => {
    // "observe" is a method. Treating it as a dimension would invent an
    // ontology this fork does not own.
    const line = renderDimensionCoverage({
      calls: 1,
      anchors: [{ method: "observe" }],
      withoutDecision: 1,
      plannedDimensions: ["security"],
    })
    expect(line).toBe("0/1 dimensions verified, 1 unverified (security), 0 decisions")
  })

  test("no plan and nothing recorded yields no line rather than an invented one", () => {
    expect(
      renderDimensionCoverage({ calls: 1, anchors: [{ method: "observe" }], withoutDecision: 1 }),
    ).toBeUndefined()
  })

  test("the injected block carries the coverage line", () => {
    const block = renderAnchorBlock({
      calls: 3,
      anchors: anchors(["correctness", "correctness", "security"]),
      withoutDecision: 0,
      plannedDimensions: ["correctness", "security"],
    })
    expect(block).toContain("dimension coverage:")
    expect(block).toContain("2/2 dimensions verified")
  })

  // One `try` around pull + collect + render used to call every internal defect "could not
  // read this session's messages", which sent the reader to the client/server pair for a bug
  // in this file. The two stages now say which one broke — and the CODE is what a summary is
  // grouped and matched by (the module's own rationale for putting a code in the sentence),
  // so both directions are pinned below: prose alone would let two stages share one bucket.
  test("a defect in the renderer is not reported as a message-pull failure", async () => {
    const output: { context: string[]; prompt?: string } = { context: [] }
    const note = await injectEvidenceAnchors(
      "ses_1",
      output,
      async () => [message("gp_observe", { metadata: okMetadata({ decisionLog: receipt() }) })],
      () => {
        throw new TypeError("readPlan is not a function")
      },
    )
    expect(note.status).toBe("failed")
    if (note.status !== "failed") return
    expect(note.code).toBe("GP_E_COMPACTION_RENDER")
    expect(note.code).not.toBe("GP_E_COMPACTION_MESSAGES")
    expect(note.message).toContain("could not build the block")
    expect(note.message).toContain("readPlan is not a function")
    expect(note.message).not.toContain("could not read this session")
    expect(note.remedy).toContain("this plugin's renderer")
    expect(note.remedy).not.toContain("client/server pair")
    expect(output.context[0]).toContain("evidence anchors NOT preserved")
  })

  test("and a genuine pull failure still says it was the pull", async () => {
    const output: { context: string[]; prompt?: string } = { context: [] }
    const note = await injectEvidenceAnchors("ses_1", output, async () => {
      throw new Error("Session not found")
    })
    expect(note.status).toBe("failed")
    if (note.status !== "failed") return
    expect(note.code).toBe("GP_E_COMPACTION_MESSAGES")
    expect(note.code).not.toBe("GP_E_COMPACTION_RENDER")
    expect(note.message).toContain("could not read this session's messages")
    expect(note.message).not.toContain("could not build the block")
  })

  test("the two stages answer to two codes, in both directions", async () => {
    // The shape the file's own rationale demands: a code travels with the sentence so the
    // sentences can be grouped. With one code for both stages, "the host could not read the
    // session" and "this plugin could not build the block" counted as the same failure no
    // matter which one a run hit.
    const pull = await injectEvidenceAnchors("ses_1", { context: [] }, async () => {
      throw new Error("Session not found")
    })
    const render = await injectEvidenceAnchors(
      "ses_1",
      { context: [] },
      async () => [message("gp_observe", { metadata: okMetadata({ decisionLog: receipt() }) })],
      () => {
        throw new TypeError("renderer exploded")
      },
    )
    if (pull.status !== "failed" || render.status !== "failed") throw new Error("both stages must report a failure note")
    expect(pull.code).not.toBe(render.code)
    expect(new Set([pull.code, render.code])).toEqual(new Set(["GP_E_COMPACTION_MESSAGES", "GP_E_COMPACTION_RENDER"]))
  })

})

describe("which anchors the cap drops (scenario 2, the compression half)", () => {
  /** `count` anchors whose declared dimensions come from `pattern` cyclically. */
  function many(count: number, pattern: (string | undefined)[]) {
    return Array.from({ length: count }, (_, index) => {
      const dimension = pattern[index % pattern.length]
      return {
        method: "observe",
        ...(dimension === undefined ? {} : { dimension }),
        operationId: `op_${String(index).padStart(26, "0")}`,
      }
    })
  }

  const planFor = (ids: string[]) => ({
    ok: true as const,
    plan: { path: "/var/tmp/run-plan.json", digest: `rp_${"a".repeat(64)}`, ids, source: "project" as const },
  })

  /**
   * Transcript order read back off the operationIds. The length check is what makes the read
   * honest: `operationId` is optional on an anchor, so a plain `.map(id => …)` would either be a
   * type error (the one this helper replaces) or, if written to satisfy the compiler with a
   * default, a sorted-check over a list that silently lost the anchors without ids.
   */
  const transcriptOrder = (shown: readonly { operationId?: string }[]) => {
    const ids = shown.flatMap((anchor) => (anchor.operationId === undefined ? [] : [Number(anchor.operationId.slice(-2))]))
    expect(ids.length).toBe(shown.length)
    return ids
  }

  test("nothing is dropped below the cap, and the rule says so", () => {
    const collected = { calls: MAX_ANCHORS, anchors: many(MAX_ANCHORS, ["security"]), withoutDecision: 0 }
    const selection = selectAnchors(collected, planFor(["security"]))
    expect(selection.rule).toBe("all")
    expect(selection.dropped).toBe(0)
    expect(selection.shown).toEqual(collected.anchors)
  })

  test("with no plan the drop is pure recency — the behaviour that predates the plan channel", () => {
    const collected = { calls: 30, anchors: many(30, ["security"]), withoutDecision: 0 }
    const selection = selectAnchors(collected)
    expect(selection.rule).toBe("recency")
    expect(selection.shown).toEqual(collected.anchors.slice(-MAX_ANCHORS))
    expect(selection.dropped).toBe(30 - MAX_ANCHORS)
  })

  test("an unreadable plan does not silently switch the rule to dimension ranking", () => {
    // A refusal to read the plan is "no plan" for ordering purposes, and the block must say
    // recency rather than claiming a ranking it could not compute.
    const collected = { calls: 30, anchors: many(30, ["security"]), withoutDecision: 0 }
    const broken = { ok: false as const, error: { code: "GP_E_RUN_PLAN_READ", message: "m", remedy: "r" } }
    const selection = selectAnchors(collected, broken)
    expect(selection.rule).toBe("recency")
    expect(selection.shown).toEqual(collected.anchors.slice(-MAX_ANCHORS))
  })

  test("history of a dimension this run never planned goes first, even when it is the newest", () => {
    // The load-bearing case: recency alone would keep the last MAX_ANCHORS anchors, which here
    // are all `stray` (planned by nobody). Ranking must cost those five first and keep the older
    // planned history instead — which is exactly "优先压缩无关维度历史", and nothing else in this
    // file expresses it.
    const collected = {
      calls: MAX_ANCHORS + 5,
      anchors: many(MAX_ANCHORS + 5, ["security", "security", "security", "security", "stray"]),
      withoutDecision: 0,
    }
    const selection = selectAnchors(collected, planFor(["security"]))
    expect(selection.rule).toBe("dimension")
    expect(selection.dropped).toBe(5)
    expect(selection.unplannedDropped).toBe(5)
    expect(selection.shown.every((anchor) => anchor.dimension === "security")).toBe(true)
    // Survivors stay in transcript order; a reordered block would read as a different session.
    const indices = transcriptOrder(selection.shown)
    expect(indices).toEqual([...indices].sort((a, b) => a - b))
  })

  test("unattributed history is dropped only after unrelated history", () => {
    // 30 anchors over 25 slots: 6 of a dimension nobody planned, 6 with no recorded dimension,
    // 18 planned. Ten have to go, and the order is the scenario's: unplanned first, then
    // unattributed, planned last. A flat recency rule would instead keep the newest six —
    // which here are precisely the unplanned and unattributed ones.
    const collected = {
      calls: 30,
      anchors: many(30, ["security", "security", "security", "stray", undefined]),
      withoutDecision: 0,
    }
    const selection = selectAnchors(collected, planFor(["security"]))
    expect(selection.rule).toBe("dimension")
    expect(selection.dropped).toBe(10)
    expect(selection.unplannedDropped).toBe(6)
    expect(selection.shown.filter((anchor) => anchor.dimension === undefined).length).toBe(2)
    expect(selection.shown.filter((anchor) => anchor.dimension === "security").length).toBe(18)
    expect(selection.shown.some((anchor) => anchor.dimension === "stray")).toBe(false)
    // The two ranks that survive have to be handed back in transcript order, not rank order: the
    // unattributed pair here sits at indices 24 and 29, so a rank-ordered block would open with
    // them and put the session's earliest planned calls at the end.
    const indices = transcriptOrder(selection.shown)
    expect(indices).toEqual([...indices].sort((a, b) => a - b))
    expect(indices.slice(0, 2)).toEqual([0, 1])
  })

  test("the block names the rule it used, and never claims recency when it did not", () => {
    const stray = { calls: MAX_ANCHORS + 5, anchors: many(MAX_ANCHORS + 5, ["security", "stray"]), withoutDecision: 0 }
    const ranked = renderAnchorBlock(stray, planFor(["security"])) ?? ""
    expect(ranked).toContain("dropped by review dimension")
    expect(ranked).not.toContain("showing the most recent")

    const plain = renderAnchorBlock(stray) ?? ""
    expect(plain).toContain("showing the most recent")
    expect(plain).not.toContain("dropped by review dimension")
  })

  test("a plan that names no dimensions leaves the ranking on recency", () => {
    // `ids: []` is a plan document the kernel accepts only as an empty set; either way there is
    // no "unrelated" to compute, and inventing one would rank against nothing.
    const collected = { calls: 30, anchors: many(30, ["security", "stray"]), withoutDecision: 0 }
    const selection = selectAnchors(collected, planFor([]))
    expect(selection.rule).toBe("recency")
  })
})

describe("which blank the block prints, and what it says about it", () => {
  // DEFECT pinned: `EvidenceAnchor.packUnreadable` did not exist, so
  // `collectEvidenceAnchors` folded two different facts into one `operationId: undefined` —
  // "the kernel's read-side parser refused this call's frame" (a Swift/TypeScript drift, C35, or
  // an archive with no evidence at all) and "this readable pack simply carries no id". The reader
  // saw the same `- observe · outcome pass · ledger seq 0 …` line for both, so a contract failure
  // was silently re-labelled as an optional field. The code now travels with the blank and
  // `renderAnchorBlock` prints it as its own bit.
  //
  // THE OLD BEHAVIOUR CANNOT SATISFY THE THREE ASSERTIONS BELOW, and each fails for a different
  // reason: (1) `anchors[0].packUnreadable` was `undefined` for an unreadable pack, so every
  // `toBe(code)` below is red; (2) the block printed no `pack unreadable (…)` bit at all, so the
  // `toContain(code)` is red; (3) with one blank for two facts, the readable-no-id line and the
  // unreadable line were byte-identical, so `not.toBe(anchorLine(plain))` is red. The receipt-side
  // assertions (outcome / seq / hash) are the counterweight: the fix must not lose the chain.
  const anchorLine = (block: string | undefined) => {
    if (block === undefined) throw new Error("an anchor was collected and no block rendered")
    const lines = block.split("\n").filter((line) => line.startsWith("- ") && line.includes("ledger seq"))
    expect(lines.length, `the block renders one anchor line, got: ${JSON.stringify(block)}`).toBe(1)
    return lines[0]!
  }

  test("a readable pack with an operationId prints op and no refusal", () => {
    const collected = collectEvidenceAnchors([message("gp_observe", { metadata: okMetadata({ decisionLog: receipt() }) })])
    expect(collected.anchors[0].operationId).toBe(OP_OK)
    expect(collected.anchors[0].packUnreadable).toBeUndefined()
    const line = anchorLine(renderAnchorBlock(collected))
    expect(line).toContain(`op ${OP_OK}`)
    expect(line).not.toContain("pack unreadable")
  })

  test("a readable pack without one prints no op and still no refusal", () => {
    // The blank that means "this pack carries no id". Built as a rendered anchor rather than
    // collected: the pinned kernel's read-side schema requires `operationId`
    // (`schemas/evidence-pack.schema.json` required list), so no archive the parser accepts can
    // arrive without one today — while the transcript shape (`EvidenceAnchor.operationId?`) is
    // optional and is what `renderAnchorBlock` reads. The point of the case is the ABSENCE of
    // `pack unreadable`, which is exactly what the old block could not distinguish.
    const line = anchorLine(
      renderAnchorBlock({
        calls: 1,
        anchors: [{ method: "observe", outcome: "pass", ledgerSequence: 0, ledgerHash: HASH, ledgerPath: "/tmp/gp-ledger/decisions.jsonl" }],
        withoutDecision: 0,
      }),
    )
    expect(line).not.toContain("op ")
    expect(line).not.toContain("pack unreadable")
    expect(line).toContain("outcome pass")
    expect(line).toContain("ledger seq 0")
  })

  test("an unreadable pack prints the code the parser answered with", () => {
    // Both ways the read side fails, and they are different codes for different reasons: a body
    // that is an object the contract refuses, and a reply that carries no body at all.
    const cases: Array<[string, unknown, string]> = [
      ["an empty body", { evidencePack: {} }, "KERNEL_E_SCHEMA"],
      ["no evidencePack key at all", { somethingElse: 1 }, "GP_E_NO_EVIDENCE"],
      ["an evidencePack that is not an object", { evidencePack: "x" }, "GP_E_EVIDENCE_FRAME"],
    ]
    const lines: string[] = []
    for (const [label, result, code] of cases) {
      const collected = collectEvidenceAnchors([message("gp_observe", { metadata: okMetadata({ decisionLog: receipt(), result }) })])
      expect(collected.anchors.length, label).toBe(1)
      expect(collected.anchors[0].operationId, label).toBeUndefined()
      expect(collected.anchors[0].packUnreadable, `${label}: the refusal code is the fact the block needs`).toBe(code)
      const line = anchorLine(renderAnchorBlock(collected))
      lines.push(line)
      expect(line, `${label}: the block names the code`).toContain(`pack unreadable (${code})`)
      // The receipt still chains: only the reason for the blank is added, nothing is lost.
      expect(line).toContain("outcome pass")
      expect(line).toContain("ledger seq 0")
      expect(line).toContain(`entry sha256 ${HASH.slice(0, 16)}…`)
      expect(line).not.toContain(`op ${OP_OK}`)
    }
    // The three refusals are three different codes, so the block's three lines differ by them.
    expect(new Set(lines).size).toBe(lines.length)
  })

  test("a frame the kernel read path rethrows is a ledger fact, not a renderer defect", () => {
    // DEFECT pinned: `collectEvidenceAnchors` called `readEvidenceFrame` unguarded, so the one
    // throw `kernel.ts` deliberately rethrows (a non-`KernelSchemaError` from the read path —
    // kernel.ts keeps only `KernelSchemaError` and returns a rejection for the rest) escaped the
    // collector and landed in `injectEvidenceAnchors`' RENDER-stage catch. That catch's sentence
    // and `GP_E_COMPACTION_RENDER` code both blame *this plugin's renderer* and tell the reader
    // "the chain is on disk and untouched" — a claim a kernel read fault makes false. The sibling
    // plugin (`glasspane-decision-log.ts`) has always wrapped the identical call for exactly this
    // reason; the collector is the one that forgot.
    //
    // REVERSE CONTROL: the throw is a getter that fires on `evidencePack` access, so it escapes
    // `readEvidenceFrame` *before* its own try (which only guards `parseEvidencePackRead`). Under
    // the old unguarded collector this test ERRORS — the throw propagates out of
    // `collectEvidenceAnchors` and the assertions never run. The fix is what makes it pass.
    const frame = {
      get evidencePack() {
        throw new Error("reader blew up")
      },
    }
    const collected = collectEvidenceAnchors([
      message("gp_observe", { metadata: okMetadata({ decisionLog: receipt(), result: frame }) }),
    ])
    expect(collected.calls).toBe(1)
    expect(collected.anchors.length).toBe(1)
    expect(collected.anchors[0].operationId).toBeUndefined()
    expect(collected.anchors[0].packUnreadable).toBe("GP_E_DECISION_LOG_RUNTIME")
    // The receipt still chains, and the block names the real stage instead of blaming the renderer.
    const line = anchorLine(renderAnchorBlock(collected))
    expect(line).toContain("pack unreadable (GP_E_DECISION_LOG_RUNTIME)")
    expect(line).toContain("outcome pass")
    expect(line).toContain("ledger seq 0")
    expect(line).not.toContain(`op ${OP_OK}`)
  })

  test("and the two blanks are textually different sentences", () => {
    // THE IDENTITY OF THE OLD DEFECT, asserted directly: one readable pack with no id, one pack
    // that could not be read, same receipt, same method. Under the old renderer both lines read
    // `- observe · outcome pass · ledger seq 0 · entry sha256 aaaaaaaaaaaaaaaa…`.
    const readableNoId = anchorLine(
      renderAnchorBlock({ calls: 1, anchors: [{ method: "observe", outcome: "pass", ledgerSequence: 0, ledgerHash: HASH }], withoutDecision: 0 }),
    )
    const unreadable = anchorLine(
      renderAnchorBlock(collectEvidenceAnchors([message("gp_observe", { metadata: okMetadata({ decisionLog: receipt(), result: { somethingElse: 1 } }) })])),
    )
    expect(unreadable).not.toBe(readableNoId)
    expect(unreadable).toContain("pack unreadable (GP_E_NO_EVIDENCE)")
    expect(readableNoId).not.toContain("pack unreadable")
    expect(`${readableNoId}|${unreadable}`).not.toContain("none")
  })
})
