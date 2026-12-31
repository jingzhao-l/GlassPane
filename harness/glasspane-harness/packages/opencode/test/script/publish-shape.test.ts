import { describe, expect, test } from "bun:test"

import { provenanceRefusal, validateNoNestedArchive, validatePackageIdentity } from "../../script/publish-shape"

/**
 * Fixed points for the publish lane's identity gate.
 *
 * The check these replace read the package's name out of its own `package.json` and compared
 * it with a string read out of that same file, so it was green for every input — a self-echo
 * wearing the label of a control. Each case below is the shape of one accident that gate would
 * have missed, and each names the field the refusal is about.
 */
const wrapper = "glasspane-harness"
const arm = "glasspane-harness-darwin-arm64"
const x64 = "glasspane-harness-darwin-x64"
const allowed = [wrapper, arm, x64]
const version = "0.7.10"

describe("what the publish lane refuses to put on the registry", () => {
  test("the wrapper and each declared target pass with nothing to complain about", () => {
    for (const name of [wrapper, arm, x64]) {
      expect(validatePackageIdentity({ manifest: { name, version }, dirName: name, expectedVersion: version, allowedNames: allowed })).toEqual([])
    }
  })

  test("a dist left behind by the previous release is refused by version", () => {
    const problems = validatePackageIdentity({ manifest: { name: arm, version: "0.7.9" }, dirName: arm, expectedVersion: version, allowedNames: allowed })
    expect(problems.length).toBe(1)
    expect(problems[0]).toContain("version")
    expect(problems[0]).toContain("0.7.9")
    expect(problems[0]).toContain(version)
  })

  test("a manifest that does not name its own directory is refused — the directory is the independent source", () => {
    const problems = validatePackageIdentity({ manifest: { name: arm, version }, dirName: x64, expectedVersion: version, allowedNames: allowed })
    expect(problems.some((line) => line.includes("dist directory"))).toBe(true)
  })

  test("a name the product does not publish is refused even when its directory agrees with it", () => {
    // The self-echo's blind spot: `binaries` is keyed by `found.name`, so a planted or stale
    // dist satisfied the old check by construction and would have been published under whatever
    // name it carried. This target was dropped by owner decision (product.json's platform.dropped
    // names the Windows lane), so a dist carrying it can only be stale or planted.
    const foreign = "glasspane-harness-windows-x64"
    const problems = validatePackageIdentity({ manifest: { name: foreign, version }, dirName: foreign, expectedVersion: version, allowedNames: allowed })
    expect(problems.some((line) => line.includes("not a package this product publishes"))).toBe(true)
    expect(problems.some((line) => line.includes(foreign))).toBe(true)
  })

  test("a manifest with no name at all is refused rather than compared against undefined", () => {
    const problems = validatePackageIdentity({ manifest: { version }, dirName: arm, expectedVersion: version, allowedNames: allowed })
    expect(problems.some((line) => line.includes("not a package this product publishes"))).toBe(true)
  })

  test("a version that is only missing is refused, not read as equal", () => {
    const problems = validatePackageIdentity({ manifest: { name: arm }, dirName: arm, expectedVersion: version, allowedNames: allowed })
    expect(problems.some((line) => line.includes("version"))).toBe(true)
  })
})

/**
 * Fixed points for the publish lane's contamination gate.
 *
 * `bun pm pack` sweeps the whole `dist/` directory into the archive, so a stale prior-release
 * tarball left there is packed *into* the new one. This was measured on 0.15.28, whose archive
 * listed a nested `package/glasspane-harness-0.15.27.tgz`. The cleanup used to remove only the
 * current version's name and `validateTarball` only asserted required members were present, so
 * the run printed "packs cleanly" while shipping an embedded previous release. The cases below
 * are `tar -tvzf` listings in the two shapes a real one takes (GNU and BSD), plus the clean case
 * that must stay silent.
 */
describe("what the publish lane refuses to pack into itself", () => {
  test("a listing that carries a prior release's tarball is refused, and names the member", () => {
    const listing = [
      "-rwxr-xr-x  0 user  wheel     1198 Jan  1 00:00 package/package.json",
      "-rwxr-xr-x  0 user  wheel    26205 Jan  1 00:00 package/glasspane-harness-0.15.27.tgz",
      "-rwxr-xr-x  0 user  wheel    26019 Jan  1 00:00 package/postinstall.mjs",
    ]
    const problems = validateNoNestedArchive({ listing, tarball: "glasspane-harness-0.15.28.tgz" })
    expect(problems.length).toBe(1)
    expect(problems[0]).toContain("glasspane-harness-0.15.27.tgz")
    expect(problems[0]).toContain("nested archive")
  })

  test("a BSD-style listing that carries a nested archive is refused the same way", () => {
    const listing = [
      "-rw-r--r--  0 user  wheel     1198 Jan  1 00:00 package/package.json",
      "-rw-r--r--  0 user  wheel    54335 Jan  1 00:00 package/glasspane-harness-darwin-arm64-0.9.0.tgz",
    ]
    const problems = validateNoNestedArchive({ listing, tarball: "glasspane-harness-0.15.28.tgz" })
    expect(problems.some((line) => line.includes("glasspane-harness-darwin-arm64-0.9.0.tgz"))).toBe(true)
  })

  test("a clean listing with no archive members stays silent — the detector is not a blanket refusal", () => {
    const listing = [
      "-rwxr-xr-x  0 user  wheel     1198 Jan  1 00:00 package/package.json",
      "-rwxr-xr-x  0 user  wheel    20633 Jan  1 00:00 package/README.md",
      "-rwxr-xr-x  0 user  wheel    26019 Jan  1 00:00 package/postinstall.mjs",
    ]
    expect(validateNoNestedArchive({ listing, tarball: "glasspane-harness-0.15.28.tgz" })).toEqual([])
  })
})

describe("what the publish lane says about provenance outside CI", () => {
  test("a CI publish may proceed — the release lane always sets CI", () => {
    expect(provenanceRefusal("true")).toBeNull()
  })

  test("a non-CI publish is refused with the OIDC reason, not silently shipped without provenance", () => {
    const refused = provenanceRefusal(undefined)
    expect(refused).not.toBeNull()
    expect(refused).toContain("OIDC token")
    expect(refused).toContain("CI runner")
  })

  test("an empty or absent CI string is a non-CI publish — truthiness decides, matching GitHub Actions which always sets CI=true", () => {
    expect(provenanceRefusal("")).not.toBeNull()
    expect(provenanceRefusal(undefined)).not.toBeNull()
    // Any present value is a CI runner (GitHub Actions sets CI=true, never "false").
    expect(provenanceRefusal("false")).toBeNull()
    expect(provenanceRefusal("0")).toBeNull()
  })
})
