export * as ConfigManaged from "./managed"

import { existsSync } from "fs"
import os from "os"
import path from "path"
import { Process } from "@/util/process"
import { read as EnvRead } from "@opencode-ai/core/flag/flag"

const MANAGED_PLIST_DOMAIN = "ai.opencode.managed"

// Keys injected by macOS/MDM into the managed plist that are not OpenCode config
const PLIST_META = new Set([
  "PayloadDisplayName",
  "PayloadIdentifier",
  "PayloadType",
  "PayloadUUID",
  "PayloadVersion",
  "_manualProfile",
])

function systemManagedConfigDir(platform: NodeJS.Platform = process.platform): string {
  switch (platform) {
    case "darwin":
      return "/Library/Application Support/glasspane-harness"
    case "win32":
      return path.join(process.env.ProgramData || "C:\\ProgramData", "glasspane-harness")
    default:
      return "/etc/glasspane-harness"
  }
}

export function managedConfigDir() {
  return EnvRead("OPENCODE_TEST_MANAGED_CONFIG_DIR") || systemManagedConfigDir()
}

// Exposed for the fixed-point test that pins the managed dir to the product name on every
// platform: Windows was rebranded to `glasspane-harness` in an earlier edit but macOS and Linux
// were left on the upstream `opencode` directory, so the product owned its org-controlled config
// dir on one platform and not the others. A single-platform test would only cover the host.
export function managedConfigDirForPlatform(platform: NodeJS.Platform): string {
  return systemManagedConfigDir(platform)
}

export function parseManagedPlist(json: string): string {
  const raw = JSON.parse(json)
  for (const key of Object.keys(raw)) {
    if (PLIST_META.has(key)) delete raw[key]
  }
  return JSON.stringify(raw)
}

export async function readManagedPreferences() {
  if (process.platform !== "darwin") return

  const user = (() => {
    try {
      return os.userInfo().username || "user"
    } catch {
      return "user"
    }
  })()
  const paths = [
    path.join("/Library/Managed Preferences", user, `${MANAGED_PLIST_DOMAIN}.plist`),
    path.join("/Library/Managed Preferences", `${MANAGED_PLIST_DOMAIN}.plist`),
  ]

  for (const plist of paths) {
    if (!existsSync(plist)) continue
    const result = await Process.run(["plutil", "-convert", "json", "-o", "-", plist], { nothrow: true })
    if (result.code !== 0) continue
    return {
      source: `mobileconfig:${plist}`,
      text: parseManagedPlist(result.stdout.toString()),
    }
  }

  return
}
