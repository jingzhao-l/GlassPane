#!/usr/bin/env node
/**
 * Fixed-point battery for the guards added to the six rulers on 2026-10-19.
 *
 * WHY THIS FILE EXISTS. Every one of these guards was written to close a specific way a gate can
 * be green while measuring nothing: a recorded field no line of code reads back (`brand-surface`'s
 * `productFiles`, `tool-surface`'s `engineLoc`/`kernel`), two lengths of the SAME object compared
 * to each other (`fork-diff`'s detail guards), a `--record` that stamps another lane's uncommitted
 * bytes into a permissive baseline, a reference clone read as upstream no matter what was edited in
 * it. A guard of that shape is worthless until someone proves it fires — "the lane is green" is not
 * evidence about a branch that has never been taken. Each control below therefore mutates ONE
 * input, runs the real ruler, and requires the *named* message: an exit code without the rule's
 * name is a red that could be anything, and a restored file whose bytes were never checked is a
 * control that may have left the repository changed.
 *
 * Safety: it refuses to start on a dirty worktree (it is about to modify tracked files, and a
 * parallel lane's work must not be its collateral), it restores every byte it touched from an
 * in-memory copy verified by sha256, and it removes its scratch files in a `finally`.
 *
 * Run from the repository root: `node harness/tools/rulers-selftest.mjs`. Wired into
 * `.github/workflows/ci.yml`'s `harness-rulers` job, because a test nobody runs is not a control.
 */
import { execFileSync } from "node:child_process"
import { createHash } from "node:crypto"
import { cpSync, mkdtempSync, readFileSync, writeFileSync, rmSync, existsSync, mkdirSync } from "node:fs"
import os from "node:os"
import path from "node:path"
import { fileURLToPath } from "node:url"

const here = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(here, "..", "..")
const fork = path.join(repoRoot, "harness", "glasspane-harness")
const failures = []
const ok = (label) => console.log(`ok    ${label}`)
const bad = (label) => {
  failures.push(label)
  console.error(`MISS  ${label}`)
}

const sha = (bytes) => createHash("sha256").update(bytes).digest("hex")
const git = (...args) => execFileSync("git", args, { cwd: repoRoot, encoding: "utf8" }).trim()

// The reference clone is a git checkout on some machines and a symlink into another worktree's on
// others; the cleanliness guards below need its real path.
const refDir = path.join(repoRoot, ".external", "opencode")

const GUARD_RANGES = ["harness/contracts/", "harness/glasspane-harness/", ".external/"]
{
  const dirty = git("-c", "core.quotepath=off", "diff", "--name-only", "HEAD", "-z").split("\0").filter((rel) => rel && GUARD_RANGES.some((p) => rel.startsWith(p)))
  if (dirty.length) {
    for (const rel of dirty.slice(0, 10)) console.error(`  ✗ ${rel}`)
    console.error("rulers-selftest: refusing to start — this battery mutates tracked files and the worktree is not clean.")
    console.error("  Commit or move the batch first. Running here would restore someone else's bytes over their work.")
    process.exit(2)
  }
}

// The set of untracked paths that already existed when the battery started. The closure check
// below only compared TRACKED files (`git status` filtered `??`), so a control that leaked an
// untracked scratch file — the very leak control 13/21b's neutered copies `rmSync` to clean up —
// would pass "no tracked file left modified" while the scratch stayed on disk. Snapshot the
// untracked set here and refuse any NEW untracked path at closure: a control that cannot prove it
// removed its own scratch has not proved it removed it.
const untrackedAtStart = new Set(
  git("-c", "core.quotepath=off", "status", "--porcelain", "-z").split("\0").filter((l) => l.startsWith("?? ")).map((l) => l.slice(3)),
)

/** Run a ruler from the repository root and capture exit code plus both streams. */
const run = (rel, args = ["--check"]) => {
  try {
    return { rc: 0, text: execFileSync(process.execPath, [rel, ...args], { cwd: repoRoot, encoding: "utf8" }) }
  } catch (e) {
    return { rc: e.status ?? 1, text: `${e.stdout ?? ""}${e.stderr ?? ""}` }
  }
}

/** Same, with extra environment (e.g. pointing a ruler at a scratch upstream checkout). */
const runWithEnv = (rel, args, env = {}) => {
  try {
    return {
      rc: 0,
      text: execFileSync(process.execPath, [rel, ...args], { cwd: repoRoot, encoding: "utf8", env: { ...process.env, ...env } }),
    }
  } catch (e) {
    return { rc: e.status ?? 1, text: `${e.stdout ?? ""}${e.stderr ?? ""}` }
  }
}

/**
 * One control: write `mutation` into `rel`, run the ruler, require exit + every named message,
 * restore, and prove the restore byte-for-byte. A control that cannot prove it put the file back is
 * not a control — it is a half-finished edit left in the product.
 */
function mustGoRed(rel, label, mutation, tool, toolArgs, expectRc, names, mustNot = []) {
  const abs = path.join(repoRoot, rel)
  const original = readFileSync(abs)
  const before = sha(original)
  const started = failures.length
  try {
    writeFileSync(abs, mutation(original.toString("utf8")))
    const got = run(tool, toolArgs)
    if (got.rc !== expectRc) bad(`${label}: exited ${got.rc}, expected ${expectRc}\n${got.text.slice(0, 800)}`)
    for (const needle of names) if (!got.text.includes(needle)) bad(`${label}: exited ${got.rc} but never named "${needle}" — a red that does not name its rule is not a control\n${got.text.slice(0, 800)}`)
    for (const needle of mustNot) if (got.text.includes(needle)) bad(`${label}: also reported "${needle}", so the two rules are not answering independently`)
    if (failures.length === started) ok(`${label}: exit ${got.rc}, named as expected`)
  } finally {
    writeFileSync(abs, original)
    if (sha(readFileSync(abs)) !== before) bad(`${label}: RESTORE FAILED — ${rel} is not the byte sequence this control found (${before.slice(0, 12)} → ${sha(readFileSync(abs)).slice(0, 12)})`)
  }
}

/** Same, for a guard that must REFUSE an action rather than report a divergence. */
const mustRefuse = (rel, label, mutation, tool, toolArgs, names) => mustGoRed(rel, label, mutation, tool, toolArgs, 1, names)

const json = (text, edit) => {
  const parsed = JSON.parse(text)
  edit(parsed)
  return JSON.stringify(parsed, null, 2) + "\n"
}

console.log("rulers-selftest — each guard is driven once, named, and restored by sha256")

