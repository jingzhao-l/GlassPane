import { z } from "zod";
import fs from "node:fs";
import path from "node:path";
// Subpath imports, never the `iterate-kernel` barrel: it re-exports `schemas`, which reads
// `../schemas/*.json` at module init — a path that only exists next to the package, not next to
// the esbuild bundle this file ships as. Same rule as the fork's binding, for the same reason.
import {
  SELECTOR_MAX_LENGTH,
  ActionSchema,
  AssertionPropertySchema,
  SelectorSchema,
  type Selector,
  type Action,
  type AssertionProperty,
  type EvidencePack,
} from "iterate-kernel/evidence-pack";
import { parseEvidencePackRead } from "iterate-kernel/parse";
import { KernelSchemaError } from "iterate-kernel/errors";

import { canonicalJson } from "./canonical.js";
import {
  DIMENSION_ID_LIMITS,
  dimensionAttributionLine,
  engineBody,
  validateDimension,
} from "./dimension.js";
import {
  attributeCapability,
  providerAttributionLine,
} from "./providers.js";
import type { ProviderAttribution } from "./providers.js";
import {
  absoluteNodeCommand,
  readUpdateState,
  repoScript,
  runtimeIsUsable,
  stateRootOf,
  type CaRootsReading,
  type RuntimeReading,
} from "./update-state.js";
import { MAX_FRAME_BYTES } from "./io.js";
import {
  CALLER_VISIBLE_CEILING_MS,
  EngineCallError,
  EngineJsonRpcClient,
  LIVENESS_PROBE_OUTCOMES,
  REPLAY_UNSAFE_METHOD_NAMES,
  STATE_CHANGING_ON_RETRY_METHOD_NAMES,
  isReplayUnsafeMethod,
  lateReplyRoute,
  livenessProbeDecision,
} from "./engine-client.js";
import {
  badParamsRemedy,
  formatToolError,
  formatToolErrorShape,
  GP_E_BAD_PARAMS,
  GP_E_ENGINE_TIMEOUT,
  GP_E_INTERNAL,
  GP_E_NO_EVIDENCE,
  GP_E_NOT_FOUND,
  GP_E_NO_USER_RECORD,
  GP_E_PAYLOAD_TOO_LARGE,
  GP_E_PROJECT_LIMIT,
  GP_E_REGISTRY_DRIFT,
  GP_E_STATE_ROOT_REFUSED,
  quoteShellArg,
} from "./errors.js";
import {
  EvidenceAuditSession,
  TRAIL_PROVENANCE_NOTES,
  type TrailProvenance,
  type TrailTurn,
} from "./audit-session.js";
import { renderHTML, renderMarkdown, escapeHTML } from "./evidence-report.js";
import type { EvidencePackReportView } from "./evidence-report.js";
import {
  ProjectListArgs,
  ProjectSetArgs,
  ProjectGetArgs,
  BUNDLE_ID_MAX_LENGTH,
  MAX_DISPLAY_NAME_LENGTH,
  MAX_FIELD_LENGTH,
  registryReaders,
  projectList,
  projectSet,
  projectGet,
  ProjectRegistryError,
  FORCE_OVERWRITE_ENV,
  MAX_PROJECTS,
} from "./project-registry.js";

/* ------------------------------------------------------------------ *
 * Tool‑argument validation schemas (spec §6.2). The engine validates
 * daemon‑side too; this shell pre‑validates so bad args surface as
 * isError without touching the engine. <selector> reuses kernel rule.
 * ------------------------------------------------------------------ */

/* `pid` crosses the socket as `pid_t` (Int32): the daemon's own range check
 * (ParamValidation.pidLower/pidUpper) rejects anything else, and a value that
 * reached `pid_t(...)` out of range trapped the daemon while it was decoding
 * the frame — one frame killed the service. Bound it to that domain here, and
 * keep pid 0 out: it is the process-group sentinel, never an attach target.
 * The advertised JSON Schemas below must keep matching these bounds. */
const PID_INT32_MAX = 2_147_483_647;
const OptionalPidSchema = z.number().int().min(1).max(PID_INT32_MAX).optional();
const OptionalDepthSchema = z.number().int().min(1).max(10).optional();
/* `observe.role` and `attach.bundleId` are capped at the **daemon's** own bounds,
 * not at shorter ones invented here: `Dispatcher.handleObserve` reads `role` with
 * `ParamValidation.selectorMaxLength` (512) and `Dispatcher.handleAttach` reads
 * `bundleId` with `maxLength: 512`. A tighter shell bound is not a safety margin —
 * it refuses, with `GP_E_BAD_PARAMS` from this shell, a frame the daemon would have
 * accepted and answered, so the agent loses the daemon's own verdict. The pair is
 * gated by `test/consumer-consistency.test.mjs`, which reads both numbers out of
 * `Dispatcher.swift` and fails if either side moves.
 *
 * `bundleId` takes its number from `project-registry.ts`'s `BUNDLE_ID_MAX_LENGTH` rather
 * than from a second literal: the registry stores the very same identity, and when only
 * the attach side carried the daemon's 512 the storing side's 256 made a long bundleId
 * attachable and permanently unregisterable — one rule, two answers, and which one a
 * caller met depended on which tool it had read. */
// `.min(1)`：daemon 的 observe role 是一条纯等值过滤（`EngineCore.prune(_:matchingRole:)`），
// 空串永远匹配不到任何节点，却会回 `isError:false` + `nodeCount:0` —— 那是对着一屏元素说出
// "这个 app 没有无障碍内容"。同一层的 selector.role 早已按这条拒过，这里是它漏掉的那一半。
const OptionalRoleSchema = z.string().min(1).max(SELECTOR_MAX_LENGTH).optional();
const OptionalBundleIdSchema = z.string().max(BUNDLE_ID_MAX_LENGTH).optional();
/**
 * The id grammar, in one place: `op_` + 26 Crockford base32 characters
 * (P0 §4.1, mirrored by `ParamValidation.operationIdPattern` on the daemon side
 * and by `OPERATION_ID_PATTERN` in `http-gateway.ts`).
 *
 * It is a `const` rather than three inline regex literals because the shape is
 * now consulted at a second kind of place: {@link recentReports} checks an id it
 * harvested out of a daemon frame *before* spending a request on it, and the one
 * rule has to be the rule the agent was advertised.
 */
const OPERATION_ID_PATTERN = /^op_[0-9A-HJKMNP-TV-Z]{26}$/;
const OptionalOperationIdSchema = z.string().regex(OPERATION_ID_PATTERN).optional();
/**
 * `attach.projectId` is the one place this shell stays **stricter** than the daemon,
 * deliberately and with a gate: `Dispatcher.handleAttach` reads it with
 * `ParamValidation.optString(params, "projectId", maxLength: 64)` — a length bound
 * and nothing else — so the service would accept `"x"`, a 64-character path, or any
 * other shape. A `prj_` + 26 Crockford-base32 id is what this project's own registry
 * mints (`project-registry.ts`), and an id that is not one of those is a value no
 * tool here can later read back with `gp_project_get`, so the wider shape buys a
 * stored entry nothing can address. `test/consumer-consistency.test.mjs` reads the
 * daemon's 64 and asserts this grammar's longest accepted value still fits inside it
 * — if the daemon ever tightens below 30 characters, or grows a pattern of its own,
 * that gate reddens instead of this decision quietly becoming a bug (review
 * 2026-10-09 finding 9).
 */
const OptionalProjectIdSchema = z.string().regex(/^prj_[0-9A-HJKMNP-TV-Z]{26}$/).optional();

const ExpectSchema = z.union([z.string().max(512), z.boolean()]);

/* ------------------------------------------------------------------ *
 * The selector.
 *
 * The request-side rule **is** the kernel's `SelectorSchema`, imported above and
 * used unchanged by `ActStepSchema`, `ActArgs` and `AssertElementArgs`: there is
 * no shell-side tightening left to express, because the kernel now refuses the
 * two values this shell used to refuse for its own reasons.
 *
 *  - `role: ""`, which `ParamValidation.optSelector` refuses outright
 *    (`guard let role = dict["role"] as? String, !role.isEmpty`), so paying a
 *    socket round trip (and, on the HTTP gateway, relaying the daemon's wording
 *    instead of this tool's) to learn it was always the shell's bug;
 *  - `title: ""`, which `ParamValidation.optSelector` now refuses as well
 *    (`if let presentTitle = dict["title"] as? String, presentTitle.isEmpty`), because
 *    the published contract already said it may not be empty
 *    (`kernel/schemas/evidence-pack.schema.json`, `$defs.selector.title.minLength: 1`)
 *    and the daemon is the layer that decides a schema's promise. Before that guard the
 *    value was *accepted* and matched by exact equality
 *    (`AXChannel.elementMatches`, `title != wantedTitle`) while the evidence report
 *    printed it as absent (`EvidenceReportGenerator.selectorText`,
 *    `selector.title?.nonEmpty`) — an action whose own evidence contradicted it, which is
 *    the reason the rule exists at all and why this shell refuses it on the way in too.
 *
 * `identifier` stays emptiness-free on every side — the daemon's guard deliberately does
 * not reach it, and the schema says so (`$defs.selector.identifier` has no `minLength`):
 * an empty identifier can only ever *fail to resolve* (nothing in the tree carries one),
 * so the disagreement `title` had never arises for it, and inventing a rule here would be
 * a fourth surface disagreeing with the three that agree.
 *
 * `test/tools.test.mjs` keeps reading those daemon rules out of the Swift sources
 * rather than restating them, and `test/consumer-consistency.test.mjs` holds the
 * published kernel JSON Schema, that kernel zod and the daemon's guard to one
 * emptiness verdict per field — so no one of the three can loosen in silence.
 * ------------------------------------------------------------------ */

/** Crockford base32 body shared by op_/snap_ ids (P0 §4.1 / P1 v1.1 §1.2). */
const SnapshotIdSchema = z.string().regex(/^snap_[0-9A-HJKMNP-TV-Z]{26}$/);

/**
 * The declared review dimension (场景② 的对称半边, 面 A). Deliberately **not** pattern-checked
 * in zod: the live guard is {@link validateDimension}, and enforcing the shape here instead would
 * leave that named refusal unreachable in production — a guard whose rejecting branch no caller
 * can hit is undelivered, not conservative. This mirrors 面 B, where Effect's
 * `annotate({ pattern, maxLength })` advertises the shape to the client while `validateDimension`
 * decides it. The advertised JSON Schema below carries the kernel's own limits, and
 * `test/dimension.test.mjs` pins that the kernel constant, the advertised schema and the live
 * guard still name one rule rather than three near-misses.
 */
const OptionalDimensionSchema = z.string().optional();

const dimensionJsonSchema = {
  type: "string",
  pattern: DIMENSION_ID_LIMITS.pattern.source,
  maxLength: DIMENSION_ID_LIMITS.maxLength,
  description:
    'the review dimension this call serves, kebab-case (e.g. "security"); omit it when the call was not made for a dimension',
} as const;

const ActStepSchema = z.strictObject({
  selector: SelectorSchema,
  action: ActionSchema,
});
const RestoreStepsSchema = z.array(ActStepSchema).min(1).max(64).optional();

/**
 * The closed set `restore.mode` accepts, mirrored from the daemon's
 * `ParamValidation.restoreModes` (the two literals EngineCore branches on plus
 * the two documented names of the forms it runs when `mode` is omitted). The
 * daemon answers anything else with GP_E_BAD_PARAMS, so advertising free text
 * here advertised a shape the service always refuses; the consumer-consistency
 * test reads that Swift declaration and fails if the two lists drift.
 */
export const RESTORE_MODES = [
  "compare",
  "ffwd",
  "restore_snapshot",
  "rollback_full",
] as const;
const RestoreModeSchema = z.enum(RESTORE_MODES).optional();

export const AttachArgs = z.strictObject({
  bundleId: OptionalBundleIdSchema,
  pid: OptionalPidSchema,
  projectId: OptionalProjectIdSchema,
  dimension: OptionalDimensionSchema,
}).refine((v) => (v.bundleId === undefined) !== (v.pid === undefined), {
  // Exclusive, not merely "at least one" (R8-中6). The advertised JSON Schema
  // below already says `oneOf` (exactly one), and the daemon resolves both
  // fields by *preferring pid and ignoring bundleId*
  // (`AXChannel.resolveRunningApplication`: `if let pid { … } if let bundleId { … }`).
  // So the loose zod rule let an agent name two different apps and get the one
  // it did not mean, attached, and acting on the user's screen — with the reply
  // naming only one of them. Refusing is the only answer that cannot mislead.
  message: "attach takes exactly one of bundleId or pid, not both and not neither",
  path: ["bundleId"],
});
export type AttachArgs = z.infer<typeof AttachArgs>;

export const ObserveArgs = z.strictObject({
  maxDepth: OptionalDepthSchema,
  role: OptionalRoleSchema,
  dimension: OptionalDimensionSchema,
});
export type ObserveArgs = z.infer<typeof ObserveArgs>;

const OptionalHitTargetSchema = z.number().min(1).max(400).optional();

const OptionalScaleSchema = z.number().min(0.1).max(1).optional();

export const CaptureViewArgs = z.strictObject({
  scale: OptionalScaleSchema,
});
export type CaptureViewArgs = z.infer<typeof CaptureViewArgs>;

export const AuditUiArgs = z.strictObject({
  maxDepth: OptionalDepthSchema,
  minHitTargetPt: OptionalHitTargetSchema,
});
export type AuditUiArgs = z.infer<typeof AuditUiArgs>;

export const ActArgs = z.strictObject({
  selector: SelectorSchema,
  action: ActionSchema,
  degrade: z.boolean().optional(),
  dimension: OptionalDimensionSchema,
});
export type ActArgs = z.infer<typeof ActArgs>;

export const AssertElementArgs = z.strictObject({
  selector: SelectorSchema,
  property: AssertionPropertySchema,
  expected: ExpectSchema,
});
export type AssertElementArgs = z.infer<typeof AssertElementArgs>;

export const DiagnoseArgs = z.strictObject({
  operationId: OptionalOperationIdSchema,
  dimension: OptionalDimensionSchema,
});
export type DiagnoseArgs = z.infer<typeof DiagnoseArgs>;

export const LastEvidenceArgs = z.strictObject({
  operationId: OptionalOperationIdSchema,
  dimension: OptionalDimensionSchema,
});
export type LastEvidenceArgs = z.infer<typeof LastEvidenceArgs>;

export const SnapshotArgs = z.strictObject({
  maxDepth: OptionalDepthSchema,
});
export type SnapshotArgs = z.infer<typeof SnapshotArgs>;

export const RestoreArgs = z.strictObject({
  snapshotId: SnapshotIdSchema,
  steps: RestoreStepsSchema,
  mode: RestoreModeSchema,
});
export type RestoreArgs = z.infer<typeof RestoreArgs>;

/** P6 §5.4: probe connectivity query takes no arguments. */
export const ProbeStatusArgs = z.strictObject({});
export type ProbeStatusArgs = z.infer<typeof ProbeStatusArgs>;

/** Report format selector shared by the two audit tools (spec v1.3 §10.3). */
const ReportFormatSchema = z.enum(["html", "markdown"]).default("markdown");

export const ExportEvidenceArgs = z.strictObject({
  operationId: z.string().regex(OPERATION_ID_PATTERN),
  format: ReportFormatSchema,
});
export type ExportEvidenceArgs = z.infer<typeof ExportEvidenceArgs>;

export const RecentReportsArgs = z.strictObject({
  limit: z.number().int().min(1).max(20).default(5),
  format: ReportFormatSchema,
});
export type RecentReportsArgs = z.infer<typeof RecentReportsArgs>;

/* ------------------------------------------------------------------ *
 * Tool table (spec §6.2). Each tool maps to one engine method and passes
 * its validated arguments straight through as engine params.
 * ------------------------------------------------------------------ */

export interface ToolSpec {
  name: string;
  description: string;
  /** Engine method forwarded after validation; pseudo-method for orchestrated tools. */
  engineMethod: string;
  /** JSON Schema emitted by tools/list (hand-written contract, spec §6.2). */
  inputSchema: Record<string, unknown>;
  validate: (args: unknown) => { ok: true; value: Record<string, unknown> } | {
    ok: false;
    issues: string;
  };
  /**
   * Orchestrated tools (spec v1.3 §10.3) run their own logic instead of the
   * default forward-then-relay path — e.g. the audit tools fetch evidence
   * packs and render them through the report generator.
   */
  execute?: (args: Record<string, unknown>, context: ToolExecuteContext) => Promise<ToolResult>;
  /**
   * True for a tool that has its own `execute` yet still puts a real daemon
   * method on the wire (`gp_capture_view`'s executor calls `capture_view`), so
   * `hello.capabilities` reconciliation must count its `engineMethod` as
   * forwarded. Left unset on genuinely shell-only tools (`gp_recent_reports`,
   * the project tools), whose `engineMethod` is a pseudo-method the daemon does
   * not advertise and would answer with `methodNotFound`.
   */
  reachesDaemon?: true;
}

export interface ToolExecuteContext {
  engine: EngineJsonRpcClient;
  session: EvidenceAuditSession;
  /**
   * This call's position in the audit trail's request order. Tools that do not
   * touch the trail get {@link INERT_TRAIL_TURN}, which never waits.
   */
  turn: TrailTurn;
}

/**
 * Content parts a tool may return. `image` exists for exactly one tool:
 * `gp_capture_view`, whose whole point is handing one window image to the
 * user's own model. It is a pass-through, not a store — the shell writes
 * nothing to disk, so "no raw screenshot is persisted anywhere" stays true.
 */
export type ToolContent =
  | { type: "text"; text: string }
  | { type: "image"; data: string; mimeType: string };

/** Tool result shape shared by the default path and custom executors. */
export interface ToolResult {
  content: ToolContent[];
  isError: boolean;
}

function zodIssueText(error: z.ZodError): string {
  return error.issues
    .map((issue) => `${issue.path.join(".")}: ${issue.message}`)
    .join("; ");
}

function zodBridge<Args extends z.ZodTypeAny>(schema: Args): ToolSpec["validate"] {
  return (raw: unknown) => {
    const parsed = schema.safeParse(raw);
    if (parsed.success) {
      return { ok: true as const, value: parsed.data as Record<string, unknown> };
    }
    return { ok: false as const, issues: zodIssueText(parsed.error) };
  };
}

/* Hand-written JSON Schemas (draft 2020-12) for tools/list. Kept minimal
 * but faithful to the zod rules above. `$schema` omitted for brevity; the
 * spec only asserts the "要点" (outline) of each input schema (§6.2). */

const selectorJsonSchema = {
  type: "object",
  additionalProperties: false,
  properties: {
    // `minLength` here is the advertised half of the kernel's `SelectorSchema`;
    // `test/tools.test.mjs` compares the two against each other and against the
    // daemon's own rule, and `test/consumer-consistency.test.mjs` compares both
    // against the published `kernel/schemas/evidence-pack.schema.json`, so no
    // side can be tightened or loosened alone.
    role: { type: "string", minLength: 1, maxLength: SELECTOR_MAX_LENGTH },
    title: { type: "string", minLength: 1, maxLength: SELECTOR_MAX_LENGTH },
    identifier: { type: "string", maxLength: SELECTOR_MAX_LENGTH },
  },
  required: ["role"],
} as const;

