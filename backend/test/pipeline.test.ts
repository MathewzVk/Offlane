import { describe, expect, it } from "vitest";
import { mkdtemp } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { booleanPointInPolygon, point, area } from "@turf/turf";
import { buildBuffers, dryRunMapBytes, parseDryRunBytes, routeHash, buildPoiDb, extractPacks, tilesAlongRoute, tilesInRegion, type Route } from "../src/index.js";

const route: Route = {
  type: "Feature",
  properties: {},
  geometry: { type: "LineString", coordinates: [[76.22, 11.27], [76.3, 11.35], [76.4, 11.42], [76.5, 11.5]] },
};

describe("buffers (BE-1)", () => {
  const b = buildBuffers(route);
  it("nests core within mid within routing", () => {
    expect(area(b.core)).toBeLessThan(area(b.mid));
    expect(area(b.mid)).toBeLessThan(area(b.routing));
  });
  it("covers every route vertex", () => {
    for (const c of route.geometry.coordinates) expect(booleanPointInPolygon(point(c), b.core)).toBe(true);
  });
  it("hash is stable and route-specific", () => {
    expect(routeHash(route)).toBe(routeHash(structuredClone(route)));
    const other = structuredClone(route);
    other.geometry.coordinates[1][0] += 0.01;
    expect(routeHash(other)).not.toBe(routeHash(route));
  });
  it("rejects degenerate routes", () => {
    expect(() => buildBuffers({ ...route, geometry: { type: "LineString", coordinates: [[0, 0]] } })).toThrow();
  });
});

describe("tiles (BE-10 basis)", () => {
  it("every tile along the route at z14 lies inside the core corridor tiles", () => {
    const b = buildBuffers(route);
    const corridor = new Set(tilesInRegion(b.core, 14).map((t) => `${t.x}/${t.y}`));
    const along = tilesAlongRoute(route, 14);
    expect(along.length).toBeGreaterThan(15);
    for (const t of along) expect(corridor.has(`${t.x}/${t.y}`)).toBe(true);
  });
});

describe("extract wrapper (BE-2)", () => {
  it("runs a single pmtiles extract for the 5 km buffer across z6-14", async () => {
    const calls: string[][] = [];
    const dir = await mkdtemp(join(tmpdir(), "pk-"));
    const out = await extractPacks(buildBuffers(route), { source: "planet.pmtiles", outDir: dir, runner: async (_c, a) => void calls.push(a) });
    expect(calls).toHaveLength(1);
    expect(calls[0]).toContain("--minzoom=6");
    expect(calls[0]).toContain("--maxzoom=14");
    expect(calls[0][2]).toMatch(/map\.pmtiles$/);
    expect(out).toHaveLength(1);
    expect(out[0]).toMatchObject({ tier: "map", minZoom: 6, maxZoom: 14 });
  });
});

describe("estimate from a dry run", () => {
  it("parses sizes in B, kB, MB and GB", () => {
    expect(parseDryRunBytes("Extract transferred 6.9 MB (overfetch 0.05) for an archive size of 6.5 MB")).toBe(6_500_000);
    expect(parseDryRunBytes("for an archive size of 925 kB")).toBe(925_000);
    expect(parseDryRunBytes("for an archive size of 1.2 GB")).toBe(1_200_000_000);
    expect(parseDryRunBytes("nothing useful")).toBeNull();
  });
  it("runs the CLI with --dry-run and reads the size from stderr, or returns null when it cannot", async () => {
    const dir = await mkdtemp(join(tmpdir(), "pk-"));
    const seen: string[][] = [];
    const bytes = await dryRunMapBytes(buildBuffers(route), { source: "x.pmtiles", outDir: dir, runner: async (_c, a) => (seen.push(a), { stdout: "", stderr: "for an archive size of 2.5 MB" }) });
    expect(bytes).toBe(2_500_000);
    expect(seen[0]).toContain("--dry-run");
    expect(await dryRunMapBytes(buildBuffers(route), { source: "x", outDir: dir, runner: async () => undefined })).toBeNull();
    expect(await dryRunMapBytes(buildBuffers(route), { source: "x", outDir: dir, runner: async () => { throw new Error("no cli"); } })).toBeNull();
  });
});

describe("POI builder (BE-4)", () => {
  it("keeps only corridor POIs in known categories and supports FTS search", async () => {
    const dir = await mkdtemp(join(tmpdir(), "pk-"));
    const path = join(dir, "poi.sqlite");
    const kept = buildPoiDb(
      path,
      [
        { id: "1", name: "Gudalur Petrol Pump", category: "fuel", lng: 76.3, lat: 11.35 },
        { id: "2", name: "Far Away Pump", category: "fuel", lng: 80, lat: 13 },
        { id: "3", name: "Hill Cafe", category: "cinema", lng: 76.3, lat: 11.35 },
      ],
      buildBuffers(route).routing,
    );
    expect(kept).toBe(1);
    const db = new DatabaseSync(path);
    const hit = db.prepare("SELECT p.name FROM poi_fts f JOIN poi p ON p.rowid=f.rowid WHERE poi_fts MATCH ?").all("petrol");
    expect(hit.map((r) => r.name)).toEqual(["Gudalur Petrol Pump"]);
    db.close();
  });
});