// 1. brand-surface: the remembered product-file list must have a reader.
// The mutation drops a NAME, not a count. `productFiles` used to be a number and this control said
// `g.productFiles - 1`; the field was later upgraded to the list itself (a count cannot tell a
// same-count substitution from an unchanged list), and the control was not upgraded with it. Measured
// 2026-11-08: array minus one is NaN, JSON writes that as null, and the ruler answered with
// "product-file scan set cannot be compared" — a red about a LOST TYPE, not about a moved scan set.
// The control exited 1 and still missed, which is the shape it exists to catch in others. `mustNot`
// pins the branch: the by-name judgement must be what fires, not the type guard in front of it.
mustGoRed(
  "harness/contracts/brand-surface.json",
  "brand-surface: product-file scan set moved is red",
  (text) => json(text, (g) => (g.productFiles = g.productFiles.slice(1))),
  "harness/tools/brand-surface.mjs",
  ["--check"],
  1,
  ["product-file scan set moved by NAME"],
  ["no unrecorded brand drift", "product-file scan set cannot be compared"],
)

// 2. brand-surface: the README pair is compared by name now, not only counted.
mustGoRed(
  "harness/contracts/brand-surface.json",
  "brand-surface: doc-file scan set moved is red",
  (text) => json(text, (g) => (g.docFiles = ["README.md"])),
  "harness/tools/brand-surface.mjs",
  ["--check"],
  1,
  ["doc-file scan set moved"],
)

// 3-5. the three `--record` paths that read a working tree must refuse an uncommitted batch.
// A permissive baseline (surface-semantics records ALLOWED judgements) is the worst of them: a
// laundered hit raises that file's ceiling, so the committed tree can never be red for it again.
{
  // The probe must be a TRACKED file modified in place: `git diff --name-only HEAD` — the command
  // all three guards run — does not list untracked paths, so a brand-new file is invisible to them
  // and this control would pass vacuously. (It did exactly that on its first run: three `--record`
  // calls exited 0 and rewrote the goldens, which is also how the closure check below earned its
  // keep.) The appended line carries no brand token, and the original bytes are restored by sha.
  const probeRel = "harness/glasspane-harness/CONTEXT.md"
  const probe = path.join(repoRoot, probeRel)
  const original = readFileSync(probe)
  const before = sha(original)
  try {
    writeFileSync(probe, `${original.toString("utf8")}\n<!-- rulers-selftest dirty probe -->\n`)
    for (const [tool, name] of [
      ["harness/tools/surface-semantics.mjs", "surface-semantics"],
      ["harness/tools/brand-surface.mjs", "brand-surface"],
      ["harness/tools/tool-surface.mjs", "tool-surface"],
    ]) {
      const got = run(tool, ["--record"])
      if (got.rc !== 1) bad(`${name} --record over a dirty tree exited ${got.rc}; refusing is the only correct answer\n${got.text.slice(0, 400)}`)
      else if (!got.text.includes(probeRel) || !got.text.includes("refusing to record"))
        bad(`${name} --record refused without naming the file or the refusal:\n${got.text.slice(0, 400)}`)
      else ok(`${name}: --record refuses a tracked-but-modified tree and names ${probeRel}`)
    }
  } finally {
    writeFileSync(probe, original)
    if (sha(readFileSync(probe)) !== before) bad(`3: RESTORE FAILED — ${probeRel} is not the bytes this control found`)
  }
}

// 6. tool-surface: the denominator of the 10% rule must travel with the record.
mustGoRed(
  "harness/contracts/tool-surface.json",
  "tool-surface: a moved engine baseline is red",
  (text) => json(text, (g) => (g.engineLoc = g.engineLoc - 1)),
  "harness/tools/tool-surface.mjs",
  ["--check"],
  1,
  ["the denominator moved"],
)

// 7. tool-surface: the kernel attribution is a caliber, not a caption.
mustGoRed(
  "harness/contracts/tool-surface.json",
  "tool-surface: a moved kernel attribution is red",
  (text) => json(text, (g) => (g.surfaces.fork.kernel = { package: "iterate-kernel", version: "0.0.0-selftest" })),
  "harness/tools/tool-surface.mjs",
  ["--check"],
  1,
  ["the kernel attribution moved"],
)

// 8. fork-diff: the detail guards used to compare two fields of one object; prove they read the
// golden now by emptying the golden's hash list and leaving its name list intact. The needle is
// the substring BOTH lane wordings share — clone-present prints "carries content hashes for only
// N" (fork-diff:405) and the offline lane prints "carries content hashes for N" (fork-diff:208,
// no "only"). Pinning the "only" form alone false-reds this battery on a machine without
// `.external/opencode`, where control 8 legitimately drives the offline lane.
mustGoRed(
  "harness/contracts/fork-diff.json",
  "fork-diff: a golden whose hash list was stripped is red",
  (text) => json(text, (g) => (g.editedDetail = [])),
  "harness/tools/fork-diff.mjs",
  ["--check"],
  1,
  ["edited file(s) but carries content hashes for"],
)

// 8b. the offline lane, driven legitimately rather than asserted from source text: fork-diff
// reads its reference path from `harness/upstream.json` → fork.referenceClone (fork-diff:52),
// so pointing that existing knob at a non-existent directory IS the no-clone condition on a
// clone-present machine. With the golden's hash list also emptied, the offline detail guard
// (fork-diff:207-208) must die with its OWN wording — "this lane has nothing meaningful to
// check", a string that exists nowhere in the clone-present lane — which also proves the lane
// that ran was the offline one.
{
  const knobRel = "harness/upstream.json"
  const goldenRel = "harness/contracts/fork-diff.json"
  const knobAbs = path.join(repoRoot, knobRel)
  const goldenAbs = path.join(repoRoot, goldenRel)
  const knobOriginal = readFileSync(knobAbs)
  const goldenOriginal = readFileSync(goldenAbs)
  const knobBefore = sha(knobOriginal)
  const goldenBefore = sha(goldenOriginal)
  const started = failures.length
  try {
    writeFileSync(knobAbs, json(knobOriginal.toString("utf8"), (u) => (u.fork.referenceClone = ".external/rulers-selftest-no-such-clone")))
    writeFileSync(goldenAbs, json(goldenOriginal.toString("utf8"), (g) => (g.editedDetail = [])))
    const got = run("harness/tools/fork-diff.mjs", ["--check"])
    if (got.rc !== 1) bad(`8b: fork-diff's offline lane exited ${got.rc}, expected 1\n${got.text.slice(0, 800)}`)
    for (const needle of ["reference clone absent", "edited file(s) but carries content hashes for", "this lane has nothing meaningful to check"]) {
      if (!got.text.includes(needle)) bad(`8b: exited ${got.rc} but never named "${needle}" — the offline detail guard did not fire under its own name\n${got.text.slice(0, 800)}`)
    }
    if (failures.length === started) ok("8b: fork-diff: upstream.json's referenceClone knob reaches the offline lane and its detail guard goes red by name")
  } finally {
    writeFileSync(knobAbs, knobOriginal)
    writeFileSync(goldenAbs, goldenOriginal)
    if (sha(readFileSync(knobAbs)) !== knobBefore) bad(`8b: RESTORE FAILED — ${knobRel} is not the byte sequence this control found`)
    if (sha(readFileSync(goldenAbs)) !== goldenBefore) bad(`8b: RESTORE FAILED — ${goldenRel} is not the byte sequence this control found`)
  }
}