export const TOOL_SPECS: readonly ToolSpec[] = [
  {
    name: "gp_attach",
    description: "Attach the engine to a running app by bundleId or pid.",
    engineMethod: "attach",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {
        bundleId: { type: "string", maxLength: BUNDLE_ID_MAX_LENGTH },
        pid: { type: "integer", minimum: 1, maximum: PID_INT32_MAX },
        projectId: { type: "string", pattern: "^prj_[0-9A-HJKMNP-TV-Z]{26}$" },
        dimension: dimensionJsonSchema,
      },
      oneOf: [
        { required: ["bundleId"] },
        { required: ["pid"] },
      ],
    },
    validate: zodBridge(AttachArgs),
  },
  {
    name: "gp_observe",
    description:
      "Snapshot the attached app's accessibility tree. " +
      "WARNING: the tree is full element titles and values (sometimes a document's text), and it " +
      "enters this conversation — the same exposure as gp_capture_view's image, with text instead " +
      "of pixels. Anything your model provider logs will retain whatever the app had on screen.",
    engineMethod: "observe",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {
        maxDepth: { type: "integer", minimum: 1, maximum: 10 },
        role: { type: "string", minLength: 1, maxLength: SELECTOR_MAX_LENGTH },
        dimension: dimensionJsonSchema,
      },
    },
    validate: zodBridge(ObserveArgs),
  },
  {
    name: "gp_act",
    description:
      "Perform a UI action on the attached app and confirm it. " +
      "If the daemon reports GP_E_BUSY_INPUT (real user input is contaminating the window), retry later, " +
      "or set degrade: true to proceed immediately with the contamination recorded in evidence " +
      "(attribution becomes weak + contaminated=true) — never silently clean. " +
      "Prefer selector.identifier over selector.title to name the element: a title is not a stable handle " +
      "(a measured case: every act against a title-keyed selector reported actConfirmed while the app's " +
      "handler never ran, because the press resolved to something that was not the button). " +
      "actConfirmed means the accessibility action was accepted — not that the intended element handled it; " +
      "to prove the click itself, read the probe's handler hit or the state change, or assert_element " +
      "against a value that the action is supposed to change.",
    engineMethod: "act",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {
        selector: selectorJsonSchema,
        action: {
          type: "string",
          enum: ["press", "increment", "decrement", "showMenu", "confirm", "cancel", "pick"],
        },
        degrade: { type: "boolean" },
        dimension: dimensionJsonSchema,
      },
      required: ["selector", "action"],
    },
    validate: zodBridge(ActArgs),
  },
  {
    name: "gp_assert_element",
    description: "Assert a property of an element in the attached app.",
    engineMethod: "assert_element",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {
        selector: selectorJsonSchema,
        property: { type: "string", enum: ["title", "value", "role", "enabled", "focused"] },
        expected: { oneOf: [{ type: "string", maxLength: 512 }, { type: "boolean" }] },
      },
      required: ["selector", "property", "expected"],
    },
    validate: zodBridge(AssertElementArgs),
  },
  {
    name: "gp_audit_ui",
    description:
      "Audit the attached app's layout for operability: element geometry plus deterministic rules " +
      "report zero-sized or out-of-window controls (blocking), undersized hit targets, clipped " +
      "elements and frame overlaps (advisory). The verdict distinguishes pass from insufficient: " +
      "unmeasured geometry never counts as a clean result. Read-only — it records no operation.",
    engineMethod: "audit_ui",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {
        maxDepth: { type: "integer", minimum: 1, maximum: 10 },
        minHitTargetPt: { type: "number", minimum: 1, maximum: 400 },
      },
    },
    validate: zodBridge(AuditUiArgs),
  },
  {
    name: "gp_capture_view",
    description:
      "Send the attached app's current window to your model once, as a PNG, for visual review. " +
      "This is the only tool that moves image pixels, and it is a pass-through: the engine encodes " +
      "the capture and writes nothing to disk (the result says persisted: false). Use it for what " +
      "measurements cannot judge — visual taste, layout that reads as wrong, content with no " +
      "accessibility tree. For anything assertable, prefer gp_audit_ui / gp_assert_element: a " +
      "measurement repeats, a visual impression does not. `scale` is a pixel-density factor applied " +
      "to the captured image (window size is reported separately in points as pointSize), and the " +
      "summary states both the requested scale and the appliedScale actually present in the image. " +
      "WARNING: the image enters this conversation, so anything your model provider logs will " +
      "retain whatever was on screen. " +
      "Needs the daemon's Screen Recording grant; oversized windows are refused with a suggested " +
      "scale rather than silently downsampled.",
    engineMethod: "capture_view",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {
        scale: { type: "number", minimum: 0.1, maximum: 1 },
      },
    },
    validate: zodBridge(CaptureViewArgs),
    execute: captureView,
    reachesDaemon: true,
  },
  {
    name: "gp_diagnose",
    description: "Diagnose the most recent (or the given) operation.",
    engineMethod: "diagnose",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {
        operationId: { type: "string", pattern: "^op_[0-9A-HJKMNP-TV-Z]{26}$" },
        dimension: dimensionJsonSchema,
      },
    },
    validate: zodBridge(DiagnoseArgs),
  },
  {
    name: "gp_last_evidence",
    description: "Return the full evidence pack for the most recent (or given) operation.",
    engineMethod: "last_evidence",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {
        operationId: { type: "string", pattern: "^op_[0-9A-HJKMNP-TV-Z]{26}$" },
        dimension: dimensionJsonSchema,
      },
    },
    validate: zodBridge(LastEvidenceArgs),
  },
  {
    name: "gp_snapshot",
    description: "Capture a digest-only baseline of the attached app's AX tree for later restore.",
    engineMethod: "snapshot",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {
        maxDepth: { type: "integer", minimum: 1, maximum: 10 },
      },
    },
    validate: zodBridge(SnapshotArgs),
  },
  {
    name: "gp_restore",
    description: "Restore from a snapshot: replay act steps over the baseline (tier-2 ffwd), or compare the current tree against it when steps are omitted.",
    engineMethod: "restore",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {
        snapshotId: { type: "string", pattern: "^snap_[0-9A-HJKMNP-TV-Z]{26}$" },
        steps: {
          type: "array",
          minItems: 1,
          maxItems: 64,
          items: {
            type: "object",
            additionalProperties: false,
            properties: {
              selector: selectorJsonSchema,
              action: {
                type: "string",
                enum: ["press", "increment", "decrement", "showMenu", "confirm", "cancel", "pick"],
              },
            },
            required: ["selector", "action"],
          },
        },
        mode: { type: "string", enum: [...RESTORE_MODES] },
      },
      required: ["snapshotId"],
    },
    validate: zodBridge(RestoreArgs),
  },
  {
    name: "gp_probe_status",
    description: "List GlassPaneProbe connections and whether the attached app has a live probe — probe presence is what makes T4/T5/T7/T8 verdicts and tier-1 checkpoint restores decidable. `probeListener` says whether this daemon process has a socket that could accept a probe at all: `live`, or `absent` with the reason the launcher declared (`absent (--no-probe)`, `absent (name owned by another listener)`, `absent (no probe listener in this process)`). Read it FIRST: with the surface absent, an empty `probes` list is not \"the app has no probe\" — instrumenting the app would attach it to some other engine's socket, and the evidence that engine records is not the pack this reply answers about. `attachedHasProbe` is that yes/no for the attached app; `probes` holds **live** registrations only (every row `connected: true`), so a probe that dropped is absent from it rather than flagged inside it: read `recentDisconnections` for that history (`pid`, `disconnectReason`, `disconnectedAt`, per-pid `drops`), and `disconnections` is just the total count since start. Each live row can also carry the frame-accounting that makes a zero verdict readable: `stateFramesUnmappedSource` (daemon-side, per pid), and `droppedEvents` / `droppedWrites` / `rejectedKeys` / `droppedInboundFrames` / `droppedInboundLines` as the probe itself reported them — those are **absent when unreported**, which is not the same as zero, and `unmapableStateFrames` is the daemon-side total that survives a disconnect. Two more daemon-side losses are readable here: `ringEvictedEvents` on a live row (that pid's events dropped when its 512-event ring overflowed) and `ringEvictedEventsTotal` for the process — a nonzero one means that window's `hitCount` and `handlers` are a **lower bound**, not a complete measurement, and the archived pack carries the same caveat under `circuitBreaker.reason`. A duration the probe read but this wire cannot carry is the fourth loss with its own reading: `durationOverflowFrames` on a live row counts the `handlerDurationOverflow` frames this daemon ingested for that pid, `durationOverflowCount` on the same row is the probe's own lifetime figure (**absent when the probe never reported one**, which is not a measured zero), and `durationOverflowFramesTotal` is the process-wide count that survives the disconnect. Those frames are lost readings, not protocol violations: they never enter the event ring, so they never raise `hitCount`, and they are counted apart from the daemon's malformed frames — a `hitCount` of 0 beside a nonzero overflow count means the slow call happened and only its duration was unreadable. The same reply is where the T9 degradation watch is readable without performing an action, under `degradation` (absent when this daemon runs without T9 wired): `tier` is `healthy` / `watch` / `degrading`, and `judged` says whether that tier is a measurement at all — `judged: false` with `tier: healthy` means the window was too thin or too short to read, **not** that the app is clean; `basis` spells out which of those it is with the numbers, alongside `samples`/`minimumSamples` and `spanSeconds`/`minimumSpanSeconds`. `longSession` marks the window spanning at least the long-session threshold; it is context for the trend, and it never changes `tier` by itself. `drivers` appears only when something is trending, and `slopes` carries only the channels that produced one (`pingMsPerSec`, `memoryBytesPerSec`, `handlesPerSec`) — a channel missing from `slopes` was never read, which is not a rate of zero.",
    engineMethod: "probe_status",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {},
    },
    validate: zodBridge(ProbeStatusArgs),
  },
  {
    name: "gp_export_evidence",
    description: "Render one operation's evidence pack as a human-readable report (HTML or Markdown) for the developer audit view.",
    engineMethod: "export_evidence",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {
        operationId: { type: "string", pattern: "^op_[0-9A-HJKMNP-TV-Z]{26}$" },
        format: { type: "string", enum: ["html", "markdown"] },
      },
      required: ["operationId"],
    },
    validate: zodBridge(ExportEvidenceArgs),
    execute: exportEvidence,
  },
  {
    name: "gp_recent_reports",
    description: "Aggregate the most recent operations' four-section reports (HTML or Markdown) into one audit view.",
    engineMethod: "recent_reports",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {
        limit: { type: "integer", minimum: 1, maximum: 20 },
        format: { type: "string", enum: ["html", "markdown"] },
      },
    },
    validate: zodBridge(RecentReportsArgs),
    execute: recentReports,
  },
  {
    name: "gp_project_list",
    description:
      "List every project stored in the project registry file: projectId, displayName, createdAt, the "
      + "bundleId or pid that identifies its app, and any configured recipe, calibration or evidence paths. "
      + "It reads the file, so it reports what has been written rather than what the running background "
      + "service has loaded.",
    engineMethod: "project_list",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {},
    },
    validate: zodBridge(ProjectListArgs),
    execute: projectListTool,
  },
  {
    name: "gp_project_set",
    description: "Create or update a GlassPane project. Omit projectId to register a new project; include it to update an existing one. Exactly one of bundleId or pid identifies the app: passing both is refused, and on update omitting both keeps the stored identity. Passing null for bundleId, pid or a path field clears it; omitting a field leaves it as stored.",
    engineMethod: "project_set",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {
        projectId: { type: "string", pattern: "^prj_[0-9A-HJKMNP-TV-Z]{26}$" },
        displayName: { type: "string", minLength: 1, maxLength: MAX_DISPLAY_NAME_LENGTH },
        // `null` clears the field on update, so these mirror
        // ProjectSetArgs' `.nullish()` rather than the old optional-string form.
        // The ceiling is `gp_attach`'s, from the daemon's own bound — the identity a
        // caller can attach with has to be one the registry can store.
        bundleId: { type: ["string", "null"], maxLength: BUNDLE_ID_MAX_LENGTH },
        // Matches ProjectSetArgs.pid, which is bounded to the same Int32 domain
        // the daemon stores (an out-of-range pid made Swift fail to decode the
        // whole registry file, which then got rewritten as an empty table).
        pid: { type: ["integer", "null"], minimum: 1, maximum: PID_INT32_MAX },
        recipeConfigPath: { type: ["string", "null"], maxLength: MAX_FIELD_LENGTH },
        calibrationAssetsPath: { type: ["string", "null"], maxLength: MAX_FIELD_LENGTH },
        evidenceStoragePath: { type: ["string", "null"], maxLength: MAX_FIELD_LENGTH },
      },
      required: ["displayName"],
      // Exactly one of bundleId/pid must identify the app *after* an update is
      // merged with the stored entry, which a schema for one call cannot state
      // over a shared file: `projectId` alone means "keep the stored identity".
      // The authoritative rule runs on the merged entry in project-registry's
      // assertSingleIdentity, whose message names both fields.
      anyOf: [
        { required: ["bundleId"] },
        { required: ["pid"] },
        { required: ["projectId"] },
      ],
    },
    validate: zodBridge(ProjectSetArgs),
    execute: projectSetTool,
  },
  {
    name: "gp_project_get",
    description: "Fetch one GlassPane project by its project ID.",
    engineMethod: "project_get",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      properties: {
        projectId: { type: "string", pattern: "^prj_[0-9A-HJKMNP-TV-Z]{26}$" },
      },
      required: ["projectId"],
    },
    validate: zodBridge(ProjectGetArgs),
    execute: projectGetTool,
  },
];

/**
 * The daemon methods this shell forwards, derived from {@link TOOL_SPECS} rather
 * than written out. This is the list `hello.capabilities` is reconciled against
 * (`engine-client.describeCapabilityDrift`): a hand-copied second truth is the
 * exact drift the reader exists to catch, and the gateway already derives its own
 * forwardable set from `execute === undefined` for the same reason.
 *
 * `execute === undefined` alone under-counts: `gp_capture_view` has its own
 * executor, yet that executor calls `capture_view` on the wire, so the daemon
 * advertises a method the agent *can* reach and the reconciliation would report
 * as unreachable from MCP. `reachesDaemon` marks exactly those executor tools
 * that still forward a real daemon method; `test/shell-2026-defects.test.mjs`
 * cross-checks this set against both the daemon's advertised capability names and
 * the literal `.call("…")` sites so neither a new omission nor a stale pseudo-
 * method survives silently.
 */
export const DAEMON_FORWARDED_METHODS: readonly string[] = TOOL_SPECS
  .filter((spec) => spec.execute === undefined || spec.reachesDaemon === true)
  .map((spec) => spec.engineMethod);

export const TOOL_BY_NAME: ReadonlyMap<string, ToolSpec> = new Map(
  TOOL_SPECS.map((spec) => [spec.name, spec]),
);

/* ------------------------------------------------------------------ *
 * Audit-trail ordering (B-02 follow-up).
 *
 * `index.ts` starts every request at once and serialises only the *write* of
 * each finished frame, so an outstanding `gp_act` cannot stop `ping`,
 * `tools/list` or `gp_probe_status`. That is right for the byte stream and
 * wrong for `EvidenceAuditSession`: its `reset()`/`record()` run *after* the
 * engine `await`, so by themselves they apply in completion order. A client
 * that pipelines `gp_act` and `gp_attach` — which the timeout remedy actively
 * encourages — would then leave whichever interleaving the daemon happened to
 * produce: either the act survives the attach's reset (the new session's trail
 * carries evidence of the app it replaced) or it is wiped (the agent is told
 * "no operations recorded in this session" and re-performs the act on the
 * user's screen). Both are the harm this round already removed for the
 * session-reset semantics; concurrency must not turn it back into a coin flip.
 *
 * Invariant enforced here: **the trail is mutated and read in the order the
 * requests were admitted**, so for any overlap the trail is exactly what a
 * serial run of the same requests would leave. The turn machinery itself lives
 * on the session (`EvidenceAuditSession.claimTrailTurn`, `audit-session.ts`)
 * because request order is a property of one session's trail, not of this
 * module: two sessions in one process must not queue behind each other. What
 * stays here is the policy: which tools need a turn, and where the turns are
 * taken.
 *
 * A turn is claimed when `executeTool` is entered, which `McpServer.handleLine`
 * reaches *synchronously* from the arriving frame — claim order therefore is
 * request order — and it is never *held* across an engine call: every
 * `acquire()` sits directly in front of a `reset()` / `record()` / trail read.
 * Ordering cannot be pushed onto the reply queue instead: a mutation enqueued
 * from after an `await` is enqueued in completion order, which is the defect.
 *
 * Bounded wait: a turn is only outstanding while its `executeTool` promise is,
 * and `engine.call` always settles — on a reply, a transport error, or its
 * per-method deadline — so the worst-case queue delay is the outstanding
 * engine deadline, never a wedge. `test/tools.test.mjs` pins that with a
 * deliberately unanswered act.
 * ------------------------------------------------------------------ */

/** The turn of a tool that never touches the trail: it never waits. */
const INERT_TRAIL_TURN: TrailTurn = {
  acquire: async () => {
    // Nothing to wait for: this call cannot add anything to the trail, so it
    // must not be able to hold up the calls that can.
  },
  release: () => undefined,
};

/**
 * Engine methods whose frame the trail is built from: `attach` resets it (the
 * daemon invalidates its evidence history when the attached app changes), and
 * the rest answer with an `operationId`/`evidenceId` for `record()` to collect.
 */
const TRAIL_SCOPED_ENGINE_METHODS: readonly string[] = [
  "attach",
  "act",
  "assert_element",
  "diagnose",
  "last_evidence",
  "restore",
];

/**
 * Orchestrated tools that touch the trail through their own executor:
 * `gp_export_evidence` records the pack it fetched, and `gp_recent_reports`
 * *reads* the trail — a read queued after an outstanding `gp_act` has to see
 * that act, or it reports an operation the agent then repeats.
 *
 * Deliberately absent: `gp_observe`, `gp_snapshot`, `gp_probe_status`. They do
 * reach `session.record()`, but recording a frame that carries neither
 * `operationId` nor `evidenceId` appends nothing, and none of the three can
 * carry one: an `axTree` node is `{role,title,identifier,children}`
 * (`TreeDigest.AxNode`), `snapshot` answers
 * `{snapshotId,treeDigest,nodeCount,capturedAt,latencyMs}` and `probe_status`
 * `{probes,attachedHasProbe,disconnections,recentDisconnections}`
 * (`EngineCore.probeStatus`). Leaving them out is also what keeps
 * `slowEngineRemedy`'s promise true — `gp_probe_status` is the call an agent is
 * told to make *while an act is outstanding*. Any engine method that starts
 * answering with an operationId must be added above, or its trail write lands
 * in completion order again.
 */
const TRAIL_SCOPED_TOOL_NAMES: readonly string[] = ["gp_export_evidence", "gp_recent_reports"];

/** Does this tool read or write `EvidenceAuditSession`? */
export function trailScopedTool(spec: ToolSpec): boolean {
  return (
    TRAIL_SCOPED_TOOL_NAMES.includes(spec.name)
    || TRAIL_SCOPED_ENGINE_METHODS.includes(spec.engineMethod)
  );
}

