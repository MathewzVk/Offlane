import type { Buffers } from "./buffers.js";
import { countTiles } from "./tiles.js";

export interface EstimateParams {
  coreBytesPerTile: number;
  midBytesPerTile: number;
  routingBytes: number;
  poiBytes: number;
}

// Per-tile sizes fitted on Protomaps 20260930 samples (Malappuram district, Nilambur-Gudalur route); F2 still needs 5 test routes (within +/-10%). Routing is 0 and POI is the size of today's empty database, because packs have no routing slice or real POI data yet; raise them when BE-3/BE-4 land.
export const DEFAULT_ESTIMATE_PARAMS: EstimateParams = {
  coreBytesPerTile: 7_000,
  midBytesPerTile: 42_000,
  routingBytes: 0,
  poiBytes: 30_000,
};

export function estimateBytes(b: Buffers, p: EstimateParams = DEFAULT_ESTIMATE_PARAMS): number {
  const core = countTiles(b.mid, 11, 14) * p.coreBytesPerTile;
  const mid = countTiles(b.mid, 6, 10) * p.midBytesPerTile;
  return Math.round(core + mid + p.routingBytes + p.poiBytes);
}