// 8c. the "deleted golden" path every ruler has to be able to refuse. The battery drives the
// golden-forgery and reference-clone-hide paths elsewhere; this one removes the contract file
// entirely and demands a named red. A ruler that answers green over a missing golden is the
// "uncounted tree is a cleaner tree" accident, and one that dies with a generic crash is a red
// nobody can attribute. fork-diff's offline lane names the missing file outright.
{
  const knobRel = "harness/upstream.json"
  const goldenRel = "harness/contracts/fork-diff.json"
  const knobAbs = path.join(repoRoot, knobRel)
  const goldenAbs = path.join(repoRoot, goldenRel)
  const knobOriginal = readFileSync(knobAbs)
  const goldenOriginal = readFileSync(goldenAbs)
  const knobBefore = sha(knobOriginal)
  const goldenBefore = sha(goldenOriginal)
  const started = failures.length
  try {
    writeFileSync(knobAbs, json(knobOriginal.toString("utf8"), (u) => (u.fork.referenceClone = ".external/rulers-selftest-no-such-clone")))
    rmSync(goldenAbs)
    const got = run("harness/tools/fork-diff.mjs", ["--check"])
    if (got.rc !== 2) bad(`8c: fork-diff with its golden deleted exited ${got.rc}, expected 2 (refuse to measure)\n${got.text.slice(0, 800)}`)
    if (!got.text.includes("no golden") || !got.text.includes(goldenRel)) bad(`8c: exited ${got.rc} but never named the missing golden — a red that cannot say what is missing is not a control\n${got.text.slice(0, 800)}`)
    if (failures.length === started) ok("8c: fork-diff: a deleted golden is refused by name, not read as a clean tree")
  } finally {
    writeFileSync(knobAbs, knobOriginal)
    writeFileSync(goldenAbs, goldenOriginal)
    if (sha(readFileSync(knobAbs)) !== knobBefore) bad(`8c: RESTORE FAILED — ${knobRel} is not the byte sequence this control found`)
    if (sha(readFileSync(goldenAbs)) !== goldenBefore) bad(`8c: RESTORE FAILED — ${goldenRel} is not the byte sequence this control found`)
  }
}

// 9-10. the reference clone is read as upstream's bytes; an edited or dirty clone must stop the
// measurement, not silently attribute the local edit to upstream.
if (existsSync(path.join(refDir, ".git"))) {
  const probe = path.join(refDir, "RULERS-SELFTEST-PROBE.txt")
  const probeRel = path.relative(process.cwd(), probe)
  if (existsSync(probe)) bad(`9: ${probeRel} already exists — this battery expects to own that path`)
  else {
    try {
      writeFileSync(probe, "not upstream\n")
      for (const [tool, name, needle] of [
        ["harness/tools/hook-liveness.mjs", "hook-liveness", "is not clean"],
        ["harness/tools/fork-diff.mjs", "fork-diff", "is not clean"],
      ]) {
        const got = run(tool, ["--check"])
        if (got.rc !== 2) bad(`${name}: a dirty reference clone exited ${got.rc}, expected 2 (refuse to measure)\n${got.text.slice(0, 500)}`)
        else if (!got.text.includes(needle)) bad(`${name}: exited 2 without naming "${needle}":\n${got.text.slice(0, 500)}`)
        else ok(`${name}: an edited reference clone is refused, not attributed to upstream`)
      }
    } finally {
      rmSync(probe, { force: true })
      if (existsSync(probe)) bad(`9: the clone probe survived the finally block`)
    }
  }
} else {
  console.log(`note  9-10 NOT OBSERVED: no git reference clone at ${path.relative(repoRoot, refDir)} — the clone-cleanliness guards could not be driven here. This is not a pass.`)
}

// 11-12. product-surface's two new rules must fire on their own accident, not only sit in the
// file: a catalog that vanished (the build would silently fall back to fetching it), and a declared
// tree that is not on disk (the accident `packages/web` actually caused).
mustGoRed(
  "harness/glasspane-harness/packages/opencode/script/generate.ts",
  "product-surface: a build that stopped naming the committed catalog is red",
  (text) => text.replace(`"models-catalog.json"`, `"models-catalog-moved.json"`),
  "harness/tools/product-surface.mjs",
  ["--check"],
  1,
  ["script/generate.ts no longer reads the committed catalog by name"],
)
mustGoRed(
  "harness/glasspane-harness/product.json",
  "product-surface: a declared path that is not on disk is red",
  // The first version of this control inserted a made-up package name into `deletedFromTree` —
  // and passed with exit 0, because that list asserts the path is ABSENT, so a nonexistent name is
  // the correct answer. The accident the rule exists for is the opposite one (a deleted-list naming
  // a directory that is still there, which is what `packages/web` was), so the probe has to declare
  // a real, present package as deleted.
  (text) => text.replace(`"packages/stats"`, `"packages/desktop"`),
  "harness/tools/product-surface.mjs",
  ["--check"],
  1,
  ["packages/desktop is declared under deletedFromTree"],
)
// product-surface's `installer-urls` REPO check used to OR two IDENTICAL strings (`` `REPO=\"x\"` ``
// and `` `REPO="${x}"` `` — the same after template evaluation), a dead branch that could never be
// the one to save it. It now matches the double- and single-quote shapes for real, so a wrong repo
// in either quoting must go red by name. This drives the double-quote form (what install.sh ships).
mustGoRed(
  "harness/glasspane-harness/scripts/install.sh",
  "product-surface: a wrong REPO in install.sh is red by name",
  (text) => text.replace('REPO="jingzhao-l/glasspane-harness"', 'REPO="someone-else/not-this-product"'),
  "harness/tools/product-surface.mjs",
  ["--check"],
  1,
  ["installer-urls] install.sh REPO is not the product's repo"],
)

