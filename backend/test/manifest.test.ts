import { describe, expect, it } from "vitest";
import { mkdtemp, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createHash } from "node:crypto";
import { buildBuffers, buildManifest, estimateBytes, routeHash, tilesAlongRoute, verifyCoverage, type Route } from "../src/index.js";

const route: Route = {
  type: "Feature",
  properties: {},
  geometry: { type: "LineString", coordinates: [[76.22, 11.27], [76.3, 11.35], [76.4, 11.42]] },
};

describe("coverage (BE-10)", () => {
  it("reports 100% when every polyline tile exists", async () => {
    const r = await verifyCoverage(route, () => true);
    expect(r.pct).toBe(100);
    expect(r.missing).toHaveLength(0);
  });
  it("lists missing tiles and a partial percentage", async () => {
    const drop = tilesAlongRoute(route, 14)[3];
    const r = await verifyCoverage(route, (t) => !(t.z === 14 && t.x === drop.x && t.y === drop.y));
    expect(r.missing).toEqual([drop]);
    expect(r.pct).toBeLessThan(100);
  });
});

describe("manifest (BE-5)", () => {
  it("lists files with size, sha256, expiry and coverage", async () => {
    const dir = await mkdtemp(join(tmpdir(), "mf-"));
    const f = join(dir, "core.pmtiles");
    await writeFile(f, "hello");
    const now = new Date("2026-01-01T00:00:00Z");
    const m = await buildManifest({
      routeHash: routeHash(route),
      files: [{ path: f, kind: "map" }],
      coverage: await verifyCoverage(route, () => true),
      now,
      expiryDays: 30,
    });
    expect(m.files[0]).toMatchObject({ name: "core.pmtiles", bytes: 5, sha256: createHash("sha256").update("hello").digest("hex") });
    expect(m.totalBytes).toBe(5);
    expect(m.expiresAt).toBe("2026-01-31T00:00:00.000Z");
    expect(m.coverage.pct).toBe(100);
  });
});

describe("size estimate (BE-7)", () => {
  it("is derived from tile counts, not fixed, and grows with route length", () => {
    const short: Route = { ...route, geometry: { type: "LineString", coordinates: route.geometry.coordinates.slice(0, 2) } };
    const a = estimateBytes(buildBuffers(short));
    const b = estimateBytes(buildBuffers(route));
    expect(b).toBeGreaterThan(a);
  });
});
