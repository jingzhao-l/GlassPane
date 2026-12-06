import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

// Why this gate exists: bumping `iterate-kernel` touches FOUR places and the kernel-bump
// lane missed one (2026-12-06, commit a18ccda5 raised mcp-shell/package.json to 0.1.22 and
// the fork's kernel-pin.json to 0.1.22 but left mcp-shell/package-lock.json at 0.1.21).
// Every other gate was green — bundle-kernel-schemas' three-same-number compares manifest =
// installed-node_modules = fork pin, and check-kernel-corpus' mcp-shell leg reads the
// manifest, not the lock — so nothing read the lock. But `npm ci` trusts ONLY the lock, and
// it fails closed: "lock file's iterate-kernel@0.1.21 does not satisfy iterate-kernel@0.1.22".
// CI does `npm ci`, so a consumer lane that shipped this would break the install gate while
// every contract gate stayed green. This suite reads the lock the same way `npm ci` does.
const HERE = path.dirname(fileURLToPath(import.meta.url));
const SHELL = path.resolve(HERE, "..");

const manifest = JSON.parse(readFileSync(path.join(SHELL, "package.json"), "utf8"));
const lock = JSON.parse(readFileSync(path.join(SHELL, "package-lock.json"), "utf8"));

/** The declared deps of `glasspane-mcp` — the package this directory publishes. */
function declaredDeps() {
  return { ...(manifest.dependencies ?? {}), ...(manifest.devDependencies ?? {}) };
}

/** `npm ci` resolves the top-level package's deps from the lock's own packages[""] entry. */
function lockTopDeps() {
  const root = lock.packages?.[""];
  return { ...(root?.dependencies ?? {}), ...(root?.devDependencies ?? {}) };
}

/** What `npm ci` would materialize into node_modules for a dep, from packages["node_modules/<name>"]. */
function lockInstalledVersion(name) {
  return lock.packages?.[`node_modules/${name}`]?.version ?? null;
}

test("every mcp-shell dependency pin matches its own package-lock.json (npm ci trusts only the lock)", () => {
  const deps = declaredDeps();
  const top = lockTopDeps();
  const drifted = [];
  for (const [name, spec] of Object.entries(deps)) {
    if (spec.includes("file:") || spec.includes("workspace:")) continue;
    const topSpec = top[name];
    if (topSpec !== spec) {
      drifted.push(
        `packages[""].${name} declares ${topSpec ?? "NOTHING"} but manifest declares ${spec}`,
      );
    }
  }
  assert.deepEqual(
    drifted,
    [],
    `mcp-shell/package.json and mcp-shell/package-lock.json are out of sync — ` +
      `CI runs \`npm ci\`, which fails closed on exactly this (EUSAGE: "package.json and ` +
      `package-lock.json are not in sync"). Fix: in the same batch as any dependency bump, ` +
      `re-run \`npm install\` from an isolated copy of mcp-shell/ so its nested lock moves with it. ` +
      `Drift:\n  ${drifted.join("\n  ")}`,
  );
});

test("the lock's materialized iterate-kernel equals the version the manifest pins", () => {
  const spec = declaredDeps()["iterate-kernel"];
  assert.ok(spec, "mcp-shell must declare iterate-kernel (it bundles and imports it)");
  const installed = lockInstalledVersion("iterate-kernel");
  assert.equal(
    installed,
    spec,
    `npm ci would install iterate-kernel@${installed ?? "NOTHING"} from the lock while the ` +
      `manifest pins ${spec}; the shipped artifact's contract would be whatever the lock says, ` +
      `not what the manifest claims. The lock is the source \`npm ci\` obeys.`,
  );
});
