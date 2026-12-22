#!/usr/bin/env node
/**
 * surface-semantics.mjs — the grep-able half of the iron law that LOC alone
 * cannot express: a tool surface must not *judge* evidence.
 *
 * WHY. specs/GlassPane_Harness_Fork_调研与方案_v0.1.md §3-1 measured that the
 * "<10% code" law had no meter, and fixed that with `tool-surface.mjs`. But the
 * same section recorded the other half as still open (§9-6): the law's semantic
 * content — "工具面不得自行判定证据语义" — where a surface that computes its own
 * threshold, its own pixel verdict, or its own pass/fail string has moved the
 * judgement out of the engine and into a shell. That failure is invisible to
 * every existing gate: the code compiles, the tests pass, and the surface just
 * grew a second source of truth.
 *
 * CALIBER (recorded in the golden so the check is reproducible):
 *   surface A  every *.ts under mcp-shell/src
 *   surface B  the fork's evidence-handling files: packages/opencode/src/tool/
 *              glasspane/** plus packages/opencode/src/plugin/glasspane-*.ts
 *              (the plugin layer transcribes engine/kernel facts — a verdict
 *              synthesized there is the same defect one layer later) plus the
 *              session row renderer, packages/tui/src/routes/session/index.tsx —
 *              the file that turns evidence into the words a person reads, so it is
 *              the surface most able to move a verdict out of the engine unnoticed
 *   comments   stripped before matching (prose may discuss pass/fail; code may not
 *              *compute* it)
 *   strings    kept for the verdict-literal rule, stripped for the comparison
 *              rules — a number written in a sentence is documentation, a
 *              comparison in code against a decimal is a threshold
 *
 * RULES
 *   threshold-comparison    `<`/`<=`/`>`/`>=` against a decimal literal, in either
 *                           operand order (`ratio > 0.5` and `0.5 < ratio` are the
 *                           same threshold); integers stay out of the caliber — a `> 0`
 *                           on a count is not an evidence threshold
 *   verdict-synthesis       pass/fail chosen by a ternary or an equality test in
 *                           code (an object field like `status: "failed"` is a
 *                           write's own status, not a verdict about the app)
 *   evidence-field-compare  a comparison involving an engine evidence field
 *                           (pixel ratio, attribution, circuit breaker, …);
 *                           `!== undefined`/`!= null` presence checks stay legal
 *
 * MODES
 *   --record  write harness/contracts/surface-semantics.json (the baseline)
 *   --check   fail if any (file, rule) count grew past the baseline, or if a
 *             file that is not in the baseline carries hits, or if the scan
 *             found nothing to scan
 *   both      run the positive controls first and refuse to report a clean
 *             surface on a rule that cannot fire
 *
 * This is a ratchet, not a ban: a legitimate hit can be recorded in the same
 * commit and is then visible in review. Removing hits is always allowed.
 *
 * Exit codes: 0 ok, 1 drift, 2 cannot measure.
 */