// 13. causality, not coincidence: with the brand guard removed, control 1 goes green. That is the
// difference between "the lane happens to be red" and "this code is what makes it red".
{
  const toolPath = "harness/tools/brand-surface.mjs"
  const abs = path.join(repoRoot, toolPath)
  const source = readFileSync(abs)
  const neuteredFile = "harness/tools/rulers-selftest-neutered.mjs"
  const neuteredAbs = path.join(repoRoot, neuteredFile)
  // The marker has to be the JUDGEMENT, not the type guard in front of it. This control used to look
  // for `if (golden.productFiles !== observed.productFiles) {`, a comparison that no longer exists:
  // the field became a name list and the guard became Array.isArray + a by-name set difference.
  // Measured 2026-11-08: the marker was not found, so the control reported "would prove nothing"
  // instead of proving causality. Neutering the Array.isArray line would NOT work either — its else
  // branch is where the by-name judgement lives, so that edit leaves the guard fully armed.
  const marker = "if (leftProducts.length || joinedProducts.length)"
  const cut = source.indexOf(marker)
  if (cut === -1) bad("13: the product-file guard cannot be located in brand-surface.mjs — this control would prove nothing")
  else {
    const goldenAbs = path.join(repoRoot, "harness", "contracts", "brand-surface.json")
    const original = readFileSync(goldenAbs)
    const before = sha(original)
    try {
      writeFileSync(neuteredAbs, source.toString("utf8").replace(marker, "if (false)"))
      // Same mutation as control 1, so "the same mutation goes green" is literally the same bytes.
      writeFileSync(goldenAbs, json(original.toString("utf8"), (g) => (g.productFiles = g.productFiles.slice(1))))
      const got = run(neuteredFile, ["--check"])
      if (got.text.includes("product-file scan set moved")) bad("13: the neutered copy still reports the guard, so the control is not neutered")
      else ok("13 control live: removing the guard makes the same mutation green — the red in control 1 comes from this code")
    } finally {
      writeFileSync(goldenAbs, original)
      if (sha(readFileSync(goldenAbs)) !== before) bad(`13: RESTORE FAILED — brand-surface.json is not the byte sequence this control found (${before.slice(0, 12)} → ${sha(readFileSync(goldenAbs)).slice(0, 12)})`)
      rmSync(neuteredAbs, { force: true })
      if (existsSync(neuteredAbs)) bad(`13: the neutered copy was not removed (${neuteredFile})`)
    }
  }
}

// 14. brand-surface: the lineage corpus is TRACKED files, not whatever an installer left on disk.
// Measured failing on 2026-10-24: an installer run dropped two manifest files into the product's own
// project-config directory (git-ignored by the self-ignoring ruleset committed inside it), and the
// filesystem walk summed them into the bloodline count — 9607 → 9615 — so a local run of a commit and
// CI's run of the same commit reported different numbers, and the ratchet reddened on nobody's text.
// The differential is the assertion: a git-ignored probe holding brand tokens must not move the
// observed sum by even one. The probe path is assembled from parts so this file never names a path
// that only exists while the control runs (the provenance rule in scripts/check-doc-links.mjs reads
// path-shaped tokens as claims about the tree, and a transient file is not such a claim).
{
  const probeRel = ["harness", "glasspane-harness", "tmp", "rulers-selftest-lineage-probe.md"].join(path.sep)
  const probe = path.join(repoRoot, probeRel)
  const parse = (text) => Number((text.match(/lineage (\d+) occurrence\(s\)/) ?? [])[1])
  const clean = run("harness/tools/brand-surface.mjs", ["--check"])
  if (!Number.isFinite(parse(clean.text))) bad(`14: could not read the occurrence count from brand-surface — this control would prove nothing\n${clean.text.slice(0, 300)}`)
  else {
    mkdirSync(path.dirname(probe), { recursive: true })
    writeFileSync(probe, "# rulers-selftest lineage probe\n\nopencode opencode opencode opencode\n")
    try {
      const ignored = (() => {
        try {
          execFileSync("git", ["check-ignore", "-q", "--", probeRel], { cwd: repoRoot })
          return true
        } catch {
          return false
        }
      })()
      if (!ignored) bad(`14: ${probeRel} is not git-ignored, so this control would compare the wrong class of file`)
      else {
        const withProbe = run("harness/tools/brand-surface.mjs", ["--check"])
        const moved = parse(withProbe.text) - parse(clean.text)
        if (!Number.isFinite(parse(withProbe.text))) bad(`14: brand-surface stopped reporting a count with the probe present\n${withProbe.text.slice(0, 300)}`)
        else if (moved !== 0)
          bad(`14: a git-ignored file moved the lineage sum by ${moved} — the corpus is tracked files, not the working directory (${parse(clean.text)} → ${parse(withProbe.text)})`)
        else if (withProbe.rc !== clean.rc)
          bad(`14: the ignored probe changed the exit code (${clean.rc} → ${withProbe.rc}) without naming a tracked change\n${withProbe.text.slice(0, 400)}`)
        else ok(`14: brand-surface: a git-ignored file with four brand tokens moved the sum by 0 (both ${parse(clean.text)})`)
      }
    } finally {
      rmSync(probe, { force: true })
      if (existsSync(probe)) bad(`14: RESTORE FAILED — ${probeRel} is still on disk`)
      else rmSync(path.dirname(probe), { recursive: true, force: true })
    }
  }
}

// 15. brand-surface: the RULES array itself must have a reader. Deleting an entry makes its hits
// simply stop existing, and the hit loop in `--check` iterates OBSERVED hits against the golden —
// a vanished rule is invisible to it, so the gate printed green over a ruler that lost a mark
// (the same "recorded field no line of code reads back" shape as control 1, one layer up). The
// rule-set comparison (mirrored from surface-semantics:297-300) plus the per-rule zero-scan
// report must name the deletion.
mustGoRed(
  "harness/tools/brand-surface.mjs",
  "brand-surface: a rule deleted from RULES is red",
  (text) => {
    const block = /\n  \{\n    id: "upstream-registry",\n    [\s\S]*?\n  \},/.exec(text)
    return block ? text.replace(block[0], "") : text
  },
  "harness/tools/brand-surface.mjs",
  ["--check"],
  1,
  ["the rule set no longer matches the record", "rule upstream-registry: the golden records it, this run scanned zero files with it"],
  ["no unrecorded brand drift"],
)

// 15b. brand-surface: the lineage-shrink guard used to require `filesScanned === golden` — so a
// drop in occurrences paid while MORE files were scanned (the tree grew but lost bloodline
// points) read as green: `coverageProblem` returns null for growth, and the `===` on the drop
// branch never fired. This control makes the tree's scanned-file count EXCEED the golden's while
// the occurrence count falls below it, and demands the same named note. On the old `===` this
// exited 0 (measured blind spot); on the `>=` it must go red by name.
mustGoRed(
  "harness/contracts/brand-surface.json",
  "brand-surface: a lineage drop with MORE files scanned is red, not waived",
  (text) => json(text, (g) => {
    delete g.lineageNote
    g.lineage.filesScanned = g.lineage.filesScanned - 1
    g.lineage.occurrences = g.lineage.occurrences + 1
  }),
  "harness/tools/brand-surface.mjs",
  ["--check"],
  1,
  ["lineage occurrences fell"],
)

