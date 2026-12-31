# Releasing

How a version actually ships: bump, tag, publish, then verify what was published. The
npm channel is primary; the GitHub release assets are the installer's fallback.

## Before the first npm publish from CI: trusted publishing

npm's **Trusted Publisher** (OIDC) is what lets the release workflow publish without a
long-lived npm token sitting in GitHub secrets. Each package needs one connection
configured on npmjs.com, and it must match the workflow exactly.

For this repository, the values are fixed by `.github/workflows/release.yml`:

| Field in npmjs.com | Value |
| --- | --- |
| Registry | npmjs.com |
| Provider | GitHub Actions |
| Organization or user | `jingzhao-l` |
| Repository name | `glasspane-harness` |
| Workflow filename | `release.yml` (the file in `.github/workflows/`, not a path) |
| Environment name | `release` |

The publishing jobs carry `environment: release` and `permissions: id-token: write`,
so those two lines in the workflow exist precisely to match the form above. The
environment is also the place to require a reviewer, which is the human half of the gate.

To configure it, for each of the three packages
(`glasspane-harness`, `glasspane-harness-darwin-arm64`, `glasspane-harness-darwin-x64`):

1. Sign in to npmjs.com as `jingzhao-l`.
2. Open the package → **Settings** → **Trusted Publisher** (under "Access", next to
   Collaborators).
3. Choose **GitHub Actions**, then fill in the five fields above.
4. Tick **Automatically publish to npmjs** (or, if you want the two-step flow, leave
   that off and use `npm stage publish` / `npm stage approve` — the workflow falls back
   to staging when a direct publish is refused, and prints the stage id).
5. Save.

The same thing from a terminal, if you have a token that is allowed to change package
settings:

```bash
npm trust github glasspane-harness          --file release.yml --repo jingzhao-l/glasspane-harness --env release --allow-publish --allow-stage-publish
npm trust github glasspane-harness-darwin-arm64 --file release.yml --repo jingzhao-l/glasspane-harness --env release --allow-publish --allow-stage-publish
npm trust github glasspane-harness-darwin-x64   --file release.yml --repo jingzhao-l/glasspane-harness --env release --allow-publish --allow-stage-publish
npm trust list glasspane-harness          # read back
```

Things worth knowing, because they are the usual way this is set up wrong:

- **npm does not validate the configuration when you save it.** A typo surfaces as a
  publish failure, not a form error. After configuring, run one real publish.
- **The fields are case-sensitive and exact**, and the workflow name is the *calling*
  workflow. Our publish is a `workflow_dispatch` on `release.yml`, so `release.yml` is
  the name to use.
- `npm trust list` / `npm trust revoke` need interactive-equivalent auth; a token that
  bypasses 2FA gets `403` on trust endpoints, which is why this is an owner step and not
  an automated one.
- Connections cannot be edited: delete and recreate. Up to 10 per package.
- Cloud-hosted runners only (ours are `macos-15` for darwin-arm64, `macos-15-intel` for darwin-x64
  and `ubuntu-latest`). Both macOS legs pin an explicit macOS 15 label rather than riding
  `macos-latest`, so the two binaries cannot drift onto different OS generations mid-migration.
  The served set is recorded in [`contracts/runner-images.json`](../contracts/runner-images.json)
  and enforced by `script/check-workflows.mjs` rule 5 — including that a matrix leg's image
  architecture matches the target it ships under.
