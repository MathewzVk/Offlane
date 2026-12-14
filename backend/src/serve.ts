import type { FastifyInstance } from "fastify";
import { createReadStream } from "node:fs";
import type { PackStore } from "./store.js";

export type ByteRange = { start: number; end: number } | "unsatisfiable" | null;

export function parseRange(header: string | undefined, size: number): ByteRange {
  const m = /^bytes=(\d*)-(\d*)$/.exec(header?.trim() ?? "");
  if (!m || (m[1] === "" && m[2] === "")) return null;
  let start: number;
  let end: number;
  if (m[1] === "") {
    const n = Number(m[2]);
    if (n === 0) return "unsatisfiable";
    start = Math.max(0, size - n);
    end = size - 1;
  } else {
    start = Number(m[1]);
    end = m[2] === "" ? size - 1 : Math.min(Number(m[2]), size - 1);
  }
  return start >= size || start > end ? "unsatisfiable" : { start, end };
}

export function registerPackRoutes(app: FastifyInstance, store: PackStore) {
  if (!store.local) return;

  app.get<{ Params: { hash: string } }>("/packs/:hash/manifest.json", async (req, reply) => {
    if (!/^[0-9a-f]{64}$/.test(req.params.hash)) return reply.code(400).send({ error: "bad hash" });
    const m = await store.getManifest(req.params.hash);
    return m ? reply.header("cache-control", "no-cache").send(m) : reply.code(404).send({ error: "not found" });
  });

  app.get<{ Params: { hash: string; file: string } }>("/packs/:hash/:file", async (req, reply) => {
    const { hash, file } = req.params;
    if (!/^[0-9a-f]{64}$/.test(hash)) return reply.code(400).send({ error: "bad hash" });
    const f = await store.filePath(hash, file);
    if (!f) return reply.code(404).send({ error: "not found" });

    const etag = `"${f.sha256}"`;
    reply.header("accept-ranges", "bytes").header("etag", etag).header("cache-control", "public, max-age=31536000, immutable");
    if (req.headers["if-none-match"] === etag) return reply.code(304).send();

    const ifRange = req.headers["if-range"];
    const range = ifRange && ifRange !== etag ? null : parseRange(req.headers.range, f.size);
    reply.header("content-type", "application/octet-stream");
    if (range === "unsatisfiable") return reply.code(416).header("content-range", `bytes */${f.size}`).send();
    if (!range) return reply.header("content-length", f.size).send(createReadStream(f.path));
    return reply
      .code(206)
      .header("content-range", `bytes ${range.start}-${range.end}/${f.size}`)
      .header("content-length", range.end - range.start + 1)
      .send(createReadStream(f.path, { start: range.start, end: range.end }));
  });
}
