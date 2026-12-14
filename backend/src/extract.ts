import { execFile } from "node:child_process";
import { mkdir, writeFile, stat } from "node:fs/promises";
import { join } from "node:path";
import { promisify } from "node:util";
import type { Buffers } from "./buffers.js";

const run = promisify(execFile);

export type Runner = (cmd: string, args: string[]) => Promise<unknown>;

export interface ExtractOptions {
  source: string;
  outDir: string;
  pmtilesBin?: string;
  runner?: Runner;
}

export interface ExtractedFile {
  tier: string;
  path: string;
  bytes: number;
  minZoom: number;
  maxZoom: number;
}

export const MAP_MIN_ZOOM = 6;
export const MAP_MAX_ZOOM = 14;

/** One PMTiles archive per pack: the widest buffer, all zooms the pack covers. */
export async function extractPacks(buffers: Buffers, o: ExtractOptions): Promise<ExtractedFile[]> {
  const exec = o.runner ?? ((c, a) => run(c, a));
  const bin = o.pmtilesBin ?? "pmtiles";
  await mkdir(o.outDir, { recursive: true });
  const region = join(o.outDir, "map.region.geojson");
  const path = join(o.outDir, "map.pmtiles");
  await writeFile(region, JSON.stringify(buffers.mid));
  await exec(bin, ["extract", o.source, path, `--region=${region}`, `--minzoom=${MAP_MIN_ZOOM}`, `--maxzoom=${MAP_MAX_ZOOM}`]);
  const bytes = await stat(path).then((s) => s.size, () => 0);
  return [{ tier: "map", path, bytes, minZoom: MAP_MIN_ZOOM, maxZoom: MAP_MAX_ZOOM }];
}

const UNIT: Record<string, number> = { B: 1, kB: 1e3, MB: 1e6, GB: 1e9 };

/** Reads the size from `pmtiles extract --dry-run` output, e.g. "...for an archive size of 6.5 MB". */
export function parseDryRunBytes(output: string): number | null {
  const m = /archive size of ([\d.]+)\s*(B|kB|MB|GB)/.exec(output);
  return m ? Math.round(Number(m[1]) * UNIT[m[2]]) : null;
}

/**
 * The exact map size for this region, from a dry run that only reads the archive's directory (a few seconds,
 * about 1 MB of traffic). Returns null when the CLI is unavailable, so callers can fall back to a formula.
 */
export async function dryRunMapBytes(buffers: Buffers, o: ExtractOptions): Promise<number | null> {
  const exec = o.runner ?? ((c, a) => run(c, a));
  await mkdir(o.outDir, { recursive: true });
  const region = join(o.outDir, "estimate.region.geojson");
  await writeFile(region, JSON.stringify(buffers.mid));
  try {
    const out = await exec(o.pmtilesBin ?? "pmtiles", ["extract", o.source, join(o.outDir, "estimate.pmtiles"), `--region=${region}`, `--minzoom=${MAP_MIN_ZOOM}`, `--maxzoom=${MAP_MAX_ZOOM}`, "--dry-run"]);
    const text = typeof out === "string" ? out : out && typeof out === "object" ? `${(out as { stdout?: string }).stdout ?? ""}
${(out as { stderr?: string }).stderr ?? ""}` : "";
    return parseDryRunBytes(text);
  } catch (e) {
    const err = e as { stdout?: string; stderr?: string };
    return parseDryRunBytes(`${err.stdout ?? ""}
${err.stderr ?? ""}`);
  }
}
