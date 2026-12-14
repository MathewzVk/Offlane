import { createHash } from "node:crypto";
import { createReadStream } from "node:fs";
import { stat } from "node:fs/promises";
import { basename } from "node:path";
import type { CoverageReport } from "./coverage.js";

export interface ManifestFile {
  name: string;
  kind: "map" | "routing" | "poi";
  bytes: number;
  sha256: string;
}

export interface Manifest {
  version: number;
  routeHash: string;
  createdAt: string;
  expiresAt: string;
  totalBytes: number;
  files: ManifestFile[];
  coverage: { total: number; present: number; pct: number };
  /** West, south, east, north of the area the map covers; the app keeps the camera inside it. */
  bounds?: [number, number, number, number];
}

export function sha256File(path: string): Promise<string> {
  return new Promise((resolve, reject) => {
    const h = createHash("sha256");
    createReadStream(path).on("data", (d) => h.update(d)).on("error", reject).on("end", () => resolve(h.digest("hex")));
  });
}

export interface ManifestInput {
  routeHash: string;
  files: { path: string; kind: ManifestFile["kind"] }[];
  coverage: CoverageReport;
  version?: number;
  expiryDays?: number;
  now?: Date;
  bounds?: [number, number, number, number];
}

export async function buildManifest(i: ManifestInput): Promise<Manifest> {
  const now = i.now ?? new Date();
  const files = await Promise.all(
    i.files.map(async (f) => ({
      name: basename(f.path),
      kind: f.kind,
      bytes: (await stat(f.path)).size,
      sha256: await sha256File(f.path),
    })),
  );
  const { total, present, pct } = i.coverage;
  return {
    version: i.version ?? 1,
    routeHash: i.routeHash,
    createdAt: now.toISOString(),
    expiresAt: new Date(now.getTime() + (i.expiryDays ?? 60) * 864e5).toISOString(),
    totalBytes: files.reduce((a, f) => a + f.bytes, 0),
    files,
    coverage: { total, present, pct },
    ...(i.bounds ? { bounds: i.bounds } : {}),
  };
}