/**
 * The attach result's app identity, keyed by **every** stored property of the
 * daemon's `AttachedApp` (`pid`, `bundleId`, `appName`) — that struct's
 * `Equatable` conformance is precisely what decides whether `EngineCore.attach`
 * clears the daemon's evidence history, so a key that left a field out would
 * keep this trail across a change the daemon did clear, and the next app would
 * read the previous app's operations as its own.
 *
 * Null means the reply did not identify the app (no `pid` or no `appName`):
 * unknown is treated as *changed*, because an identity that cannot be compared
 * cannot be shown to be the same one. `test/attach-identity.test.mjs` reads the
 * Swift struct and fails if the key ever covers fewer fields than it stores.
 */
export function attachIdentityOf(result: unknown): string | null {
  if (typeof result !== "object" || result === null) {
    return null;
  }
  const record = result as Record<string, unknown>;
  const pid = typeof record.pid === "number" ? String(record.pid) : null;
  const appName = typeof record.appName === "string" ? record.appName : null;
  if (pid === null || appName === null) {
    return null;
  }
  // `nil` bundleId is a value of its own here: Swift compares the optional, so
  // "no bundle id" attached twice is the same app, not a change.
  const bundleId = typeof record.bundleId === "string" ? record.bundleId : "<no-bundle-id>";
  return `${pid}|${bundleId}|${appName}`;
}

/**
 * One advertised numeric bound, read out of a tool's own JSON Schema.
 *
 * `maximum`/`minimum` are what `tools/list` publishes, so they are also what an
 * agent can act on: advice built from anything else can tell it to use a value
 * this shell would then reject.
 */
interface NarrowingKnob {
  name: string;
  /**
   * `target` is not a knob this layer may offer: see
   * {@link TARGET_SELECTING_KNOBS}. The others decide how much a reply carries.
   *
   * `steps` is `gp_restore`'s replay list: the daemon performs one act per entry
   * (`Dispatcher.handleRestore` → `ParamValidation.optSteps`), so the entry count decides
   * both how much the answer carries and how long this shell waits for it
   * (`engine-client.ts`'s `engineDeadlineMs`: base + one `act` deadline per step).
   */
  kind: "scale" | "depth" | "selector" | "limit" | "steps" | "target";
  minimum?: number;
  maximum?: number;
  /** The value the request carried, when it carried one. */
  sent?: number;
  /** For `target`: what the parameter picks, and what a different value would do. */
  picks?: string;
  substitute?: string;
}

/**
 * Which of a tool's advertised parameters pick **the thing the operation acts
 * on**, per tool and per parameter name rather than per name alone.
 *
 * `maxDepth`, `scale` and `limit` decide how much the daemon has to write back;
 * `selector` decides *which element* an operation is about. For the two tools
 * below those are opposite properties, and offering the second as a "narrowing
 * knob" told an agent that had just been refused (a timeout, or a reply that did
 * not fit one frame) to "re-send with a more specific selector (aim at one
 * element)" — and the request it then sent was a **different operation**:
 *  - `gp_assert_element` writes the trail (`TRAIL_SCOPED_ENGINE_METHODS`), so the
 *    verdict about the substitute element is filed as the answer to the claim the
 *    agent first made, and `gp_recent_reports`/`gp_diagnose` render that
 *    substitute as if the original claim had been checked;
 *  - `gp_act` changes the user's screen, so "a more specific selector" is an
 *    instruction to press a control nobody agreed to press.
 *
 * Neither reply gets cheaper or faster by changing the value, so there is nothing
 * here to advise. Where such a parameter is the only one a tool has, the advice
 * points at waiting and *reading* instead, and says plainly that aiming at
 * another element would be another claim, not a smaller one. `gp_observe`'s
 * `role` stays an ordinary knob: it filters a tree this tool only reads, and no
 * element is acted on.
 *
 * MUTATION THIS PINS (finding 中-1): deleting either entry — every
 * `test/tools.test.mjs` case in the "a selector is not a narrowing knob" block
 * reddens, because the advice starts offering `selector` again.
 */
const TARGET_SELECTING_KNOBS: Readonly<Record<string, { param: string; picks: string; substitute: string }>> = {
  gp_act: {
    param: "selector",
    picks: "which control the action is performed on",
    substitute: "a different control takes the press, and the user's screen changes in a way no one asked for",
  },
  gp_assert_element: {
    param: "selector",
    picks: "which element the claim is about",
    substitute: "the answer then describes a different element, while this session's trail still files it as the verdict on the claim you first made",
  },
};

/** The target descriptor when this tool's parameter picks what is acted on. */
function targetSelectingKnob(specName: string, paramName: string): { picks: string; substitute: string } | null {
  // `hasOwnProperty` rather than a bare lookup: a tool parameter named
  // `constructor` must not inherit a descriptor off `Object.prototype`.
  if (!Object.prototype.hasOwnProperty.call(TARGET_SELECTING_KNOBS, specName)) {
    return null;
  }
  const entry = TARGET_SELECTING_KNOBS[specName];
  return entry !== undefined && entry.param === paramName
    ? { picks: entry.picks, substitute: entry.substitute }
    : null;
}

function narrowingKnobsFor(spec: ToolSpec, params: Record<string, unknown>): NarrowingKnob[] {
  const properties = (spec.inputSchema as { properties?: Record<string, unknown> }).properties ?? {};
  const knobs: NarrowingKnob[] = [];
  for (const [name, raw] of Object.entries(properties)) {
    const schema = raw as {
      type?: string;
      minimum?: number;
      maximum?: number;
      minItems?: number;
      maxItems?: number;
    };
    const sentValue = params[name];
    const sent = typeof sentValue === "number" ? sentValue : undefined;
    // Which knob shrinks *what* is a property of the tool, so the mapping is
    // spelled per name rather than guessed from types: `limit` and `maxDepth`
    // are both integers and shrink very different things — and the same name is
    // not the same thing in two tools, which is what `targetSelectingKnob`
    // settles for `selector`.
    if (name === "maxDepth") {
      knobs.push({ name, kind: "depth", minimum: schema.minimum, maximum: schema.maximum, sent });
    } else if (name === "scale") {
      knobs.push({ name, kind: "scale", minimum: schema.minimum, maximum: schema.maximum, sent });
    } else if (name === "limit") {
      knobs.push({ name, kind: "limit", minimum: schema.minimum, maximum: schema.maximum, sent });
    } else if (name === "steps") {
      // An array, so the count that decides the reply's size is `minItems`/`maxItems`
      // rather than `minimum`/`maximum`, and the value the request carried is its length.
      // Both bounds are the ones `tools/list` publishes, and the daemon enforces the same
      // pair (`ParamValidation.stepsLower` / `stepsUpper`).
      knobs.push({
        name,
        kind: "steps",
        minimum: schema.minItems,
        maximum: schema.maxItems,
        sent: Array.isArray(sentValue) ? sentValue.length : undefined,
      });
    } else if (name === "selector" || name === "role" || name === "title") {
      const target = targetSelectingKnob(spec.name, name);
      knobs.push(target === null
        ? { name, kind: "selector", sent: undefined }
        : { name, kind: "target", sent: undefined, picks: target.picks, substitute: target.substitute });
    }
  }
  return knobs;
}

/** The knobs that make a reply smaller — everything except the operand itself. */
function replyShrinkingKnobs(knobs: NarrowingKnob[]): NarrowingKnob[] {
  return knobs.filter((knob) => knob.kind !== "target");
}

/** The knobs that name what the operation acts on, and so may not be offered. */
function targetKnobs(knobs: NarrowingKnob[]): NarrowingKnob[] {
  return knobs.filter((knob) => knob.kind === "target");
}

/**
 * Why a target parameter is not a narrowing knob, in one clause.
 *
 * It has to be said rather than omitted: an advice that stays silent about the
 * only parameter the tool really does expose reads to the agent as "the shell
 * looked and found nothing", and the move it then invents is the one this
 * sentence exists to forbid.
 */
function describeTargetKnob(knob: NarrowingKnob): string {
  return `'${knob.name}' names ${knob.picks ?? "which element this operation is about"}, so changing it is not a smaller or cheaper request — it is a different operation, and ${knob.substitute ?? "the answer then describes something else"}`;
}


/**
 * Is this knob already at the floor the tool's own schema advertises?
 *
 * The floor is not a matter of phrasing: zod answers `maxDepth: 0` with
 * `min(1)` and GP_E_BAD_PARAMS, so "retry with a smaller maxDepth" on a request
 * that already carried `1` is an instruction this shell rejects on receipt. R8d-
 * 高2 noticed that for `scale` alone; `depth` and `limit` carry a `minimum` in
 * the schema exactly the same way, so they come through here too.
 */
function atAdvertisedFloor(knob: NarrowingKnob): boolean {
  return knob.minimum !== undefined
    && knob.sent !== undefined
    && knob.sent <= knob.minimum;
}

/** What this knob controls, for the sentence that says it cannot go lower. */
function knobSubject(kind: NarrowingKnob["kind"]): string {
  switch (kind) {
    case "depth":
      return "the tree it reads";
    case "limit":
      return "the number of entries it collects";
    case "scale":
      return "the image";
    case "steps":
      return "the replay it performs";
    case "selector":
      return "the reply";
    case "target":
      // Never reached by `atAdvertisedFloor` (a target parameter carries no
      // numeric bound), present so adding a bound to one cannot slip past this
      // switch unnoticed.
      return "the element the operation is about";
  }
}

function describeKnob(knob: NarrowingKnob): string {
  const bounds = knob.minimum !== undefined && knob.maximum !== undefined
    ? ` (this tool advertises ${knob.minimum}…${knob.maximum})`
    : knob.maximum !== undefined
      ? ` (this tool advertises at most ${knob.maximum})`
      : knob.minimum !== undefined
        ? ` (this tool advertises at least ${knob.minimum})`
        : "";
  if (atAdvertisedFloor(knob)) {
    // At the floor there is nothing left to lower, and telling an agent to lower
    // it is a command this shell would then reject: say which part of the reply
    // is therefore already minimal, in this tool's own parameter name.
    return `${knob.name} is already at this tool's floor (${knob.minimum}), so ${knobSubject(knob.kind)} cannot be made smaller that way here`;
  }
  switch (knob.kind) {
    case "depth":
      return `a smaller maxDepth${bounds}`;
    case "limit":
      return `a smaller limit${bounds}`;
    case "selector":
      // Named by the parameter this tool really publishes: `gp_observe` has
      // `role`, not `selector`, and telling it to tighten a field it does not
      // accept is the same mistake this function exists to stop making.
      return knob.name === "selector"
        ? "a more specific selector (aim at one element)"
        : `a tighter ${knob.name} filter`;
    case "scale":
      return `a smaller scale${bounds}${knob.sent !== undefined ? `, currently ${knob.sent}` : ""}`;
    case "steps":
      // The honest shape of "smaller" here: one fewer entry is one fewer action replayed,
      // so the sentence says which it is rather than letting `shorter` read as free.
      return `a shorter steps array${bounds}${knob.sent !== undefined ? `, currently ${knob.sent} ${knob.sent === 1 ? "step" : "steps"}` : ""}`;
    case "target":
      // Callers take target-shaped knobs out of any list they render with this
      // function; the clause is what they say instead.
      return describeTargetKnob(knob);
  }
}

/**
 * The advice for a reply that did not fit the frame.
 *
 * R8d-高2 replaces the previous version of this function, which read the *params
 * the request happened to carry*: `gp_observe` with no explicit `maxDepth` got
 * "this request carries no narrowing parameter this shell can name", which is
 * false — the tool advertises `maxDepth` 1…10 and the daemon applies its own
 * default — and `capture_view`'s `scale` branch could never be reached at all,
 * because the PNG budget is already below the frame cap (a fact now pinned by
 * `test/consumer-consistency.test.mjs`). The authority for "what can this caller
 * shrink" is the schema it was shown, so that is what this reads; the sent value
 * is used only to notice a knob that is already at its floor.
 *
 * `test/tools.test.mjs` checks the three properties that make this worth
 * having: every parameter it names exists in that tool's own advertised schema,
 * no knob at its floor is ever described as shrinkable, and the floor rule is
 * applied to every kind that advertises a `minimum` rather than to `scale` only.
 */
export function oversizedReplyAdvice(spec: ToolSpec, params: Record<string, unknown>): string {
  const knobs = narrowingKnobsFor(spec, params);
  const atFloor = knobs.filter(atAdvertisedFloor);
  const target = targetKnobs(knobs);
  const shrinkable = replyShrinkingKnobs(knobs).filter((knob) => !atAdvertisedFloor(knob));
  const head = `the reply was too large for one frame (${MAX_FRAME_BYTES}-byte limit); `;
  // A knob the request already holds at its floor, and a knob that is not a knob
  // at all because it names what the operation targets, are stated together: both
  // are things the agent might otherwise "fix" by changing. Without the second
  // one an advice that offers nothing reads as "the shell looked and found no
  // parameter", and the move the agent then invents is the re-aiming this function
  // exists to refuse. R8d-高2 kept the floor half; finding 中-1 adds the target half.
  const refused = [...atFloor.map(describeKnob), ...target.map(describeTargetKnob)];
  const floorNote = refused.length === 0 ? "" : `${refused.join("; ")}; `;
  if (shrinkable.length === 0) {
    return knobs.length > 0
      ? head + floorNote
        + "nothing left to narrow on this request: "
        + (target.length > 0
          // The request is already about one element; saying "ask a smaller
          // question" to it would be nonsense, and the only real alternative is
          // reading first and then deciding — out loud — what to ask.
          ? "this request already carries one element and one region, so read the tree with gp_observe and, if the element you meant is another one, make that its own claim rather than treating this answer as a size problem"
          : "ask a smaller question (one element, one region) rather than retrying it unchanged")
        + "; the connection is intact and the daemon keeps answering other requests"
      : head + "this tool advertises no parameter that shrinks a reply, so do not retry it unchanged — ask a "
        + "smaller question (one element, one region) instead; the connection is intact and the daemon keeps "
        + "answering other requests";
  }
  return head + floorNote + `retry with ${shrinkable.map(describeKnob).join(" and ")}; `
    + "the reply body has to fit one frame, and a retried identical request will be dropped identically; "
    + "the connection is intact and the daemon keeps answering other requests";
}


/**
 * The harm each non-replayable request does, keyed by the engine method that
 * carries it — the *sentence* only. Whether a method is non-replayable at all is
 * the transport's decision (`isReplayUnsafeMethod`, exported from
 * `engine-client.ts`), because that is where the same question is already asked
 * when a caller's wait is capped: a GP_E_PAYLOAD_TOO_LARGE reply proves the request
 * reached the daemon and was answered — only the answer was dropped for size — so
 * telling the caller to send one of these again is an instruction to perform the
 * change a second time, which is the exact harm B-02's ceiling exists to remove.
 * A method missing from this map still gets the no-retry advice with the generic
 * harm clause, never the "retry narrower" advice: the fallback errs toward not
 * acting. `test/tools.test.mjs` compares the transport's verdict against the advice
 * for every tool in both directions.
 */
const REPLAY_UNSAFE_PAYLOAD_HARMS: Readonly<Record<string, string>> = {
  act: "it changes the user's screen",
  restore: "it replays recorded steps onto the user's screen, one after another",
  attach: "it re-points the daemon at another app, and a changed attach discards the evidence history a request that has not answered yet is being recorded in",
};

/**
 * The advice for a replay-unsafe tool whose reply did not fit the frame.
 *
 * `oversizedReplyAdvice` answers "how do I make the next reply smaller", which is
 * the right question for a read and the wrong one here. This surface does have
 * routes for finding out what happened without acting again: the trail
 * (`gp_recent_reports`, `gp_last_evidence`) records the operations this session
 * admitted, and `gp_observe` / `gp_assert_element` / `gp_probe_status` read the
 * daemon's state on the same connection.
 */
export function replayUnsafePayloadAdvice(
  spec: ToolSpec,
  method: string,
  params: Record<string, unknown>,
): string {
  const knobs = narrowingKnobsFor(spec, params);
  const shrinkable = replyShrinkingKnobs(knobs).filter((knob) => !atAdvertisedFloor(knob));
  const atFloor = knobs.filter(atAdvertisedFloor);
  const target = targetKnobs(knobs);
  const head = `the reply was too large for one frame (${MAX_FRAME_BYTES}-byte limit); `;
  const harm = REPLAY_UNSAFE_PAYLOAD_HARMS[method] ?? "it changes daemon state";
  // What the caller may change if the reading says nothing took effect. A tool
  // whose only parameter is the operand it acts on has nothing here: "narrow the
  // selector" would be a *second* change on the user's screen, aimed at a control
  // nobody chose, which is the same harm this function already forbids one clause
  // earlier. Finding 中-1; `test/tools.test.mjs` reddens if `selector` comes back
  // into this sentence for `gp_act`.
  const narrower = shrinkable.length > 0
    ? `with ${shrinkable.map(describeKnob).join(" and ")}`
    : target.length > 0
      ? `exactly as it stands, with the same ${target.map((knob) => knob.name).join(" and ")} (${target.map(describeTargetKnob).join("; ")})`
      // A knob the tool does publish, spent: `gp_restore {steps: [one step]}` advertises a
      // real lever and already holds it at `minItems`, so the sentence says which it is
      // instead of claiming the tool offers nothing — the same floor rule
      // `oversizedReplyAdvice` applies to `maxDepth` and `limit`, and for the same reason:
      // "narrow it" here is a command this shell would answer with GP_E_BAD_PARAMS.
      : atFloor.length > 0
        ? `only after narrowing it (${atFloor.map(describeKnob).join("; ")})`
        : "only after narrowing it (this tool advertises no parameter that shrinks a reply, so ask a smaller question: one element, one region)";
  return head
    + `do not re-issue this request. '${spec.name}' already reached the daemon and was answered — only the answer was dropped for exceeding one frame — and ${harm}, `
    + `so sending it again performs the change a second time rather than recovering the first. Read what happened instead: gp_recent_reports lists the operations this session `
    + `recorded and gp_last_evidence {operationId} returns one of them in full, and gp_observe / gp_assert_element read the app the daemon is attached to now without `
    + `performing anything (gp_probe_status answers on the same connection and names the apps with a live probe with their pids). `
    + `The connection is intact and the daemon keeps answering other requests; if that reading shows this request never took effect, it can be sent again ${narrower}, `
    + `and a retried identical request will be dropped identically.`;
}


/**
 * The advice for a reply that overflowed on a method whose *re-send* writes daemon state
 * — `gp_snapshot` today ({@link STATE_CHANGING_ON_RETRY_METHOD_NAMES}), which is neither a
 * replay-unsafe press nor a free re-read.
 *
 * Why this is a third arm rather than a call to `oversizedReplyAdvice` (2026-10-24 review,
 * B4): that function answers "how do I make the next reply smaller", and its answer is a
 * command to send the request again. For `snapshot` the timeout path already refuses that
 * — `toolAuthorsTimeoutAdvice` asks `isNarrowableByRetryMethod`, whose list is the
 * transport's no-replay set unioned with the ring-writing methods, because a second
 * accepted snapshot appends to the daemon's bounded ring (`EngineCore.swift`'s
 * `storeSnapshot`, trimmed oldest-first at `snapshotHistoryLimit`) and can evict the
 * baseline an earlier one returned, the id `gp_restore` needs later. The overflow path
 * asked only `isReplayUnsafeMethod`, so the same method got "retry with a smaller maxDepth"
 * from one answer and "do not re-send" from the other. Both faces are the same fact about
 * the same request, so both now consult the same predicate.
 *
 * The knob is still named, because it is the truth about what would shrink a reply; what
 * it is *not* is an instruction this frame may give.
 */