import { existsSync, lstatSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs"
import { execFileSync } from "node:child_process"
import path from "node:path"
import { fileURLToPath } from "node:url"

const here = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(here, "..", "..")
const goldenFile = path.join(repoRoot, "harness", "contracts", "surface-semantics.json")
const mode = process.argv.includes("--record") ? "record" : "check"

const RULES = [
  {
    id: "threshold-comparison",
    scope: "arithmetic",
    why: "a decimal literal on either side of a comparison is a threshold; thresholds belong to the engine",
    // Both operand orders. The caliber is unchanged — a *decimal* literal only, never
    // an integer (`> 0` on a count is not an evidence threshold, and widening it would
    // flood the baseline). The first alternative is the literal on the right
    // (`ratio > 0.5`, the form this rule used to match alone); the second is the literal
    // on the left (`0.5 < ratio`, `0.02 <= pack.changedPixelRatio`), which hit zero
    // before and let a surface hide a threshold behind nothing but an operand swap.
    count: (text) => (text.match(/(?:[<>]=?|={2,3})\s*\d*\.\d+|\d*\.\d+\s*(?:[<>]=?|={2,3})/g) ?? []).length,
  },
  {
    id: "verdict-synthesis",
    scope: "code",
    why: "pass/fail chosen by a ternary or an equality test is a verdict the surface synthesized; subjects named status/state (a write's own bookkeeping) are excluded, and engine-provided verdict fields are covered by evidence-field-compare's transcription exception instead",
    count: (text) => countVerdictSynthesis(text),
  },
  {
    id: "evidence-field-compare",
    scope: "arithmetic",
    why: "comparing an engine evidence field moves its interpretation into the shell (`!== undefined` is a presence check and is excluded — absence must stay sayable)",
    count: (text) => countEvidenceCompare(text),
  },
]

/** Field-vs-value comparisons, with the value in hand so presence checks (`undefined`/`null`) can be excluded honestly. */
function countEvidenceCompare(text) {
  // Both operand orders. The same lesson `threshold-comparison` was widened for: a
  // surface could write `0.5 <= pack.changedPixelRatio` and hide the comparison behind
  // nothing but an operand swap, while this rule — whose whole purpose is to say that
  // comparing an evidence field moves its interpretation into the shell — reported 0.
  // The first alternative is the field on the left; the second is the field on the
  // right (`0.5 <= pack.changedPixelRatio`). The capture keeps the value on hand so the
  // presence-check exclusion still works in both orders.
  const re =
    /(?:changedPixelRatio|pixelDiff|pixelChanged|actConfirmed|axChanged|attribution|circuitBreaker|confidence|outcome)\s*(?:[<>]=?|={2,3}|!={1,2})\s*([^\n;,)]*)|(?:[<>]=?|={2,3}|!={1,2})\s*([^\n;,)]*)\s*(?:changedPixelRatio|pixelDiff|pixelChanged|actConfirmed|axChanged|attribution|circuitBreaker|confidence|outcome)/g
  let count = 0
  let match
  while ((match = re.exec(text)) !== null) {
    const value = (match[1] ?? match[2] ?? "").trim()
    if (/^(?:undefined|null)\b/.test(value)) continue
    count++
  }
  return count
}

/**
 * Verdict literals, judged by their *subject*: `x.status !== "failed"` is bookkeeping, `ok ? "pass" : "fail"` is synthesis.
 *
 * Two literal shapes are counted, and the count is the number of verdict literals chosen:
 *  - a full ternary `cond ? "<verdict>" : "<verdict>"` is **both** arms — 2. Counting only the
 *    `?` arm (the earlier regex) let a surface grow a false-arm verdict on every ternary while the
 *    recorded count moved by at most one per ternary: `ok ? "passed" : "failed"` scored 1, so the
 *    `: "failed"` half was invisible to the very meter built to catch it. Matching the whole
 *    `? … : …` as one unit also keeps the object-literal `: "failed"` (a discriminated-union member
 *    like `{ kind: "failed"; error }`) OUT — that `:` is not a ternary's, and a bare `:\s*` prefix
 *    (the naive widening) false-counted four such property `:`s in mcp-shell today;
 *  - an equality test `=== "<verdict>"` / `!== "<verdict>"` is one chosen literal — 1.
 * The subject-exclusion is applied at the `?`/operator position so `status ? … : …` stays bookkeeping.
 */
