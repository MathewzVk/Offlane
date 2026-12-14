import { describe, expect, it } from "vitest";
import { mkdir, mkdtemp, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { CellCatalog, RoutingError, ValhallaClient, buildApi, buildRoutingSlice, decodePolyline6, tilePath, tilePathsFor, validateWaypoints, type LngLat, type RoutingClient } from "../src/index.js";

function encodePolyline6(points: LngLat[]): string {
  let prevLat = 0;
  let prevLng = 0;
  let out = "";
  const enc = (v: number) => {
    let n = v < 0 ? ~(v << 1) : v << 1;
    let s = "";
    while (n >= 0x20) {
      s += String.fromCharCode((0x20 | (n & 0x1f)) + 63);
      n >>= 5;
    }
    return s + String.fromCharCode(n + 63);
  };
  for (const [lng, lat] of points) {
    const la = Math.round(lat * 1e6);
    const lo = Math.round(lng * 1e6);
    out += enc(la - prevLat) + enc(lo - prevLng);
    prevLat = la;
    prevLng = lo;
  }
  return out;
}

describe("polyline decoding", () => {
  it("round-trips coordinates at 6 decimals, including negatives", () => {
    const pts: LngLat[] = [[11.575, 48.137], [11.58123, 48.14012], [-74.006, 40.7128], [-0.1276, -51.5074]];
    const back = decodePolyline6(encodePolyline6(pts));
    expect(back).toHaveLength(pts.length);
    back.forEach((p, i) => {
      expect(p[0]).toBeCloseTo(pts[i][0], 6);
      expect(p[1]).toBeCloseTo(pts[i][1], 6);
    });
  });
});

describe("waypoints", () => {
  it("accepts 2 to 25 valid points and rejects the rest", () => {
    expect(validateWaypoints([[11, 48], [12, 47]])).toHaveLength(2);
    expect(() => validateWaypoints([[11, 48]])).toThrow(RoutingError);
    expect(() => validateWaypoints([[11, 48], [200, 47]])).toThrow();
    expect(() => validateWaypoints("x")).toThrow();
    expect(() => validateWaypoints(Array.from({ length: 26 }, () => [1, 1]))).toThrow();
  });
});

describe("ValhallaClient", () => {
  const legs = [encodePolyline6([[11.575, 48.137], [11.5, 48.0]]), encodePolyline6([[11.5, 48.0], [11.1, 47.49]])];
  const ok = async (url: unknown, init?: RequestInit) => {
    const body = JSON.parse(String(init?.body));
    expect(String(url)).toBe("http://valhalla:8002/route");
    expect(body.costing).toBe("motorcycle");
    expect(body.costing_options).toEqual({ motorcycle: { use_highways: 0 } });
    expect(body.locations).toHaveLength(3);
    return new Response(JSON.stringify({ trip: { legs: legs.map((shape) => ({ shape })), summary: { length: 92.4, time: 5400 } } }), { status: 200 });
  };

  it("joins the legs into one road-following line without duplicating the join point", async () => {
    const c = new ValhallaClient("http://valhalla:8002", ok as typeof fetch);
    const r = await c.route([[11.575, 48.137], [11.5, 48.0], [11.1, 47.49]]);
    expect(r.route.geometry.coordinates).toHaveLength(3);
    expect(r.distanceKm).toBe(92.4);
    expect(r.durationSec).toBe(5400);
    expect(r.route.properties).toMatchObject({ source: "valhalla", costing: "motorcycle" });
  });

  it("asks for scenic routes on a motorcycle, and sends no extra options for other vehicles", async () => {
    const bodies: Record<string, unknown>[] = [];
    const spy = (async (_u: unknown, init?: RequestInit) => {
      bodies.push(JSON.parse(String(init?.body)));
      return new Response(JSON.stringify({ trip: { legs: [{ shape: legs[0] }], summary: { length: 1, time: 60 } } }), { status: 200 });
    }) as typeof fetch;
    const c = new ValhallaClient("http://v", spy);
    await c.route([[11.5, 48], [11.6, 48.1]]);
    await c.route([[11.5, 48], [11.6, 48.1]], "auto");
    expect(bodies[0].costing_options).toEqual({ motorcycle: { use_highways: 0 } });
    expect(bodies[1].costing_options).toBeUndefined();
  });

  it("turns routing failures into readable errors", async () => {
    const none = (async () => new Response(JSON.stringify({ error: "No path could be found for input", error_code: 442 }), { status: 400 })) as typeof fetch;
    await expect(new ValhallaClient("http://v", none).route([[0, 0], [1, 1]])).rejects.toThrow(/No route found/);
    const down = (async () => {
      throw new Error("ECONNREFUSED");
    }) as typeof fetch;
    await expect(new ValhallaClient("http://v", down).route([[0, 0], [1, 1]])).rejects.toMatchObject({ status: 503 });
    await expect(new ValhallaClient("http://v", none).route([[0, 0], [1, 1]], "rocket")).rejects.toMatchObject({ status: 400 });
  });
});

describe("POST /routes/plan", () => {
  const fake: RoutingClient = {
    route: async (w) => ({ route: { type: "Feature", properties: {}, geometry: { type: "LineString", coordinates: w } }, distanceKm: 12, durationSec: 900 }),
  };
  const h = { "x-user-id": "u" };

  it("returns a route, its distance and a time in minutes", async () => {
    const { app } = buildApi(undefined, undefined, undefined, new CellCatalog(), fake);
    const r = await app.inject({ method: "POST", url: "/routes/plan", headers: h, payload: { waypoints: [[11.575, 48.137], [11.33, 47.9]] } });
    expect(r.statusCode).toBe(200);
    expect(r.json()).toMatchObject({ distanceKm: 12, durationMin: 15 });
    expect(r.json().route.geometry.coordinates).toHaveLength(2);
  });

  it("needs a signed-in user, validates input, and passes routing errors through", async () => {
    const failing: RoutingClient = {
      route: async () => {
        throw new RoutingError("No route found: no path", 422);
      },
    };
    const { app } = buildApi(undefined, undefined, undefined, new CellCatalog(), failing);
    expect((await app.inject({ method: "POST", url: "/routes/plan", payload: { waypoints: [[1, 1], [2, 2]] } })).statusCode).toBe(401);
    expect((await app.inject({ method: "POST", url: "/routes/plan", headers: h, payload: { waypoints: [[1, 1]] } })).statusCode).toBe(400);
    const r = await app.inject({ method: "POST", url: "/routes/plan", headers: h, payload: { waypoints: [[1, 1], [2, 2]] } });
    expect(r.statusCode).toBe(422);
    expect(r.json().error).toContain("No route found");
  });

  it("refuses planned routes that cross too many areas", async () => {
    const { app } = buildApi(undefined, undefined, undefined, new CellCatalog({ maxRouteCells: 2 }), fake);
    const r = await app.inject({ method: "POST", url: "/routes/plan", headers: h, payload: { waypoints: [[11.575, 48.137], [11.1, 47.49]] } });
    expect(r.statusCode).toBe(400);
  });
});

describe("routing slice", () => {
  it("computes Valhalla tile paths per level", () => {
    expect(tilePath({ level: 2, size: 0.25 }, 751234)).toBe("2/000/751/234.gph");
    expect(tilePath({ level: 1, size: 1 }, 3456)).toBe("1/003/456.gph");
    expect(tilePath({ level: 0, size: 4 }, 456)).toBe("0/000/456.gph");
  });

  it("covers every level for a box and grows with the box", () => {
    const small = tilePathsFor([11.5, 47.9, 11.6, 48.0]);
    expect(small.filter((p) => p.startsWith("0/")).length).toBeGreaterThanOrEqual(1);
    expect(small.filter((p) => p.startsWith("1/")).length).toBeGreaterThanOrEqual(1);
    expect(small.filter((p) => p.startsWith("2/")).length).toBeGreaterThanOrEqual(1);
    expect(tilePathsFor([11, 47, 12, 48]).length).toBeGreaterThan(small.length);
  });

  it("tars only the tiles that exist, and returns null when none do", async () => {
    const dir = await mkdtemp(join(tmpdir(), "vt-"));
    const box: [number, number, number, number] = [11.5, 47.9, 11.6, 48.0];
    const paths = tilePathsFor(box);
    for (const p of paths.slice(0, 2)) {
      await mkdir(dirname(join(dir, p)), { recursive: true });
      await writeFile(join(dir, p), "tile");
    }
    const out = join(await mkdtemp(join(tmpdir(), "vo-")), "routing.tar");
    const r = await buildRoutingSlice(dir, box, out);
    expect(r?.tiles).toBe(2);
    expect((await stat(out)).size).toBeGreaterThan(0);
    expect(await buildRoutingSlice(await mkdtemp(join(tmpdir(), "empty-")), box, join(dirname(out), "none.tar"))).toBeNull();
  });
});