/**
 * Why a second copy of a state-writing read is not a cheaper re-read — the sentence both
 * surfaces say, so that "the same fact on both faces" is one sentence and not two.
 */
export const RING_WRITE_REASON = "it is not a cheaper re-read of the first: it appends another entry to the "
  + "daemon's bounded snapshot ring, and one more entry can evict the baseline an earlier snapshot returned — "
  + "the one a later restore needs";

export function ringWritingPayloadAdvice(
  spec: ToolSpec,
  method: string,
  params: Record<string, unknown>,
): string {
  return `the reply was too large for one frame (${MAX_FRAME_BYTES}-byte limit); `
    + `'${spec.name}' reached the daemon and was answered, and only its reply was dropped — which means the `
    + `baseline it captured is already stored. Do NOT send a second '${method}' to recover that reply: `
    + `${RING_WRITE_REASON}. ${narrowingKnobPhrase(spec, params)}, and using it is the second send this answer `
    + "refuses; the stored ids are only ever where a caller already has them, in the snapshot replies of its own "
    + "earlier calls, and no route here enumerates the ring. Read those instead, and if a fresh baseline is "
    + "genuinely needed, decide that as a new action rather than as error recovery; the connection is intact and "
    + "the daemon keeps answering other requests";
}

/**
 * What this tool advertises that would make one reply smaller, stated as a fact and never
 * as an order.
 *
 * Split out because both overflow arms need it — the MCP face ({@link
 * ringWritingPayloadAdvice}) and the HTTP gateway's curl-worded twin, which may not name a
 * `gp_*` tool — and a knob sentence typed twice is the drift this file keeps refusing.
 */
export function narrowingKnobPhrase(spec: ToolSpec, params: Record<string, unknown>): string {
  const knobs = narrowingKnobsFor(spec, params);
  const shrinkable = replyShrinkingKnobs(knobs).filter((knob) => !atAdvertisedFloor(knob));
  const atFloor = knobs.filter(atAdvertisedFloor);
  if (shrinkable.length > 0) {
    return `the parameter that would make such a reply smaller is ${shrinkable.map(describeKnob).join(" and ")}`;
  }
  if (atFloor.length > 0) {
    return `the only parameter of that kind this tool advertises is already spent (${atFloor.map(describeKnob).join("; ")})`;
  }
  return "this tool advertises no parameter that shrinks a reply";
}

/**
 * The one place the too-large-reply advice is chosen, from the transport's own predicates.
 *
 * Both doorways call this — `engineWithPayloadAdvice` here and `engineRemedy` in
 * `http-gateway.ts` (whose wording is that surface's, but whose *branch condition* is
 * derived from the same three predicates) — because the split below is the finding this
 * function exists to keep: three methods, three different next moves, and a face that
 * picks by a single `isReplayUnsafeMethod` test collapses the ring-writing one into the
 * narrowing advice and orders a re-send the timeout answer forbids.
 */
export function payloadOverflowAdvice(
  spec: ToolSpec,
  method: string,
  params: Record<string, unknown>,
): string {
  if (isReplayUnsafeMethod(method)) {
    return replayUnsafePayloadAdvice(spec, method, params);
  }
  if (isNarrowableByRetryMethod(method)) {
    return oversizedReplyAdvice(spec, params);
  }
  return ringWritingPayloadAdvice(spec, method, params);
}

/**
 * Which of the three overflow arms a method gets, without the sentence.
 *
 * Exported for {@link payloadOverflowAdvice}'s other caller: the HTTP gateway composes the
 * same decision in its own nouns (a curl reader has no `gp_*` tool to call and no trail to
 * read), and a *second copy of the branch condition* there is exactly how the two faces
 * came to disagree about `snapshot` in the first place. The arm names are this file's, so a
 * method moving between the transport's lists moves both surfaces with it.
 */
export function payloadOverflowArm(method: string): "replay-unsafe" | "narrowable" | "ring-writing" {
  if (isReplayUnsafeMethod(method)) return "replay-unsafe";
  return isNarrowableByRetryMethod(method) ? "narrowable" : "ring-writing";
}

/**
 * The advice for a request that was never answered inside the caller's wait.
 *
 * R9-中3 moved this here on purpose. A deadline overrun is the one engine error
 * whose *cause* the transport knows ("still working on the request in front of
 * yours") and whose *cure* it cannot know: which parameter would have made this
 * answer cheaper is a property of the tool, and the only authority for that is
 * the schema the tool published to `tools/list`. The transport therefore states
 * the fact and the wait; the narrowing clause below is composed from the same
 * advertised bounds `oversizedReplyAdvice` reads, so it is floor-aware for time
 * exactly as it is for size — `gp_observe {maxDepth: 1}` is told that its depth
 * is already at the tool's floor, never told to lower a value this shell would
 * then reject with `GP_E_BAD_PARAMS`.
 *
 * What the transport owns is imported rather than re-worded — the four probe
 * outcomes ({@link livenessProbeDecision}), the one outcome that authorises a
 * restart, and the bounded late-reply window ({@link lateReplyRoute}) — because a
 * rewritten remedy that silently dropped "a busy daemon is not a dead daemon"
 * would send the agent to `--restore-launchd` over an act in flight, which is the
 * exact harm R8-高1 removed.
 */
export function slowReplyAdvice(
  spec: ToolSpec,
  params: Record<string, unknown>,
): string {
  const knobs = narrowingKnobsFor(spec, params);
  const atFloor = knobs.filter(atAdvertisedFloor);
  const target = targetKnobs(knobs);
  const shrinkable = replyShrinkingKnobs(knobs).filter((knob) => !atAdvertisedFloor(knob));
  const floorNote = atFloor.length === 0 ? "" : ` ${atFloor.map(describeKnob).join("; ")}.`;
  const narrowed = shrinkable.length > 0
    ? `once it is answered, re-send '${spec.name}' with ${shrinkable.map(describeKnob).join(" and ")} `
      + `— these are the parameters this tool itself advertises as deciding how much work one `
      + `answer carries${floorNote}`
    : target.length > 0
      // An assertion already carries one element and one property, and its
      // `selector` is what makes it *that* assertion. There is no knob left to
      // turn, and the one thing an agent could still change is the one thing
      // whose change would silently re-file a different claim under the first
      // one, so the route here is waiting and reading. Finding 中-1.
      ? `there is nothing left to narrow on this request, and no parameter of '${spec.name}' can stand in `
        + `for one: ${target.map(describeTargetKnob).join("; ")}. Wait for the outstanding reply — it is `
        + "attributed and recorded in this session's trail when it lands — and read the app rather than "
        + "re-aiming this claim: gp_observe lists what is on screen, and gp_probe_status names the apps "
        + "with a live probe"
      : `there is nothing left to narrow on this request:${floorNote} ask a smaller question `
        + "(one element, one region) rather than re-sending the same one and waiting out the "
        + "same deadline on it";
  const probeGuide = LIVENESS_PROBE_OUTCOMES
    .map((outcome) => `${outcome} — ${livenessProbeDecision(outcome)}`)
    .join("; ");
  return "the daemon serves one request at a time and is still working on this one, so this answer "
    + "describes a busy daemon, not a dead one: wait for it, and do not put a second copy of the same "
    + `request on the wire while the first is outstanding — it queues behind the work that is already late. ${narrowed}. `
    + "If your client can send a second request while this one is still outstanding, confirm the daemon is "
    + "alive with gp_probe_status (this shell does not queue one MCP request behind another) and read its "
    + `answer as: ${probeGuide}. A restart is authorised only by ${livenessProbeDecision("unreachable")}. `
    + `Nothing is discarded by this shell having answered early: ${lateReplyRoute("mcp")}`;
}

/**
 * Methods whose *retry* is not the answer to a slow reply, whatever knobs the tool
 * advertises: the transport's own no-replay set plus {@link
 * STATE_CHANGING_ON_RETRY_METHOD_NAMES}.
 *
 * Two different questions, one list on each side, and this is where they are
 * unioned: `act`/`restore`/`attach` are refused because the operation itself may
 * still take effect, and `snapshot` is refused because a fresh request writes into
 * the daemon's bounded snapshot ring. Membership comes from the transports'
 * exports rather than a third copy of the names, which is what finding 中-2 asks
 * for: the tool layer's rewrite used to keep only the replay-unsafe half and so
 * put "re-send with a smaller maxDepth" back on the one read whose re-issue
 * destroys the baseline `gp_restore` later needs.
 */
const NOT_NARROWABLE_BY_RETRY: ReadonlySet<string> = new Set([
  ...REPLAY_UNSAFE_METHOD_NAMES,
  ...STATE_CHANGING_ON_RETRY_METHOD_NAMES,
]);

/** May the tool layer answer a timeout on `method` by telling the caller to re-send narrower? */
export function isNarrowableByRetryMethod(method: string): boolean {
  return !NOT_NARROWABLE_BY_RETRY.has(method);
}

/**
 * Does the tool layer have more to say about a timeout on `method` than the
 * transport does?
 *
 * Only where the tool actually advertises a knob: a request that carries one is
 * the request whose cost the caller can still change, and the transport cannot
 * see the tool's schema. Everywhere else the transport's own sentence stands —
 * including `gp_probe_status`, whose remedy the transport writes specially because
 * a probe that went unanswered must not be told to send a probe (and must not
 * name a restart at all). And a method whose re-issue changes daemon state is not
 * narrowed by re-sending it at all ({@link NOT_NARROWABLE_BY_RETRY}): its answer
 * is the transport's, which orders no re-send.
 */
export function toolAuthorsTimeoutAdvice(
  spec: ToolSpec,
  method: string,
  params: Record<string, unknown>,
): boolean {
  return isNarrowableByRetryMethod(method) && narrowingKnobsFor(spec, params).length > 0;
}


/** Read the trail once this call's turn comes up, i.e. in request order. */
/**
 * One trail entry as a report holds it: the id, and *how the trail says it got
 * there*. The two are read in the same turn because they are one record —
 * `audit-session.ts` writes an id and its provenance together and deletes them
 * together — and reading the id in one turn and the provenance in a later one
 * would let a re-attach between the two answer "no provenance" for an id the
 * report has already committed to listing.
 */
interface TrailEntryView {
  id: string;
  provenance: TrailProvenance | null;
}

async function readTrail(
  session: EvidenceAuditSession,
  turn: TrailTurn,
  limit: number,
): Promise<TrailEntryView[]> {
  await turn.acquire();
  try {
    return session.recentIds(limit).map((id) => ({ id, provenance: session.provenanceOf(id) }));
  } finally {
    turn.release();
  }
}

/**
 * The remedy for a fault raised by *this shell*, on a call to `engineMethod`.
 *
 * This replaced "see the MCP server logs and retry" at all three internal-fault
 * sites, and both halves of that sentence were wrong (review 2026-10-09 finding
 * 8). "See the MCP server logs" is not something the caller can do: this process's
 * stderr is held by whoever started the server, and a fault raised here is in no
 * daemon log either, so the instruction sent the agent to look at a file that
 * cannot contain the answer. And "retry" is an order to put a second copy of the
 * request on the wire for methods whose re-issue this shell already refuses to
 * endorse — `act`/`restore`/`attach` may still be performing their change on the
 * user's screen, and a shell-side fault says nothing about whether the first copy
 * went out. The classification is read from the transport's own lists
 * ({@link isReplayUnsafeMethod}, {@link isNarrowableByRetryMethod}) rather than a
 * third copy of the names, which is what keeps this answer from drifting back into
 * "just retry the click".
 */
/**
 * The wire-safe account of a throw **inside this shell**, and the local half of it.
 *
 * Same rule the HTTP gateway already states for itself (`wireCause` in
 * `src/http-gateway.ts`): the description of an internal failure names files, symbols and
 * sometimes the very path that made it fail, and none of that is evidence the reader asked
 * for — so it goes to this process's stderr, and the frame keeps the failure *type*. Four
 * `GP_E_INTERNAL` arms in this file used to interpolate `String(error)` straight into the
 * tool result the agent reads, which is the same byte the gateway withholds: face A
 * hardened, face B publishing. One body now, both surfaces, so a fifth arm cannot be
 * written in the old shape without the scan in
 * `test/daily-20261031-internal-fault-wire-safe.test.mjs` naming it.
 *
 * @param where   what was being attempted, e.g. `an engine call inside gp_last_evidence`
 * @param surface which connection the frame is going out on (words the reader may quote)
 */
export function internalFaultAccount(
  where: string,
  error: unknown,
  surface: string = "tool",
): { wire: string; detail: string } {
  const type = error instanceof Error ? (error.constructor?.name ?? "Error") : typeof error;
  return {
    wire: `internal shell error (failure type ${type}; the message is on this process's stderr, not on this frame)`,
    detail: `[glasspane-mcp] ${where}: internal ${type} — ${String(error)} `
      + `(withheld from the ${surface} frame: a description of an internal failure names files and `
      + "symbols this frame does not publish; the line above is the one to hand over)",
  };
}

/** Write {@link internalFaultAccount}'s detail half to stderr; a stderr that cannot take a
 *  log line leaves nowhere to report, and the answer must still go out (same allowance
 *  `stdio-session.ts`'s logger makes). */
export function reportInternalFault(where: string, error: unknown, surface: string = "tool"): {
  wire: string;
} {
  const account = internalFaultAccount(where, error, surface);
  try {
    process.stderr.write(`${account.detail}\n`);
  } catch {
    // Swallowed on purpose: the frame is the product here, not the log.
  }
  return { wire: account.wire };
}

export function shellFaultRemedy(engineMethod: string): string {
  const readRoute = "read what happened instead of performing it again: gp_recent_reports lists the operations "
    + "this session recorded, gp_last_evidence {operationId} returns one in full, and gp_probe_status reads the "
    + "daemon's own self-report on this same connection — all three are requests this shell does not treat as "
    + "unsafe to repeat";
  const reportRoute = "this fault was raised inside the MCP shell, so it is in no daemon log: this process's stderr "
    + "belongs to whoever started this server, and that line is the only text naming the failure, so hand it to "
    + "them verbatim. A daemon restart is not authorised by an answer the daemon never made";
  if (isReplayUnsafeMethod(engineMethod)) {
    return `this is a defect in this shell, not an answer from the engine, so it measures nothing about whether `
      + `'${engineMethod}' reached the daemon or the user's screen. Do NOT re-issue ${engineMethod}: a re-issue `
      + "can perform the same action a second time on the user's screen (and for attach, re-point the daemon and "
      + "discard the trail an outstanding request is being recorded in), and this failure does not establish that "
      + `the first copy did nothing. ${readRoute}. ${reportRoute}`;
  }
  if (!isNarrowableByRetryMethod(engineMethod)) {
    // `snapshot`: repeating it is not a side-effect-free read, it is a new entry in
    // the daemon's bounded ring, which can evict the baseline the caller's *own*
    // earlier snapshot returned and that `gp_restore` needs later.
    //
    // This arm used to end "…gp_snapshot lists stored ids, and …", which is not a
    // thing gp_snapshot does: its own spec says "Capture a digest-only baseline of
    // the attached app's AX tree for later restore", the daemon's `snapshot`
    // handler appends to the ring (`EngineCore.swift`'s storeSnapshot, which trims
    // oldest-first past `snapshotHistoryLimit`), and no method in the daemon's
    // table nor any tool spec here enumerates stored ids. An agent that followed
    // that advice created a new snapshot — evicting the very baseline the sentence
    // was protecting. The ids are only ever where the caller already has them: in
    // the replies this caller's own earlier `gp_snapshot` calls returned.
    return `this is a defect in this shell, not an answer from the engine. '${engineMethod}' is a method whose `
      + "re-issue writes daemon state — a fresh request appends to the bounded snapshot ring and can evict a "
      + "baseline this caller already received — so treat it as a question to read around rather than one to send "
      + "again: the stored snapshot ids come from the gp_snapshot replies already in this caller's own transcript, "
      + "no route here enumerates the daemon's ring, so re-read your own earlier result rather than asking for a "
      + `new one. ${readRoute}. ${reportRoute}`;
  }
  return `this is a defect in this shell, not an answer from the engine. '${engineMethod}' is not one of the `
    + "methods this shell classifies as unsafe to repeat (the no-replay set is act/restore/attach, plus snapshot, "
    + `whose re-issue writes daemon state), so sending this tool again is a real option rather than a side effect: `
    + `do that once. If the fault repeats, ${readRoute}. ${reportRoute}`;
}

/* ------------------------------------------------------------------ *
 * Tools/call execution (spec §6.2): pre-validate -> forward -> map error.
 * ------------------------------------------------------------------ */

/**
 * Execute a tool against the engine client. Validates arguments against
 * the tool's zod schema (isError + GP_E_BAD_PARAMS on failure), then either
 * runs the tool's own `execute` (orchestrated tools) or forwards the method
 * to the engine and maps engine/connection errors to agent-facing errors.
 *
 * A tool that touches the audit trail waits for its turn in request order
 * before it does (see the trail-ordering block above); the engine call that
 * precedes that wait stays concurrent with every other outstanding request.
 */
export async function executeTool(
  spec: ToolSpec,
  args: unknown,
  engine: EngineJsonRpcClient,
  /**
   * The session whose trail this call records into and reads back. **Required**,
   * and it used to be `= new EvidenceAuditSession()`: a caller that omitted the
   * argument then recorded its `operationId` into a trail nobody else held a
   * reference to, so the next `gp_recent_reports` answered
   * `GP_E_NO_EVIDENCE … no operations recorded in this session` for an `act` that
   * had really run — the reading that makes an agent press it a second time on the
   * user's screen. That is the same defect `dispatch.ts`'s `McpServerDeps.session`
   * documents as removed, and it is checked at runtime for the same reason: every
   * meaningful caller here is JavaScript (`dist` consumers, the smoke scripts, the
   * tests), where an omitted argument compiles forever and fails silently.
   */
  session: EvidenceAuditSession,
  /**
   * Reads how many replies this shell's stdout writer dropped under backpressure,
   * so `gp_diagnose` can surface a lost reply in-band. Optional: only `index.ts`
   * owns the writer, and a caller without one (tests, the HTTP gateway) leaves it
   * undefined and the tool stays silent.
   */
  stdoutDroppedFrames?: () => number,
): Promise<ToolResult> {
  if (!session) {
    return {
      content: [{ type: "text", text: formatToolError(
        GP_E_INTERNAL,
        `executeTool was called for ${spec.name} without the session's trail`,
        "this shell recorded nothing for this call: executeTool requires the shared EvidenceAuditSession "
        + "the server was built with (dispatch.ts's createTrackedMcpServer), because a trail handed to one "
        + "call only is invisible to gp_recent_reports. Pass the server's session rather than omitting it",
      ) }],
      isError: true,
    };
  }
  const checked = spec.validate(args);
  if (!checked.ok) {
    return {
      content: [{ type: "text", text: formatToolError(
        GP_E_BAD_PARAMS,
        `invalid arguments for ${spec.name}`,
        badParamsRemedy(checked.issues),
      ) }],
      isError: true,
    };
  }

  // The advice is attached once, here, rather than at each place an error is
  // rendered: `gp_capture_view`, `gp_export_evidence` and `gp_recent_reports`
  // all catch their own engine errors, so a per-site rewrite would keep working
  // for the tools somebody remembered and quietly not for the rest (that is how
  // R8d-高2 left it). `Object.create` shares the client's own state — the real
  // prototype, no cast, no `any` — with one method shadowed. The validated
  // arguments travel with it because an orchestrated tool's inner frame does not
  // carry the knob the caller actually set (see {@link engineWithPayloadAdvice}).
  const advised = engineWithPayloadAdvice(engine, spec, engineBody(checked.value));
  if (!trailScopedTool(spec)) {
    return runValidatedTool(spec, checked.value, advised, session, INERT_TRAIL_TURN, stdoutDroppedFrames);
  }
  // Claimed here, before any `await`, so the claim order is the order the
  // frames arrived in.
  const turn = session.claimTrailTurn();
  try {
    return await runValidatedTool(spec, checked.value, advised, session, turn, stdoutDroppedFrames);
  } finally {
    // Idempotent backstop: a mutation site that threw between `acquire()` and
    // its own release must not leave every later trail-scoped call waiting.
    turn.release();
  }
}