- **A retired label does not go red, it goes silent.** GitHub removed every macOS 14 image on
  2026-11-02 ([runner-images#15226](https://github.com/actions/runner-images/issues/15226)); a job
  still pinned to `macos-14` is *cancelled* at queue time with no runner, no steps and no log. Every
  other lane can be green while the run's conclusion is `cancelled`, which `assert-ci-green` refuses
  — and `gh run rerun` cannot help, because a dispatched workflow reads the YAML at the dispatched ref
  and a pushed tag is never moved. That cost this product two version numbers (v0.14.3, v0.14.4).
  The remedy is to pin a served label, let CI go green on that commit, and take a NEW number.
  `macos-13` is likewise retired and no lane uses it. An image *name* is not a *label*:
  `macos-15-arm64` names the image whose label is `macos-15`, and pinning the name is cancelled just
  as silently.
- Until this is configured, publishing from CI is not possible; publish from a machine
  with `npm login` and a granular access token, or add the environment secrets and skip
  the OIDC path.


## Cutting a release

1. **Bump the version in both manifests, in the SAME commit**: `product.json` is the source of truth
   for humans, and `packages/opencode/package.json` must carry the identical number (plus the version
   header `bun.lock` embeds for that workspace, which a `bun install` refreshes). Then update
   `CHANGELOG.md`.

   What used to be claimed here — "bump `product.json` only; `check-version` fails the build if they
   disagree" — is false in this repository in two ways, and `release.yml`'s `version-check` step
   records the first: `scripts/check-version.mjs` is parent-monorepo tooling that is **not part of the
   subtree split**, so no lane of the repository that actually publishes ever ran it. And even in the
   parent it checks a *different* version line — the root `package.json` plus the mcp-shell, installer,
   updater, engine and README sites it enumerates; it does not read `product.json` or
   `packages/opencode/package.json` at all. So nothing "follows" anything: keeping the two manifests
   equal is a convention you satisfy by editing both files, and these are the machines that catch a
   one-file bump:

   - `harness/tools/product-surface.mjs` rules `manifest-version` and `lock-version` — the parent-side
     ruler, run from the fork root as `node ../tools/product-surface.mjs` (the command below);
   - this repository's `ci.yml` step **"Product manifest agrees with the package it ships"** — compares
     name, version and bins between `product.json` and `packages/opencode/package.json` on every push
     and PR;
   - `release.yml`'s **`version-check`** job — compares the *tag* with both manifests and refuses before
     anything is built, checksummed or GPG-signed; its printed remedy is exactly "bump product.json and
     packages/opencode/package.json in the SAME commit".

   Only the release lane compares the tag; the two manifest-vs-manifest checks are what make a bump
   wrong at the commit rather than at the tag — so run the commands below before committing, not after
   tagging.

   ```bash
   # from the fork root
   $EDITOR product.json packages/opencode/package.json CHANGELOG.md
   bun install                          # rewrites the version header bun.lock embeds for packages/opencode
   node ../tools/product-surface.mjs    # manifest, build, publish, installers, pipelines agree
   node ../../scripts/check-doc-links.mjs
   ```

2. **Commit** with the golden records in the same commit as the tree changes:

   ```bash
   # from the fork root — `../tools` is harness/tools (the rulers), `../../` is the GlassPane monorepo root
   node ../tools/fork-diff.mjs --record
   node ../tools/tool-surface.mjs --record
   node ../tools/brand-surface.mjs --record
   # Stage by name, never `git add -A`: this monorepo is routinely held dirty by a
   # parallel lane (the engine/MCP-shell daily run works in the same checkout), and an
   # `-A` here commits their half-finished work under my message. `git status --porcelain`
   # before and after, and the after-list must contain only the files this batch touched.
   git add ../../harness/contracts/fork-diff.json ../../harness/contracts/tool-surface.json
   git add packages/opencode/script/publish.ts ../../.github/workflows/harness-contract.yml
   git commit -F /var/tmp/gp-release-commit-message
   ```

3. **Push, then sync the split** (the published repository is a subtree of this monorepo):

   ```bash
   git push origin main
   git subtree split --prefix=harness/glasspane-harness -b split/glasspane-harness
   # Prove the split before publishing it: the branch's tree must be byte-for-byte the
   # directory in this commit. A previous release lost seven files that were on disk but
   # never committed, and every fork-side check still passed because the four-bucket
   # comparison runs against the working tree.
   test "$(git rev-parse split/glasspane-harness^{tree})" = "$(git rev-parse HEAD:harness/glasspane-harness)"
   # Then a normal push. `--force` is not the default step: the split branch is
   # fast-forward whenever nobody rewrote it, and an unconditional force silently
   # discards commits the remote had that this one does not. Only if the remote genuinely
   # moved ahead — and only after writing down in SYNCLOG.md which commits are being
   # overwritten and why — use a lease that names the expected SHA:
   git push https://github.com/jingzhao-l/glasspane-harness.git \
     split/glasspane-harness:refs/heads/main
   # fallback: --force-with-lease=split/glasspane-harness:<expected-remote-sha>
   ```

   **3b. When the close-out notes land, repeat this step — it consumes no version.**
   The record of a release (`SYNCLOG.md`, `CHANGELOG.md`) can only be written after the tag
   exists, so at the end of every round trunk legitimately holds lines the artifact does not.
   That is a reason to re-push the 搬运 branch, never a reason to let it drift: the parent-side
   lane `harness/tools/release-artifact.mjs` requires split `refs/heads/main` to equal trunk's
   subtree **at all times**, and grants the *tag* exactly one named, printed allowance
   (`△ artifact`) for those two files in the lagging direction. A round that ends without this
   re-push leaves the parent CI red — measured 2026-10-16, when the 0.8.0 close-out notes were
   committed to trunk and never re-split, so the shipped `v0.8.0` archive did not contain the
   record of its own release, and the same comparison showed trunk had silently lost a line the
   split still held.

4. **Tag** the same tree that is on `main` — the tag *is* the release identity.
   **The tag must be a signed tag (`git tag -s`), never a lightweight one.** The split
   repo's `tag-identity.sh` gate refuses a tag with no signature behind it ("a pointer
   with no signature is not provenance: it can be re-pointed by any actor with write
   access and nothing here would notice"). Sign it on the split commit *before* pushing,
   with the key the installer pins (`GLASSPANE_HARNESS_SIGNING_FPR`):

   ```bash
   git tag -s v0.14.9 -m "glasspane-harness 0.14.9" <split-commit-sha>
   git tag -v v0.14.9        # must report a good signature from the pinned key
   ```

   Then push the *signed tag object*. **Get this right the first time:** the split repo's
   `published-tags-immutable` ruleset (id 26423927, `enforcement: active`,
   `current_user_can_bypass: never`, empty bypass set) makes every `refs/tags/v*`
   immutable the moment it lands — delete, update and non-fast-forward are all rejected
   server-side, and admin `bypass-actors` returns 404. A lightweight tag pushed by mistake
   cannot be corrected or removed; the release fails and the number is burned. Advance the
   version and re-tag signed (measured 2026-11-09, when a lightweight `v0.14.7` was burned
   this way and the batch moved to `0.14.8`).

   ```bash
   git push https://github.com/jingzhao-l/glasspane-harness.git \
     refs/tags/v0.14.9:refs/tags/v0.14.9
   ```

5. **Publish to npm** — either let the workflow do it:

   ```
   gh workflow run release.yml --repo jingzhao-l/glasspane-harness --ref v0.4.0 -f publish_npm=true -f confirm=true
   ```

   `--ref` names the tag you cut in step 4, and it is not optional. `gh workflow run` defaults
   to the repository's default branch, so without it `github.ref` is `refs/heads/main` while
   the release wants `refs/tags/v0.4.0`; the split repo's `publish-gate` step asserts
   `[ "$DISPATCH_REF" = "refs/tags/${WANT}" ]` and refuses the run — same bytes, different
   provenance, because the attestation would name the branch, and a checkout of the default
   branch is not guaranteed to be the tree the tag points at. When the gate refuses, it prints
   this exact command with `--ref` filled in; copy that line rather than the one above.

   ```bash
   gh workflow run release.yml --repo jingzhao-l/glasspane-harness \
     --ref "v$(node -p "require('./product.json').version")" \
     -f publish_npm=true -f confirm=true
   ```

   or from a machine with a token — but only the dry run, which validates every tarball
   and publishes nothing:

   ```bash
   cd packages/opencode
   bun run build                      # two targets: darwin-arm64, darwin-x64
   bun run script/publish.ts --dry-run  # validate every tarball, publish nothing
   ```

   The real `bun run script/publish.ts` is **refused outside CI**: provenance is a promised property
   of every release (README and the npm manifest say so), and npm can only attest it with the OIDC
   token a GitHub Actions runner holds. A laptop publish would ship without that attestation and
   silently degrade the promise, so the script exits 2 with the remedy — dispatch `release.yml`
   (`publish_npm=true`, `confirm=true`) rather than running publish.ts by hand. The refusal lives
   after the `--dry-run` return and the already-published early return, so both of those keep
   working outside CI.

6. **Verify what was published.** The npm registry can serve a stale read replica for a
   few minutes after an accepted publish, so verify with the CLI (which is authoritative),
   and then run the end-to-end check:

   ```bash
   # The registry has to be NAMED on this path, exactly as it is on every other npm path in this
   # product (`publish.ts` and `verify-published.ts` pass `--registry ${product.registry}`, and
   # `harness/tools/product-surface.mjs` refuses `publish-registry` if they stop). A bare `npm view`
   # reads whatever `npm_config_registry` / `~/.npmrc` / a project `.npmrc` points at, so an unpassed
   # flag can answer "404" or "0.4.0" about a mirror instead of about the release.
   registry="$(node -p "require('./product.json').registry")"   # https://registry.npmjs.org
   npm view glasspane-harness@0.4.0 version --registry "$registry" --prefer-online
   cd packages/opencode && bun run script/verify-published.ts
   ```

   `verify-published` installs the *published* tarball into a throwaway prefix, runs
   `--version`, and checks the embedded web app is served by that binary. A green publish
   with a red `verify-published` is a broken release, not a noisy one.

   It answers with three verdicts, because two different things can go wrong and only one of
   them is the release's fault:

   - **exit 0** — the installed binary served the embedded page (doctype plus bundled
     `/assets/` references). This is the only output that means "the release works".
   - **exit 1** — a `FAIL` line naming what is wrong. If the server printed its
     `listening on` line and still will not serve the page, that is a bad release: stop and
     fix the artifact, do not re-run the lane.
   - **exit 2** — `NOT OBSERVED`. The server never said it was listening inside the wait
     budget (900 s; measured 326 s for the published 0.7.5 on a machine at load average 88,
     because a 108 MB single-file binary has to page in before it binds). Nothing is
     concluded about the bundle — this is not a pass, and it is not a red release either.

   Re-run exit 2 on a quieter machine, or take the hand command it prints. `--prefix <dir>`
   re-checks an install you already made (the npm install is the slow step) and prints that
   the registry comparison was skipped. The gate itself is under
   `harness/tools/verify-published-selftest.sh`, which drives it with three fake prefixes —
   the one serving an error page is what proves a red release still reads red.

7. **Deprecate, do not unpublish.** If a version turns out to be broken, publish a fixed
   one and `npm deprecate` the bad version with the reason in the message. Unpublishing
   burns the version number for everyone who already has it.

## Refreshing the model catalog

`contracts/models-catalog.json` is the provider/model catalog the binary embeds. It is a file in
the tree, not a response: `packages/opencode/script/generate.ts` reads it and the build **fails by
name** if it is missing rather than reaching for the network, because `Bun.build({define})` pastes
those bytes into the signed artifact and a live endpoint would decide them on build day.

A refresh is a deliberate commit:

```bash
# from the fork root
curl -fsSL https://models.dev/api.json -o /tmp/models.json
node -e 'const s=JSON.parse(require("fs").readFileSync("/tmp/models.json","utf8"));const k=Object.keys(s);if(!k.length)throw new Error("empty catalog");require("fs").writeFileSync("contracts/models-catalog.json",JSON.stringify(s));console.log("providers",k.length)'
git add contracts/models-catalog.json && git commit -F /var/tmp/gp-catalog-refresh
```

`MODELS_DEV_API_JSON=<file>` points the build at a different file, and
`GLASSPANE_MODELS_FETCH_LIVE=1` makes it fetch the endpoint for a one-off diagnostic build — neither
is ever used to produce a release, and a release whose catalog came from either is not reproducible
from its tag. At runtime the product does not fetch a catalog at all unless the operator sets
`OPENCODE_MODELS_URL`; see `docs/models-and-keys.md`.

## Four failures this lane has actually hit

Each of these cost a full CI cycle to find, and all four are things the workflow
*looked* correct about. They are listed here so the next person does not pay for
them again.

**1. `Script not found "build"` — a `run:` step in the wrong directory.**
`build` is a script in `packages/opencode/package.json`; the workspace root has no
such script. A step needs `working-directory: packages/opencode`. This has bitten
both the `binaries` job and the `npm` platform job, because they are separate
copies of the same step. `scripts/check-workflows.mjs` rule 2b now asserts that
every `bun run <name>` names a script that exists in the package the step runs in.

**2. `ENOENT: product.json` — a path that is right until you `cd`.**
`product.json` is the *product root's*. From `packages/opencode` it is
`../../product.json`. A bare `product.json` dies with ENOENT, and it dies after a
complete platform build, which is the expensive way to learn a path is wrong.
Rule 2c checks literal `readFileSync('…')` paths — but it resolves against
`working-directory` only, so a `cd` *inside* the script is invisible to it. Spell
the `../../` form explicitly: that is the version the gate can verify.

**3. `E422 … "repository.url" is ""` — provenance is checked against the manifest.**
npm compares the repository recorded in the provenance bundle with the published
manifest and rejects the upload when they disagree. The wrapper package carried a
`repository` field and the platform packages did not, so *both* `--provenance` and
the staged fallback were refused. The platform manifest is generated in
`script/build.ts`; it now takes `repository` / `bugs` / `homepage` / `license`
from `product.json`'s `repo`, the same source the wrapper uses.

**4. `E409 Cannot publish over previously staged version` — a version number you
can never use again.** Once npm has a version *staged*, that version number is
unpublishable and `npm stage list` does not show it. Do not probe version numbers
with `npm publish --dry-run`: on npm ≥ 11 that flag still PUTs the version. Use
the publish script's own `--dry-run`, which only packs. If a number is already
lost, increment past it and say so in `CHANGELOG.md` rather than leaving a gap
that looks like a mistake.

## Pushing to this repository

Use **SSH**, not HTTPS:

```bash
git push git@github.com:jingzhao-l/glasspane-harness.git HEAD:refs/heads/main
```

An HTTPS push fails with `refusing to allow an OAuth App to create or update
workflows` — that is GitHub restricting the OAuth token, not a branch protection
rule, and no amount of retrying changes it. The repository is a subtree split of
`GlassPane`'s `harness/glasspane-harness/`, so the source of truth for any change
is that directory in the monorepo; copy the file(s) into this tree and commit
here.

## Assets (the installer's fallback)

`install.sh` prefers npm and only reaches for a release asset when npm is unavailable. The
assets are built by the `binaries` job with `OPENCODE_RELEASE=1`; they are named
`glasspane-harness-<platform>.zip` — **no version in the filename** (the tag in the URL
already scopes it) and `.zip` rather than `.tar.gz`, because `script/build.ts` only
tars up Linux targets. Every asset ships with a `SHA256SUMS.txt` manifest and a
detached `<asset>.asc` signature, and the installer checks both: the checksum decides
integrity and refuses to install on mismatch, the signature decides provenance and the
installer refuses when it cannot be established — which includes a machine with no `gpg`,
the stock macOS state (`brew install gnupg`). Waiving either refusal is an explicit act,
`GLASSPANE_HARNESS_ALLOW_UNVERIFIED=1`, and the summary line then records the override as
the reason. If the asset lane is still queued on macOS runners, that is
fine: npm is the channel that has to work, and the installer's npm path does not depend
on it.
