import { beforeEach, describe, expect, it } from "vitest";
import { mkdtemp, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { booleanPointInPolygon, point } from "@turf/turf";
import { CellCatalog, PackStore, RouteTooLongError, buildApi, type PackDeps, type Route, type Runner, type TileCheckFactory } from "../src/index.js";

const line = (coords: number[][]): Route => ({ type: "Feature", properties: {}, geometry: { type: "LineString", coordinates: coords } });
const nilambur = line([[76.2262, 11.2745], [76.4900, 11.5000]]);
const munichToGarmisch = line([[11.575, 48.137], [11.33, 47.9], [11.1, 47.49]]);

describe("CellCatalog", () => {
  const cat = new CellCatalog();

  it("maps a GPS fix anywhere in the world to the same cell for nearby points", () => {
    const munich = cat.regionForPoint(11.575, 48.137);
    expect(cat.regionForPoint(11.58, 48.14).id).toBe(munich.id);
    expect(cat.regionForPoint(76.22, 11.27).id).not.toBe(munich.id);
    expect(cat.regionForPoint(-74.0, 40.7).id).toMatch(/^84/);
  });

  it("returns the cell polygon, which contains the point that picked it", () => {
    const c = cat.regionForPoint(11.575, 48.137);
    const poly = cat.get(c.id)!;
    expect(booleanPointInPolygon(point([11.575, 48.137]), poly)).toBe(true);
    expect(poly.geometry.coordinates[0]).toHaveLength(7);
  });

  it("cells are about 1,700 km2", () => {
    const km2 = cat.areaKm2(cat.regionForPoint(11.575, 48.137).id);
    expect(km2).toBeGreaterThan(1500);
    expect(km2).toBeLessThan(1900);
  });

  it("rejects ids that are not cells of the right size, and bad coordinates", () => {
    expect(cat.valid("not-a-cell")).toBe(false);
    expect(cat.valid("8001fffffffffff")).toBe(false);
    expect(cat.get("nope")).toBeUndefined();
    expect(() => cat.regionForPoint(NaN, 0)).toThrow();
    expect(() => cat.regionForPoint(0, 89)).toThrow();
  });

  it("lists the cells a route crosses in travel order with distances", () => {
    const c = cat.regionsCrossed(munichToGarmisch);
    expect(c.length).toBeGreaterThanOrEqual(2);
    expect(c[0].id).toBe(cat.regionForPoint(11.575, 48.137).id);
    expect(c.at(-1)!.id).toBe(cat.regionForPoint(11.1, 47.49).id);
    expect(c.reduce((a, x) => a + x.approxKm, 0)).toBeGreaterThan(80);
    expect(new Set(c.map((x) => x.id)).size).toBe(c.length);
  });

  it("refuses routes that cross too many cells", () => {
    const small = new CellCatalog({ maxRouteCells: 2 });
    expect(() => small.regionsCrossed(munichToGarmisch)).toThrow(RouteTooLongError);
  });

  it("names a cell after a place when a label is available, otherwise by coordinates", () => {
    const labelled = new CellCatalog({ label: () => "Malappuram" });
    expect(labelled.regionForPoint(76.22, 11.27).name).toBe("Malappuram area");
    expect(cat.regionForPoint(76.22, 11.27).name).toMatch(/^Area near \d+\.\d°N 7\d\.\d°E$/);
    expect(cat.regionForPoint(-74, 40.7).name).toMatch(/^Area near \d+\.\d°N 7\d\.\d°W$/);
  });

  it("pack hash depends on the cell and the catalog version", () => {
    const id = cat.regionForPoint(11.575, 48.137).id;
    expect(cat.packHash(id)).toBe(new CellCatalog().packHash(id));
    expect(cat.packHash(id)).not.toBe(new CellCatalog({ version: "2" }).packHash(id));
  });
});

describe("cell API", () => {
  let deps: PackDeps;
  let builds: number;
  const h = { "x-user-id": "anna" };
  const cat = () => new CellCatalog();

  beforeEach(async () => {
    builds = 0;
    const runner: Runner = async (_c, args) => {
      builds++;
      await writeFile(args[2], "x".repeat(50));
    };
    const tileCheck: TileCheckFactory = async () => ({ has: async () => true, close: async () => {} });
    deps = { store: new PackStore(await mkdtemp(join(tmpdir(), "cdn-"))), source: "planet.pmtiles", runner, tileCheck };
  });

  it("anyone in the world gets a free home cell from their GPS fix", async () => {
    const { app, store } = buildApi(undefined, undefined, deps, cat());
    const r = (await app.inject({ method: "POST", url: "/signup", headers: h, payload: { lng: 11.575, lat: 48.137 } })).json();
    expect(r.regionId).toBe(cat().regionForPoint(11.575, 48.137).id);
    expect(r.name).toContain("Area near 48.1");
    expect(store.regions("anna").map((x) => x.id)).toEqual([r.regionId]);
  });

  it("signing up again keeps the first home cell", async () => {
    const { app } = buildApi(undefined, undefined, deps, cat());
    const first = (await app.inject({ method: "POST", url: "/signup", headers: h, payload: { lng: 11.575, lat: 48.137 } })).json();
    const again = (await app.inject({ method: "POST", url: "/signup", headers: h, payload: { lng: 76.2, lat: 11.3 } })).json();
    expect(again.regionId).toBe(first.regionId);
  });

  it("rejects a sign-up without a location or with an impossible one", async () => {
    const { app } = buildApi(undefined, undefined, deps, cat());
    expect((await app.inject({ method: "POST", url: "/signup", headers: h, payload: {} })).statusCode).toBe(400);
    expect((await app.inject({ method: "POST", url: "/signup", headers: h, payload: { lng: 0, lat: 89 } })).statusCode).toBe(422);
  });

  it("a route's crossings say which cells are locked", async () => {
    const { app } = buildApi(undefined, undefined, deps, cat());
    await app.inject({ method: "POST", url: "/signup", headers: h, payload: { lng: 11.575, lat: 48.137 } });
    const r = (await app.inject({ method: "POST", url: "/routes/regions", headers: h, payload: { route: munichToGarmisch } })).json();
    expect(r.crossings[0].owned).toBe(true);
    expect(r.needsUnlock.length).toBeGreaterThanOrEqual(1);
    expect(r.crossings.filter((c: { owned: boolean }) => !c.owned).map((c: { id: string }) => c.id)).toEqual(r.needsUnlock);
  });

  it("a pack for a route is refused until every crossed cell is unlocked, then built", async () => {
    const { app } = buildApi(undefined, undefined, deps, cat());
    await app.inject({ method: "POST", url: "/signup", headers: h, payload: { lng: 11.575, lat: 48.137 } });
    const locked = await app.inject({ method: "POST", url: "/packs", headers: h, payload: { route: munichToGarmisch } });
    expect(locked.statusCode).toBe(403);
    expect(locked.json().needsUnlock.length).toBeGreaterThanOrEqual(1);
    expect(builds).toBe(0);

    for (const c of locked.json().needsUnlock) {
      expect((await app.inject({ method: "POST", url: "/purchases", headers: h, payload: { regionId: c.id, product: "trip" } })).statusCode).toBe(200);
    }
    const ok = await app.inject({ method: "POST", url: "/packs", headers: h, payload: { route: munichToGarmisch } });
    expect(ok.statusCode).toBe(200);
    expect(ok.json().manifest.bounds).toHaveLength(4);
    expect(builds).toBe(1);
  });

  it("another rider cannot download a pack the first one paid for", async () => {
    const { app } = buildApi(undefined, undefined, deps, cat());
    await app.inject({ method: "POST", url: "/signup", headers: h, payload: { lng: 76.2262, lat: 11.2745 } });
    const other = { "x-user-id": "bob" };
    await app.inject({ method: "POST", url: "/signup", headers: other, payload: { lng: 11.575, lat: 48.137 } });
    expect((await app.inject({ method: "POST", url: "/packs", headers: other, payload: { route: nilambur } })).statusCode).toBe(403);
  });

  it("purchases and cell packs only accept real cell ids", async () => {
    const { app } = buildApi(undefined, undefined, deps, cat());
    await app.inject({ method: "POST", url: "/signup", headers: h, payload: { lng: 11.575, lat: 48.137 } });
    expect((await app.inject({ method: "POST", url: "/purchases", headers: h, payload: { regionId: "kerala", product: "day" } })).statusCode).toBe(400);
    expect((await app.inject({ method: "POST", url: "/regions/kerala/pack", headers: h })).statusCode).toBe(404);
  });

  it("the home cell pack builds for its owner and is refused for other cells", async () => {
    const { app } = buildApi(undefined, undefined, deps, cat());
    const home = (await app.inject({ method: "POST", url: "/signup", headers: h, payload: { lng: 11.575, lat: 48.137 } })).json().regionId;
    const pack = await app.inject({ method: "POST", url: `/regions/${home}/pack`, headers: h });
    expect(pack.statusCode).toBe(200);
    expect(pack.json().manifest.coverage.pct).toBe(100);
    const far = cat().regionForPoint(76.22, 11.27).id;
    expect((await app.inject({ method: "POST", url: `/regions/${far}/pack`, headers: h })).statusCode).toBe(403);
  });

  it("refuses routes that cross too many areas", async () => {
    const { app } = buildApi(undefined, undefined, deps, new CellCatalog({ maxRouteCells: 2 }));
    await app.inject({ method: "POST", url: "/signup", headers: h, payload: { lng: 11.575, lat: 48.137 } });
    const r = await app.inject({ method: "POST", url: "/routes/regions", headers: h, payload: { route: munichToGarmisch } });
    expect(r.statusCode).toBe(400);
    expect(r.json().error).toContain("limit");
  });
});