async function runValidatedTool(
  spec: ToolSpec,
  value: Record<string, unknown>,
  engine: EngineJsonRpcClient,
  session: EvidenceAuditSession,
  turn: TrailTurn,
  stdoutDroppedFrames?: () => number,
): Promise<ToolResult> {
  /**
   * R40 scenario ⑤, the consumer half on 面 A. A call whose reply *is* a judgement
   * is attributed to the producer that declares it, through the kernel's registry —
   * and a capability the registration does not declare is refused here, before the
   * frame reaches the daemon, rather than answered with a verdict nobody can say the
   * origin of. Nothing about this line of code reads evidence: `attributeCapability`
   * answers a declaration question (`requireMethod` on a registered id), the verdict
   * still comes only from the daemon's reply, and `harness/tools/surface-semantics.mjs`
   * is the ruler that would notice if that stopped being true.
   *
   * The version handed to it is the daemon's own `hello` self-report, read off this
   * client — the build that produced the reply. This package's manifest version is a
   * different fact and is not what an agent is told the verdict came from; on a machine
   * whose app bundle is older than the shell, stating it would attribute the verdict to a
   * build that did not produce it. `reportedEngineVersion` reads through the
   * `Object.create` shadow the same way `isClosed()` does, and `null` from it means "no
   * handshake has answered on this connection", which the line then says.
   *
   * Every other tool gets `not-claimed` and is untouched: the registry says nothing
   * about a call it does not provide, and pretending otherwise would be a claim this
   * surface has not registered.
   */
  const claim = attributeCapability(spec.engineMethod, { producerVersion: engine.reportedEngineVersion });
  if (claim.status === "refused") {
    return {
      content: [{ type: "text", text: formatToolErrorShape(claim.error) }],
      isError: true,
    };
  }
  const attributed: ProviderAttribution | null = claim.status === "ok" ? claim.provider : null;

  /**
   * R40 scenario ②, the 面 A half: a call may declare which review dimension it served. The
   * shape is refused here — before the frame is built — because a declaration that reached the
   * ledger malformed would be counted as an *unplanned* dimension and silently rename what the
   * session claims it covered. Absence is legitimate and stays unechoed; the guard's rejecting
   * branch is reachable precisely because zod does not enforce the pattern (see the note on
   * {@link OptionalDimensionSchema}), and `test/dimension.test.mjs` keeps it that way.
   */
  const declared = validateDimension(value.dimension);
  if (!declared.ok) {
    return {
      content: [{ type: "text", text: formatToolErrorShape(declared.error) }],
      isError: true,
    };
  }

  if (spec.execute !== undefined) {
    return spec.execute(value, { engine, session, turn });
  }

  try {
    // `session.generation` travels with the request so a reply that lands after
    // this caller was answered can be judged against the trail it belongs to
    // (R8b-高1, `EngineJsonRpcClient.call`'s correlation).
    const raw = await engine.call(spec.engineMethod, engineBody(value), session.generation);
    // Everything below touches the trail, so it waits for its turn: this is
    // where completion order is turned back into request order.
    await turn.acquire();
    try {
      if (spec.name === "gp_attach") {
        // The trail restarts when the *attached app* changes, which is the
        // daemon's own condition (`if attachedApp != app { history.removeAll() }`)
        // — not on every successful attach. Clearing unconditionally deleted
        // operations the daemon still had, including the one a late reply had
        // just put into the trail, which sent the agent back to
        // "GP_E_NO_EVIDENCE … run gp_act first" for a click that already
        // happened (spec v1.3 §10.3, R8b-高1).
        session.restart(attachIdentityOf(raw));
      }
      // Spec §6.3: evidence packs are passed through a strong read-side
      // validation (kernel parseEvidencePackRead) before surfacing to the agent,
      // so a Swift↔TS drift (assertion C35) fails here as a tool error instead of
      // corrupt JSON — while a pack the engine legitimately wrote stays readable.
      if (spec.engineMethod === "last_evidence") {
        parseEvidenceFrame(raw);
      }
      session.record(raw);
    } finally {
      // Released before the reply is built: holding the trail across
      // `canonicalJson` would make every later evidence tool wait on a
      // serialization step that has nothing to do with the trail.
      turn.release();
    }
    const content = [{ type: "text" as const, text: canonicalJson(raw) }];
    if (spec.name === "gp_diagnose") {
      // A diagnosis is where an agent decides whether an odd answer is a bug or an
      // old build, so the machine's own freshness goes beside it — read from the
      // updater's state, never written here. The block is a separate content item so
      // the JSON reply an agent parses stays byte-identical.
      //
      // The CA trust bundle rides along in the same block because it is the one fact
      // that decides whether the updater on this machine can ever reach a release:
      // "up to date" and "has been failing TLS verification since install" both arrive
      // as a check that produced nothing. A state this shell could not decode claims
      // nothing about the bundle — the summary already says the file is unreadable.
      //
      // The updater's own copy rides along for the mirror-image reason: reaching a
      // release is only half of it, since the code that runs the next check is the copy
      // the installer pointer names. `runtime` is what says whether that copy moved.
      const reading = readUpdateState();
      content.push({
        type: "text",
        text: reading.kind === "read"
          ? `${reading.summary}\n${caBundleDiagnosis(reading.ca, updaterEnableCommand(reading.runtime))}\n${runtimeSelfDiagnosis(reading.runtime, reading.stateFile)}`
          : reading.summary,
      });
      // A reply this shell dropped because stdout stopped draining never reaches
      // the agent, so the only place it can be told about it is a later call —
      // and a diagnosis of "the last operation" is exactly where an agent asks
      // whether a missing answer means the work is gone. The count is this
      // process's own stdout fact, read from the writer's counter (never written
      // here), and surfaced only when it is nonzero so the ordinary reply shape
      // stays byte-identical.
      if (stdoutDroppedFrames !== undefined) {
        const dropped = stdoutDroppedFrames();
        if (dropped > 0) {
          content.push({
            type: "text",
            text: `stdout backlog: this shell dropped ${dropped} ${dropped === 1 ? "reply" : "replies"} since startup because the reader on the other end stopped consuming them, so an answer you expected to receive may never have been written. The operation itself is unaffected — this is the byte stream, not the daemon. Drain stdout (close whatever is holding the pipe), then re-read the specific operation with gp_last_evidence {operationId}; do not re-run gp_act to regenerate work the trail already records`,
          });
        }
      }
    }
    if (attributed !== null) {
      // Appended last, as its own item: `content[0]` stays the daemon's frame byte for
      // byte, and the attribution is a sentence about who is answerable for it rather
      // than another field in a frame this shell does not own.
      content.push({ type: "text", text: providerAttributionLine(attributed) });
    }
    if (declared.dimension !== undefined) {
      // The declaration is echoed as its own item, after the provider line, for the same reason
      // the provider line is: this shell does not own the frame, so a sentence about the call
      // belongs beside it rather than inside it. The consumer that reads it (`relay_answer`'s
      // per-item classification on the Python side, the fork's decision recorder on the other)
      // then sees *which* dimension this reply was fetched for without re-deriving it from the
      // request the agent no longer holds. Undeclared calls get no line at all, so the ordinary
      // reply bytes do not move.
      content.push({ type: "text", text: dimensionAttributionLine(declared.dimension) });
    }
    return {
      content,
      isError: false,
    };
  } catch (error) {
    if (error instanceof EngineCallError) {
      return {
        content: [{ type: "text", text: formatToolErrorShape(error.toBody()) }],
        isError: true,
      };
    }
    const evidenceFailure = mapEvidenceReadError(error);
    if (evidenceFailure !== undefined) {
      return evidenceFailure;
    }
    return {
      content: [{ type: "text", text: formatToolError(
        GP_E_INTERNAL,
        reportInternalFault(`an engine call for ${spec.engineMethod}`, error).wire,
        shellFaultRemedy(spec.engineMethod),
      ) }],
      isError: true,
    };
  }
}

/**
 * The path helpers this block used to define privately — `absoluteNodeCommand`,
 * `repoScript` (and the quoting helper, now `quoteShellArg` in `errors.ts`) — live outside
 * this file and are imported at the top, because the `absent` / `unreadable` /
 * `unresolvable` branches rendered there have to reach the same verdict about "is there an
 * absolute command this machine can run at all". A second, weaker copy of that judgement is
 * how a remedy goes back to being a cwd-relative guess (review 2026-10-09 finding 12), and
 * the two branches below — `updaterEnableCommand` and `runtimeSelfDiagnosis` — are the ones
 * that have always had to make it.
 */

/**
 * The updater's `enable` step, worded as something this machine can run.
 *
 * Preferred is the path the install record itself names (it is the copy the loaded
 * launchd job runs); failing that, the `updater/cli.js` shipped beside this build,
 * the same lookup `daemonUnreachableRemedy` makes. Failing both, the sentence admits
 * that no command exists to print — which is what the old
 * "`node updater/cli.js enable`" was: a command resolved against a working directory
 * the reader is almost certainly not in.
 */
function updaterEnableCommand(runtime: RuntimeReading): string {
  const named = runtime.recorded ? runtime.cliPath : null;
  const command = absoluteNodeCommand(named, " enable")
    ?? absoluteNodeCommand(repoScript(path.join("updater", "cli.js")), " enable");
  return command === null
    ? "the `enable` step of this install's updater copy — its path is the `runtime.cliPath` the record names "
      + "(printed on the line below, when the record carries one), and neither that record nor this build's own "
      + "location gives an absolute path, so this remedy prints no command rather than one that resolves "
      + "against a directory you are not standing in"
    : `\`${command}\``;
}

/**
 * The `ca trust bundle` line of `gp_diagnose`'s update block.
 *
 * Why this deserves its own sentence at all: node verifies the updater's HTTPS
 * against the CA list compiled into the node binary, not against this machine's
 * trust store. On a network where something re-signs TLS — a corporate proxy, an
 * accelerator, a middlebox the user has no way to see — every scheduled update
 * check then dies at certificate verification while the daemon, the panel and the
 * agent all keep behaving as though auto-update simply has nothing to report. The
 * install records which of the five states it landed in; four of them mean the
 * updater is dead, and each is dead in a different way, so each gets its own
 * consequence plus one action the reader can actually take.
 *
 * `ok` is the only state that means usable, and a record this shell cannot decode
 * never reaches here: `update-state.ts` folds that into "unreadable" instead of
 * defaulting it to a friendly state.
 */
function caBundleDiagnosis(ca: CaRootsReading, enableCmd: string): string {
  // Rendered once, by the caller, so the command an agent can paste reads
  // identically in every branch — and is an absolute path or an honest admission
  // that this machine names none, rather than `node updater/cli.js` resolved against
  // a working directory the reader is not in.
  if (!ca.recorded) {
    return "ca trust bundle: this install has never recorded exporting the machine's trusted roots "
      + "(the state file carries no caRoots), which is NOT the same as \"the bundle is fine\" — an install predating "
      + "the export step looks exactly like this. node then verifies only against the CA list inside its own binary, "
      + "so on a machine whose HTTPS is re-signed locally every auto-update run fails certificate verification and "
      + `nothing on the surface says so. Remedy: re-run the GlassPane installer, or ${enableCmd}, either of which `
      + `writes the roots to ${ca.bundlePath} and points the launchd agent and the panel at it. For a check run by `
      + `hand in a terminal: export NODE_EXTRA_CA_CERTS=${quoteShellArg(ca.bundlePath)} — but only once that file exists, and set `
      + "before node starts, because a running process never picks the variable up.";
  }
  // The exporter's own recorded path wins: it is the file the export actually wrote and
  // read back. The derived one is a fallback so a record without a path still names where
  // the bundle belongs rather than naming nothing.
  const target = ca.recordedPath ?? ca.bundlePath;
  const countClause = ca.certs === null ? "an unrecorded number of certificates" : `${ca.certs} certificates`;
  let diagnosis: string;
  switch (ca.status) {
    case "ok":
      diagnosis = `ca trust bundle: ok — node will use this exported root bundle (${countClause} at ${target}) for `
        + "the updater's HTTPS, so a locally re-signed certificate chain on this machine does not stop a check. "
        + `Nothing to do; the bundle is refreshed by the installer, by ${enableCmd}, and after every successful apply.`;
      break;
    case "probe-failed":
      diagnosis = `ca trust bundle: probe-failed — ${countClause} were written to ${target}, and reaching the `
        + "release endpoint through them still failed. This is the machine-still-intercepted case: the exported "
        + "bundle does not contain the root that re-signs this network's TLS, so the scheduled updater is dead on "
        + "every run exactly as it was before the bundle existed. Remedy: get that root into the System keychain "
        + `(/Library/Keychains/System.keychain), then refresh the export with ${enableCmd} or a re-run of the `
        + `installer. Pointing NODE_EXTRA_CA_CERTS at ${target} changes nothing while the signing root is missing.`;
      break;
    case "empty": {
      // The exporter keeps an earlier usable bundle when it has one and records that path;
      // when it has none, nothing is there at all. Those are two different machine problems,
      // and telling the reader a file does not exist when it does sends the remedy into a
      // dead end — so the record's own path decides which sentence is said.
      const kept = ca.recordedPath !== null;
      diagnosis = `ca trust bundle: empty — "security find-certificate" ran and produced ${countClause}, so this `
        + "export published nothing new"
        + (kept
          ? `; the bundle already at ${target} was kept and is still what the agent and the panel hand to node, so `
            + "a check can pass today while this machine's current roots go unrecorded."
          : `; nothing is at ${target} either, so on a machine whose HTTPS is re-signed locally every check fails `
            + "certificate verification from here.")
        + " Remedy: check that both keychains are readable (`security dump-keychain` lists them), then re-run the "
        + `GlassPane installer or ${enableCmd} to export again.`;
      break;
    }
    case "unavailable":
      diagnosis = "ca trust bundle: unavailable — the `security` tool was not found on this host, so this machine's "
        + `trusted roots could not be read and no bundle was written or refreshed at ${target}. Unless something `
        + "else already put a bundle there, the updater carries only node's built-in list, so on a re-signing "
        + "network it cannot reach a release at all. Remedy: place a root bundle you trust at a path of your "
        + "choosing and give that same path to both consumers — "
        + "`export NODE_EXTRA_CA_CERTS=<that path>` for runs from this terminal, the launchd environment for the "
        + "scheduled one — then re-run the GlassPane installer so the agent and the panel record it.";
      break;
    case "write-unverified":
      diagnosis = `ca trust bundle: write-unverified — the bytes read back from ${target} were not the bytes the `
        + `exporter wrote, and the export counted ${countClause}, so whatever sits at that path is not the bundle `
        + "this install believes in. Verification can fail at any point, including after a partial write. Remedy: "
        + `re-run the GlassPane installer or ${enableCmd}, which exports again and reads the file back; if it `
        + `repeats, ${target} sits on a volume that will not hold a private regular file, and auto-update must stay `
        + "off until that is fixed.";
      break;
    default: {
      // Unreachable while the enum in `update-state.ts` and this switch move together: adding a
      // status there without giving it a consequence and a remedy here is a compile error, which
      // is the point — a fifth state with no sentence would otherwise read as no problem.
      const unhandled: never = ca.status;
      diagnosis = `ca trust bundle: the state file records ${JSON.stringify(unhandled)}, a state this shell has no `
        + "sentence for; treat the CA trust bundle as unverified and re-run the GlassPane installer";
    }
  }
  // The exporter's timestamp and its own reason text are stated whatever the state is: a
  // failure the reader can quote is a failure the reader can report, and printing them in one
  // branch while three others drop them is how a recorded cause stops being visible.
  const provenance = [
    ca.exportedAt === null ? null : `exported ${ca.exportedAt}`,
    ca.detail === null ? null : `recorded reason: ${ca.detail}`,
  ].filter((part): part is string => part !== null);
  return provenance.length === 0
    ? diagnosis
    : `${diagnosis} The record itself says: ${provenance.join("; ")}.`;
}

/**
 * The updater's-own-copy line of `gp_diagnose`'s update block.
 *
 * Why this deserves its own sentence: the daily job runs the copy that
 * `update-install.json`'s `updaterCli` names, while a version swap replaces the `.app`
 * bundles and the npm packages and never touches that copy. So a release whose content is
 * "fix the updater" reaches this machine only if this record says `refreshed`; every other
 * state means the machine keeps re-running the code that has the old gates, while the line
 * above it still reads `up-to-date`. Each of the four states fails or succeeds in its own
 * way, so each gets its own consequence plus the one action that ends it — and the paths
 * quoted are the ones the record itself names, never a template an agent would have to
 * guess at. A record this shell could not decode never reaches here: `update-state.ts`
 * folds that into "unreadable" instead of defaulting it to `refreshed`.
 */
