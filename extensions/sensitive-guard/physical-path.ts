import { readlinkSync, realpathSync } from "node:fs"
import path from "node:path"

// Same bound as the kernel's symlink limit, so a link cycle ends the walk.
const MAX_LINK_HOPS = 40

/**
 * Where a write to `target` would land, following symlinks even when the file does not exist
 * yet: writing through a dangling link or into a linked directory creates the file at the
 * link's destination. Undefined when links loop.
 *
 * ```ts
 * // notes.txt -> .env.local, which does not exist yet
 * physicalPath("/p/notes.txt") // "/p/.env.local"
 * ```
 */
export function physicalPath(target: string): string | undefined {
  return resolvePhysical(path.resolve(target), 0)
}

function resolvePhysical(target: string, hops: number): string | undefined {
  // Missing entries are the expected case here; every failure falls through to the next step.
  try {
    return realpathSync.native(target)
  } catch {}
  if (hops >= MAX_LINK_HOPS) return undefined
  let link: string | undefined
  try {
    link = readlinkSync(target)
  } catch {}
  if (link !== undefined) return resolvePhysical(path.resolve(path.dirname(target), link), hops + 1)
  const parent = path.dirname(target)
  if (parent === target) return undefined
  const physicalParent = resolvePhysical(parent, hops)
  return physicalParent === undefined ? undefined : path.join(physicalParent, path.basename(target))
}
