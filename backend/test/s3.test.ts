import { S3Client } from "@aws-sdk/client-s3";
import { beforeEach, describe, expect, it } from "vitest";
import { mkdtemp, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { PackStore, S3Storage, buildApi, buildManifest, type Manifest } from "../src/index.js";

const HASH = "b".repeat(64);
const BASE = "https://packs.example.com";

class FakeS3 {
  objects = new Map<string, { body: Buffer; meta: Record<string, unknown> }>();
  async send(cmd: { constructor: { name: string }; input: Record<string, any> }) {
    const i = cmd.input;
    switch (cmd.constructor.name) {
      case "PutObjectCommand": {
        const chunks: Buffer[] = [];
        if (typeof i.Body === "string") chunks.push(Buffer.from(i.Body));
        else for await (const c of i.Body) chunks.push(Buffer.from(c));
        this.objects.set(i.Key, { body: Buffer.concat(chunks), meta: { cache: i.CacheControl, type: i.ContentType } });
        return {};
      }
      case "GetObjectCommand": {
        const o = this.objects.get(i.Key);
        if (!o) throw Object.assign(new Error("nope"), { name: "NoSuchKey", $metadata: { httpStatusCode: 404 } });
        return { Body: { transformToString: async () => o.body.toString() } };
      }
      case "HeadObjectCommand": {
        const o = this.objects.get(i.Key);
        if (!o) throw Object.assign(new Error("nope"), { name: "NotFound", $metadata: { httpStatusCode: 404 } });
        return { ContentLength: o.body.length };
      }
      case "ListObjectsV2Command":
        return { Contents: [...this.objects.keys()].filter((k) => k.startsWith(i.Prefix)).map((Key) => ({ Key })) };
      case "DeleteObjectsCommand":
        for (const o of i.Delete.Objects) this.objects.delete(o.Key);
        return {};
    }
    throw new Error(`unhandled ${cmd.constructor.name}`);
  }
}

const live = process.env.S3_TEST_ENDPOINT;
const prefix = `test-${Date.now()}`;

describe(live ? "S3Storage (live S3-compatible server)" : "S3Storage (in-memory fake)", () => {
  let client: S3Client;
  let fake: FakeS3 | undefined;
  let storage: S3Storage;
  let store: PackStore;
  let clock: number;
  let src: string;
  let builds: number;
  let hash: string;

  const publish = () =>
    store.publish({
      routeHash: hash,
      build: async () => {
        builds++;
        const manifest: Manifest = await buildManifest({
          routeHash: hash,
          files: [{ path: join(src, "core.pmtiles"), kind: "map" }],
          coverage: { total: 1, present: 1, pct: 100, missing: [] },
          expiryDays: 30,
          now: new Date(clock),
        });
        return { manifest, files: [join(src, "core.pmtiles")] };
      },
    });

  beforeEach(async () => {
    if (live) {
      client = new S3Client({
        region: "auto",
        endpoint: live,
        forcePathStyle: true,
        credentials: { accessKeyId: process.env.S3_TEST_KEY!, secretAccessKey: process.env.S3_TEST_SECRET! },
      });
    } else {
      fake = new FakeS3();
      client = fake as unknown as S3Client;
    }
    storage = new S3Storage({ client, bucket: process.env.S3_TEST_BUCKET ?? "packs-test", prefix: live ? `${prefix}-${Math.random().toString(16).slice(2)}` : "packs", publicBaseUrl: BASE });
    clock = Date.parse("2026-01-01T00:00:00Z");
    store = new PackStore(storage, () => clock);
    src = await mkdtemp(join(tmpdir(), "s3src-"));
    await writeFile(join(src, "core.pmtiles"), "0123456789".repeat(1000));
    builds = 0;
    hash = live ? Array.from({ length: 64 }, () => "0123456789abcdef"[Math.floor(Math.random() * 16)]).join("") : HASH;
  });

  it("uploads, then serves the identical route hash from cache without rebuilding", async () => {
    expect((await publish()).cached).toBe(false);
    expect((await publish()).cached).toBe(true);
    expect(builds).toBe(1);
  });

  it("rebuilds after expiry and when a file is missing from the bucket", async () => {
    const first = await publish();
    clock += 31 * 864e5;
    expect((await publish()).cached).toBe(false);
    clock = Date.parse("2026-01-02T00:00:00Z");
    await storage.remove(hash);
    expect(await storage.getManifest(hash)).toBeNull();
    expect((await publish()).cached).toBe(false);
    expect(builds).toBe(3);
    expect(first.manifest.files[0].bytes).toBe(10000);
  });

  it("builds content-addressed public CDN URLs", async () => {
    const { manifest } = await publish();
    const u = store.urls(hash, manifest);
    expect(u.files["core.pmtiles"]).toMatch(new RegExp(`^${BASE}/.*/${hash}/${manifest.files[0].sha256}/core\\.pmtiles$`));
    expect(u.manifest).toMatch(new RegExp(`^${BASE}/.*/${hash}/manifest\\.json$`));
  });

  it("rejects invalid hashes", async () => {
    await expect(storage.getManifest("../x")).rejects.toThrow();
  });

  it.skipIf(!!live)("sets immutable cache headers on files and short TTL on the manifest", async () => {
    await publish();
    const metas = [...fake!.objects].map(([k, o]) => [k.endsWith("manifest.json"), o.meta.cache]);
    expect(metas).toContainEqual([true, "public, max-age=60"]);
    expect(metas).toContainEqual([false, "public, max-age=31536000, immutable"]);
  });

  it.skipIf(!!live)("API returns CDN urls and does not serve /packs files itself", async () => {
    const { app } = buildApi(undefined, undefined, {
      store,
      source: "x",
      runner: async (_c, a) => void (await writeFile(a[2], "x".repeat(64))),
      tileCheck: async () => ({ has: async () => true, close: async () => {} }),
    });
    const route = { type: "Feature", properties: {}, geometry: { type: "LineString", coordinates: [[76.22, 11.27], [76.3, 11.35]] } };
    const r = (await app.inject({ method: "POST", url: "/packs", headers: { "x-user-id": "u" }, payload: { route } })).json();
    expect(r.urls.files["map.pmtiles"]).toMatch(new RegExp(`^${BASE}/`));
    expect((await app.inject({ method: "GET", url: `/packs/${r.routeHash}/map.pmtiles` })).statusCode).toBe(404);
  });
});