function runtimeSelfDiagnosis(runtime: RuntimeReading, stateFile: string): string {
  // The reinstall, named as a command a person on this machine can actually run.
  // `node installer/cli.js` was resolved against *the reader's* working directory,
  // which for an agent inside an MCP host is nowhere near this repository, so the
  // instruction could not be carried out at all (review 2026-10-09 finding 12). The
  // absolute path is taken from this build's own location when the two are shipped
  // beside each other, and its absence is said out loud rather than printed as a
  // relative guess.
  const installerCommand = absoluteNodeCommand(repoScript("installer/cli.js"), "");
  const installScript = repoScript("install.sh");
  const installerCmd = installerCommand === null
    ? "the installer of the GlassPane checkout this machine was installed from — this build is not shipped "
      + "beside it, so no absolute path can be named from here, and every command in that tree has to be run "
      + "from inside it"
    : installScript === null
      ? `\`${installerCommand}\``
      : `\`${installerCommand}\` (or \`${quoteShellArg(installScript)}\`)`;
  // Re-registering the copy the record names is the one command that ends three of the four
  // states, and it is built from the record's own path plus the state root this shell already
  // resolved. No path in the record means no such command exists — only the installer can
  // put a copy in place then, and that is said out loud instead of naming a file nobody installed.
  // A relative recorded path is refused the same way: it is a command for some other process's
  // working directory, not for this one.
  const enableCmd = (cliPath: string | null): string | null =>
    absoluteNodeCommand(cliPath, ` enable --state-dir ${quoteShellArg(stateRootOf(stateFile))} --json`);
  // How the record names the copy it is about. Both halves are quoted as written and an
  // absence is said as an absence: a reader that was handed `<path>` would have to go find
  // the file themselves, which is the one thing this line is supposed to save them.
  const copy = (version: string | null, cliPath: string | null): string => {
    if (cliPath === null) {
      return version === null
        ? "the record names neither a version nor a path for it"
        : `version ${version}, and the record names no path for it`;
    }
    return version === null ? `${cliPath} (no version recorded)` : `${version} at ${cliPath}`;
  };
  if (!runtime.recorded) {
    return "updater self-update: this install has never recorded moving the updater's own copy — the state file "
      + `${runtime.writtenAsNull ? "carries \"runtime\": null" : "carries no \"runtime\" record at all"}, which is NOT the same as `
      + "\"the installed updater is current\". An install that predates the self-swap looks exactly like this, and its "
      + "daily job still runs the copy the installer first cloned: a release whose content is \"fix the updater\" can "
      + `never reach this machine by itself. Remedy: re-run the GlassPane installer once, ${installerCmd}. That is a `
      + "manual step this install needs before self-updating is possible; after it, a successful apply records this line as refreshed.";
  }
  const location = copy(runtime.version, runtime.cliPath);
  let diagnosis: string;
  switch (runtime.status) {
    case "refreshed": {
      if (!runtimeIsUsable(runtime)) {
        // The claim and the proof are two different fields, and only their pair means the
        // new copy runs: `agentVerified` is written true solely after `launchctl print` read
        // the loaded job back and found the stable entry in it — the entry is what resolves the
        // pointer this version moved, so the job no longer names a versioned script at all.
        diagnosis = `updater self-update: refreshed, but not confirmed — the record claims the updater's own copy `
          + `(${location}) is installed, yet the loaded launchd job was never read back going through that entry, so this is `
          + "not evidence the new copy runs: tomorrow's check may still execute the previous one. Remedy: "
          + (enableCmd(runtime.cliPath) === null
            ? `the record names no script to register, so re-run the GlassPane installer, ${installerCmd}`
            : `have that copy register itself and read the job back with \`${enableCmd(runtime.cliPath)}\`, or re-run the GlassPane installer, ${installerCmd}`)
          + ". Until this line says refreshed with the job read back, do not treat a release that fixes the updater as delivered here.";
        break;
      }
      diagnosis = `updater self-update: refreshed — the updater's own installed copy (${location}) is in place and the `
        + "loaded launchd job was read back and seen to go through the stable entry that resolves this pointer, so this "
        + "machine's daily check runs the same code the last release shipped. Nothing to do: a future release that changes "
        + "the updater reaches this install without anyone reinstalling.";
      break;
    }
    case "failed":
      // §11.4's whole point: the swap succeeded, so this is not "the update failed" — it is a
      // long-lived degradation that decides what code tomorrow's check runs. Collapsing it into
      // either "update failed" or "up to date" sends the reader to the wrong door.
      diagnosis = "updater self-update: failed — the update itself installed (the .app bundles and the npm packages did "
        + `change), but the updater's own copy did not move: the copy this swap tried to install (${location}) is not what `
        + "the job runs, and the previous copy still does. This is NOT \"the update failed\", and it is not harmless "
        + "either: the scheduled job keeps running the previous updater with that version's gates, so a release that "
        + "fixes the updater cannot land here while the line above still reads up-to-date. "
        + `Remedy: re-run the GlassPane installer, ${installerCmd}, which rewrites the installer pointer and puts a `
        + "current copy in place"
        + (enableCmd(runtime.cliPath) === null
          ? " — this record names no new copy at all, so the installer is the only way out"
          : `; if the tree already on disk is the one you want running, \`${enableCmd(runtime.cliPath)}\` registers that copy directly`)
        + ". Do not count the next check as running new code until this line says refreshed.";
      break;
    case "kept":
      diagnosis = "updater self-update: kept — automatic update is switched off on this machine, so the updater's code "
        + `and the installer pointer moved (${location}) but no launchd job was registered. This is the switch doing `
        + "what it was set to, not a failure, and not a self-updating install either: nothing will move here by itself, "
        + "so the settings panel and a hand-run check are the only ways this copy advances. Remedy: switch automatic "
        + (enableCmd(runtime.cliPath) === null
          ? `update back on in the settings panel, or re-run the GlassPane installer, ${installerCmd}, which registers the job as it installs`
          : `update back on in the settings panel, or let that copy register itself with \`${enableCmd(runtime.cliPath)}\`; the installer, ${installerCmd}, does the same as it installs`)
        + ".";
      break;
    case "skipped":
      // With the stable agent entry, this state stopped meaning "nothing was tried" and started meaning
      // "everything landed except the one registration that moves the job onto the entry". The two read
      // differently to whoever is looking: the first says wait for the next run, the second says do this
      // one thing and no future version will ask again.
      diagnosis = "updater self-update: skipped — the updater's code, the installer pointer and the stable agent entry "
        + "all moved, but the registered launchd job still names a versioned script instead of that entry, so this "
        + "machine owes one migration. Every scheduled apply stops here until it is done, because re-registering from "
        + "inside the daily job would unregister the job that is running it"
        + (runtime.cliPath === null ? "" : `; the copy that would run next is ${location}`)
        + ". So treat the updater as whatever the loaded job actually runs, rather than as current. Remedy (one time): "
        + `switch automatic update off and on again in the settings panel, or run ${updaterEnableCommand(runtime)} from a terminal — `
        + "after that a version move is a single file write and no future release will ask for this step; if a machine "
        + `has only ever shown skipped, re-run the GlassPane installer, ${installerCmd}, once to put a self-updating copy down.`;
      break;
    default: {
      // Unreachable while the enum in `update-state.ts` and this switch move together: adding a
      // fifth state there without giving it a consequence and a remedy here is a compile error,
      // which is the point — a state with no sentence would read as no problem.
      const unhandled: never = runtime.status;
      diagnosis = `updater self-update: the state file records ${JSON.stringify(unhandled)}, a state this shell has no `
        + "sentence for; treat the updater's own copy as unverified and re-run the GlassPane installer";
    }
  }
  // Stated whatever the state, like the bundle line above: the instant, the gate that refused
  // and the updater's own sentence are the only things a reader can quote when reporting this.
  const provenance = [
    runtime.at === null ? null : `recorded at ${runtime.at}`,
    runtime.code === null ? null : `gate code: ${runtime.code}`,
    runtime.previousCliPath === null ? null : `previous copy: ${runtime.previousCliPath}`,
    runtime.detail === null ? null : `recorded reason: ${runtime.detail}`,
  ].filter((part): part is string => part !== null);
  return provenance.length === 0
    ? diagnosis
    : `${diagnosis} The record itself says: ${provenance.join("; ")}.`;
}

/**
 * Raised when the engine's `last_evidence` *envelope* is not the contract
 * frame — no `{evidencePack: {…}}` object to read. That is a transport/peer
 * problem, not a pack-body violation, so it must never carry the C35
 * "fixtures drifted" remedy: the shared fixtures were not involved, and an
 * agent following that remedy edits truth files while the real cause (a daemon
 * that did not answer with a pack) survives untouched (R4-16).
 */
class EvidenceFrameShapeError extends Error {
  constructor(detail: string) {
    super(`engine returned a last_evidence frame without an evidencePack object: ${detail}`);
    this.name = "EvidenceFrameShapeError";
  }
}

/**
 * Strongly validates the engine's last_evidence result (§6.3) and returns the
 * parsed pack together with the schema label the archive *carried*. The engine
 * frame is `{evidencePack: {…}}`; the envelope is checked here and the pack body
 * goes to the kernel's read-side parser, which still accepts archives the engine
 * legitimately wrote before the schema froze (legacy `0.1-draft` label,
 * `pixelDiff.bounds` omitted instead of null).
 *
 * The fold is a *validation* step, so the measured label is reported separately
 * rather than hidden: a report that printed only the frozen const would assert a
 * conformance the bytes do not have, and the panel (which prints the label it
 * decoded) would then state a different contract than this report for one and
 * the same archive (B-09). The archive text an agent reads back through
 * gp_last_evidence is the daemon's frame, untouched.
 */
export function parseEvidenceFrame(raw: unknown): { pack: EvidencePack; measuredSchemaVersion: string } {
  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) {
    throw new EvidenceFrameShapeError("result frame is not an object");
  }
  const body = (raw as Record<string, unknown>).evidencePack;
  if (body === undefined) {
    throw new EvidenceFrameShapeError("missing evidencePack field in last_evidence result");
  }
  if (typeof body !== "object" || body === null || Array.isArray(body)) {
    throw new EvidenceFrameShapeError("evidencePack field is not an object");
  }
  const pack = parseEvidencePackRead(body);
  const measured: unknown = (body as Record<string, unknown>).schemaVersion;
  return {
    pack,
    measuredSchemaVersion: typeof measured === "string" ? measured : pack.schemaVersion,
  };
}

/**
 * The pack as a report prints it: `schemaVersion` states the label measured in
 * the archive *and* the contract the read path resolved it against —
 * `glasspane.evidence/0.1-draft (read as glasspane.evidence/0.1)` — so the
 * agent-facing report can never claim more than the bytes carry. A pack that
 * needed no fold is returned unchanged, which keeps the common report
 * byte-identical to the shared golden.
 */
export function packForReport(pack: EvidencePack, measuredSchemaVersion: string): EvidencePackReportView {
  if (measuredSchemaVersion === pack.schemaVersion) {
    return pack;
  }
  // One literal-typed field widened to carry its provenance. The renderers
  // print `schemaVersion` verbatim and read nothing else off it
  // (`evidence-report.ts` markdown/HTML summary lines), and the validated pack
  // above still holds the contract value, so no consumer of `EvidencePack`
  // receives this: it is a presentation form for one line of text.
  return { ...pack, schemaVersion: `${measuredSchemaVersion} (read as ${pack.schemaVersion})` };
}

/**
 * The `gp_capture_view` description promises that "the summary states both the
 * requested scale and the appliedScale actually present in the image" — and for
 * every other measured field, that the numbers in the summary are the daemon's.
 * `canonicalJson` drops a key whose value is `undefined`, so a frame that never
 * answered one of them used to answer *for* it by leaving it out: a summary with
 * `scale` and no `appliedScale` reads to a model as "the applied scale is the
 * requested one", which is the exact inference the two-numbers sentence exists to
 * prevent. Refusing the frame is not available either — it would break a working
 * capture against an older daemon build that genuinely does not report the field.
 *
 * So the key is kept and says what it is: not reported, by the side that failed to
 * report it. Same idiom as `evidence-report.ts`'s `RESPONSIVENESS_NOT_MEASURED` /
 * `CRASH_NOT_MEASURED` lines. A value the daemon *did* state is passed through
 * untouched — no reformatting, no rounding, no reinterpretation.
 */
const CAPTURE_NOT_REPORTED = "not reported by the engine";

function captureSummaryField(body: Record<string, unknown>, field: string): unknown {
  const value = body[field];
  return value === undefined
    ? `${CAPTURE_NOT_REPORTED}: this capture_view frame carried no \`${field}\`, so the value beside it is not a substitute`
    : value;
}

/**
 * `gp_capture_view`：把引擎返回的 PNG 作为 MCP image content 交给调用方，并附一段
 * 文字摘要（尺寸、字节数、缩放、"没有落盘"）。摘要不是装饰：模型只看图时，没人记得
 * 这张图是被 0.6 缩过的，而"我看清了"和"我看清的是缩过 40% 的版本"是两个结论。
 */
async function captureView(
  args: Record<string, unknown>,
  context: ToolExecuteContext,
): Promise<ToolResult> {
  try {
    // `engineBody` strips the shell-only `dimension` annotation, exactly as the default
    // forward path does — hold the "engine never sees our annotation" invariant by the shape
    // of this call, not by luck that `CaptureViewArgs` carries no `dimension` today. The
    // generation travels with the call too, so a late reply stays attributable even though
    // `capture_view` answers with a PNG and no operationId today; the fixed-point test at the
    // bottom of `test/remedy-surface.test.mjs` keeps every `.call(` in this file honest.
    const raw = await context.engine.call("capture_view", engineBody(args), context.session.generation);
    const body = (raw ?? {}) as Record<string, unknown>;
    const png = body.pngBase64;
    if (typeof png !== "string" || png.length === 0) {
      return {
        content: [{ type: "text", text: formatToolError(
          GP_E_INTERNAL,
          "capture_view answered without a pngBase64 payload",
          "retry once; if it repeats, report this — the engine captured but the shell could not read the image",
        ) }],
        isError: true,
      };
    }
    // "没有落盘"是这条通路对外的主张，所以它必须由引擎**说出来**，不能由壳层在字段
    // 缺失时补一个 `false`：`?? false` 会把"引擎没回答这个问题"变成"引擎说没有落盘"。
    if (body.persisted !== false) {
      return {
        content: [{ type: "text", text: formatToolError(
          GP_E_INTERNAL,
          `capture_view answered without persisted:false (got ${JSON.stringify(body.persisted ?? null)})`,
          "do not treat this image as unsaved: the engine did not say so. Retry once, then report the frame shape — the pass-through guarantee is a claim about the protocol, not a default the shell may fill in",
        ) }],
        isError: true,
      };
    }
    // The same rule as `persisted` directly above, for the same reason, and it was
    // applied to one field and not the other: the daemon always states a `mimeType`
    // (`EngineCore.swift`'s capture reply), so a frame that omits it is a frame this
    // shell has no authority to complete. `?? "image/png"` told the caller's model
    // which format it was looking at on this shell's own say-so — a value the engine
    // never answered, and one a wrong guess would have made the image unreadable
    // while every number beside it still looked fine (review 2026-10-09 finding 11).
    if (typeof body.mimeType !== "string" || body.mimeType.length === 0) {
      return {
        content: [{ type: "text", text: formatToolError(
          GP_E_INTERNAL,
          `capture_view answered without a mimeType (got ${JSON.stringify(body.mimeType ?? null)})`,
          "do not read this image as any particular format: the engine did not name one, and this shell will not fill the field in. This is a read-only capture, so sending it again performs nothing — if it repeats, report the frame shape, which is a protocol disagreement between two builds rather than a dead daemon",
        ) }],
        isError: true,
      };
    }
    const mimeType = body.mimeType;
    // Every measured field the summary claims is written through
    // {@link captureSummaryField}: the key is always there, and when the frame did
    // not answer it the value says so rather than being dropped silently, which is
    // what lets the sentence above promise `appliedScale` without the shell inventing
    // one. `mimeType` and `persisted` are gated above and so are already the daemon's.
    const summary = canonicalJson({
      mimeType,
      byteCount: captureSummaryField(body, "byteCount"),
      pixelWidth: captureSummaryField(body, "pixelWidth"),
      pixelHeight: captureSummaryField(body, "pixelHeight"),
      scale: captureSummaryField(body, "scale"),
      // 实际应用的倍率与请求值都给出：静默降采样失败时，"appliedScale" 才是
      // 模型该信的那个数（它决定自己看到的是不是缩过的版本）。
      appliedScale: captureSummaryField(body, "appliedScale"),
      windowId: captureSummaryField(body, "windowId"),
      pointSize: captureSummaryField(body, "pointSize"),
      persisted: body.persisted,
    });
    return {
      content: [
        { type: "image", data: png, mimeType },
        { type: "text", text: summary },
      ],
      isError: false,
    };
  } catch (error) {
    if (error instanceof EngineCallError) {
      return {
        content: [{ type: "text", text: formatToolErrorShape(error.toBody()) }],
        isError: true,
      };
    }
    return {
      content: [{ type: "text", text: formatToolError(
        GP_E_INTERNAL,
        reportInternalFault("the capture_view route", error).wire,
        shellFaultRemedy("capture_view"),
      ) }],
      isError: true,
    };
  }
}

/**
 * A reply arrived on this socket and did not decode. Two different facts, and
 * the old text collapsed both into "restart the service":
 *
 *  - `EvidenceFrameShapeError` — the frame carried no pack at all;
 *  - `KernelSchemaError` — a pack arrived and the shared evidence schema rejects it.
 *
 * Neither is a dead daemon: something answered. Ordering `--restore-launchd` here
 * was the defect, because the daemon the agent is standing over may hold an act
 * that has already changed the user's screen, and the restart takes it down mid
 * flight. What each remedy does instead is state the fact and hand over a check
 * that reads something: `gp_probe_status` answers a *different* reply shape on the
 * same socket, so it separates "a foreign service is on this path" from "the two
 * sides disagree about evidence", and `launchctl print` reads back the running
 * job's own arguments — which socket, which `--state-dir` — without touching
 * either.
 */
function mapEvidenceReadError(error: unknown): ToolResult | undefined {
  if (error instanceof EvidenceFrameShapeError) {
    return {
      content: [{ type: "text", text: formatToolError(
        GP_E_INTERNAL,
        error.message,
        "retry gp_last_evidence for the same operationId once. If it still answers with no evidencePack object, the socket is speaking something other than the engine contract — send gp_probe_status on this same connection: it is a different reply shape, and an answer there means the service is alive and this is a disagreement about the evidence format between two builds, not a dead daemon. Do not restart anything on this answer: a restart takes down the service that just answered you and anything it has in flight on the user's screen, so `--restore-launchd` and `launchctl kickstart` are both the wrong move here. What identifies the service instead is reading it: `launchctl print gui/$(id -u)/com.glasspane.daemon` gives the socket path and state root the running job was started with, and comparing that with the GLASSPANE_ENGINE_SOCK or --socket-path this shell was given says whether the two are pointed at the same daemon. Retrying this call unchanged gets the same frame back",
      ) }],
      isError: true,
    };
  }
  if (error instanceof KernelSchemaError) {
    return {
      content: [{ type: "text", text: formatToolError(
        GP_E_INTERNAL,
        `engine returned an evidence pack this shell's read rules reject: ${error.message}`,
        "a pack did arrive and its contents do not satisfy the evidence format this shell was built against, so the two sides came from different releases rather than one of them being down. Read the versions instead of restarting: `launchctl print gui/$(id -u)/com.glasspane.daemon` gives the program path the running service was started from, and this shell reports its own build on startup. Any other operation's pack can still be fetched by id with gp_last_evidence {operationId}, so the read is not lost — this pack is. Do not hand-edit an archive or a fixture to make this pack validate: the disagreement is the finding, and the report is the place it should surface",
      ) }],
      isError: true,
    };
  }
  return undefined;
}

/* ------------------------------------------------------------------ *
 * Project tools (spec v1.4 §4): operate on the shared projects.json at
 * the MCP layer — no socket methods are added ("不改变 socket 协议方法表").
 * ------------------------------------------------------------------ */

async function projectListTool(_args: Record<string, unknown>, context: ToolExecuteContext): Promise<ToolResult> {
  try {
    const projects = projectList(context.engine.reportedStateRoot);
    return {
      content: [{ type: "text", text: canonicalJson({ projects }) }],
      isError: false,
    };
  } catch (error) {
    return mapProjectError(error);
  }
}

async function projectSetTool(args: Record<string, unknown>, context: ToolExecuteContext): Promise<ToolResult> {
  try {
    const entry = projectSet(args as ProjectSetArgs, context.engine.reportedStateRoot);
    return { content: [{ type: "text", text: canonicalJson({ project: entry }) }], isError: false };
  } catch (error) {
    return mapProjectError(error);
  }
}

async function projectGetTool(args: Record<string, unknown>, context: ToolExecuteContext): Promise<ToolResult> {
  const argv = args as ProjectGetArgs;
  try {
    const entry = projectGet(argv.projectId, context.engine.reportedStateRoot);
    if (entry === undefined) {
      return {
        content: [{ type: "text", text: formatToolError(
          // Both the code and the remedy come from the one place they are
          // spelled: this used to retype the literal and the sentence, so a
          // change to `projectErrorRemedy` left this reply behind (R8-低).
          GP_E_NOT_FOUND,
          `unknown project ${argv.projectId}`,
          projectErrorRemedy(GP_E_NOT_FOUND),
        ) }],
        isError: true,
      };
    }
    return { content: [{ type: "text", text: canonicalJson({ project: entry }) }], isError: false };
  } catch (error) {
    return mapProjectError(error);
  }
}

