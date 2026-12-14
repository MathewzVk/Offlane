import { buffer, simplify } from "@turf/turf";
import { createHash } from "node:crypto";
import { TIERS, type Region, type Route, type Tier } from "./types.js";

export type Buffers = Record<Tier["name"], Region>;

export function buildBuffers(route: Route, tiers: readonly Tier[] = TIERS): Buffers {
  if (route.geometry.coordinates.length < 2) throw new Error("Route needs at least 2 points");
  const line = simplify(route, { tolerance: 0.0001, highQuality: false });
  const out = {} as Buffers;
  for (const t of tiers) {
    const poly = buffer(line, t.bufferKm, { units: "kilometers", steps: 8 });
    if (!poly) throw new Error(`Buffer failed for tier ${t.name}`);
    out[t.name] = poly as Region;
  }
  return out;
}

/** Bump when the pack layout changes, so packs cached in the old layout are rebuilt instead of served. */
export const PACK_FORMAT = 2;

export function routeHash(route: Route): string {
  const coords = route.geometry.coordinates.map(([x, y]) => `${x.toFixed(5)},${y.toFixed(5)}`).join(";");
  return createHash("sha256").update(`pack-format:${PACK_FORMAT};${coords}`).digest("hex");
}
