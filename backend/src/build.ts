import { bbox } from "@turf/turf";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { buildBuffers, routeHash, type Buffers } from "./buffers.js";
import { verifyCoverage, type CoverageReport } from "./coverage.js";
import { DEFAULT_ESTIMATE_PARAMS, estimateBytes } from "./estimate.js";
import { dryRunMapBytes, extractPacks, type Runner } from "./extract.js";
import { buildManifest, type ManifestFile } from "./manifest.js";
import { buildPoiDb, type Poi } from "./pois.js";
import type { PackStore, PublishResult } from "./store.js";
import { openPmtilesCheck, type TileCheck, type TileCheckFactory } from "./tilecheck.js";
import { tilesInRegion } from "./tiles.js";
import type { Region, Route, TileId } from "./types.js";

export interface PackDeps {
  store: PackStore;
  source: string;
  pmtilesBin?: string;
  runner?: Runner;
  loadPois?: (buffers: Buffers) => Promise<Poi[]>;
  routingSlice?: (buffers: Buffers, outDir: string) => Promise<string | null>;
  tileCheck?: TileCheckFactory;
  expiryDays?: number;
}

export function validateRoute(input: unknown): Route {
  const r = input as Route;
  const c = r?.type === "Feature" && r.geometry?.type === "LineString" ? r.geometry.coordinates : null;
  const ok = c && c.length >= 2 && c.every((p) => Array.isArray(p) && p.length >= 2 && p.every(Number.isFinite) && Math.abs(p[0]) <= 180 && Math.abs(p[1]) <= 85);
  if (!ok) throw new Error("route must be a GeoJSON LineString Feature with at least 2 valid [lng, lat] points");
  return r;
}

export function estimateRoute(route: Route): number {
  return estimateBytes(buildBuffers(route));
}

const estimateCache = new Map<string, number>();

/** Exact map size from a dry-run extract when possible, otherwise the tile-count formula. Cached per route. */
export async function estimateRouteAccurate(route: Route, deps: PackDeps): Promise<number> {
  const key = routeHash(route);
  const hit = estimateCache.get(key);
  if (hit !== undefined) return hit;
  const work = await mkdtemp(join(tmpdir(), "est-"));
  try {
    const mapBytes = await dryRunMapBytes(buildBuffers(route), { source: deps.source, outDir: work, pmtilesBin: deps.pmtilesBin, runner: deps.runner });
    const bytes = mapBytes === null ? estimateRoute(route) : mapBytes + DEFAULT_ESTIMATE_PARAMS.poiBytes + DEFAULT_ESTIMATE_PARAMS.routingBytes;
    if (mapBytes !== null) {
      estimateCache.set(key, bytes);
      if (estimateCache.size > 500) estimateCache.delete(estimateCache.keys().next().value!);
    }
    return bytes;
  } finally {
    await rm(work, { recursive: true, force: true });
  }
}

type CoverageFn = (hasTile: (t: TileId) => Promise<boolean>) => Promise<CoverageReport>;

async function buildFromBuffers(hash: string, buffers: Buffers, coverageOf: CoverageFn, deps: PackDeps): Promise<PublishResult & { routeHash: string }> {
  const result = await deps.store.publish({
    routeHash: hash,
    build: async () => {
      const work = await mkdtemp(join(tmpdir(), "pack-"));
      try {
        const maps = await extractPacks(buffers, { source: deps.source, outDir: work, pmtilesBin: deps.pmtilesBin, runner: deps.runner });
        const files: { path: string; kind: ManifestFile["kind"] }[] = maps.map((m) => ({ path: m.path, kind: "map" }));

        const poiPath = join(work, "poi.sqlite");
        buildPoiDb(poiPath, (await deps.loadPois?.(buffers)) ?? [], buffers.routing);
        files.push({ path: poiPath, kind: "poi" });

        const routing = await deps.routingSlice?.(buffers, work);
        if (routing) files.push({ path: routing, kind: "routing" });

        const checks: { m: (typeof maps)[number]; c: TileCheck }[] = [];
        try {
          for (const m of maps) checks.push({ m, c: await (deps.tileCheck ?? openPmtilesCheck)(m.path) });
          const coverage = await coverageOf(async (t) => {
            const hit = checks.find(({ m }) => t.z >= m.minZoom && t.z <= m.maxZoom);
            return hit ? hit.c.has(t) : false;
          });
          const manifest = await buildManifest({ routeHash: hash, files, coverage, expiryDays: deps.expiryDays, bounds: bbox(buffers.mid) as [number, number, number, number] });
          return { manifest, files: files.map((f) => f.path), cleanup: () => rm(work, { recursive: true, force: true }) };
        } finally {
          await Promise.all(checks.map(({ c }) => c.close()));
        }
      } catch (e) {
        await rm(work, { recursive: true, force: true });
        throw e;
      }
    },
  });
  return { ...result, routeHash: hash };
}

export function buildPack(route: Route, deps: PackDeps) {
  return buildFromBuffers(routeHash(route), buildBuffers(route), (has) => verifyCoverage(route, has), deps);
}

async function verifyRegionCoverage(region: Region, hasTile: (t: TileId) => Promise<boolean>, minZoom = 6, maxZoom = 14): Promise<CoverageReport> {
  const missing: TileId[] = [];
  let total = 0;
  for (let z = minZoom; z <= maxZoom; z++)
    for (const t of tilesInRegion(region, z)) {
      total++;
      if (!(await hasTile(t))) missing.push(t);
    }
  const present = total - missing.length;
  return { total, present, pct: total ? (present / total) * 100 : 100, missing };
}

export interface CellSource {
  get(id: string): Region | undefined;
  packHash(id: string): string;
}

export function buildRegionPack(regionId: string, catalog: CellSource, deps: PackDeps) {
  const region = catalog.get(regionId);
  if (!region) throw new Error(`unknown region ${regionId}`);
  const buffers: Buffers = { core: region, mid: region, routing: region };
  return buildFromBuffers(catalog.packHash(regionId), buffers, (has) => verifyRegionCoverage(region, has), deps);
}