/**
 * The single error mapper for all three project tools. `projectList()` and
 * `projectGet()` used to have no handler at all, so the registry's honest
 * "this file is unreadable" throw escaped `executeTool` entirely (custom
 * executors run outside its try/catch) and the agent saw a bare JSON-RPC
 * -32603 with no code and no remedy — the exact shape the registry was changed
 * to avoid producing (R4-03/A-15 family).
 */
function mapProjectError(error: unknown): ToolResult {
  const passed = passedThroughRegistryError(error);
  if (passed !== null) {
    // The registry's own remedy wins when it wrote one (B5): a durability fault and a
    // damaged registry both answer `GP_E_INTERNAL`, and the code-derived arm below is only
    // honest about the second. Deriving one sentence per code from the *outside* is what
    // let a frame contradict itself — a message saying "this is the write's own failure,
    // not a verdict about the file's contents" next to a remedy ordering the reader to
    // repair the file.
    const remedy = passed.remedy ?? projectErrorRemedy(passed.code);
    return {
      content: [{ type: "text", text: formatToolError(passed.code, passed.message, remedy) }],
      isError: true,
    };
  }
  return {
    content: [{ type: "text", text: formatToolError(
      GP_E_INTERNAL,
      reportInternalFault("a project-registry write", error).wire,
      projectErrorRemedy(GP_E_INTERNAL),
    ) }],
    isError: true,
  };
}

/**
 * 注册表那一层的拒绝要**原样**出去，包括它自己写的那条出路。判据是形状（带一个 `GP_E_*` 码
 * + 一条 message），不是 `instanceof ProjectRegistryError`：这条通道上出错的是"谁的答案"，而
 * 类身份取决于哪个模块实例先被载入（`dist/project-registry.js` 与 `src/*.ts` 混跑、或包被打包
 * 两次时，instanceof 会假），一假就把一句已经点名的拒绝降级成 `GP_E_INTERNAL: internal shell
 * error`——壳自己的缺陷码，替后台服务的自报根作了背书。`test/project-registry.test.mjs` 与
 * `test/daily-20261022-registry-trust.test.mjs` 各钉一次，
 * `test/qoder-20261024-shell-registry-gates.test.mjs` 钉 `remedy` 这一栏的转录。
 */
function passedThroughRegistryError(
  error: unknown,
): { code: string; message: string; remedy: string | null } | null {
  const candidate = error as { code?: unknown; message?: unknown; remedy?: unknown } | null;
  if (candidate === null || typeof candidate.code !== "string" || !candidate.code.startsWith("GP_E_")) {
    return null;
  }
  const message = typeof candidate.message === "string" ? candidate.message : "";
  const remedy = typeof candidate.remedy === "string" && candidate.remedy.trim() !== ""
    ? candidate.remedy
    : null;
  return { code: candidate.code, message, remedy };
}

/**
 * Remedy per registry failure code. `GP_E_INTERNAL` here means one specific
 * thing — the projects file cannot be read or decoded — so the guidance has to
 * be about that file: "see the MCP server logs" (the old shell-wide default)
 * sends the agent to look at something that never touched the damage, and
 * "check the tool's input schema" (the old non-limit default) states a cause
 * the message already ruled out.
 */
export function projectErrorRemedy(code: string): string {
  if (code === GP_E_PROJECT_LIMIT) {
    // What is actually possible. This sentence has been wrong twice in opposite
    // directions: first it ordered `$HOME/Applications/GlassPane Daemon.app/Contents/MacOS/glasspaned --list-projects` ("delete unused
    // projects first") when that flag only prints; then, once 1.7.0 put
    // `--project-remove` / `--project-prune` back, the corrective
    // "this surface offers no delete" became the lie — it told an agent at the
    // ceiling that no command frees a slot, then sent it to hand-edit
    // projects.json, which the running daemon silently overwrites on its next
    // save (`main.swift` says so). `test/tools.test.mjs` pins both halves again:
    // the remedy names the removals that exist and the restart that makes one
    // stick, names no hand-edit, and quotes only flags the daemon parses.
    return `the limit (${MAX_PROJECTS}) counts the entries stored in the projects file named above, so a new registration cannot be made to fit by changing an existing one: gp_project_set with an existing projectId patches that entry and leaves the count where it is. See what is stored with gp_project_list, then free a slot with a removal this product does implement: \`"$HOME/Applications/GlassPane Daemon.app/Contents/MacOS/glasspaned" --project-remove <projectId>\` removes exactly one registration, and \`"$HOME/Applications/GlassPane Daemon.app/Contents/MacOS/glasspaned" --project-prune\` removes only the engine's own test residue — both take \`--dry-run\` to preview and print JSON, and an unknown id exits 3. A running daemon keeps its own copy of the table, so the removal only sticks after it is restarted (the reply's requiresDaemonRestart says whether one is pending; \`launchctl kickstart -k gui/$(id -u)/com.glasspane.daemon\`). Do NOT hand-edit the projects file: the next daemon save overwrites it. To read the same set without this shell: "$HOME/Applications/GlassPane Daemon.app/Contents/MacOS/glasspaned" --list-projects prints the file the service loads by default`;
  }
  if (code === GP_E_NOT_FOUND) {
    return "check the projectId; use gp_project_list to view available projects";
  }
  if (code === GP_E_REGISTRY_DRIFT) {
    // 这条拒绝说的不是"参数不对"——参数已经过了 zod 校验。把它交给 "check the tool's
    // input schema and retry" 的兜底，等于指回它刚刚排除掉的成因。
    return "the projects file changed between the read that produced this reply and the write it attempted, so nothing was written: re-run the same gp_project_set — what this refusal wants is a second read, not different arguments. If it repeats, another writer owns that file (the daemon's maintenance CLI and the settings panel both rewrite it): read the table with `\"$HOME/Applications/GlassPane Daemon.app/Contents/MacOS/glasspaned\" --list-projects`, and remember a removal only sticks after the daemon restarts. `GLASSPANE_PROJECTS_FORCE_OVERWRITE=1` moves a file aside before writing, and nothing is overwritten without it.";
  }
  if (code === GP_E_NO_USER_RECORD) {
    // Distinct from GP_E_INTERNAL on purpose: this failure names no file, and
    // sending the agent to read and repair `projects.json` for a missing
    // password-database entry wastes the one turn it has — the file it would
    // open is not the thing that is wrong.
    return "this process has no entry in the password database, so neither it nor the daemon can know which user's state directory is meant; run the shell as a user that has one (`id -u` / `dscl . -read /Users/<name> NFSHomeDirectory`). Nothing in ~/.glasspane needs repairing for this";
  }
  if (code === GP_E_STATE_ROOT_REFUSED) {
    // 这一码说的不是 projects.json，也不是调用方的参数：是后台服务在 `hello` 里自报了
    // 一个本壳不会去创建、也不会改权限的根。把 `GP_E_INTERNAL` 那条"去读并修这个文件"
    // 的兜底套在它身上，等于支使 agent 去改一份根本没被碰过的表。能做的动作在 daemon
    // 那一侧：换一个它自己拥有的根重启，或先问清它到底报了哪个根。
    return "the running service named a state root this shell will not create or re-permission, so nothing was read or written by this call: the refused root is named in the message above, so nothing has to be asked again. To see which root the job really starts with, run `launchctl print gui/$(id -u)/com.glasspane.daemon` (read-only — it prints the job's own arguments), and `\"$HOME/Applications/GlassPane Daemon.app/Contents/MacOS/glasspaned\" --state-dir <path> --evidence-stats` echoes that run's `dir` under the root it resolved, which is how to confirm a candidate without writing anything. Then start the service with a directory this install owns (`\"$HOME/Applications/GlassPane Daemon.app/Contents/MacOS/glasspaned\" --state-dir <path>`). Do not repair projects.json for this one — the refusal names a root, not a file, and no path under that root was touched";
  }
  if (code === GP_E_INTERNAL) {
    // The readers come from `registryReaders` — the same sentence the registry's own message
    // prints, because one error must not carry two opposite rules about what a reader can
    // run from (the message used to order a bare `python3`, which a stock macOS has not
    // got, while this remedy insisted on absolute binaries off-PATH-safe).
    return `the projects file is the problem, not your arguments: the message above names its path, so read it with ${registryReaders("<that path>")}; repair or restore the damaged entry, and retry — or set ${FORCE_OVERWRITE_ENV}=1 and call gp_project_set to rebuild the registry from scratch (the unloadable file is moved aside as <path>.unreadable-<id>, never deleted, and every entry still in it is lost). Do not retry the same read-only call unchanged: it will keep failing.`;
  }
  return "check the tool's input schema and retry";
}

/* ------------------------------------------------------------------ *
 * Audit tools (spec v1.3 §10.3): fetch-centred renderers over the frozen
 * daemon method table — `last_evidence {operationId}` (no new daemon method,
 * no schema change). Shared rendering with the Swift engine mirror keeps the
 * HTML/Markdown contract under one golden test set.
 * ------------------------------------------------------------------ */

async function exportEvidence(
  args: Record<string, unknown>,
  context: ToolExecuteContext,
): Promise<ToolResult> {
  const argv = args as ExportEvidenceArgs;
  const render = argv.format === "html" ? renderHTML : renderMarkdown;
  try {
    const raw = await context.engine.call(
      "last_evidence",
      { operationId: argv.operationId },
      context.session.generation,
    );
    const { pack, measuredSchemaVersion } = parseEvidenceFrame(raw);
    await context.turn.acquire();
    try {
      context.session.record(raw);
    } finally {
      context.turn.release();
    }
    return { content: [{ type: "text", text: render(packForReport(pack, measuredSchemaVersion), undefined) }], isError: false };
  } catch (error) {
    return mapAuditError(error);
  }
}

/**
 * The whole `gp_recent_reports` call gets **one** caller-visible ceiling, not
 * one per trail entry.
 *
 * `limit` reaches 20 and each id is its own `last_evidence` round trip, for which
 * the transport will wait up to `CALLER_VISIBLE_CEILING_MS`. Sequentially that is
 * 20 × 50 s of held client — some 1000 s — on the one tool whose purpose is to
 * tell an agent whether the `gp_act` it is standing behind already happened. The
 * client gives up long before that, holds no code and no remedy, and does the one
 * thing B-02's ceiling exists to prevent: it clicks again. So the bound is not a
 * new number but the ceiling the shell already promises for *any* request, spent
 * across the fan-out instead of per round trip. Nothing is lost by answering
 * early: the packs already fetched are rendered, and every id that was not
 * fetched is named in the report rather than left out.
 */
const RECENT_REPORTS_BUDGET_MS = CALLER_VISIBLE_CEILING_MS;

/** One wall-clock bound for a call that makes several engine round trips. */
class CallBudget {
  readonly #startedAt = Date.now();
  #expiry: Promise<"budget"> | null = null;
  #timer: ReturnType<typeof setTimeout> | null = null;

  constructor(private readonly budgetMs: number) {}

  /** True once the whole budget has been spent on the fetches so far. */
  get spent(): boolean {
    return Date.now() - this.#startedAt >= this.budgetMs;
  }

  /**
   * Resolves `"budget"` at the deadline, arming the one timer on first use.
   * Unreferenced, because a tool that has already answered must not be the
   * reason a session's process stays up.
   */
  get expired(): Promise<"budget"> {
    this.#expiry ??= new Promise<"budget">((resolve) => {
      const left = Math.max(this.budgetMs - (Date.now() - this.#startedAt), 0);
      const timer = setTimeout(() => resolve("budget"), left);
      this.#timer = timer;
      timer.unref();
    });
    return this.#expiry;
  }

