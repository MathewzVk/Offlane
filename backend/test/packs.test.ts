import { beforeEach, describe, expect, it } from "vitest";
import Fastify from "fastify";
import { mkdtemp, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { PackStore, buildManifest, parseRange, registerPackRoutes, type Manifest } from "../src/index.js";

const HASH = "a".repeat(64);
const DATA = "0123456789";

describe("parseRange", () => {
  it("handles start-end, open-ended, suffix and invalid forms", () => {
    expect(parseRange("bytes=2-5", 10)).toEqual({ start: 2, end: 5 });
    expect(parseRange("bytes=4-", 10)).toEqual({ start: 4, end: 9 });
    expect(parseRange("bytes=-3", 10)).toEqual({ start: 7, end: 9 });
    expect(parseRange("bytes=5-100", 10)).toEqual({ start: 5, end: 9 });
    expect(parseRange("bytes=10-", 10)).toBe("unsatisfiable");
    expect(parseRange("bytes=-0", 10)).toBe("unsatisfiable");
    expect(parseRange("bytes=0-1,4-5", 10)).toBeNull();
    expect(parseRange(undefined, 10)).toBeNull();
  });
});

describe("pack store and serving (BE-6)", () => {
  let src: string;
  let store: PackStore;
  let clock: number;
  let builds: number;
  const publish = () =>
    store.publish({
      routeHash: HASH,
      build: async () => {
        builds++;
        const manifest: Manifest = await buildManifest({
          routeHash: HASH,
          files: [{ path: join(src, "core.pmtiles"), kind: "map" }],
          coverage: { total: 1, present: 1, pct: 100, missing: [] },
          expiryDays: 30,
          now: new Date(clock),
        });
        return { manifest, files: [join(src, "core.pmtiles")] };
      },
    });

  beforeEach(async () => {
    src = await mkdtemp(join(tmpdir(), "src-"));
    await writeFile(join(src, "core.pmtiles"), DATA);
    clock = Date.parse("2026-01-01T00:00:00Z");
    store = new PackStore(await mkdtemp(join(tmpdir(), "cdn-")), () => clock);
    builds = 0;
  });

  it("returns the cached pack for an identical route hash without rebuilding", async () => {
    expect((await publish()).cached).toBe(false);
    expect((await publish()).cached).toBe(true);
    expect(builds).toBe(1);
  });

  it("rebuilds after expiry", async () => {
    await publish();
    clock += 31 * 864e5;
    expect((await publish()).cached).toBe(false);
    expect(builds).toBe(2);
  });

  it("rejects path-traversal style hashes", async () => {
    expect(() => store.dir("../etc")).toThrow();
  });

  describe("HTTP", () => {
    const get = async (headers: Record<string, string> = {}, url = `/packs/${HASH}/core.pmtiles`) => {
      await publish();
      const app = Fastify();
      registerPackRoutes(app, store);
      return app.inject({ method: "GET", url, headers });
    };

    it("serves full file with range and cache headers", async () => {
      const r = await get();
      expect(r.statusCode).toBe(200);
      expect(r.body).toBe(DATA);
      expect(r.headers["accept-ranges"]).toBe("bytes");
      expect(r.headers["cache-control"]).toContain("immutable");
    });
    it("serves partial content for a range (resume from byte N)", async () => {
      const r = await get({ range: "bytes=4-" });
      expect(r.statusCode).toBe(206);
      expect(r.body).toBe("456789");
      expect(r.headers["content-range"]).toBe("bytes 4-9/10");
    });
    it("returns 416 for an out-of-bounds range", async () => {
      const r = await get({ range: "bytes=20-30" });
      expect(r.statusCode).toBe(416);
      expect(r.headers["content-range"]).toBe("bytes */10");
    });
    it("returns 304 on matching ETag and ignores Range when If-Range mismatches", async () => {
      const full = await get();
      expect((await get({ "if-none-match": String(full.headers.etag) })).statusCode).toBe(304);
      const r = await get({ range: "bytes=4-", "if-range": '"stale"' });
      expect(r.statusCode).toBe(200);
      expect(r.body).toBe(DATA);
    });
    it("404s for files not in the manifest and serves the manifest", async () => {
      expect((await get({}, `/packs/${HASH}/secret.txt`)).statusCode).toBe(404);
      const m = await get({}, `/packs/${HASH}/manifest.json`);
      expect(m.json().files[0].name).toBe("core.pmtiles");
      expect((await get({}, `/packs/not-a-hash/core.pmtiles`)).statusCode).toBe(400);
    });
  });
});
