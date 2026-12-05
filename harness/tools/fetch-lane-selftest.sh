#!/usr/bin/env bash
# Reverse control for the `harness contract` lane's FETCH step.
#
# The fetch step is informational plumbing — download, unpack, name what arrived — and the
# verdict about whether upstream still ships the plugin floor belongs to hook-liveness --probe.
# It therefore MUST NOT die on a tree that lacks the pinned monorepo shape. It used to end in
# `node -p "… require('$DIR/packages/opencode/package.json') …"` under `set -euo pipefail`, so
# upstream's v2.x major bump (which removed packages/opencode/ entirely) made the step exit
# MODULE_NOT_FOUND and the job went red as "fetch failed" — indistinguishable from "we could
# not fetch", and it never reached the probe that would have answered exit 2 ("未观测").
#
# This script extracts the REAL fetch step out of .github/workflows/harness-contract.yml and
# replays it against two stub trees. No network: TAG only feeds an echo here, and the tarball
# is stood up as a directory, so this is offline and fast.
# Exit:  0 all expectations held, 1 a case did not behave, 2 the step could not be read.
set -u
cd "$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)" || exit 2
WORKFLOW="${FETCH_LANE_WORKFLOW:-.github/workflows/harness-contract.yml}"
STEP_NAME="Fetch upstream at the resolved tag"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

[ -f "$WORKFLOW" ] || { echo "MISSING $WORKFLOW"; exit 2; }

# Pull the `run: |` block that belongs to the fetch step (same extraction contract as
# probe-lane-selftest.sh: real file CI runs, editing the workflow re-arms the check).
node -e '
const fs = require("fs")
const [file, stepName] = process.argv.slice(1)
const lines = fs.readFileSync(file, "utf8").split("\n")
const start = lines.findIndex((l) => l.includes("name: " + stepName))
if (start < 0) { console.error("step not found"); process.exit(2) }
const run = lines.findIndex((l, i) => i > start && /^        run: \|$/.test(l))
if (run < 0) { console.error("run block not found"); process.exit(2) }
const out = []
for (let i = run + 1; i < lines.length; i++) {
  const l = lines[i]
  if (/^      - /.test(l) || /^  [a-zA-Z]/.test(l) || /^conclusion:/.test(l)) break
  out.push(l.replace(/^        /, ""))
}
if (out.length === 0) { console.error("empty run block"); process.exit(2) }
process.stdout.write(out.join("\n") + "\n")
' "$WORKFLOW" "$STEP_NAME" > "$TMP/step.sh" || { echo "READ FAILED — the step could not be extracted, so nothing was tested"; exit 2; }

[ -s "$TMP/step.sh" ] || { echo "EMPTY STEP BODY — nothing was tested"; exit 2; }
echo "extracted $(grep -c . "$TMP/step.sh") content lines from $WORKFLOW"

fail=0

# Stub curl: the download is not under test (fetching 142 MB on every selftest would be
# reckless), so the stub writes a REAL (tiny) tarball for whatever tree we are standing up —
# it reads the `-o` destination and `TARBALL_SRC` fixture directory the case exports. The step
# then unpacks and reports for real, so the version-reporting plumbing under test is the file
# CI runs, not a copy. If a future edit renames the curl arguments, the stub writes nothing and
# the unpack dies — that is the tripwire.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/curl" <<'EOF'
#!/usr/bin/env bash
dest=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) dest="$2"; shift 2 ;;
    *) shift ;;
  esac
done
if [ -z "${dest:-}" ] || [ ! -d "${TARBALL_SRC:-}" ]; then
  echo "fetch-lane-selftest: stub curl got no -o destination or no TARBALL_SRC fixture" >&2
  exit 22
fi
top="$(basename "$TARBALL_SRC")"
# Build the tarball OUTSIDE the tree being tarred, then move it into place. When the
# destination sits inside the source tree, GNU tar (the CI runner's tar) reads the
# growing archive as one of its own members and aborts with "file changed as we read
# it" — the selftest died on its own plumbing rather than on the step under test. BSD
# tar (this dev host) silently tolerates it, which is why this passed locally and only
# went red on CI.
stage="$(mktemp -d)"
tar czf "$stage/bundle.tgz" -C "$(dirname "$TARBALL_SRC")" "$top"
mv "$stage/bundle.tgz" "$dest"
rmdir "$stage" 2>/dev/null || true
EOF
chmod 755 "$TMP/bin/curl"

# Case A — the v2.x shape: upstream removed packages/opencode/, the host package is
# packages/cli. The old hard `require` crashed here; the step must exit 0 and report the
# version it did find.
v2="$TMP/upstream-v2"
mkdir -p "$v2/packages/cli"
printf '{"name":"opencode","version":"2.4.4"}\n' > "$v2/packages/cli/package.json"
got="$(PATH="$TMP/bin:$PATH" TARBALL_SRC="$v2" TAG=v2.4.4 DIR="$v2" bash "$TMP/step.sh" 2>&1)"
got_rc=$?
if [ "$got_rc" -ne 0 ]; then
  echo "  ✗ a tree without packages/opencode/ must not crash the fetch step (rc=$got_rc):"
  printf '%s\n' "$got" | sed 's/^/      /'
  fail=1
else
  echo "  ✓ a tree without packages/opencode/ does not crash the fetch step"
fi
if printf '%s' "$got" | grep -q "2.4.4"; then
  echo "    ✓ it reports the version it found (packages/cli)"
else
  echo "    ✗ it did not report the version it found"
  fail=1
fi

# Case B — the pinned v1.x shape: packages/opencode/package.json is present. Still exits 0.
v1="$TMP/upstream-v1"
mkdir -p "$v1/packages/opencode"
printf '{"name":"opencode","version":"1.18.32"}\n' > "$v1/packages/opencode/package.json"
got="$(PATH="$TMP/bin:$PATH" TARBALL_SRC="$v1" TAG=v1.18.32 DIR="$v1" bash "$TMP/step.sh" 2>&1)"
if [ $? -ne 0 ]; then
  echo "  ✗ the pinned monorepo shape must still fetch cleanly"
  fail=1
else
  echo "  ✓ the pinned monorepo shape (packages/opencode/) still fetches cleanly"
fi

if [ "$fail" != 0 ]; then
  echo "fetch-lane selftest: RED — the fetch step crashes on a shape upstream is allowed to ship"
  exit 1
fi
echo "fetch-lane selftest: the fetch step survives upstream's monorepo reshuffle and lets the probe decide"