  /** Releases the timer once the fan-out is over, however it ended. */
  done(): void {
    if (this.#timer !== null) {
      clearTimeout(this.#timer);
      this.#timer = null;
    }
  }
}

/** One `last_evidence` read's outcome, tagged so nothing can reject into a race. */
type RecentReportFetch =
  | { kind: "pack"; pack: EvidencePackReportView }
  | { kind: "missing" }
  | { kind: "failed"; error: unknown };

/**
 * How much of one trail id a report prints.
 *
 * An id that reached the trail from a daemon frame can be any string, and the
 * report is one text part: unbounded, twenty of them are a payload this shell
 * then refuses to deliver (`MAX_FRAME_BYTES`), which is a worse outcome than a
 * truncated name.
 */
const RENDERED_ID_MAX_CHARS = 64;

/** Markdown structure characters: none of them occurs in an accepted id. */
const MARKDOWN_STRUCTURE_CHARS = /[`|[\]<>#*\\]/g;

/**
 * One string that did not come from this shell's own vocabulary, bounded and
 * neutralised for the report it is about to appear in.
 *
 * Two renderings, and each half is load-bearing on its own: an HTML report is
 * consumed by something that parses tags, so `&` and `<` have to come back as
 * entities; a Markdown report is consumed by something that parses headings,
 * emphasis and tables, so a `#`, a `*` or a backtick would restructure it. An
 * accepted operationId contains none of those characters, which is why bounding
 * and neutralising cost the normal case nothing.
 */
function renderForeign(text: string, format: "html" | "markdown"): string {
  const bounded = text.length <= RENDERED_ID_MAX_CHARS
    ? text
    : `${text.slice(0, RENDERED_ID_MAX_CHARS)}…+${text.length - RENDERED_ID_MAX_CHARS} more chars`;
  const stripped = bounded.replace(/[\u0000-\u001f\u007f]/g, "·");
  return format === "html"
    ? escapeHTML(stripped)
    : stripped.replace(MARKDOWN_STRUCTURE_CHARS, "·");
}

/**
 * The sentence `audit-session.ts` cannot supply for a trail entry whose
 * provenance record is missing.
 *
 * Unreachable by construction: `record()` pushes an id and sets its provenance in
 * the same pass, the eviction past `AUDIT_HISTORY_LIMIT` and `restart()` delete
 * both, and {@link readTrail} reads the pair inside one trail turn. It exists
 * because the only alternative default is to print the id with no caveat at all,
 * and "no caveat" is what this shell means by *verified*.
 */
const PROVENANCE_UNREADABLE_NOTE = "this session's trail lists the id but holds no provenance record for it, so "
  + "nothing here confirms how it arrived — treat it as unverified, not as verified";

/** True when a trail entry may not be presented as a confirmed one. */
function isUnverifiedProvenance(provenance: TrailProvenance | null | undefined): boolean {
  return provenance !== undefined && provenance !== "in-order";
}

/**
 * The trail's own account of how an id arrived, in a form the report may carry.
 * `null`/`"in-order"` print nothing: the note is a caveat, and putting one beside
 * the entry the trail *can* call verified would tell an agent to distrust the one
 * id that is not a guess.
 *
 * The text is the existing `TRAIL_PROVENANCE_NOTES` literal, verbatim, so the
 * report cannot drift from the mechanism it describes. Neither literal carries a
 * Markdown structure character or an HTML metacharacter today, and the HTML arm
 * escapes it anyway: a future edit to those strings then cannot restructure a
 * report.
 */
function provenanceNoteText(
  provenance: TrailProvenance | null | undefined,
  format: "html" | "markdown",
): string | null {
  // Written as the narrowing the compiler needs rather than as a call to
  // {@link isUnverifiedProvenance}, which is the same predicate but returns a
  // plain `boolean` and so leaves `provenance` typed as possibly `undefined` on the
  // line that indexes `TRAIL_PROVENANCE_NOTES` with it. Keep the two in agreement:
  // the predicate decides which ids get a caveat, this decides what the caveat says.
  if (provenance === undefined || provenance === "in-order") {
    return null;
  }
  const raw = provenance === null ? PROVENANCE_UNREADABLE_NOTE : TRAIL_PROVENANCE_NOTES[provenance];
  return format === "html" ? escapeHTML(raw) : raw;
}

/** One trail id as it appears in a report, caveat attached when it has one. */
function renderTrailId(
  id: string,
  format: "html" | "markdown",
  provenance: TrailProvenance | null | undefined = undefined,
): string {
  const shown = renderForeign(id, format);
  const note = provenanceNoteText(provenance, format);
  return note === null ? shown : `${shown} (${note})`;
}

/**
 * A list of trail ids as it appears in a report.
 *
 * Annotated entries are separated with `; ` rather than `, ` because the caveat
 * itself is a sentence with commas in it, and a comma-joined list of two annotated
 * ids reads as one id with two notes. The unannotated case keeps its exact bytes.
 */
function renderTrailIds(
  ids: readonly string[],
  format: "html" | "markdown",
  provenanceOf?: (id: string) => TrailProvenance | null,
): string {
  const parts = ids.map((id) => renderTrailId(id, format, provenanceOf?.(id)));
  const annotated = ids.some((id) => isUnverifiedProvenance(provenanceOf?.(id)));
  return parts.join(annotated ? "; " : ", ");
}

/**
 * The caveat printed above a rendered pack, in the report's own body rather than
 * only in its lists: the pack title *is* the operationId, so a reader who scrolls
 * straight to the evidence has to meet the caveat there too.
 */
function provenanceBanner(
  id: string,
  provenance: TrailProvenance | null | undefined,
  format: "html" | "markdown",
): string {
  const note = provenanceNoteText(provenance, format);
  if (note === null) {
    return "";
  }
  const sentence = `${renderTrailId(id, format)} is listed as unverified, not as confirmed: ${note}`;
  return format === "html"
    ? `<p class="gp-trail-unverified">${sentence}</p>`
    : `> ${sentence}`;
}

/**
 * One error line as a partial report prints it — not an id, so it must not go
 * through {@link renderForeign}. That renderer caps at `RENDERED_ID_MAX_CHARS`
 * and folds `|` into `·`, both designed for bounded trail ids; applied to a
 * fetch-failure line it truncates the remedy and destroys the `| remedy:`
 * separator `describeFetchFailure` just restored (review 2026-10-09 finding 5).
 * Text-only escaping stays: control characters are neutralised, HTML entities are
 * escaped for the HTML report, and Markdown structure is folded except the `|`
 * that carries the remedy — a report line cannot restructure the contract field.
 */
function renderErrorLine(text: string, format: "html" | "markdown"): string {
  const stripped = text.replace(/[\u0000-\u001f\u007f]/g, "·");
  return format === "html"
    ? escapeHTML(stripped)
    : stripped.replace(/[`[\]<>#*\\]/g, "·");
}

/**
 * One fetch failure, in the one line a partial report has room for.
 * Exported for `test/shell-2026-defects.test.mjs`, which pins the
 * `{code, message, remedy}` shape of the fallback arm: that arm is what a
 * non-daemon, non-shape error reaches, and a two-field string there is an error
 * frame leaving the shell with no next move.
 */
export function describeFetchFailure(error: unknown): string {
  if (error instanceof EngineCallError) {
    // The daemon's remedy travels with its code and message. This used to render
    // `${code}: ${message}` and drop the third field, so a partial report carried
    // an error with no `{code, message, remedy}` shape — the one invariant every
    // other site in this file keeps, and the reason an agent reading a failed
    // fetch has an next move rather than a diagnosis (review 2026-10-09 finding 5).
    return formatToolErrorShape(error.toBody());
  }
  const mapped = mapEvidenceReadError(error);
  if (mapped !== undefined) {
    const [first] = mapped.content;
    if (first !== undefined && first.type === "text") {
      return first.text;
    }
    // A mapped refusal whose content carries no text part would otherwise put a bare
    // sentence into a partial report: `{code, message, remedy}` is the one shape every
    // error in this file keeps, and a two-field string leaves the reader with a verdict
    // and no next move.
    return formatToolError(
      GP_E_INTERNAL,
      "a mapped evidence-read refusal reached gp_recent_reports without any text part, so its own message could not be carried",
      "read that operation on its own with gp_last_evidence {operationId}, which reports its own fault in the three-field shape; do not re-run gp_act",
    );
  }
  return formatToolError(
    GP_E_INTERNAL,
    String(error),
    "a fetch inside gp_recent_reports failed for a reason that is neither a daemon error frame nor an evidence-shape "
    + "refusal, so this shell cannot name the cause from here. Read that operation on its own with "
    + "gp_last_evidence {operationId} — it answers inside its own deadline and reports the fault by itself — or ask "
    + "again with a smaller limit. Do not re-run gp_act to regenerate what the trail already holds",
  );
}

async function recentReports(
  args: Record<string, unknown>,
  context: ToolExecuteContext,
): Promise<ToolResult> {
  const argv = args as RecentReportsArgs;
  // The trail read is the reason this tool is trail-scoped: it has to see the
  // operations admitted before it, and answering from the state *before* an
  // outstanding `gp_act` is what makes an agent repeat that act. The turn is
  // released right after the read — the evidence fetches below do not touch the
  // trail, and queueing them behind this turn would make every later evidence
  // tool wait on daemon round trips that are none of its business.
  const entries = await readTrail(context.session, context.turn, argv.limit);
  const ids = entries.map((entry) => entry.id);
  // Read once, in the trail turn, and then only ever looked up by id: the report
  // lists these ids, so each listing owes the reader the trail's own account of how
  // the id got in. An id attributed only by arrival order is otherwise fetched,
  // rendered and listed exactly like one the daemon confirmed by echoing its
  // request id, and an agent stops re-checking it (R10-中2, reporting half).
  const trailProvenance = new Map(entries.map((entry) => [entry.id, entry.provenance] as const));
  const provenanceOf = (id: string): TrailProvenance | null => trailProvenance.get(id) ?? null;
  if (ids.length === 0) {
    return {
      content: [{ type: "text", text: formatToolError(
        GP_E_NO_EVIDENCE,
        "no operations recorded in this session",
        "run gp_act / gp_assert_element first, then retry gp_recent_reports",
      ) }],
      isError: true,
    };
  }

  // The trail is written from *any* daemon frame: `EvidenceAuditSession.record`
  // collects every string-valued `operationId`/`evidenceId` it finds, with no
  // shape check of its own (it must not invent one — the frames it reads are the
  // daemon's). So an id can reach here that `gp_last_evidence`'s own
  // `operationId` rule would reject, and the HTTP half has always checked
  // (`http-gateway.ts` `OPERATION_ID_PATTERN`). Asking the daemon for one costs a
  // round trip to be told `GP_E_BAD_PARAMS`, and — because a hard error used to
  // abort this call outright — it threw away every pack already fetched, which is
  // the one outcome that leaves the agent holding nothing and re-running the act
  // the report was opened to check on. Validate the shape *before* spending the
  // request, report the rejects, never send them.
  const rejected: string[] = [];
  const sendable: string[] = [];
  for (const id of ids) {
    (OPERATION_ID_PATTERN.test(id) ? sendable : rejected).push(id);
  }
  const format = argv.format === "html" ? ("html" as const) : ("markdown" as const);
  const rejectedClause = (count: number) => `rejected ${count} trail ${count === 1 ? "entry" : "entries"}`
    + ` whose operationId is not one this shell sends (must match op_ + 26 Crockford base32 characters): `;
  if (sendable.length === 0) {
    return {
      content: [{ type: "text", text: formatToolError(
        GP_E_INTERNAL,
        `gp_recent_reports sent no request: all ${ids.length} ${ids.length === 1 ? "id" : "ids"} in this session's trail `
        + "are shaped like operationIds the daemon would reject, so this shell refused them before the wire: "
        + renderTrailIds(rejected, format, provenanceOf),
        "these ids were harvested from engine reply frames, so the disagreement is between the daemon and the id "
        + "grammar this shell publishes, not in your arguments, and nothing here can repair one: gp_last_evidence "
        + "and gp_export_evidence apply the same rule, so an id rejected here cannot be fetched from there either. "
        + "Re-run gp_act / gp_assert_element only for work that genuinely has not happened — the operations behind "
        + "these ids are recorded in the trail, and this call reporting them unusable is not evidence that they did "
        + "not run",
      ) }],
      isError: true,
    };
  }

  // Fetch each trail id; the daemon's bounded history may have evicted it or the
  // engine may have restarted, so per-item misses are skipped with a note
  // instead of failing the whole report — and the whole fan-out is bounded by
  // RECENT_REPORTS_BUDGET_MS, so an id the budget could not reach is named as not
  // fetched rather than dropped from the report or waited on without bound.
  const packs: Array<{ id: string; pack: EvidencePackReportView }> = [];
  const skipped: string[] = [];
  const notFetched: string[] = [];
  /** One id the daemon answered with something that is not "no evidence". */
  let hardFailure: {
    id: string;
    line: string;
    mapped: ToolResult;
  } | null = null;
  const fetchOne = async (id: string): Promise<RecentReportFetch> => {
    try {
      // The per-id fetches are reads, but they still carry the generation: a
      // late reply to one of them must not be written into a successor app's
      // trail either.
      const raw = await context.engine.call(
        "last_evidence",
        { operationId: id },
        context.session.generation,
      );
      const parsed = parseEvidenceFrame(raw);
      return { kind: "pack", pack: packForReport(parsed.pack, parsed.measuredSchemaVersion) };
    } catch (error) {
      if (error instanceof EngineCallError && error.code === GP_E_NO_EVIDENCE) {
        return { kind: "missing" };
      }
      // Tagged, never rethrown: this promise is raced against the budget, and a
      // rejection the race has already lost would surface as an unhandled
      // rejection instead of as this call's answer.
      return { kind: "failed", error };
    }
  };

  const budget = new CallBudget(RECENT_REPORTS_BUDGET_MS);
  try {
    for (const [index, id] of sendable.entries()) {
      if (budget.spent) {
        notFetched.push(...sendable.slice(index));
        break;
      }
      const settled = await Promise.race([fetchOne(id), budget.expired]);
      if (settled === "budget") {
        // The read in flight is dropped here, and with it every id that had not
        // been sent: they stay named in the report, because the daemon may still
        // be answering the one in flight — precisely what an agent has to know
        // before it decides whether the action behind it needs doing again.
        notFetched.push(...sendable.slice(index));
        break;
      }
      if (settled.kind === "pack") {
        packs.push({ id, pack: settled.pack });
      } else if (settled.kind === "missing") {
        skipped.push(id);
      } else {
        // The fan-out stops — this shell is not going to keep asking a daemon
        // that answers with an unexpected error — but the packs already in hand
        // do not go with it. Everything the call did manage to read is rendered,
        // and the id that failed is named with the answer it got.
        hardFailure = {
          id,
          line: describeFetchFailure(settled.error),
          mapped: mapAuditError(settled.error),
        };
        notFetched.push(...sendable.slice(index + 1));
        break;
      }
    }
  } finally {
    budget.done();
  }

  if (packs.length === 0 && hardFailure !== null) {
    // Nothing could be rendered, so the daemon's own answer is the whole of this
    // call's information and goes out under its own code — the same answer the
    // call gave before the packs were made to survive a failure, with the ids it
    // never reached appended so that a partial fetch is never read as a full one.
    const [first] = hardFailure.mapped.content;
    const base = first !== undefined && first.type === "text"
      ? first.text
      : formatToolError(
        GP_E_INTERNAL,
        "the evidence read failed",
        "the fetch mapped to an answer this shell could not render as text, so no more than the failure itself is "
        + "known here. Read the operation on its own with gp_last_evidence {operationId}, which reports its own "
        + "fault with a remedy, or ask again with a smaller limit. Do not re-run gp_act to regenerate what the "
        + "trail already holds",
      );
    const extras: string[] = [];
    if (notFetched.length > 0) {
      extras.push(`${notFetched.length} further ${notFetched.length === 1 ? "entry" : "entries"} never fetched: `
        + renderTrailIds(notFetched, format, provenanceOf));
    }
    if (rejected.length > 0) {
      extras.push(`${rejectedClause(rejected.length)}${renderTrailIds(rejected, format, provenanceOf)}`);
    }
    return {
      content: [{
        type: "text",
        text: extras.length === 0 ? base : `${base}\n> ${extras.join("; ")}`,
      }],
      isError: true,
    };
  }

  if (packs.length === 0 && notFetched.length > 0) {
    // Not "no evidence": the operations are recorded and this call ran out of the
    // wait it allows itself. Answering GP_E_NO_EVIDENCE here would tell an agent
    // its actions produced nothing, which is the one reading that makes it re-run
    // the act they came from.
    return {
      content: [{ type: "text", text: formatToolError(
        GP_E_ENGINE_TIMEOUT,
        `gp_recent_reports fetched no pack inside its ${RECENT_REPORTS_BUDGET_MS}ms budget: ${notFetched.length} of ${ids.length} trail ${ids.length === 1 ? "entry" : "entries"} went unanswered (${renderTrailIds(notFetched, format, provenanceOf)})`,
        "the operations are recorded and the daemon may still be answering; ask for fewer at once with a smaller limit (gp_recent_reports advertises 1…20), or read one operation with gp_last_evidence {operationId} / gp_export_evidence {operationId}, each of which answers inside its own deadline. Do not re-run gp_act to regenerate what the trail already holds",
      ) }],
      isError: true,
    };
  }

  if (packs.length === 0) {
    // Every id this shell *sent* came back `GP_E_NO_EVIDENCE`. That is the daemon saying
    // its bounded history holds no pack for the id — it is *not* a statement that the
    // operation never ran, and the trail this report was built from is this session's own
    // record that those calls were admitted. The sentence this branch used to carry stated
    // a cause nothing here measures ("the engine may have restarted") and its remedy ordered
    // "re-run gp_act", i.e. a second press of an action the trail already records as
    // performed, which contradicts the timeout branch above and the failure note below, both
    // of which forbid exactly that (review 2026-10-09 finding 4).
    //
    // The denominator is the sendable count, not `ids.length` (2026-10-24 review, B3): the
    // trail can carry ids this shell refused to put on the wire at all, and an answer built
    // on `ids.length` reported a daemon reply for a request that was never made — while
    // `rejected`, which is the only true account of those ids, vanished from this branch.
    // The other branch of the same function (nothing fetched) already hangs the rejected
    // clause on its own answer; this one owes the reader the same shape.
    const asked = skipped.length;
    const rejectClause = rejected.length === 0
      ? ""
      : `. ${rejectedClause(rejected.length)}${renderTrailIds(rejected, format, provenanceOf)} were never sent, so the daemon `
        + "has no opinion about them and nothing here reports one";
    return {
      content: [{ type: "text", text: formatToolError(
        GP_E_NO_EVIDENCE,
        `no pack is reachable in the daemon history for any of the ${asked} ${asked === 1 ? "operation" : "operations"} `
        + `this shell sent: each was answered GP_E_NO_EVIDENCE (${renderTrailIds(skipped, format, provenanceOf)})${rejectClause}`,
        "these operations are recorded in this session's trail, and the daemon holding no pack for them is a fact about its bounded history, not evidence that they did not run — this call measured nothing about a restart, so no cause is claimed here. Read one of them by id with gp_last_evidence {operationId} / gp_export_evidence {operationId}, or ask again with a smaller limit (gp_recent_reports advertises 1…20). Do not re-run gp_act to regenerate what the trail already holds",
      ) }],
      isError: true,
    };
  }

  const render = format === "html" ? renderHTML : renderMarkdown;
  const header = format === "html"
    ? `<h1>GlassPane recent reports (${packs.length})</h1>`
    : `# GlassPane recent reports (${packs.length})`;
  // Every dynamic value that reaches one of these notes has already been through
  // {@link renderForeign}, so the note itself only assembles safe pieces.
  const note = (className: string, sentence: string) => format === "html"
    ? `<p class="${className}">${sentence}</p>`
    : `> ${sentence}`;
  const skipNote = skipped.length === 0
    ? ""
    : note("gp-skipped", `skipped ${skipped.length} unreachable ${skipped.length === 1 ? "entry" : "entries"}: ${renderTrailIds(skipped, format, provenanceOf)}`);
  // A budget stop is a different fact from an unreachable entry: the daemon may
  // be answering these right now, so they are named as not fetched, with the
  // wait that ran out, and never folded into the "unreachable" count.
  const unfetchedNote = notFetched.length === 0 ? "" : format === "html"
    ? `<p class="gp-not-fetched">not fetched within this report's ${RECENT_REPORTS_BUDGET_MS}ms wait: ${notFetched.length} ${notFetched.length === 1 ? "entry" : "entries"} left unanswered: ${renderTrailIds(notFetched, format, provenanceOf)}. Fetch one by id with gp_last_evidence, or ask again with a smaller limit</p>`
    : `> not fetched within this report's ${RECENT_REPORTS_BUDGET_MS}ms wait: ${notFetched.length} ${notFetched.length === 1 ? "entry" : "entries"} left unanswered: ${renderTrailIds(notFetched, format, provenanceOf)}. Fetch one by id with gp_last_evidence, or ask again with a smaller limit`;
  // Ids this shell refused to send are reported as *rejected*, in their
  // neutralised form, and never as "unreachable": the daemon was never asked, so
  // it has no opinion about them, and an agent reading "unreachable" goes looking
  // for evidence that was never addressable.
  const rejectNote = rejected.length === 0
    ? ""
    : note("gp-rejected", `${rejectedClause(rejected.length)}${renderTrailIds(rejected, format, provenanceOf)}. They were not sent, so nothing was lost by their absence here: gp_last_evidence validates an id the same way before it asks`);
  const failureNote = hardFailure === null
    ? ""
    : note("gp-fetch-failed", `the report stops here: ${renderTrailId(hardFailure.id, format, provenanceOf(hardFailure.id))} failed with `
      + `${renderErrorLine(hardFailure.line, format)}. The ${packs.length} ${packs.length === 1 ? "pack" : "packs"} above were fetched and are `
      + "rendered; read the failed one on its own with gp_last_evidence {operationId}. Do not re-run gp_act to "
      + "regenerate what the trail already holds");
  const separator = format === "html" ? "\n<hr>\n" : "\n\n---\n";
  // The caveat travels with the pack it qualifies, not only with the lists above:
  // a pack's own title is the operationId, so an agent that jumps straight to the
  // evidence would otherwise read an inferred operation as a confirmed one.
  const body = packs
    .map(({ id, pack }) => {
      const banner = provenanceBanner(id, provenanceOf(id), format);
      const rendered = render(pack, undefined);
      return banner === "" ? rendered : `${banner}\n${rendered}`;
    })
    .join(separator);

  const sections: string[] = [header];
  for (const section of [rejectNote, skipNote, unfetchedNote, failureNote]) {
    if (section !== "") {
      sections.push(section);
    }
  }
  sections.push(body);
  return { content: [{ type: "text", text: sections.join("\n") }], isError: false };
}

/**
 * Error mapping shared by the audit tools (spec v1.3 §10.3 / P0 §3.4).
 *
 * `engineMethod` names the engine request the audit tool was making when the fault
 * arose (`last_evidence` for both callers today), because the remedy has to know
 * whether repeating this call is a read or a re-issue — the tool's own pseudo-method
 * `recent_reports` appears in no classification list and would answer "safe to
 * repeat" for a call whose inner frame was an `act`.
 */
function mapAuditError(error: unknown, engineMethod = "last_evidence"): ToolResult {
  if (error instanceof EngineCallError) {
    return {
      content: [{ type: "text", text: formatToolErrorShape(error.toBody()) }],
      isError: true,
    };
  }
  const evidenceFailure = mapEvidenceReadError(error);
  if (evidenceFailure !== undefined) {
    return evidenceFailure;
  }
  return {
    content: [{ type: "text", text: formatToolError(
      GP_E_INTERNAL,
      reportInternalFault(`an engine call for ${engineMethod}`, error).wire,
      shellFaultRemedy(engineMethod),
    ) }],
    isError: true,
  };
}

// Re-exported types for dispatch/tests.
export type { Selector, Action, AssertionProperty };


/**
 * The engine view handed to one tool: the same client, with one kind of error's
 * remedy rewritten from this tool's own advertised schema.
 *
 * The transport can only state the fact (a reply did not fit one frame). Which
 * parameters could make the next reply smaller belongs to the tool contract, and
 * includes knobs the caller never sent — `gp_observe` without `maxDepth` still
 * has `maxDepth`. `Object.create` keeps the real client (its pending map, its
 * sinks, its reconnecting transport) on the prototype chain and shadows exactly
 * one method, so wrapping cannot lose state or invent a fake client.
 *
 * The rewrite is not one sentence for every tool, and not one error either:
 * a request whose re-issue changes the user's screen gets the no-retry advice
 * instead of the narrowing advice, because "retry with a narrower X" is an
 * instruction to perform that change a second time. And a reply that never came
 * back is a different fact from a reply that came back too big, so
 * `GP_E_ENGINE_TIMEOUT` is rewritten too — for the tools that advertise a knob
 * the transport cannot see ({@link toolAuthorsTimeoutAdvice}). See
 * {@link replayUnsafePayloadAdvice} and {@link slowReplyAdvice}.
 *
 * `toolArgs` are the arguments the *agent* sent, which for an orchestrated tool
 * are not the params of the frame that failed: `gp_recent_reports` asks
 * `last_evidence` per id, so its `limit` — the one number the caller can still
 * lower — appears nowhere on the wire.
 */
export function engineWithPayloadAdvice(
  engine: EngineJsonRpcClient,
  spec: ToolSpec,
  toolArgs: Record<string, unknown> = {},
): EngineJsonRpcClient {
  const wrapped = Object.create(engine) as EngineJsonRpcClient;
  Object.defineProperty(wrapped, "call", {
    value: (method: string, params?: Record<string, unknown>, correlation?: number): Promise<unknown> =>
      engine.call(method, params, correlation).catch((error: unknown) => {
        if (!(error instanceof EngineCallError)) {
          throw error;
        }
        // The agent's own arguments are the ones it could change, and an
        // orchestrated tool's inner request does not carry them:
        // `gp_recent_reports` fetches `{operationId}` per id, so reading only
        // the frame's params misses a `limit` the caller already sent. The
        // request's own values win where both name one.
        const asked = { ...toolArgs, ...params ?? {} };
        if (error.code === GP_E_PAYLOAD_TOO_LARGE) {
          // One gate for three kinds of request, and the same predicate the timeout rewrite
          // uses: `snapshot` is neither replay-unsafe nor free to re-send, and answering its
          // dropped reply with "retry with a smaller maxDepth" was an order the other half
          // of this file refuses (2026-10-24 review, B4).
          throw new EngineCallError(
            error.code,
            error.message,
            payloadOverflowAdvice(spec, method, asked),
          );
        }
        if (
          error.code === GP_E_ENGINE_TIMEOUT
          && toolAuthorsTimeoutAdvice(spec, method, asked)
        ) {
          throw new EngineCallError(error.code, error.message, slowReplyAdvice(spec, asked));
        }
        throw error;
      }),
  });
  return wrapped;
}