// 15c. product-surface: the agreement-count floor is a ratchet against a scan set silently
// narrowing — the same accident the `83 → 86` history names. A floor that sits far below the
// live count (6490 vs ~6640) lets a hundred checks disappear without a red; this control raises
// the floor above the live count and demands the named agreement-count complaint, so the rule's
// own threshold is itself measured rather than only printed.
mustGoRed(
  "harness/tools/product-surface.mjs",
  "product-surface: an agreement-count floor above the live count is red",
  (text) => text.replace(/const AGREEMENT_FLOOR = \d+/, "const AGREEMENT_FLOOR = 999999"),
  "harness/tools/product-surface.mjs",
  ["--check"],
  1,
  ["agreement-count"],
)

// 16. product-surface's selftest-wired rule: a step that only NAMES a fixed-point test must not
// count as wiring it. The rule used to be `corpus.includes(basename)` over whole step bodies, so
// an `echo` or a remedy string holding the path satisfied "a selftest nobody runs is not a
// control" — the wiring degraded to prose. This mutates ci.yml's kernel-pin step from `node …`
// to `echo …`: the basename is still on the line, the invocation is gone, and the rule must say
// so by name.
mustGoRed(
  ".github/workflows/ci.yml",
  "product-surface: an echo-only step is not wiring",
  (text) => text.replace("node harness/tools/kernel-pin-selftest.mjs", "echo harness/tools/kernel-pin-selftest.mjs"),
  "harness/tools/product-surface.mjs",
  ["--check"],
  1,
  ["[selftest-wired] harness/tools/kernel-pin-selftest.mjs is invoked by NO workflow step"],
)