function countVerdictSynthesis(code) {
  const isBookkeeping = (before) => {
    const subject = (before.match(/([A-Za-z_$][\w$]*(?:\s*\.\s*[A-Za-z_$][\w$]*)*)\s*$/)?.[1] ?? "").replace(/\s+/g, "")
    return subject === "status" || subject === "state" || subject.endsWith(".status") || subject.endsWith(".state")
  }
  let count = 0
  let match
  const ternary = /\?\s*(["'`])([Pp][Aa][Ss][Ss](?:[Ee][Dd])?|[Ff][Aa][Ii][Ll](?:[Ee][Dd])?)\1\s*:\s*(["'`])([Pp][Aa][Ss][Ss](?:[Ee][Dd])?|[Ff][Aa][Ii][Ll](?:[Ee][Dd])?)\3/g
  while ((match = ternary.exec(code)) !== null) {
    if (isBookkeeping(code.slice(0, match.index))) continue
    count += 2
  }
  const equality = /(?:===?\s*|!==?\s*)(["'`])([Pp][Aa][Ss][Ss](?:[Ee][Dd])?|[Ff][Aa][Ii][Ll](?:[Ee][Dd])?)\1/g
  while ((match = equality.exec(code)) !== null) {
    if (isBookkeeping(code.slice(0, match.index))) continue
    count += 1
  }
  return count
}

function die(code, msg) {
  console.error(`surface-semantics: ${msg}`)
  process.exit(code)
}

function walk(dir, out = []) {
  if (!existsSync(dir)) return out
  for (const entry of readdirSync(dir).sort()) {
    if (entry === "node_modules" || entry === "dist") continue
    const full = path.join(dir, entry)
    if (lstatSync(full).isDirectory()) walk(full, out)
    else out.push(full)
  }
  return out
}

/** Comments carry the *rules*; only code can break them. */
function stripComments(text) {
  return text.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|[^:])\/\/[^\n]*/g, "$1")
}

/** For comparison rules, literals are documentation, not arithmetic. */
function stripStrings(text) {
  return text.replace(/"(?:[^"\\]|\\.)*"/g, '""').replace(/'(?:[^'\\]|\\.)*'/g, "''").replace(/`(?:[^`\\]|\\.)*`/g, "``")
}

const surfaces = {
  mcpShell: {
    caliber: "every *.ts under mcp-shell/src",
    files: walk(path.join(repoRoot, "mcp-shell", "src")).filter((f) => f.endsWith(".ts")),
  },
  fork: {
    caliber:
      "fork evidence-handling files: src/tool/glasspane/** + src/plugin/glasspane-*.ts + packages/tui/src/routes/session/index.tsx",
    files: [
      ...walk(path.join(repoRoot, "harness", "glasspane-harness", "packages", "opencode", "src", "tool", "glasspane")),
      ...walk(path.join(repoRoot, "harness", "glasspane-harness", "packages", "opencode", "src", "plugin")).filter(
        (f) => path.basename(f).startsWith("glasspane-") && f.endsWith(".ts"),
      ),
      // The row renderer is where evidence becomes the words a person reads, so the verdict
      // rule has to reach it: a synthesizer living only here was invisible to the meter built
      // to catch synthesizers.
      path.join(
        repoRoot,
        "harness",
        "glasspane-harness",
        "packages",
        "tui",
        "src",
        "routes",
        "session",
        "index.tsx",
      ),
    ].filter((f) => /\.(ts|tsx)$/.test(f) && existsSync(f)),
  },
}

/**
 * A positive control, per rule, inside the ruler: a known judgement handed to the rule's own
 * predicate that must produce a hit. Without it a `count()` neutered to return 0 keeps every
 * surface green forever, and the golden's empty `hits` proves nothing about what was measured.
 * Samples live here, never in the surfaces they police.
 */
const CONTROLS = [
  { id: "threshold-comparison", judgement: "const ready = coverageRatio > 0.9" },
  {
    id: "verdict-synthesis",
    judgement: 'const label = ok ? "passed" : "failed"',
    // EXACTLY 2, not merely ≥1: the ternary picks a verdict from BOTH arms, so a regex that
    // scores only the `?` arm (the earlier defect) reads 1 here and this control goes red — the
    // fixed point for "the false arm of a ternary is a verdict too". A neutered-to-0 predicate
    // still trips the `fired === 0` check above; this pins the count the rule must produce.
    exact: 2,
  },
  {
    id: "evidence-field-compare",
    // Both operand orders, pinned as two controls: the field-on-left form that used to be the
    // only one, and the value-on-left form (`0.5 <= pack.changedPixelRatio`) that widening this
    // rule to the sibling's caliber exists to catch. A control that only names one order would
    // prove the rule could fire and still let the other order stay a silent 0.
    judgement: "if (pack.changedPixelRatio >= 0.5) return",
    judgements: ["if (0.5 <= pack.changedPixelRatio) return"],
  },
]

/**
 * The two views of one file's bytes that every rule is judged against, in one place.
 *
 * The positive controls used to compose these themselves — `stripStrings(control.judgement)` for the
 * arithmetic rules and the raw sample for the code rules — so a control proved the predicate could
 * fire on a string the production scan would never hand it. A comment containing `> 0.9` is exactly
 * that case: `stripComments` removes it in the real path, and the control never went through
 * `stripComments` at all, so the control could stay green while the rule fired only on comments.
 * Sharing the function is the fix; a second copy of the composition would drift the same way.
 */
function prepare(raw) {
  const code = stripComments(raw)
  return { code, arithmetic: stripStrings(code) }
}

function assertRulesCanFire() {
  for (const rule of RULES) {
    const control = CONTROLS.find((candidate) => candidate.id === rule.id)
    if (!control)
      die(2, `positive control: rule "${rule.id}" carries no known-judgement sample — nothing has shown it can fire`)
    const samples = [control.judgement, ...(control.judgements ?? [])]
    for (const sample of samples) {
      const { code, arithmetic } = prepare(sample)
      const fired = rule.count(rule.scope === "code" ? code : arithmetic)
      if (fired === 0)
        die(
          2,
          `positive control: rule "${rule.id}" does not fire on ${JSON.stringify(sample)} — a rule that cannot go red cannot clear anything`,
        )
      // An exact-count control pins HOW MANY the rule must count, not merely that it fired once.
      // It is how a rule that silently ignores half its targets (the false arm of a ternary) is
      // caught: `ok ? "passed" : "failed"` must count 2, so a `?`-arm-only regex reads 1 and dies.
      if (control.exact !== undefined && fired !== control.exact)
        die(
          2,
          `positive control: rule "${rule.id}" counted ${fired} on ${JSON.stringify(sample)}, expected exactly ${control.exact} — a rule that under-counts its own sample is the defect this control exists to catch`,
        )
    }
    // The control must ALSO survive the anti-control: the same sample wrapped in a comment must NOT
    // fire, because production strips comments before any rule reads the bytes. Without this half a
    // rule whose pattern ignores comment markers would report hits on a `[gp]` note that only
    // *explains* a removal — the failure shape this tool's own history names "flagging its own
    // explanation", and it is invisible to the positive control above.
    const commented = prepare(`// ${control.judgement}\n`)
    // The anti-control runs on the SAME form production feeds this rule, not only on the
    // code form. Gating it on `rule.scope === "code"` left the two arithmetic rules
    // (`threshold-comparison`, `verdict-synthesis` read the string-stripped text) never
    // proven comment-blind: a pattern that also fires inside a `[gp]` note that merely
    // explains a removal would pass every control above and then produce the exact failure
    // this file names — flagging its own explanation.
    if (rule.count(rule.scope === "code" ? commented.code : commented.arithmetic) > 0) {
      die(
        2,
        `positive control: rule "${rule.id}" fires on a commented-out judgement — production strips comments first, so this rule counts text no engine ever executes, and a [gp] note explaining a removal would read as a live violation`,
      )
    }
  }
  console.log(
    `surface-semantics — positive controls: ${RULES.length}/${RULES.length} rule(s) fired on a known judgement`,
  )
}

if (!surfaces.mcpShell.files.length) die(2, "no *.ts under mcp-shell/src — the scan found nothing to check")
if (!surfaces.fork.files.length) die(2, "no fork evidence files found — the scan found nothing to check")

assertRulesCanFire()

function scan() {
  const out = {}
  for (const [name, surface] of Object.entries(surfaces)) {
    const hits = []
    for (const file of surface.files) {
      const raw = readFileSync(file, "utf8")
      const { code, arithmetic } = prepare(raw)
      for (const rule of RULES) {
        const count = rule.count(rule.scope === "code" ? code : arithmetic)
        if (count > 0) hits.push({ file: path.relative(repoRoot, file), rule: rule.id, count })
      }
    }
    // Repo-relative, same caliber as `hits`. The first version stored the absolute paths this run
    // happened to read, which made the golden machine-specific: CI on `/home/runner/work/…` compares
    // its own absolute list against a `/Volumes/Eng-Dev/…` record and calls the identity a change —
    // caught here by the parent CI going red on a tree that was green locally, which is the whole
    // reason this ruler's caliber is asserted against a record rather than against "whatever path
    // the person who recorded it was standing on".
    out[name] = {
      caliber: surface.caliber,
      filesScanned: surface.files.length,
      files: surface.files.map((file) => path.relative(repoRoot, file)).sort(),
      hits,
    }
  }
  return out
}

const observed = {
  observedAt: new Date().toISOString().slice(0, 10),
  source: "specs/GlassPane_Harness_Fork_调研与方案_v0.1.md §9-6（可 grep 的那半个铁律）",
  rules: RULES.map((rule) => ({ id: rule.id, why: rule.why })),
  surfaces: scan(),
}
observed.totalHits = Object.values(observed.surfaces).reduce(
  (sum, surface) => sum + surface.hits.reduce((s, hit) => s + hit.count, 0),
  0,
)
observed.filesScanned = Object.values(observed.surfaces).reduce((sum, surface) => sum + surface.filesScanned, 0)

for (const [name, surface] of Object.entries(observed.surfaces)) {
  console.log(`surface-semantics — ${name}: ${surface.filesScanned} file(s) scanned, ${surface.hits.length} file/rule hit(s)`)
  for (const hit of surface.hits) console.log(`    ${hit.rule} ×${hit.count}  ${hit.file}`)
}
console.log(
  `surface-semantics — ${observed.totalHits} hit(s) across ${observed.filesScanned} file(s); rules: ${RULES.map((r) => r.id).join(", ")}`,
)

if (mode === "record") {
  // This golden is a PERMISSIVE baseline: a recorded hit raises the ceiling for that file+rule, so
  // laundering another lane's uncommitted `ok ? "pass" : "fail"` through `--record` makes the
  // committed tree permanently green for a judgement that is not in any commit. `fork-diff` and
  // `tool-surface` refuse on tracked-but-modified input; this rule reads the same working tree.
  const dirty = execFileSync("git", ["-c", "core.quotepath=off", "diff", "--name-only", "HEAD", "-z"], { cwd: repoRoot, encoding: "utf8" })
    .split("\0")
    .filter((rel) => rel && (rel.startsWith("mcp-shell/src/") || rel.startsWith("harness/glasspane-harness/")))
    .sort()
  if (dirty.length) {
    for (const rel of dirty.slice(0, 20)) console.error(`  ✗ tracked but modified in the working tree, not yet in any commit: ${rel}`)
    if (dirty.length > 20) console.error(`      … ${dirty.length - 20} more`)
    console.error("surface-semantics: refusing to record — the baseline would bless a judgement no commit contains.")
    console.error("  Commit the source change first (or record from a clean worktree of that commit), then re-record.")
    process.exit(1)
  }
  mkdirSync(path.dirname(goldenFile), { recursive: true })
  writeFileSync(goldenFile, JSON.stringify(observed, null, 2) + "\n")
  console.log(`recorded -> ${path.relative(repoRoot, goldenFile)}`)
  process.exit(0)
}

if (!existsSync(goldenFile)) die(2, `no golden at ${path.relative(repoRoot, goldenFile)} — run --record`)

const golden = JSON.parse(readFileSync(goldenFile, "utf8"))
const baseline = new Map()
for (const [name, surface] of Object.entries(golden.surfaces ?? {})) {
  for (const hit of surface.hits) baseline.set(`${name}|${hit.file}|${hit.rule}`, hit.count)
}

let red = 0
// Coverage is half the contract, and it used to be unchecked: the golden still says
// `filesScanned 15` while this tree scans 18, which proves nothing reads the number. A
// surface that stops being opened — a renamed directory, a glob rewritten to match
// nothing, a rule deleted from RULES — reports zero hits, and zero hits is what a clean
// surface looks like. So the scan set and the rule set are asserted, not just the hits.
const coverage = []
for (const [name, surface] of Object.entries(observed.surfaces)) {
  const was = golden.surfaces?.[name]
  if (!was) {
    coverage.push(`${name}: the golden has no such surface — either it was renamed in code or the record is stale`)
    continue
  }
  if (was.caliber !== surface.caliber)
    coverage.push(`${name}: caliber went ${JSON.stringify(was.caliber)} → ${JSON.stringify(surface.caliber)} — rewriting what a surface means is not shrinking a surface`)
  if (typeof was.filesScanned !== "number") coverage.push(`${name}: the golden records no filesScanned, so this rule cannot prove it scanned anything`)
  else if (surface.filesScanned < was.filesScanned)
    coverage.push(`${name}: ${was.filesScanned} file(s) were open when the baseline was taken, ${surface.filesScanned} are open now — "no hits" can only clear files this rule actually read`)
  // A COUNT cannot detect a substitution. Rewriting a surface's file list to same-length foreign
  // paths — a glob pointed at another package, a directory renamed out from under the caliber — keeps
  // `filesScanned` exactly where it was and reports 0 hits, which is indistinguishable from clean.
  // The names are the claim; the number is only its shadow.
  if (Array.isArray(was.files)) {
    const absolute = was.files.filter((f) => path.isAbsolute(f))
    if (absolute.length) {
      coverage.push(`${name}: the golden records ${absolute.length} absolute path(s) (e.g. ${absolute[0]}) — a record that names one machine's working directory cannot be compared on any other, and this ruler runs in CI. Re-record.`)
    }
    const now = [...surface.files].sort()
    const before = [...was.files].sort()
    if (JSON.stringify(before) !== JSON.stringify(now)) {
      const gone = before.filter((f) => !now.includes(f))
      const added = now.filter((f) => !before.includes(f))
      coverage.push(
        `${name}: the scan set changed identity while its size held at ${now.length} — ${gone.length ? `no longer read: ${gone.slice(0, 6).join(", ")}${gone.length > 6 ? ` (+${gone.length - 6} more)` : ""}` : "nothing dropped"}${added.length ? `; newly read: ${added.slice(0, 6).join(", ")}${added.length > 6 ? ` (+${added.length - 6} more)` : ""}` : ""}. Judge a different file set only by re-recording it, in the commit that moved it.`,
      )
    }
  } else {
    coverage.push(`${name}: the golden carries no file-name list, so a same-count substitution of this surface's inputs would read as clean — re-record to pin which files were judged`)
  }
}
const ruleIds = RULES.map((rule) => rule.id).join(", ")
const goldenIds = (golden.rules ?? []).map((rule) => rule.id).join(", ")
if (!goldenIds) coverage.push("the golden records no rules at all — an empty record clears every surface without checking one")
else if (goldenIds !== ruleIds) coverage.push(`the rule set no longer matches the record: golden [${goldenIds}] vs code [${ruleIds}]`)

for (const problem of coverage) console.error(`  ✗ coverage: ${problem}`)
for (const [name, surface] of Object.entries(observed.surfaces)) {
  for (const hit of surface.hits) {
    const was = baseline.get(`${name}|${hit.file}|${hit.rule}`) ?? 0
    if (hit.count > was) {
      console.error(
        `  ✗ ${name}: ${hit.file} — ${hit.rule} ×${was === 0 ? hit.count : `${was} → ${hit.count}`}${was === 0 ? " (not in the baseline)" : ""}`,
      )
      red++
    }
  }
}

if (red > 0 || coverage.length > 0) {
  if (red > 0) {
    console.error("surface-semantics: a tool surface started judging evidence (or judging more of it).")
    console.error("  The iron law is 工具面不得自行判定证据语义: thresholds, pixel verdicts and pass/fail")
    console.error("  literals belong to the engine (or to the kernel), never to a shell.")
    console.error("  If the new hit is legitimate, record it in the same commit and say why there:")
    console.error("    node harness/tools/surface-semantics.mjs --record")
  }
  if (coverage.length > 0) {
    console.error(`surface-semantics: ${coverage.length} coverage problem(s) — this rule cannot claim to have cleared what it never opened.`)
    console.error("  If a surface genuinely got smaller, say why and re-record; if the glob or the rule set")
    console.error("  broke, fix the ruler rather than the record.")
  }
  process.exit(1)
}
const fewer = Object.entries(observed.surfaces).filter(([name, surface]) =>
  surface.hits.some((hit) => (baseline.get(`${name}|${hit.file}|${hit.rule}`) ?? 0) > hit.count),
)
if (fewer.length) console.log("  note: some recorded hits are gone — re-record to tighten the baseline")
console.log("surface-semantics: no surface started judging evidence past the recorded baseline")

