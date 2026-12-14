import { beforeEach, describe, expect, it } from "vitest";
import { mkdtemp, writeFile, readdir } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { PackStore, buildApi, type PackDeps, type Runner, type TileCheckFactory } from "../src/index.js";

const route = {
  type: "Feature",
  properties: {},
  geometry: { type: "LineString", coordinates: [[76.22, 11.27], [76.3, 11.35], [76.4, 11.42]] },
};

describe("pack build API", () => {
  let calls: number;
  let deps: PackDeps;
  let missing: boolean;
  const h = { "x-user-id": "u1" };

  beforeEach(async () => {
    calls = 0;
    missing = false;
    const runner: Runner = async (_c, args) => {
      calls++;
      await writeFile(args[2], "x".repeat(100));
    };
    const tileCheck: TileCheckFactory = async () => ({ has: async () => !missing, close: async () => {} });
    deps = { store: new PackStore(await mkdtemp(join(tmpdir(), "cdn-"))), source: "planet.pmtiles", runner, tileCheck };
  });

  it("builds a pack, then returns it from cache for the same route", async () => {
    const { app } = buildApi(undefined, undefined, deps);
    const first = (await app.inject({ method: "POST", url: "/packs", headers: h, payload: { route } })).json();
    expect(first.cached).toBe(false);
    expect(first.manifest.files.map((f: { name: string }) => f.name).sort()).toEqual(["map.pmtiles", "poi.sqlite"]);
    expect(first.manifest.coverage.pct).toBe(100);
    const second = (await app.inject({ method: "POST", url: "/packs", headers: h, payload: { route } })).json();
    expect(second.cached).toBe(true);
    expect(calls).toBe(1);
  });

  it("serves built files publicly with range support", async () => {
    const { app } = buildApi(undefined, undefined, deps);
    const { routeHash } = (await app.inject({ method: "POST", url: "/packs", headers: h, payload: { route } })).json();
    const r = await app.inject({ method: "GET", url: `/packs/${routeHash}/map.pmtiles`, headers: { range: "bytes=10-19" } });
    expect(r.statusCode).toBe(206);
    expect(r.body).toHaveLength(10);
  });

  it("records partial coverage in the manifest when tiles are missing", async () => {
    missing = true;
    const { app } = buildApi(undefined, undefined, deps);
    const { manifest } = (await app.inject({ method: "POST", url: "/packs", headers: h, payload: { route } })).json();
    expect(manifest.coverage.pct).toBe(0);
  });

  it("leaves no temp files in the pack directory beyond the manifest and pack files", async () => {
    const { app } = buildApi(undefined, undefined, deps);
    const { routeHash } = (await app.inject({ method: "POST", url: "/packs", headers: h, payload: { route } })).json();
    expect((await readdir(deps.store.dir(routeHash))).sort()).toEqual(["manifest.json", "map.pmtiles", "poi.sqlite"]);
  });

  it("validates routes, requires a user for builds, and estimates size", async () => {
    const { app } = buildApi(undefined, undefined, deps);
    const bad = { type: "Feature", properties: {}, geometry: { type: "LineString", coordinates: [[0, 0]] } };
    expect((await app.inject({ method: "POST", url: "/packs", headers: h, payload: { route: bad } })).statusCode).toBe(400);
    expect((await app.inject({ method: "POST", url: "/packs", payload: { route } })).statusCode).toBe(401);
    const est = (await app.inject({ method: "POST", url: "/packs/estimate", headers: h, payload: { route } })).json();
    expect(est.bytes).toBeGreaterThan(0);
  });
});