// 15-19. the four guards this batch added to the rulers must each be able to go red, by name.
// A guard that only ever prints a green line is the defect class this battery exists for: it reads
// as coverage while measuring nothing, and the next person trusts it. Each control below attacks the
// guard's own input — the golden, or the comparison — and demands the diagnosis this batch wrote.
mustGoRed(
  "harness/contracts/brand-surface.json",
  "brand-surface: a golden that stopped carrying shippedFiles is red, not waived",
  (text) => json(text, (g) => {
    delete g.shippedFiles
  }),
  "harness/tools/brand-surface.mjs",
  ["--check"],
  1,
  ["shipped-file scan count: the golden does not carry it"],
)
mustGoRed(
  "harness/contracts/brand-surface.json",
  "brand-surface: the shipped-source directory list has a reader",
  (text) => json(text, (g) => {
    g.shippedSrc = g.shippedSrc + 1
  }),
  "harness/tools/brand-surface.mjs",
  ["--check"],
  1,
  ["shipped-source directory list moved"],
)
// The five shipped-code rules were added to `observed.rules` precisely because they had no reader;
// this is the proof they now have one. It cannot reuse control 6 (which deletes from the `RULES`
// array) — these five are literals outside `RULES`, so a `RULES`-only probe would pass while the
// new entries stayed unguarded.
mustGoRed(
  "harness/tools/brand-surface.mjs",
  "brand-surface: removing a shipped-code rule from the recorded set is red",
  (text) => text.replace(`    { id: "removed-tree", why: `, `    // removed by rulers-selftest\n    { id: "removed-tree-disabled", why: `),
  "harness/tools/brand-surface.mjs",
  ["--check"],
  1,
  ["the rule set no longer matches the record", "removed-tree"],
)
// hook-liveness: `kind` is a count, the fire-site file set is the fact. Moving the recorded site
// without moving the kind is exactly the accident that used to read as "no drift".
mustGoRed(
  "harness/contracts/hook-liveness.json",
  "hook-liveness: a recorded dispatch site that moved is red even while kind still says live",
  (text) => json(text, (g) => {
    const live = g.hooks.find((h) => h.kind === "live" && Array.isArray(h.fireSites) && h.fireSites.length)
    if (live) live.fireSites = live.fireSites.map((s) => ({ ...s, file: s.file.replace(/\/[^/]+$/, "/moved-out-of-the-engine-path.ts") }))
  }),
  "harness/tools/hook-liveness.mjs",
  ["--check"],
  1,
  ["the dispatch sites moved"],
)
// hook-liveness: a dispatch site that only survives as a COMMENT must not read as live. The
// scanner used to match `quoted`/`isTrigger` against raw lines, so commenting out
// `yield* plugin.trigger("chat.message"` (a live hook with exactly one recorded site) still
// satisfied the regex and the hook stayed "live" — the ruler printed green over a call that no
// longer runs, and a real un-wiring was invisible. With comment stripping, that same mutation
// makes the hook dead and the dead-set comparison must name it. On the old matcher this control
// exited 0 (the blind spot); on the stripped matcher it goes red by name.
//
// The fire-site scan reads the REFERENCE checkout (upstream.json's scanDirs), not the fork tree —
// the golden's `packages/opencode/src/session/prompt.ts` is checkout-relative, and a fork-tree
// edit changes nothing the ruler opens. The real checkout is also untouchable: its git-cleanliness
// guard (driven by control 9) refuses an edited clone, by design. So this control makes a faithful
// COPY of the checkout's two scanDirs + the Hooks declaration + the version file into a scratch
// directory, mutates ONLY `prompt.ts` there, and points HARNESS_UPSTREAM_CHECKOUT at the copy.
// A copy with no `.git` is exempt from the cleanliness guard; the version file makes the
// expectTag check pass (1.18.32 == pin v1.18.32), so the lane reads the mutated tree for real.
if (existsSync(refDir)) {
  const up = JSON.parse(readFileSync(path.join(repoRoot, "harness", "upstream.json"), "utf8"))
  const scratch = mkdtempSync(path.join(os.tmpdir(), "glasspane-harness-hookctl-"))
  const started = failures.length
  try {
    for (const dir of up.scanDirs) cpSync(path.join(refDir, dir), path.join(scratch, dir), { recursive: true })
    const versionRel = "packages/opencode/package.json"
    mkdirSync(path.join(scratch, path.dirname(versionRel)), { recursive: true })
    cpSync(path.join(refDir, versionRel), path.join(scratch, versionRel))
    mkdirSync(path.join(scratch, path.dirname(up.hooksFile)), { recursive: true })
    cpSync(path.join(refDir, up.hooksFile), path.join(scratch, up.hooksFile))
    const promptRel = "packages/opencode/src/session/prompt.ts"
    const promptAbs = path.join(scratch, promptRel)
    const prompt = readFileSync(promptAbs, "utf8")
    const mutated = prompt.replace(/yield\* plugin\.trigger\(\n\s*"chat\.message",/, 'yield* plugin.trigger(\n  // "chat.message",')
    if (mutated === prompt) bad("hook-liveness: the comment mutation did not apply to the copied prompt.ts — this control proves nothing")
    else {
      writeFileSync(promptAbs, mutated)
      const got = runWithEnv("harness/tools/hook-liveness.mjs", ["--check"], { HARNESS_UPSTREAM_CHECKOUT: scratch })
      if (got.rc !== 1) bad(`hook-liveness: a commented-out dispatch site is dead, not still live: exited ${got.rc}, expected 1\n${got.text.slice(0, 800)}`)
      for (const needle of ["dead-hook set changed", "chat.message"]) {
        if (!got.text.includes(needle)) bad(`hook-liveness: a commented-out dispatch site is dead, not still live: exited ${got.rc} but never named "${needle}" — a red that does not name its rule is not a control\n${got.text.slice(0, 800)}`)
      }
      if (failures.length === started) ok("hook-liveness: a commented-out dispatch site is dead, not still live: exit 1, named as expected")
    }
  } finally {
    rmSync(scratch, { recursive: true, force: true })
  }
} else {
  console.log(`note  hook-liveness commented-site NOT OBSERVED: no reference checkout at ${path.relative(repoRoot, refDir)} — the comment-stripping guard could not be driven here. This is not a pass.`)
}
// hook-liveness block-comment variant: the per-line comment stripper blanked a single line at a
// time, so a `trigger("chat.message")` sitting INSIDE a multi-line `/* … */` block — a JSDoc
// example of a removed call, or a genuine dispatch a maintainer commented out — read as a live
// fire site: the middle lines of a block comment carry no `/*` or `*/` of their own, so stripping
// them line-by-line left the quoted name and the `trigger(` in the ±4-line window intact. The hook
// then stayed "live" over a call that no longer runs. The fix strips the whole file first
// (`stripComments` now preserves newlines so line numbers still map). This control wraps the real
// `chat.message` dispatch in a `/* … */` block and expects the hook to go dead by name; on the
// per-line matcher it exited 0 (the blind spot). Same scratch-copy technique as the control above,
// because the fire-site scan reads the reference checkout, not the fork tree.
if (existsSync(refDir)) {
  const up = JSON.parse(readFileSync(path.join(repoRoot, "harness", "upstream.json"), "utf8"))
  const scratch = mkdtempSync(path.join(os.tmpdir(), "glasspane-harness-hookctl-block-"))
  const started = failures.length
  try {
    for (const dir of up.scanDirs) cpSync(path.join(refDir, dir), path.join(scratch, dir), { recursive: true })
    const versionRel = "packages/opencode/package.json"
    mkdirSync(path.join(scratch, path.dirname(versionRel)), { recursive: true })
    cpSync(path.join(refDir, versionRel), path.join(scratch, versionRel))
    mkdirSync(path.join(scratch, path.dirname(up.hooksFile)), { recursive: true })
    cpSync(path.join(refDir, up.hooksFile), path.join(scratch, up.hooksFile))
    const promptRel = "packages/opencode/src/session/prompt.ts"
    const promptAbs = path.join(scratch, promptRel)
    const prompt = readFileSync(promptAbs, "utf8")
    // Wrap the two opening lines of the dispatch in a `/* … */` block whose quoted-name line is a
    // MIDDLE line (no markers of its own). That is exactly the shape the per-line stripper missed.
    const from = '      yield* plugin.trigger(\n        "chat.message",'
    const to = '      /*\n      yield* plugin.trigger(\n        "chat.message",\n      */'
    const mutated = prompt.replace(from, to)
    if (mutated === prompt) bad("hook-liveness (block comment): the mutation did not apply to the copied prompt.ts — this control proves nothing")
    else {
      writeFileSync(promptAbs, mutated)
      const got = runWithEnv("harness/tools/hook-liveness.mjs", ["--check"], { HARNESS_UPSTREAM_CHECKOUT: scratch })
      if (got.rc !== 1) bad(`hook-liveness (block comment): a dispatch inside a /* */ block is dead, not still live: exited ${got.rc}, expected 1\n${got.text.slice(0, 800)}`)
      for (const needle of ["dead-hook set changed", "chat.message"]) {
        if (!got.text.includes(needle)) bad(`hook-liveness (block comment): a dispatch inside a /* */ block is dead, not still live: exited ${got.rc} but never named "${needle}" — a red that does not name its rule is not a control\n${got.text.slice(0, 800)}`)
      }
      if (failures.length === started) ok("hook-liveness: a dispatch inside a /* */ block is dead, not still live: exit 1, named as expected")
    }
  } finally {
    rmSync(scratch, { recursive: true, force: true })
  }
} else {
  console.log(`note  hook-liveness block-comment site NOT OBSERVED: no reference checkout at ${path.relative(repoRoot, refDir)} — the block-comment guard could not be driven here. This is not a pass.`)
}
// hook-liveness fork-side: the `BOUND_HOOKS` citation check must also strip comments. The fork's
// glasspane-compaction.ts carries a doc comment that quotes the hook name it binds, and the
// citation resolver used to match the quoted-name regex against RAW bytes, so removing the live
// member while the explanatory comment survived still read "2/2 binding sites resolve" (exit 0).
// This mutation removes exactly the live member — the comment at line ~66 stays — and expects the
// citation to go red by name. On the raw matcher it exited 0 (the blind spot); reverse-proven
// 2026-11-26 before the fix. The other bound hook (tool.execute.after) has no such comment, so the
// two hooks answer independently: the `mustNot` pin keeps this control from passing on the wrong hook.
mustGoRed(
  "harness/glasspane-harness/packages/opencode/src/plugin/glasspane-compaction.ts",
  "hook-liveness: a fork binding whose only mention survives as a comment is stale, not bound",
  (text) => text.replace('"experimental.session.compacting": async (hookInput, output) => {', '"experimental.session.removed-by-selftest": async (hookInput, output) => {'),
  "harness/tools/hook-liveness.mjs",
  ["--check"],
  1,
  ["no longer names", "experimental.session.compacting"],
  ["tool.execute.after"],
)
// surface-semantics: coverage compared counts, so a same-length substitution was green. Two probes —
// a golden that stopped carrying names, and one whose names are foreign but the same length.
mustGoRed(
  "harness/contracts/surface-semantics.json",
  "surface-semantics: a golden with no file-name list cannot claim to have cleared the surface",
  (text) => json(text, (g) => {
    for (const surface of Object.values(g.surfaces ?? {})) delete surface.files
  }),
  "harness/tools/surface-semantics.mjs",
  ["--check"],
  1,
  ["the golden carries no file-name list"],
)
mustGoRed(
  "harness/contracts/surface-semantics.json",
  "surface-semantics: a same-count substitution of the scan set is red by name",
  (text) => json(text, (g) => {
    for (const surface of Object.values(g.surfaces ?? {})) {
      if (Array.isArray(surface.files) && surface.files.length)
        surface.files = surface.files.map((f, i) => (i === 0 ? `${f}`.replace(/[^/]+$/, "somewhere-else.ts") : f))
    }
  }),
  "harness/tools/surface-semantics.mjs",
  ["--check"],
  1,
  ["the scan set changed identity"],
)
// verdict-synthesis counted only the `?` arm of a ternary, so a false-arm verdict
// (`ok ? "passed" : "failed"`) scored 1 and the false half was invisible. The rule now counts both
// arms (2), and the in-ruler positive control demands EXACTLY 2 — so a predicate that regresses to
// `?`-only makes that control fire. This mutation restores the one-arm scoring and demands the
// exact-count refusal by name: the fixed point for "the false arm is a verdict too".
mustGoRed(
  "harness/tools/surface-semantics.mjs",
  "surface-semantics: a ternary scored by one arm is refused by the exact-count positive control",
  (text) => {
    const next = text.replace(
      "if (isBookkeeping(code.slice(0, match.index))) continue\n    count += 2",
      "if (isBookkeeping(code.slice(0, match.index))) continue\n    count += 1",
    )
    if (next === text) throw new Error("control could not locate the ternary `count += 2` — it would prove nothing")
    return next
  },
  "harness/tools/surface-semantics.mjs",
  ["--check"],
  2,
  ["expected exactly 2"],
)

mustGoRed(
  "harness/contracts/surface-semantics.json",
  "surface-semantics: a golden that recorded absolute paths is red, not merely unmatched",
  (text) => json(text, (g) => {
    const surface = Object.values(g.surfaces ?? {})[0]
    if (Array.isArray(surface?.files) && surface.files.length) surface.files[0] = "/Volumes/Eng-Dev/GlassPane/" + surface.files[0]
  }),
  "harness/tools/surface-semantics.mjs",
  ["--check"],
  1,
  ["the golden records", "absolute path(s)"],
)

// 17-20. the four controls for the 2026-11-03 ruler-layer fixes. They exist because the fixes
// close "printed-but-never-validated" shapes: brand-surface's four bar-shape regexes had NO
// positive control (measured: neutering `upstream-npm-name` to a never-matching pattern left
// `--check` printing "no unrecorded brand drift" with exit 0, and planting
// `prompts.intro("Uninstall OpenCode")` — the literal that actually shipped in uninstall.ts —
// produced zero rule hits); fork-diff's four-bucket `counts` block was printed by the offline
// lane and read by nothing in either lane (forging `counts.identical → 1` exited 0);
// tool-surface's `totalToolSurfaceLoc` was recorded since the golden's first shape and read back
// by nothing. Each control attacks the guard's own input and demands the named diagnosis.
mustGoRed(
  "harness/glasspane-harness/packages/opencode/src/cli/cmd/uninstall.ts",
  "brand-surface: a planted prompts.intro leak is hit ×1 and red",
  (text) => `${text}\nprompts.intro("Uninstall OpenCode")\n`,
  "harness/tools/brand-surface.mjs",
  ["--check"],
  1,
  ["upstream-in-user-text ×1"],
  ["no unrecorded brand drift"],
)
mustGoRed(
  "harness/tools/brand-surface.mjs",
  "brand-surface: a neutered pattern is refused by the in-ruler positive control",
  (text) => text.replace("occ(text, /(^|[^@\\w-])opencode-ai/g)", "occ(text, /NEVERMATCHESNEVER/g)"),
  "harness/tools/brand-surface.mjs",
  ["--check"],
  2,
  ['positive control: rule "upstream-npm-name" does not fire'],
)
mustGoRed(
  "harness/contracts/fork-diff.json",
  "fork-diff: a forged counts block is red in whichever lane this machine runs",
  (text) => json(text, (g) => (g.counts.edited = g.counts.edited + 1)),
  "harness/tools/fork-diff.mjs",
  ["--check"],
  1,
  ["golden counts disagree"],
)
// The forged-`edited` control above proves the bucket whose name LIST can be cross-checked. The
// largest bucket, `counts.identical`, has no name list — this battery runs WITH the clone present,
// so here it is caught by the clone-present lane's "recorded != measured" comparison. The forgery
// below drives exactly that, demanding the "printed claim with no reader" diagnosis by name.
//
// (The `refFiles` bucket-sum identity added in this same change is the OFFLINE-lane fixed point:
// without the clone, `identical` had no reader at all and this forgery exited 0. The battery cannot
// hide the clone to reach that lane, so that half is proven by the offline run recorded in SYNCLOG —
// identical forged to 1 there exits 1 naming "must sum to the total", and the unforged golden passes.)
mustGoRed(
  "harness/contracts/fork-diff.json",
  "fork-diff: a forged counts.identical is red, not a printed claim with no reader",
  (text) => json(text, (g) => (g.counts.identical = 1)),
  "harness/tools/fork-diff.mjs",
  ["--check"],
  1,
  ["counts block was a printed claim with no reader"],
)
mustGoRed(
  "harness/contracts/tool-surface.json",
  "tool-surface: totalToolSurfaceLoc now has a reader — the golden's own arithmetic",
  (text) => json(text, (g) => (g.totalToolSurfaceLoc = g.totalToolSurfaceLoc + 1)),
  "harness/tools/tool-surface.mjs",
  ["--check"],
  1,
  ["totalToolSurfaceLoc"],
)

// 21. product-surface's `installer-curl-pinned` reads FOUR copy sites, and the fourth is the
// installer's own usage header. Until 2026-11-08 the list held three docs, so taking 0.14.5 turned
// those three red by name while `scripts/install.sh:4` went on handing readers v0.14.4 and the lane
// reported exactly three problems. The header's comment claims it "is product.json's install.curl";
// this control makes that claim comparable. The wrong tag is DERIVED from the manifest, not
// hardcoded, so the control does not rot at the next release.
const headerCurl = () => JSON.parse(readFileSync(path.join(fork, "product.json"), "utf8")).install.curl
const breakHeader = (text) => {
  const curl = headerCurl()
  // A no-op mutation would let an already-red header satisfy this control while measuring nothing.
  if (!text.includes(curl)) bad("21: the installer header does not carry product.json's install.curl BEFORE the mutation — the control would prove nothing")
  return text.replace(curl, curl.replace(/\/v[^/]+\//, "/v0.0.0-not-this-release/"))
}
mustGoRed(
  "harness/glasspane-harness/scripts/install.sh",
  "product-surface: the installer's own usage header is a copy site too",
  breakHeader,
  "harness/tools/product-surface.mjs",
  ["--check"],
  1,
  ["[installer-curl-pinned] scripts/install.sh does not carry product.json's pinned install line verbatim"],
)

// 21b. causality: with the fourth site dropped from the list, the SAME header mutation is green.
// This is the difference between "the lane happens to be red" and "this edit is what makes it red" —
// and it is also the reproduction of the defect as it shipped, not a description of it.
{
  const toolPath = "harness/tools/product-surface.mjs"
  const abs = path.join(repoRoot, toolPath)
  const source = readFileSync(abs)
  const neuteredFile = "harness/tools/rulers-selftest-neutered-curl.mjs"
  const neuteredAbs = path.join(repoRoot, neuteredFile)
  const marker = `for (const doc of ["README.md", "README.zh-CN.md", "docs/install.md", "scripts/install.sh"]) {`
  if (!source.toString("utf8").includes(marker)) bad("21b: the copy-site list cannot be located in product-surface.mjs — this control would prove nothing")
  else {
    const headerAbs = path.join(fork, "scripts", "install.sh")
    const original = readFileSync(headerAbs)
    const before = sha(original)
    try {
      writeFileSync(neuteredAbs, source.toString("utf8").replace(marker, `for (const doc of ["README.md", "README.zh-CN.md", "docs/install.md"]) {`))
      writeFileSync(headerAbs, breakHeader(original.toString("utf8")))
      const got = run(neuteredFile, ["--check"])
      if (got.text.includes("scripts/install.sh does not carry")) bad("21b: the neutered copy still reads the header, so the control is not neutered")
      else ok("21b control live: dropping the fourth site makes the same header mutation green — that is the defect as it shipped")
    } finally {
      writeFileSync(headerAbs, original)
      if (sha(readFileSync(headerAbs)) !== before) bad(`21b: RESTORE FAILED — scripts/install.sh is not the byte sequence this control found (${before.slice(0, 12)} → ${sha(readFileSync(headerAbs)).slice(0, 12)})`)
      rmSync(neuteredAbs, { force: true })
      if (existsSync(neuteredAbs)) bad(`21b: the neutered copy was not removed (${neuteredFile})`)
    }
  }
}

// 22. hook-liveness --probe: a recognizable upstream tree that no longer carries the pinned plugin
// floor is DRIFT (exit 1, "freeze the upgrade"), not "cannot measure" (exit 2). Measured 2026-12-15
// against the real v2.5.1 tag: root package.json name=opencode, but packages/plugin/src/index.ts and
// packages/opencode/package.json both answer 404. Before the fix the probe reported that removed file
// as `missing <path>` → exit 2, which reads as "network hiccup, retry later" for a frozen-upgrade
// verdict. The control builds a scratch v2.x-shaped tree (recognizable root, no floor) and a bare dir
// (no recognizable root) and requires the two DIFFERENT answers — a fix that collapsed them would be
// as wrong as the defect. The bare-dir case is the counter-control: it must still be exit 2.
{
  const scratch = mkdtempSync(path.join(os.tmpdir(), "hook-liveness-probe-"))
  const runProbe = (env) => {
    try {
      return { rc: 0, text: execFileSync(process.execPath, ["harness/tools/hook-liveness.mjs", "--probe"], { cwd: repoRoot, encoding: "utf8", env: { ...process.env, ...env } }) }
    } catch (e) {
      return { rc: e.status ?? 1, text: `${e.stdout ?? ""}${e.stderr ?? ""}` }
    }
  }
  try {
    // Recognizable upstream tree (root package.json name=opencode) whose pinned floor is gone.
    const v2 = path.join(scratch, "v2x")
    mkdirSync(path.join(v2, "packages", "cli"), { recursive: true })
    writeFileSync(path.join(v2, "package.json"), JSON.stringify({ name: "opencode", version: "2.5.1" }))
    writeFileSync(path.join(v2, "packages", "cli", "package.json"), JSON.stringify({ name: "@opencode-ai/cli", version: "2.5.1" }))
    const drift = runProbe({ HARNESS_UPSTREAM_CHECKOUT: v2 })
    const started = failures.length
    if (drift.rc !== 1) bad(`22: a v2.x tree with the pinned floor removed exited ${drift.rc}, expected 1 (drift, not unmeasurable)\n${drift.text.slice(0, 500)}`)
    if (!drift.text.includes("上游换了插件地板")) bad(`22: the drift verdict did not name 上游换了插件地板 — an exit 1 that does not name the freeze reason is not a control\n${drift.text.slice(0, 500)}`)
    if (drift.text.includes("missing ")) bad(`22: the probe still said "missing <path>" for a removed floor, so it is still misdiagnosing drift as an unreadable checkout`)

    // Bare dir with NO recognizable root: still exit 2 ("cannot measure"), unchanged.
    const bare = path.join(scratch, "bare")
    mkdirSync(bare, { recursive: true })
    const cannot = runProbe({ HARNESS_UPSTREAM_CHECKOUT: bare })
    if (cannot.rc !== 2) bad(`22: a bare dir with no recognizable root exited ${cannot.rc}, expected 2 (cannot measure)\n${cannot.text.slice(0, 500)}`)
    if (!cannot.text.includes("missing ")) bad(`22: the bare-dir case did not report a missing checkout\n${cannot.text.slice(0, 500)}`)

    if (failures.length === started) ok("22: a removed pinned floor in a recognizable tree is drift (exit 1, named), a bare dir is still unmeasurable (exit 2)")
  } finally {
    rmSync(scratch, { recursive: true, force: true })
    if (existsSync(scratch)) bad(`22: the probe control's scratch tree was not removed (${scratch})`)
  }
}

if (git("status", "--porcelain").split("\n").filter((l) => l && !l.startsWith("??")).length > 0) {
  bad("closure: the battery left tracked files modified in the worktree:\n" + git("status", "--porcelain"))
} else ok("closure: no tracked file left modified")

// Untracked scratch the battery created and did not remove. The tracked check above is blind to
// it (`??` filtered out), so this is the half that catches a control leaking its scratch dir.
const untrackedAtEnd = git("-c", "core.quotepath=off", "status", "--porcelain", "-z")
  .split("\0")
  .filter((l) => l.startsWith("?? "))
  .map((l) => l.slice(3))
const leakedScratch = untrackedAtEnd.filter((rel) => !untrackedAtStart.has(rel))
if (leakedScratch.length) {
  bad("closure: the battery left untracked scratch it created and did not remove:\n" + leakedScratch.map((r) => `  ${r}`).join("\n"))
} else ok("closure: no untracked scratch left behind")

if (failures.length) {
  console.error(`rulers-selftest: ${failures.length} control(s) failed to behave as claimed`)
  process.exit(1)
}
// provider-surface's own controls live in `harness/tools/provider-surface-selftest.mjs`, a separate
// step placed AFTER `bun install` in this job. They cannot live here: this battery runs with no fork
// workspace installed, so a ruler that reads two resolved `providers.ts` files would answer exit 2
// ("NOT OBSERVED") and the control would be reporting the absence of a dependency rather than the
// presence of a guard — the ordering lesson `kernel-pin` and the redirect-policy selftest each
// already carry a comment about.

console.log("rulers-selftest: every guard named its own rule, every mutation was restored by sha256")
