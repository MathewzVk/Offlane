import { tilesAlongRoute } from "./tiles.js";
import type { Route, TileId } from "./types.js";

export interface CoverageReport {
  total: number;
  present: number;
  pct: number;
  missing: TileId[];
}

export async function verifyCoverage(
  route: Route,
  hasTile: (t: TileId) => boolean | Promise<boolean>,
  minZoom = 6,
  maxZoom = 14,
): Promise<CoverageReport> {
  const missing: TileId[] = [];
  let total = 0;
  for (let z = minZoom; z <= maxZoom; z++)
    for (const t of tilesAlongRoute(route, z)) {
      total++;
      if (!(await hasTile(t))) missing.push(t);
    }
  const present = total - missing.length;
  return { total, present, pct: total ? (present / total) * 100 : 100, missing };
}
